-- Phase 16B: idempotent verified capture recording and webhook durability.
-- Apply after supabase/local/phase16b_payment_orders.sql.
-- Do not run this file on hosted Supabase.

begin;

create or replace function public.record_verified_razorpay_payment(
  p_razorpay_payment_id text,
  p_razorpay_order_id text,
  p_amount_paise integer,
  p_currency text,
  p_method text,
  p_provider_status text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  order_row public.payment_orders%rowtype;
  request_row public.payment_requests%rowtype;
  invoice_row public.invoices%rowtype;
  capture_row public.payment_captures%rowtype;
  payment_id uuid;
  mapped_method text;
  outstanding numeric(12,2);
  amount numeric(12,2);
begin
  if p_provider_status is distinct from 'captured' then
    raise exception 'Only a captured payment can be recorded.';
  end if;
  if p_currency is distinct from 'INR' then
    raise exception 'Only INR payments can be recorded.';
  end if;
  if p_razorpay_payment_id is null or p_razorpay_order_id is null then
    raise exception 'The provider payment could not be recorded.';
  end if;

  select * into capture_row
  from public.payment_captures
  where razorpay_payment_id = p_razorpay_payment_id;
  if found and capture_row.recorded then
    return jsonb_build_object('recorded', true, 'duplicate', true, 'capture_id', capture_row.id, 'invoice_payment_id', capture_row.invoice_payment_id);
  end if;

  select * into order_row
  from public.payment_orders
  where razorpay_order_id = p_razorpay_order_id
  for update;
  if not found then
    raise exception 'The provider order is not recognized.';
  end if;
  if order_row.amount_paise is distinct from p_amount_paise then
    raise exception 'The captured amount does not match the stored order.';
  end if;

  select * into request_row from public.payment_requests where id = order_row.payment_request_id for update;
  select * into invoice_row from public.invoices where id = order_row.invoice_id for update;

  amount := public.payment_paise_to_amount(p_amount_paise);
  outstanding := public.invoice_outstanding_amount(invoice_row.id);

  insert into public.payment_attempts (
    payment_order_id, payment_request_id, razorpay_payment_id, amount_paise, currency, status, method
  ) values (
    order_row.id, request_row.id, p_razorpay_payment_id, p_amount_paise, 'INR', 'captured', nullif(btrim(coalesce(p_method, '')), '')
  )
  on conflict (razorpay_payment_id) do update
    set status = 'captured', updated_at = timezone('utc', now());

  insert into public.payment_captures (
    payment_request_id, payment_order_id, invoice_id, client_user_id,
    razorpay_payment_id, razorpay_order_id, amount, amount_paise, currency
  ) values (
    request_row.id, order_row.id, invoice_row.id, request_row.client_user_id,
    p_razorpay_payment_id, p_razorpay_order_id, amount, p_amount_paise, 'INR'
  )
  on conflict (razorpay_payment_id) do update
    set amount = excluded.amount
  returning * into capture_row;

  if outstanding < amount or invoice_row.status not in ('sent', 'paid') then
    update public.payment_captures
    set reconciliation_required = true
    where id = capture_row.id;
    update public.payment_requests
    set status = 'reconciliation_required', reserved_amount = 0
    where id = request_row.id;
    insert into public.payment_reconciliations (kind, payment_request_id, payment_order_id, payment_capture_id, invoice_id, detail)
    values ('unallocated_capture', request_row.id, order_row.id, capture_row.id, invoice_row.id, p_razorpay_payment_id);
    return jsonb_build_object('recorded', false, 'reconciliation_required', true, 'capture_id', capture_row.id);
  end if;

  mapped_method := case
    when p_method in ('card', 'upi', 'cash') then p_method
    when p_method in ('netbanking', 'bank_transfer') then 'bank_transfer'
    else 'other'
  end;

  insert into public.invoice_payments (
    invoice_id, client_user_id, amount, paid_on, method, reference, notes, idempotency_key, created_by
  ) values (
    invoice_row.id,
    request_row.client_user_id,
    amount,
    (timezone('utc', now()))::date,
    mapped_method,
    left(p_razorpay_payment_id, 80),
    'Razorpay Test Mode collection',
    left(p_razorpay_payment_id, 80),
    request_row.client_user_id
  )
  on conflict do nothing
  returning id into payment_id;

  if payment_id is null then
    select id into payment_id
    from public.invoice_payments
    where invoice_id = invoice_row.id
      and idempotency_key = left(p_razorpay_payment_id, 80);
  end if;

  update public.payment_captures
  set recorded = true,
      invoice_payment_id = payment_id,
      reconciliation_required = false
  where id = capture_row.id;

  update public.payment_orders set status = 'paid' where id = order_row.id;
  update public.payment_requests
  set status = 'recorded', reserved_amount = 0
  where id = request_row.id;

  insert into public.payment_verified_events (
    payment_capture_id, invoice_payment_id, invoice_id, client_user_id, amount, remaining_balance
  ) values (
    capture_row.id,
    payment_id,
    invoice_row.id,
    request_row.client_user_id,
    amount,
    public.invoice_outstanding_amount(invoice_row.id)
  )
  on conflict (payment_capture_id) do nothing;

  insert into public.payment_audit_events (actor_id, action, entity_table, entity_id, detail)
  values (request_row.client_user_id, 'payment_recorded', 'payment_captures', capture_row.id::text, p_razorpay_payment_id);

  return jsonb_build_object(
    'recorded', true,
    'duplicate', false,
    'capture_id', capture_row.id,
    'invoice_payment_id', payment_id,
    'remaining_balance', public.invoice_outstanding_amount(invoice_row.id)
  );
end;
$$;

create or replace function public.record_razorpay_webhook_event(
  p_provider_event_id text,
  p_event_type text,
  p_razorpay_payment_id text,
  p_razorpay_order_id text,
  p_payload_digest text
)
returns public.payment_webhook_events
language plpgsql
security definer
set search_path = public
as $$
declare
  event_row public.payment_webhook_events%rowtype;
begin
  insert into public.payment_webhook_events (
    provider_event_id, event_type, razorpay_payment_id, razorpay_order_id, payload_digest, processing_status
  ) values (
    p_provider_event_id, p_event_type, p_razorpay_payment_id, p_razorpay_order_id, p_payload_digest, 'received'
  )
  on conflict (provider_event_id) do update
    set event_type = public.payment_webhook_events.event_type
  returning * into event_row;
  return event_row;
end;
$$;

create or replace function public.finish_razorpay_webhook_event(
  p_provider_event_id text,
  p_processing_status text
)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  update public.payment_webhook_events
  set processing_status = p_processing_status,
      processed_at = timezone('utc', now())
  where provider_event_id = p_provider_event_id;
end;
$$;

create or replace function public.mark_razorpay_payment_failed(
  p_razorpay_payment_id text,
  p_razorpay_order_id text,
  p_amount_paise integer,
  p_error_code text,
  p_error_description text
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  order_row public.payment_orders%rowtype;
begin
  select * into order_row from public.payment_orders where razorpay_order_id = p_razorpay_order_id;
  if not found then
    return;
  end if;
  insert into public.payment_attempts (
    payment_order_id, payment_request_id, razorpay_payment_id, amount_paise, currency, status, error_code, error_description
  ) values (
    order_row.id,
    order_row.payment_request_id,
    p_razorpay_payment_id,
    greatest(coalesce(p_amount_paise, order_row.amount_paise), 100),
    'INR',
    'failed',
    nullif(left(coalesce(p_error_code, ''), 80), ''),
    nullif(left(coalesce(p_error_description, ''), 200), '')
  )
  on conflict (razorpay_payment_id) do nothing;

  update public.payment_orders set status = 'attempted' where id = order_row.id and status in ('created', 'attempted');
  update public.payment_requests
  set status = 'failed'
  where id = order_row.payment_request_id
    and status in ('pending', 'order_created', 'payment_attempted', 'failed');
end;
$$;

revoke all on function public.record_verified_razorpay_payment(text, text, integer, text, text, text) from public, anon, authenticated;
revoke all on function public.record_razorpay_webhook_event(text, text, text, text, text) from public, anon, authenticated;
revoke all on function public.finish_razorpay_webhook_event(text, text) from public, anon, authenticated;
revoke all on function public.mark_razorpay_payment_failed(text, text, integer, text, text) from public, anon, authenticated;
grant execute on function public.record_verified_razorpay_payment(text, text, integer, text, text, text) to service_role;
grant execute on function public.record_razorpay_webhook_event(text, text, text, text, text) to service_role;
grant execute on function public.finish_razorpay_webhook_event(text, text) to service_role;
grant execute on function public.mark_razorpay_payment_failed(text, text, integer, text, text) to service_role;

commit;
