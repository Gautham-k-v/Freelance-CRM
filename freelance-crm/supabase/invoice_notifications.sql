-- Invoice and payment activity notifications.
-- Run this file once in the Supabase SQL Editor after supabase/notifications_system.sql,
-- supabase/invoice_management.sql, supabase/invoice_payments.sql, and
-- supabase/invoice_status_integrity.sql.
-- It is safe to run again. It replaces only public.invoices_notify_activity,
-- public.invoice_payments_notify_activity, and those two triggers.
-- It does not change invoice policies, payment policies, invoice_status_integrity,
-- invoice_payments_sync_status, revenue calculations, or notification policies.
-- It does not grant execute on public.create_notification.
-- It does not insert historical notifications or sample rows.

begin;

do $legacy_guard$
declare
  invoice_fn regprocedure;
  payment_fn regprocedure;
begin
  invoice_fn := to_regprocedure('public.invoices_notify_activity()');
  if invoice_fn is not null then
    if position('Open your invoices' in pg_get_functiondef(invoice_fn)) > 0 then
      raise exception 'invoices_notify_activity() already includes the sent-invoice email. supabase/invoice_notifications.sql was not applied.';
    end if;
  end if;

  payment_fn := to_regprocedure('public.invoice_payments_notify_activity()');
  if payment_fn is not null then
    if position('Open your invoices' in pg_get_functiondef(payment_fn)) > 0 then
      raise exception 'invoice_payments_notify_activity() already includes the payment email. supabase/invoice_notifications.sql was not applied.';
    end if;
  end if;
end
$legacy_guard$;

do $$
declare
  missing text;
begin
  if to_regclass('public.invoices') is null
    or to_regclass('public.invoice_items') is null
    or to_regclass('public.invoice_payments') is null
  then
    raise exception 'public.invoices, public.invoice_items, and public.invoice_payments must already exist.';
  end if;
  if to_regclass('public.notifications') is null
    or to_regclass('public.profiles') is null
    or to_regprocedure('public.create_notification(uuid,uuid,text,integer,text,text,text,text,text,text)') is null
  then
    raise exception 'public.notifications or public.create_notification(...) was not found. Run supabase/notifications_system.sql first.';
  end if;
  if to_regprocedure('public.invoice_payments_sync_status()') is null
    or not exists (
      select 1
      from pg_trigger
      where tgname = 'invoice_payments_sync_status'
        and tgrelid = 'public.invoice_payments'::regclass
        and not tgisinternal
    )
  then
    raise exception 'invoice_payments_sync_status was not found. Run supabase/invoice_status_integrity.sql first.';
  end if;

  with needed(table_name, column_name, udt_name) as (
    values
      ('invoices', 'id', 'uuid'),
      ('invoices', 'invoice_number', 'text'),
      ('invoices', 'client_user_id', 'uuid'),
      ('invoices', 'project_id', 'int4'),
      ('invoices', 'due_date', 'date'),
      ('invoices', 'tax_rate', 'numeric'),
      ('invoices', 'status', 'text'),
      ('invoices', 'updated_at', 'timestamptz'),
      ('invoice_items', 'invoice_id', 'uuid'),
      ('invoice_items', 'line_total', 'numeric'),
      ('invoice_payments', 'id', 'uuid'),
      ('invoice_payments', 'invoice_id', 'uuid'),
      ('invoice_payments', 'amount', 'numeric'),
      ('invoice_payments', 'paid_on', 'date'),
      ('invoice_payments', 'status', 'text'),
      ('invoice_payments', 'updated_at', 'timestamptz'),
      ('profiles', 'id', 'uuid'),
      ('profiles', 'role', 'text'),
      ('profiles', 'status', 'text')
  )
  select needed.table_name || '.' || needed.column_name
    into missing
  from needed
  where not exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = needed.table_name
      and column_name = needed.column_name
      and udt_name = needed.udt_name
  )
  limit 1;

  if missing is not null then
    raise exception 'public.% does not have the expected type. Invoice notifications were not created.', missing;
  end if;
end $$;

-- A direct invoice write fires this trigger at depth 1.
-- invoice_apply_payment_status updates the invoice from inside the payment
-- trigger, so this trigger then sees a depth above 1 and does not send a
-- second paid or reopened alert. Foreign-key cascades also arrive above depth 1.
-- A null auth.uid() covers the SQL editor and the status-integrity backfill.
create or replace function public.invoices_notify_activity()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  actor uuid := auth.uid();
  recipient_id uuid;
  project_ref integer;
  invoice_label text;
  named_invoice boolean;
  due_label text;
  event_name text;
  notification_title text;
  notification_body text;
  dedupe_key text;
  row_updated timestamptz;
  stamp text;
begin
  if tg_op is null or tg_op not in ('INSERT', 'UPDATE', 'DELETE') then
    raise exception 'invoices_notify_activity can only run as a trigger.';
  end if;

  if actor is null or pg_trigger_depth() > 1 then
    return null;
  end if;

  if tg_op <> 'UPDATE' then
    return null;
  end if;

  if old.status = 'draft' and new.status = 'sent' then
    event_name := 'invoice.sent';
    notification_title := 'Invoice sent';
  elsif old.status in ('sent', 'paid') and new.status = 'void' then
    event_name := 'invoice.voided';
    notification_title := 'Invoice voided';
  elsif old.status = 'sent' and new.status = 'paid' then
    event_name := 'invoice.paid';
    notification_title := 'Invoice paid';
  else
    return null;
  end if;

  if not exists (
    select 1
    from public.profiles
    where id = new.client_user_id
      and role = 'client'
      and status = 'active'
      and id is distinct from actor
  ) then
    return null;
  end if;

  recipient_id := new.client_user_id;
  project_ref := new.project_id;
  invoice_label := nullif(btrim(new.invoice_number), '');
  named_invoice := invoice_label is not null;
  if invoice_label is not null and char_length(invoice_label) > 140 then
    invoice_label := left(invoice_label, 139) || '…';
  end if;

  if event_name = 'invoice.sent' then
    due_label := to_char(new.due_date, 'YYYY-MM-DD');
    notification_body := case
      when named_invoice then 'Invoice ' || invoice_label || ' was sent. The due date is ' || due_label || '.'
      else 'An invoice was sent. The due date is ' || due_label || '.'
    end;
    dedupe_key := 'invoice_sent:' || new.id::text || ':' || recipient_id::text;
  elsif event_name = 'invoice.voided' then
    notification_body := case
      when named_invoice then 'Invoice ' || invoice_label || ' was voided. It is no longer an amount due.'
      else 'An invoice was voided. It is no longer an amount due.'
    end;
    dedupe_key := 'invoice_void:' || new.id::text || ':' || recipient_id::text;
  else
    notification_body := case
      when named_invoice then 'Invoice ' || invoice_label || ' is fully paid.'
      else 'An invoice is fully paid.'
    end;
    row_updated := new.updated_at;
    stamp := coalesce(
      (extract(epoch from row_updated) * 1000000)::bigint,
      (extract(epoch from timezone('utc', now())) * 1000000)::bigint
    )::text;
    dedupe_key := 'invoice_paid:' || new.id::text || ':manual:' || stamp || ':' || recipient_id::text;
  end if;

  if char_length(notification_body) > 2000 then
    notification_body := left(notification_body, 1999) || '…';
  end if;

  perform public.create_notification(
    recipient_id,
    actor,
    event_name,
    project_ref,
    'invoices',
    new.id::text,
    notification_title,
    notification_body,
    '/portal/invoices',
    dedupe_key
  );
  return null;
end;
$$;

-- Runs after invoice_payments_sync_status because its trigger name sorts later.
-- The recorded sum read here already includes this row change, and the invoice
-- status update made by the sync trigger is visible. This function does not
-- write invoices or payments. Depth above 1 skips cascades, including the
-- created_by set-null update when an auth user is deleted.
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
        notification_body := 'A payment was recorded on ' || on_invoice || '. The invoice is fully paid.';
        dedupe_key := 'invoice_paid:' || target_invoice::text || ':' || payment_id::text || ':' || recipient_id::text || ':' || stamp;
      else
        event_name := 'invoice.payment_recorded';
        notification_title := 'Payment recorded';
        notification_body := 'A payment was recorded on ' || on_invoice || '. A balance remains.';
        dedupe_key := 'invoice_payment:' || payment_id::text || ':' || recipient_id::text || ':' || stamp;
      end if;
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

revoke all on function public.invoices_notify_activity() from public, anon, authenticated;
revoke all on function public.invoice_payments_notify_activity() from public, anon, authenticated;

drop trigger if exists invoices_notify_activity on public.invoices;
create trigger invoices_notify_activity
  after insert or update or delete on public.invoices
  for each row execute function public.invoices_notify_activity();

drop trigger if exists invoice_payments_sync_status_notify on public.invoice_payments;
create trigger invoice_payments_sync_status_notify
  after insert or update or delete on public.invoice_payments
  for each row execute function public.invoice_payments_notify_activity();

commit;
