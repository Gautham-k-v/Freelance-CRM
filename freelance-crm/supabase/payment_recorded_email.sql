-- Payment confirmation details for a newly recorded invoice payment.
-- Run this file once in the Supabase SQL Editor after supabase/invoice_notifications.sql
-- and supabase/email_outbox.sql.
-- It replaces only public.invoice_payments_notify_activity.
-- It does not change payment policies, invoice status rules, invoice notifications,
-- create_notification, or the email worker.
-- It does not grant execute on public.create_notification.
-- It does not insert sample rows.

begin;

do $legacy_guard$
begin
  if to_regprocedure('public.invoice_payments_notify_activity()') is not null
    and position($marker$left(notification_body, 2000 - char_length(E'\n\nOpen your invoices: /portal/invoices'))$marker$ in pg_get_functiondef('public.invoice_payments_notify_activity()'::regprocedure)) > 0
  then
    raise exception 'invoice_payments_notify_activity() already includes the portal link added later. supabase/payment_recorded_email.sql was not applied.';
  end if;
end
$legacy_guard$;

do $$
begin
  if to_regclass('public.invoice_payments') is null
    or to_regclass('public.invoices') is null
    or to_regclass('public.notifications') is null
    or to_regclass('public.profiles') is null
    or to_regclass('public.projects') is null
  then
    raise exception 'Payment confirmation email needs invoice payments, invoices, notifications, profiles, and projects.';
  end if;

  if to_regprocedure('public.invoice_payments_notify_activity()') is null then
    raise exception 'public.invoice_payments_notify_activity() was not found. Run supabase/invoice_notifications.sql first.';
  end if;

  if to_regprocedure('public.create_notification(uuid,uuid,text,integer,text,text,text,text,text,text)') is null
    or to_regprocedure('public.enqueue_notification_email(uuid)') is null
  then
    raise exception 'create_notification or enqueue_notification_email was not found. Run supabase/email_outbox.sql first.';
  end if;

  if not exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'invoice_payments'
      and column_name = 'amount'
      and udt_name = 'numeric'
  ) or not exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'invoice_payments'
      and column_name = 'paid_on'
      and udt_name = 'date'
  ) or not exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'invoice_payments'
      and column_name = 'method'
      and udt_name = 'text'
  ) or not exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'projects'
      and column_name = 'name'
      and udt_name in ('text', 'varchar')
  ) then
    raise exception 'A payment amount, date, method, or project name column was not found. Payment confirmation email was not changed.';
  end if;
end $$;

-- Same payment events as invoice_notifications.sql.
-- A newly recorded payment uses a confirmation message and one stable key per payment and invoice.
-- Amount or date edits, voids, and deletions keep their existing notices.
create or replace function public.invoice_payments_notify_activity()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  actor uuid := auth.uid();
  payment_id uuid;
  row_updated timestamptz;
  stamp text;
  plan_invoice uuid[] := array[]::uuid[];
  plan_kind text[] := array[]::text[];
  plan_index integer;
  target_invoice uuid;
  plan_action text;
  recipient_id uuid;
  project_ref integer;
  invoice_status text;
  invoice_label text;
  named_invoice boolean;
  invoice_tax numeric;
  on_invoice text;
  item_sum numeric(12,2);
  expected_total numeric(12,2);
  recorded_total numeric(12,2);
  previous_total numeric(12,2);
  event_name text;
  notification_title text;
  notification_body text;
  dedupe_key text;
  old_client uuid;
  new_client uuid;
  project_label text;
  method_label text;
  balance_amount numeric(12,2);
  payment_status text;
begin
  if tg_op is null or tg_op not in ('INSERT', 'UPDATE', 'DELETE') then
    raise exception 'invoice_payments_notify_activity can only run as a trigger.';
  end if;

  if actor is null or pg_trigger_depth() > 1 then
    return null;
  end if;

  if tg_op = 'DELETE' then
    payment_id := old.id;
    row_updated := old.updated_at;
    if old.status = 'recorded' then
      plan_invoice := array_append(plan_invoice, old.invoice_id);
      plan_kind := array_append(plan_kind, 'removed');
    end if;
  else
    payment_id := new.id;
    row_updated := new.updated_at;

    if tg_op = 'INSERT' then
      if new.status = 'recorded' then
        plan_invoice := array_append(plan_invoice, new.invoice_id);
        plan_kind := array_append(plan_kind, 'recorded');
      end if;
    elsif old.invoice_id is distinct from new.invoice_id
      and old.status = 'recorded'
      and new.status = 'recorded' then
      select invoices.client_user_id into old_client from public.invoices where id = old.invoice_id;
      select invoices.client_user_id into new_client from public.invoices where id = new.invoice_id;
      -- One person owns both invoices. Send the destination alert only so the
      -- move does not create two alerts or name both invoice numbers.
      if old_client is not null and old_client is not distinct from new_client then
        plan_invoice := array_append(plan_invoice, new.invoice_id);
        plan_kind := array_append(plan_kind, 'recorded');
      else
        plan_invoice := array_append(plan_invoice, old.invoice_id);
        plan_kind := array_append(plan_kind, 'removed');
        plan_invoice := array_append(plan_invoice, new.invoice_id);
        plan_kind := array_append(plan_kind, 'recorded');
      end if;
    elsif old.status = 'recorded' and new.status = 'void' then
      if old.invoice_id is distinct from new.invoice_id then
        plan_invoice := array_append(plan_invoice, old.invoice_id);
      else
        plan_invoice := array_append(plan_invoice, new.invoice_id);
      end if;
      plan_kind := array_append(plan_kind, 'voided');
    elsif new.status = 'recorded' and old.status is distinct from 'recorded' then
      plan_invoice := array_append(plan_invoice, new.invoice_id);
      plan_kind := array_append(plan_kind, 'recorded');
    elsif old.status = 'recorded'
      and new.status = 'recorded'
      and old.invoice_id is not distinct from new.invoice_id
      and (
        old.amount is distinct from new.amount
        or old.paid_on is distinct from new.paid_on
      ) then
      plan_invoice := array_append(plan_invoice, new.invoice_id);
      plan_kind := array_append(plan_kind, 'edited');
    end if;
  end if;

  if coalesce(array_length(plan_invoice, 1), 0) = 0 then
    return null;
  end if;

  stamp := coalesce(
    (extract(epoch from row_updated) * 1000000)::bigint,
    (extract(epoch from timezone('utc', now())) * 1000000)::bigint
  )::text;

  for plan_index in 1 .. array_length(plan_invoice, 1) loop
    target_invoice := plan_invoice[plan_index];
    plan_action := plan_kind[plan_index];
    recipient_id := null;
    project_ref := null;
    invoice_status := null;
    invoice_label := null;
    invoice_tax := null;

    select
      invoices.client_user_id,
      invoices.project_id,
      invoices.status,
      invoices.tax_rate,
      nullif(btrim(invoices.invoice_number), '')
      into recipient_id, project_ref, invoice_status, invoice_tax, invoice_label
    from public.invoices
    where invoices.id = target_invoice;

    if recipient_id is null or invoice_status is null or invoice_status = 'draft' then
      continue;
    end if;
    if invoice_status not in ('sent', 'paid', 'void') then
      continue;
    end if;
    if plan_action in ('recorded', 'edited') and invoice_status not in ('sent', 'paid') then
      continue;
    end if;

    if not exists (
      select 1
      from public.profiles
      where id = recipient_id
        and role = 'client'
        and status = 'active'
        and id is distinct from actor
    ) then
      continue;
    end if;

    select coalesce(round(sum(line_total), 2), 0)::numeric(12,2)
      into item_sum
    from public.invoice_items
    where invoice_id = target_invoice;

    expected_total := item_sum + round(item_sum * invoice_tax / 100, 2);

    select coalesce(sum(amount), 0)::numeric(12,2)
      into recorded_total
    from public.invoice_payments
    where invoice_id = target_invoice
      and status = 'recorded';

    named_invoice := invoice_label is not null;
    if invoice_label is not null and char_length(invoice_label) > 140 then
      invoice_label := left(invoice_label, 139) || '…';
    end if;
    on_invoice := case
      when named_invoice then 'invoice ' || invoice_label
      else 'this invoice'
    end;

    event_name := null;
    notification_title := null;
    notification_body := null;
    dedupe_key := null;

    if plan_action = 'removed' then
      event_name := 'invoice.payment_removed';
      notification_title := 'Payment removed';
      notification_body := 'A recorded payment was removed from ' || on_invoice || '. The balance was recalculated.';
      if invoice_status = 'void' then
        notification_body := notification_body || ' The invoice is not an amount due.';
      elsif recorded_total = expected_total then
        notification_body := notification_body || ' The invoice remains fully paid.';
      else
        notification_body := notification_body || ' A balance remains.';
      end if;
      dedupe_key := 'invoice_payment_removed:' || payment_id::text || ':' || target_invoice::text || ':' || recipient_id::text || ':' || stamp;
    elsif plan_action = 'voided' then
      event_name := 'invoice.payment_voided';
      notification_title := 'Payment voided';
      notification_body := 'A payment on ' || on_invoice || ' was voided and no longer counts toward the invoice balance.';
      if invoice_status = 'void' then
        notification_body := notification_body || ' The invoice is not an amount due.';
      elsif recorded_total = expected_total then
        notification_body := notification_body || ' The invoice remains fully paid.';
      else
        notification_body := notification_body || ' A balance remains.';
      end if;
      dedupe_key := 'invoice_payment_void:' || payment_id::text || ':' || recipient_id::text || ':' || stamp;
    elsif plan_action = 'recorded' then
      if recorded_total = expected_total then
        event_name := 'invoice.paid';
        notification_title := 'Invoice paid';
        payment_status := 'Paid';
        balance_amount := 0;
      else
        event_name := 'invoice.payment_recorded';
        notification_title := 'Payment recorded';
        payment_status := 'Partially paid';
        balance_amount := expected_total - recorded_total;
        if balance_amount < 0 then
          balance_amount := 0;
        end if;
      end if;

      select nullif(btrim(name), '')
        into project_label
      from public.projects
      where id = project_ref;

      method_label := case coalesce(new.method, '')
        when 'bank_transfer' then 'Bank Transfer'
        when 'upi' then 'UPI'
        when 'cash' then 'Cash'
        when 'card' then 'Card'
        when 'cheque' then 'Cheque'
        when 'other' then 'Other'
        else 'Not specified'
      end;

      notification_body := 'Payment received.'
        || E'\n\n'
        || 'Invoice number: ' || coalesce(invoice_label, 'Not available') || E'\n'
        || 'Project: ' || left(coalesce(project_label, 'Not specified'), 160) || E'\n'
        || 'Amount received: INR ' || to_char(new.amount, 'FM9999999990.00') || E'\n'
        || 'Payment date: ' || coalesce(to_char(new.paid_on, 'YYYY-MM-DD'), 'Not set') || E'\n'
        || 'Payment method: ' || method_label || E'\n'
        || 'Invoice total: INR ' || to_char(expected_total, 'FM9999999990.00') || E'\n'
        || 'Total paid: INR ' || to_char(recorded_total, 'FM9999999990.00') || E'\n'
        || 'Remaining balance: INR ' || to_char(balance_amount, 'FM9999999990.00') || E'\n'
        || 'Payment status: ' || payment_status
        || E'\n\nOpen your invoices: /portal/invoices';
      dedupe_key := 'payment_confirm:' || payment_id::text || ':' || target_invoice::text || ':' || recipient_id::text;
    elsif plan_action = 'edited' then
      previous_total := recorded_total - new.amount + old.amount;
      if recorded_total = expected_total and previous_total < expected_total then
        event_name := 'invoice.paid';
        notification_title := 'Invoice paid';
        notification_body := 'A payment on ' || on_invoice || ' was updated. The invoice is now fully paid.';
        dedupe_key := 'invoice_paid:' || target_invoice::text || ':' || payment_id::text || ':' || recipient_id::text || ':' || stamp;
      elsif recorded_total = expected_total then
        event_name := 'invoice.payment_updated';
        notification_title := 'Payment updated';
        notification_body := 'A payment on ' || on_invoice || ' was updated. The invoice remains fully paid.';
        dedupe_key := 'invoice_payment:' || payment_id::text || ':' || recipient_id::text || ':' || stamp;
      else
        event_name := 'invoice.payment_updated';
        notification_title := 'Payment updated';
        notification_body := 'A payment on ' || on_invoice || ' was updated. A balance remains.';
        dedupe_key := 'invoice_payment:' || payment_id::text || ':' || recipient_id::text || ':' || stamp;
      end if;
    end if;

    if event_name is null or notification_title is null or notification_body is null or dedupe_key is null then
      continue;
    end if;
    if char_length(notification_body) > 2000 then
      notification_body := left(notification_body, 1999) || '…';
    end if;

    perform public.create_notification(
      recipient_id,
      actor,
      event_name,
      project_ref,
      'invoice_payments',
      payment_id::text,
      notification_title,
      notification_body,
      '/portal/invoices',
      dedupe_key
    );
  end loop;

  return null;
end;
$$;

commit;
