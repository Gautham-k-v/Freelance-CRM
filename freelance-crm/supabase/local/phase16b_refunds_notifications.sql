-- Phase 16B: refunds, net invoice balances, reconciliation helpers, and notifications.
-- Apply after supabase/local/phase16b_payment_recording.sql.
-- Do not run this file on hosted Supabase.

begin;

create or replace function public.invoice_apply_payment_status(target uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  invoice_row public.invoices%rowtype;
  item_sum numeric(12,2);
  expected_total numeric(12,2);
  recorded numeric(12,2);
  next_status text;
begin
  if target is null then
    return;
  end if;

  select * into invoice_row from public.invoices where id = target for update;
  if not found or invoice_row.status not in ('sent', 'paid') then
    return;
  end if;

  select coalesce(round(sum(line_total), 2), 0)::numeric(12,2)
  into item_sum
  from public.invoice_items
  where invoice_id = target;

  expected_total := item_sum + round(item_sum * invoice_row.tax_rate / 100, 2);
  recorded := public.invoice_net_collected(target);

  if recorded > expected_total then
    raise exception 'Recorded payments cannot exceed the invoice total.';
  end if;

  next_status := case when recorded = expected_total then 'paid' else 'sent' end;
  if next_status is not distinct from invoice_row.status then
    return;
  end if;

  update public.invoices
  set status = next_status
  where id = target
    and status = invoice_row.status
    and status is distinct from next_status;
end;
$$;

create or replace function public.invoice_payments_before_save()
returns trigger
language plpgsql
set search_path = public
as $$
declare
  invoice_row public.invoices%rowtype;
  recorded numeric(12,2);
begin
  if tg_op is null then
    raise exception 'invoice_payments_before_save can only run as a trigger.';
  end if;

  if tg_op = 'UPDATE' then
    new.id := old.id;
    new.created_at := old.created_at;
    new.created_by := old.created_by;
  else
    new.created_by := auth.uid();
  end if;

  new.reference := nullif(btrim(coalesce(new.reference, '')), '');
  new.notes := nullif(btrim(coalesce(new.notes, '')), '');
  if new.method is not null then
    new.method := nullif(btrim(new.method), '');
  end if;

  if tg_op = 'UPDATE' and old.invoice_id is distinct from new.invoice_id then
    if old.invoice_id < new.invoice_id then
      perform 1 from public.invoices where id = old.invoice_id for update;
      perform 1 from public.invoices where id = new.invoice_id for update;
    else
      perform 1 from public.invoices where id = new.invoice_id for update;
      perform 1 from public.invoices where id = old.invoice_id for update;
    end if;
  else
    perform 1 from public.invoices where id = new.invoice_id for update;
  end if;

  select * into invoice_row from public.invoices where id = new.invoice_id;
  if not found then
    raise exception 'The payment must belong to an invoice.';
  end if;
  if new.client_user_id is distinct from invoice_row.client_user_id then
    raise exception 'The payment client must match the invoice client.';
  end if;
  if tg_op = 'INSERT' and invoice_row.status not in ('sent', 'paid') then
    raise exception 'A payment can only be added to a sent or paid invoice.';
  end if;
  if new.status = 'recorded' and invoice_row.status not in ('sent', 'paid') then
    raise exception 'A recorded payment can only be saved for a sent or paid invoice.';
  end if;

  if new.status = 'recorded' then
    recorded := public.invoice_net_collected(invoice_row.id);
    if tg_op = 'UPDATE' and old.status = 'recorded' and old.invoice_id = new.invoice_id then
      recorded := recorded - old.amount;
    elsif tg_op = 'UPDATE' and old.status = 'recorded' then
      recorded := public.invoice_net_collected(invoice_row.id);
    end if;
    if tg_op = 'INSERT' or old.status is distinct from 'recorded' or old.invoice_id is distinct from new.invoice_id then
      recorded := recorded + new.amount;
    else
      recorded := recorded + new.amount;
    end if;
    if recorded > invoice_row.total_amount then
      raise exception 'Recorded payments cannot exceed the invoice total.';
    end if;
  end if;

  return new;
end;
$$;

create or replace function public.invoices_before_save()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  project_client uuid;
  item_sum numeric(12,2);
  recorded numeric(12,2);
  issue_year text;
  assigned_number text;
begin
  if tg_op is null then
    raise exception 'invoices_before_save can only run as a trigger.';
  end if;

  if tg_op = 'INSERT' and new.status is distinct from 'draft' then
    raise exception 'A new invoice must start as draft.';
  end if;

  if tg_op = 'INSERT' then
    issue_year := to_char(coalesce(new.issue_date, (timezone('utc', now()))::date), 'YYYY');
    assigned_number := 'INV-' || issue_year || '-' || lpad(nextval('public.invoice_number_seq')::text, 4, '0');
    if assigned_number !~ ('^INV-' || issue_year || '-[0-9]{4,}$') then
      raise exception 'The generated invoice number is not in the required format.';
    end if;
    new.invoice_number := assigned_number;
  end if;

  if tg_op = 'UPDATE' then
    new.id := old.id;
    new.created_at := old.created_at;
    if new.invoice_number is distinct from old.invoice_number then
      raise exception 'The invoice number cannot be changed.';
    end if;
    if new.status is distinct from old.status
      and not (
        (old.status = 'draft' and new.status in ('sent', 'void'))
        or (old.status = 'sent' and new.status in ('paid', 'void'))
        or (old.status = 'paid' and new.status in ('sent', 'void'))
      ) then
      raise exception 'That invoice status change is not allowed.';
    end if;
    if old.status in ('sent', 'paid', 'void') then
      if new.tax_rate is distinct from old.tax_rate then
        raise exception 'The tax rate cannot be changed after an invoice leaves draft.';
      end if;
      if new.client_user_id is distinct from old.client_user_id then
        raise exception 'The invoice client cannot be changed after an invoice leaves draft.';
      end if;
    end if;
  end if;

  if new.project_id is not null then
    select client_user_id into project_client from public.projects where id = new.project_id;
    if project_client is null or project_client is distinct from new.client_user_id then
      raise exception 'The project must belong to the selected invoice client.';
    end if;
  end if;

  select coalesce(round(sum(line_total), 2), 0)::numeric(12,2) into item_sum
  from public.invoice_items where invoice_id = new.id;

  new.subtotal := item_sum;
  new.tax_amount := round(new.subtotal * new.tax_rate / 100, 2)::numeric(12,2);
  new.total_amount := new.subtotal + new.tax_amount;

  if tg_op = 'UPDATE' and old.status in ('sent', 'paid') and new.status in ('sent', 'paid') then
    recorded := public.invoice_net_collected(new.id);
    if recorded > new.total_amount then
      raise exception 'Recorded payments cannot exceed the invoice total.';
    end if;
    if old.status is distinct from new.status then
      if old.status = 'sent' and new.status = 'paid' and recorded is distinct from new.total_amount then
        raise exception 'An invoice can be marked paid only when recorded payments equal the invoice total.';
      end if;
      if old.status = 'paid' and new.status = 'sent' and recorded >= new.total_amount then
        raise exception 'A paid invoice can return to sent only when recorded payments are below the invoice total.';
      end if;
    elsif new.total_amount is distinct from old.total_amount
      or (old.status = 'paid' and recorded is distinct from new.total_amount) then
      new.status := case when recorded = new.total_amount then 'paid' else 'sent' end;
    end if;
  end if;

  return new;
end;
$$;

create or replace function public.notify_payment_event(
  p_recipient uuid,
  p_actor uuid,
  p_event text,
  p_project_id integer,
  p_source_id text,
  p_title text,
  p_body text,
  p_link text,
  p_dedupe text
)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  perform public.create_notification(
    p_recipient, p_actor, p_event, p_project_id, 'payment_requests', p_source_id, p_title, p_body, p_link, p_dedupe
  );
exception when others then
  null;
end;
$$;

create or replace function public.begin_payment_refund(
  p_capture_id uuid,
  p_amount numeric,
  p_idempotency_key text
)
returns public.payment_refunds
language plpgsql
security definer
set search_path = public
as $$
declare
  capture_row public.payment_captures%rowtype;
  existing public.payment_refunds%rowtype;
  created public.payment_refunds%rowtype;
  reserved numeric(12,2);
  paise integer;
  clean_key text := btrim(coalesce(p_idempotency_key, ''));
begin
  if not public.is_admin() then
    raise exception 'Only an active administrator can refund a payment.';
  end if;
  if char_length(clean_key) < 10 or char_length(clean_key) > 80 then
    raise exception 'The refund could not be started.';
  end if;

  select * into existing from public.payment_refunds where idempotency_key = clean_key;
  if found then
    return existing;
  end if;

  select * into capture_row from public.payment_captures where id = p_capture_id for update;
  if not found or not capture_row.recorded then
    raise exception 'Only a recorded captured payment can be refunded.';
  end if;

  paise := public.payment_amount_to_paise(p_amount);
  select coalesce(sum(amount), 0)::numeric(12,2) into reserved
  from public.payment_refunds
  where payment_capture_id = capture_row.id
    and status in ('pending', 'processed');
  if public.payment_paise_to_amount(paise) > capture_row.amount - reserved then
    raise exception 'The refund amount exceeds the refundable balance.';
  end if;

  insert into public.payment_refunds (
    payment_capture_id, invoice_id, invoice_payment_id, amount, amount_paise, status, idempotency_key, created_by
  ) values (
    capture_row.id, capture_row.invoice_id, capture_row.invoice_payment_id,
    public.payment_paise_to_amount(paise), paise, 'pending', clean_key, auth.uid()
  )
  returning * into created;

  update public.payment_requests
  set status = 'refund_pending'
  where id = capture_row.payment_request_id
    and status in ('recorded', 'partially_refunded', 'refund_pending');

  return created;
end;
$$;

create or replace function public.complete_payment_refund(
  p_refund_id uuid,
  p_razorpay_refund_id text,
  p_provider_status text
)
returns public.payment_refunds
language plpgsql
security definer
set search_path = public
as $$
declare
  refund_row public.payment_refunds%rowtype;
  capture_row public.payment_captures%rowtype;
  processed numeric(12,2);
begin
  select * into refund_row from public.payment_refunds where id = p_refund_id for update;
  if not found then
    raise exception 'The refund was not found.';
  end if;
  if refund_row.status = 'processed' then
    return refund_row;
  end if;
  if p_provider_status is distinct from 'processed' then
    update public.payment_refunds
    set status = case when p_provider_status = 'failed' then 'failed' else 'pending' end,
        razorpay_refund_id = coalesce(nullif(btrim(coalesce(p_razorpay_refund_id, '')), ''), razorpay_refund_id)
    where id = refund_row.id
    returning * into refund_row;
    return refund_row;
  end if;

  update public.payment_refunds
  set status = 'processed',
      razorpay_refund_id = p_razorpay_refund_id
  where id = refund_row.id
  returning * into refund_row;

  select * into capture_row from public.payment_captures where id = refund_row.payment_capture_id;
  select coalesce(sum(amount), 0)::numeric(12,2) into processed
  from public.payment_refunds
  where payment_capture_id = capture_row.id and status = 'processed';

  update public.payment_requests
  set status = case when processed >= capture_row.amount then 'fully_refunded' else 'partially_refunded' end
  where id = capture_row.payment_request_id;

  perform public.invoice_apply_payment_status(refund_row.invoice_id);
  perform public.notify_payment_event(
    capture_row.client_user_id, refund_row.created_by, 'payment.refunded', null, capture_row.payment_request_id::text,
    'Payment refunded', 'A verified refund was recorded for your invoice payment.',
    '/portal/payments/' || capture_row.payment_request_id::text,
    'payment.refunded:' || refund_row.id::text
  );
  return refund_row;
end;
$$;

create or replace function public.payment_refunds_sync_invoice()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.status = 'processed' then
    perform public.invoice_apply_payment_status(new.invoice_id);
  end if;
  return new;
end;
$$;

drop trigger if exists payment_refunds_sync_invoice on public.payment_refunds;
create trigger payment_refunds_sync_invoice
  after insert or update on public.payment_refunds
  for each row execute function public.payment_refunds_sync_invoice();

revoke all on function public.begin_payment_refund(uuid, numeric, text) from public, anon;
revoke all on function public.complete_payment_refund(uuid, text, text) from public, anon, authenticated;
grant execute on function public.begin_payment_refund(uuid, numeric, text) to authenticated;
grant execute on function public.complete_payment_refund(uuid, text, text) to service_role;

commit;
