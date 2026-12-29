-- Phase 16B: durable local payment orders before Razorpay order creation.
-- Apply after supabase/local/phase16b_payment_requests.sql.
-- Do not run this file on hosted Supabase.

begin;

do $$
begin
  if to_regclass('public.payment_orders') is null then
    raise exception 'Phase 16B payment orders need public.payment_orders.';
  end if;
end $$;

create or replace function public.begin_client_payment_order(p_request_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  request_row public.payment_requests%rowtype;
  invoice_row public.invoices%rowtype;
  order_row public.payment_orders%rowtype;
  payable numeric(12,2);
  paise integer;
begin
  if public.app_role() is distinct from 'client' or public.profile_status() is distinct from 'active' then
    raise exception 'Only an active client can start a payment.';
  end if;

  select * into request_row
  from public.payment_requests
  where id = p_request_id
  for update;
  if not found or request_row.client_user_id is distinct from auth.uid() then
    raise exception 'This payment request is unavailable.';
  end if;
  if request_row.status in ('cancelled', 'recorded', 'fully_refunded', 'reconciliation_required') then
    raise exception 'This payment request cannot accept a new payment.';
  end if;
  if request_row.status in ('captured', 'verification_pending') then
    raise exception 'This payment is already being verified.';
  end if;

  select * into invoice_row
  from public.invoices
  where id = request_row.invoice_id
  for update;
  if not found or invoice_row.client_user_id is distinct from auth.uid() then
    raise exception 'This payment request is unavailable.';
  end if;
  if invoice_row.status not in ('sent', 'paid') then
    raise exception 'This invoice cannot accept a payment.';
  end if;

  payable := least(request_row.amount, public.invoice_outstanding_amount(invoice_row.id));
  if payable < 1 then
    raise exception 'This invoice no longer has a payable balance for this request.';
  end if;
  paise := public.payment_amount_to_paise(payable);

  select * into order_row
  from public.payment_orders
  where payment_request_id = request_row.id
    and status in ('creating', 'created', 'attempted', 'uncertain')
  order by created_at desc
  limit 1
  for update;

  if found then
    if order_row.amount_paise is distinct from paise then
      raise exception 'The payable amount changed. Refresh and try again.';
    end if;
    return jsonb_build_object(
      'local_order_id', order_row.id,
      'receipt', order_row.receipt,
      'amount_paise', order_row.amount_paise,
      'currency', order_row.currency,
      'razorpay_order_id', order_row.razorpay_order_id,
      'status', order_row.status,
      'request_id', request_row.id,
      'request_number', request_row.request_number
    );
  end if;

  insert into public.payment_orders (
    payment_request_id, invoice_id, receipt, amount, amount_paise, currency, status
  ) values (
    request_row.id,
    invoice_row.id,
    'p16b' || replace(gen_random_uuid()::text, '-', ''),
    payable,
    paise,
    'INR',
    'creating'
  )
  returning * into order_row;

  update public.payment_requests
  set status = 'order_created'
  where id = request_row.id
    and status in ('pending', 'failed', 'payment_attempted', 'order_created');

  insert into public.payment_audit_events (actor_id, action, entity_table, entity_id, detail)
  values (auth.uid(), 'payment_order_begun', 'payment_orders', order_row.id::text, order_row.receipt);

  return jsonb_build_object(
    'local_order_id', order_row.id,
    'receipt', order_row.receipt,
    'amount_paise', order_row.amount_paise,
    'currency', order_row.currency,
    'razorpay_order_id', order_row.razorpay_order_id,
    'status', order_row.status,
    'request_id', request_row.id,
    'request_number', request_row.request_number
  );
end;
$$;

create or replace function public.attach_client_payment_order(
  p_local_order_id uuid,
  p_razorpay_order_id text
)
returns public.payment_orders
language plpgsql
security definer
set search_path = public
as $$
declare
  order_row public.payment_orders%rowtype;
  clean_order text := btrim(coalesce(p_razorpay_order_id, ''));
begin
  if public.app_role() is distinct from 'client' or public.profile_status() is distinct from 'active' then
    raise exception 'Only an active client can start a payment.';
  end if;
  if clean_order !~ '^order_[A-Za-z0-9]+$' then
    raise exception 'The payment order could not be saved.';
  end if;

  select payment_orders.* into order_row
  from public.payment_orders
  join public.payment_requests on payment_requests.id = payment_orders.payment_request_id
  where payment_orders.id = p_local_order_id
    and payment_requests.client_user_id = auth.uid()
  for update of payment_orders;
  if not found then
    raise exception 'This payment request is unavailable.';
  end if;
  if order_row.razorpay_order_id is not null and order_row.razorpay_order_id is distinct from clean_order then
    raise exception 'This payment order is already linked to a different provider order.';
  end if;

  update public.payment_orders
  set razorpay_order_id = clean_order,
      status = case when status in ('creating', 'uncertain') then 'created' else status end
  where id = order_row.id
  returning * into order_row;

  return order_row;
end;
$$;

create or replace function public.mark_payment_order_uncertain(p_local_order_id uuid)
returns public.payment_orders
language plpgsql
security definer
set search_path = public
as $$
declare
  order_row public.payment_orders%rowtype;
begin
  if public.app_role() is distinct from 'client' or public.profile_status() is distinct from 'active' then
    raise exception 'Only an active client can start a payment.';
  end if;

  select payment_orders.* into order_row
  from public.payment_orders
  join public.payment_requests on payment_requests.id = payment_orders.payment_request_id
  where payment_orders.id = p_local_order_id
    and payment_requests.client_user_id = auth.uid()
  for update of payment_orders;
  if not found then
    raise exception 'This payment request is unavailable.';
  end if;

  update public.payment_orders
  set status = 'uncertain'
  where id = order_row.id
    and razorpay_order_id is null
  returning * into order_row;

  insert into public.payment_reconciliations (kind, payment_request_id, payment_order_id, invoice_id, detail)
  values ('lost_order_response', order_row.payment_request_id, order_row.id, order_row.invoice_id, order_row.receipt);

  return order_row;
end;
$$;

revoke all on function public.begin_client_payment_order(uuid) from public, anon;
revoke all on function public.attach_client_payment_order(uuid, text) from public, anon;
revoke all on function public.mark_payment_order_uncertain(uuid) from public, anon;
grant execute on function public.begin_client_payment_order(uuid) to authenticated;
grant execute on function public.attach_client_payment_order(uuid, text) to authenticated;
grant execute on function public.mark_payment_order_uncertain(uuid) to authenticated;

commit;
