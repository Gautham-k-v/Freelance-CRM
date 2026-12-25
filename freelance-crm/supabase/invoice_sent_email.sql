-- Sent-invoice details for the existing invoice notification email.
-- Run this file once in the Supabase SQL Editor after supabase/invoice_notifications.sql
-- and supabase/email_outbox.sql.
-- It replaces only public.invoices_notify_activity.
-- It does not change invoice policies, payment notifications, status rules,
-- create_notification, or the email worker.
-- It does not grant execute on public.create_notification.
-- It does not insert sample rows.

begin;

do $legacy_guard$
begin
  if to_regprocedure('public.invoices_notify_activity()') is not null
    and position($marker$left(notification_body, 2000 - char_length(E'\n\nOpen your invoices: /portal/invoices'))$marker$ in pg_get_functiondef('public.invoices_notify_activity()'::regprocedure)) > 0
  then
    raise exception 'invoices_notify_activity() already includes the portal link added later. supabase/invoice_sent_email.sql was not applied.';
  end if;
end
$legacy_guard$;

do $$
begin
  if to_regclass('public.invoices') is null
    or to_regclass('public.notifications') is null
    or to_regclass('public.profiles') is null
    or to_regclass('public.projects') is null
  then
    raise exception 'Invoice sent email needs invoices, notifications, profiles, and projects.';
  end if;

  if to_regprocedure('public.invoices_notify_activity()') is null then
    raise exception 'public.invoices_notify_activity() was not found. Run supabase/invoice_notifications.sql first.';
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
      and table_name = 'invoices'
      and column_name = 'total_amount'
      and udt_name = 'numeric'
  ) or not exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'projects'
      and column_name = 'name'
      and udt_name in ('text', 'varchar')
  ) then
    raise exception 'public.invoices.total_amount or public.projects.name was not found. Invoice sent email was not changed.';
  end if;
end $$;

-- Same trigger behavior as invoice_notifications.sql.
-- A sent invoice message includes the invoice details the client can already see.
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
  project_label text;
  amount_label text;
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
    amount_label := 'INR ' || to_char(new.total_amount, 'FM9999999990.00');
    select nullif(btrim(name), '')
      into project_label
    from public.projects
    where id = project_ref;
    notification_body := case
      when named_invoice then 'Invoice ' || invoice_label || ' was sent.'
      else 'An invoice was sent.'
    end
      || E'\n\n'
      || 'Invoice number: ' || coalesce(invoice_label, 'Not available') || E'\n'
      || 'Project: ' || left(coalesce(project_label, 'Not specified'), 160) || E'\n'
      || 'Amount: ' || amount_label || E'\n'
      || 'Due date: ' || due_label || E'\n'
      || 'Status: Sent'
      || E'\n\nOpen your invoices: /portal/invoices';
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

commit;
