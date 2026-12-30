-- Phase 16B payment-gateway rollback.
-- Demonstrate only on freelance_crm_concurrency_test.
-- Do not run this file on a database that contains legitimate payment records.

begin;

do $$
begin
  if current_database() <> 'freelance_crm_concurrency_test' then
    raise exception 'Phase 16B rollback is allowed only on freelance_crm_concurrency_test.';
  end if;
  if exists (select 1 from public.payment_captures)
    or exists (select 1 from public.payment_refunds)
    or exists (select 1 from public.invoice_payments) then
    raise exception 'Rollback refused because payment records exist. Use forward recovery instead.';
  end if;
end $$;

drop trigger if exists payment_recovery_jobs_touch_updated_at on public.payment_recovery_jobs;
drop trigger if exists payment_requests_notify on public.payment_requests;
drop trigger if exists payment_refunds_sync_invoice on public.payment_refunds;
drop trigger if exists payment_requests_touch_updated_at on public.payment_requests;
drop trigger if exists payment_orders_touch_updated_at on public.payment_orders;
drop trigger if exists payment_attempts_touch_updated_at on public.payment_attempts;
drop trigger if exists payment_refunds_touch_updated_at on public.payment_refunds;

drop function if exists public.finish_payment_recovery_job(uuid, boolean, text);
drop function if exists public.claim_payment_recovery_jobs(integer);
drop function if exists public.release_payment_recovery_lock();
drop function if exists public.try_payment_recovery_lock();
drop function if exists public.enqueue_stale_payment_recovery_jobs();
drop function if exists public.enqueue_payment_recovery_job(uuid, text);
drop function if exists public.record_razorpay_payment_attempt(text, text, integer, text, text, text);
drop table if exists public.payment_recovery_jobs;
drop table if exists public.payment_recovery_lease;

drop function if exists public.payment_requests_notify();
drop function if exists public.payment_refunds_sync_invoice();
drop function if exists public.notify_payment_event(uuid, uuid, text, integer, text, text, text, text, text);
drop function if exists public.begin_payment_refund(uuid, numeric, text);
drop function if exists public.complete_payment_refund(uuid, text, text);
drop function if exists public.record_verified_razorpay_payment(text, text, integer, text, text, text);
drop function if exists public.record_razorpay_webhook_event(text, text, text, text, text);
drop function if exists public.finish_razorpay_webhook_event(text, text);
drop function if exists public.mark_razorpay_payment_failed(text, text, integer, text, text);
drop function if exists public.begin_client_payment_order(uuid);
drop function if exists public.attach_client_payment_order(uuid, text);
drop function if exists public.mark_payment_order_uncertain(uuid);
drop function if exists public.create_payment_request(uuid, integer, uuid, text, numeric, text, date, text);
drop function if exists public.cancel_payment_request(uuid);
drop function if exists public.invoice_requestable_amount(uuid);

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

  select *
  into invoice_row
  from public.invoices
  where id = target
  for update;

  if not found or invoice_row.status not in ('sent', 'paid') then
    return;
  end if;

  select coalesce(round(sum(line_total), 2), 0)::numeric(12,2)
  into item_sum
  from public.invoice_items
  where invoice_id = target;

  expected_total := item_sum + round(item_sum * invoice_row.tax_rate / 100, 2);

  select coalesce(sum(amount), 0)::numeric(12,2)
  into recorded
  from public.invoice_payments
  where invoice_id = target
    and status = 'recorded';

  if recorded > expected_total then
    raise exception 'Recorded payments cannot exceed the invoice total.';
  end if;

  if recorded = expected_total then
    next_status := 'paid';
  else
    next_status := 'sent';
  end if;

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

  select *
  into invoice_row
  from public.invoices
  where id = new.invoice_id;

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
    select coalesce(sum(amount), 0)::numeric(12,2)
    into recorded
    from public.invoice_payments
    where invoice_id = invoice_row.id
      and status = 'recorded'
      and id is distinct from new.id;

    recorded := recorded + new.amount;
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
    assigned_number := 'INV-'
      || issue_year
      || '-'
      || lpad(nextval('public.invoice_number_seq')::text, 4, '0');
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
    select client_user_id
    into project_client
    from public.projects
    where id = new.project_id;

    if project_client is null or project_client is distinct from new.client_user_id then
      raise exception 'The project must belong to the selected invoice client.';
    end if;
  end if;

  select coalesce(round(sum(line_total), 2), 0)::numeric(12,2)
  into item_sum
  from public.invoice_items
  where invoice_id = new.id;

  new.subtotal := item_sum;
  new.tax_amount := round(new.subtotal * new.tax_rate / 100, 2)::numeric(12,2);
  new.total_amount := new.subtotal + new.tax_amount;

  if tg_op = 'UPDATE' and old.status in ('sent', 'paid') and new.status in ('sent', 'paid') then
    select coalesce(sum(amount), 0)::numeric(12,2)
    into recorded
    from public.invoice_payments
    where invoice_id = new.id
      and status = 'recorded';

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
      if recorded = new.total_amount then
        new.status := 'paid';
      else
        new.status := 'sent';
      end if;
    end if;
  end if;

  return new;
end;
$$;

revoke all on function public.invoice_apply_payment_status(uuid) from public, anon, authenticated, service_role;
revoke all on function public.invoice_payments_before_save() from public, anon, service_role;
grant execute on function public.invoice_payments_before_save() to authenticated;
revoke all on function public.invoices_before_save() from public, anon;
grant execute on function public.invoices_before_save() to authenticated;

drop table if exists public.payment_verified_events;
drop table if exists public.payment_audit_events;
drop table if exists public.payment_reconciliations;
drop table if exists public.payment_webhook_events;
drop table if exists public.payment_refunds;
drop table if exists public.payment_captures;
drop table if exists public.payment_attempts;
drop table if exists public.payment_orders;
drop table if exists public.payment_requests;

drop function if exists public.invoice_reserved_amount(uuid);
drop function if exists public.invoice_outstanding_amount(uuid);
drop function if exists public.invoice_net_collected(uuid);
drop function if exists public.invoice_processed_refund_amount(uuid);
drop function if exists public.invoice_recorded_amount(uuid);
drop function if exists public.payment_paise_to_amount(integer);
drop function if exists public.payment_amount_to_paise(numeric);
drop function if exists public.payment_request_reserves(text);
drop sequence if exists public.payment_request_number_seq;

commit;
