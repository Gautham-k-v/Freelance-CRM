-- Invoice due-date and overdue reminders for the invoice client.
-- Run this file once in the Supabase SQL Editor after supabase/invoice_notifications.sql
-- and supabase/email_outbox.sql.
-- It creates public.invoice_due_reminders() and one pg_cron job.
-- It does not change invoice policies, payment status rules, task reminders,
-- the email outbox, the email worker, or the existing email schedule.
-- It does not grant execute on public.create_notification.
-- It does not insert sample rows.

begin;

do $$
begin
  if to_regclass('public.invoices') is null
    or to_regclass('public.invoice_payments') is null
    or to_regclass('public.profiles') is null
    or to_regclass('public.projects') is null
    or to_regclass('public.notifications') is null
  then
    raise exception 'Invoice reminders need invoices, invoice payments, profiles, projects, and notifications.';
  end if;

  if to_regprocedure('public.create_notification(uuid,uuid,text,integer,text,text,text,text,text,text)') is null
    or to_regprocedure('public.enqueue_notification_email(uuid)') is null
  then
    raise exception 'create_notification or enqueue_notification_email was not found. Run supabase/email_outbox.sql first.';
  end if;

  if not exists (select 1 from pg_extension where extname = 'pg_cron')
    or to_regclass('cron.job') is null
  then
    raise exception 'pg_cron is not available. Invoice reminders were not scheduled.';
  end if;

  if not exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'invoices'
      and column_name = 'due_date'
      and udt_name = 'date'
  ) or not exists (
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
      and table_name = 'invoices'
      and column_name = 'status'
      and udt_name = 'text'
  ) or not exists (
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
      and table_name = 'projects'
      and column_name = 'name'
      and udt_name in ('text', 'varchar')
  ) then
    raise exception 'An invoice total, due date, payment amount, or project name column was not found. Invoice reminders were not created.';
  end if;
end $$;

-- A due date is a calendar date with no clock time.
-- Today is the UTC date, matching the task deadline reminders.
-- The day before that date gets one upcoming reminder.
-- An invoice is overdue on the following UTC date.
-- Draft, paid, and void invoices are excluded. A zero balance is excluded.
create or replace function public.invoice_due_reminders()
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  today_utc date := (timezone('utc', now()))::date;
  invoice_row record;
  current_status text;
  current_total numeric(12,2);
  amount_paid numeric(12,2);
  amount_due numeric(12,2);
  project_label text;
  invoice_label text;
  reminder_kind text;
  event_name text;
  notice_title text;
  notice_body text;
  dedupe_key text;
  sent_count integer := 0;
  created boolean;
begin
  for invoice_row in
    select
      invoices.id,
      invoices.invoice_number,
      invoices.client_user_id,
      invoices.project_id,
      invoices.due_date,
      invoices.total_amount
    from public.invoices
    join public.profiles
      on profiles.id = invoices.client_user_id
    where invoices.status = 'sent'
      and invoices.due_date is not null
      and profiles.role = 'client'
      and profiles.status = 'active'
      and (
        invoices.due_date = today_utc + 1
        or invoices.due_date < today_utc
      )
  loop
    begin
      select invoices.status, invoices.total_amount
        into current_status, current_total
      from public.invoices
      where invoices.id = invoice_row.id;

      if current_status is distinct from 'sent' or current_total is null then
        continue;
      end if;

      select coalesce(sum(amount), 0)::numeric(12,2)
        into amount_paid
      from public.invoice_payments
      where invoice_id = invoice_row.id
        and status = 'recorded';

      amount_due := current_total - amount_paid;
      if amount_due <= 0 then
        continue;
      end if;

      if not exists (
        select 1
        from public.profiles
        where profiles.id = invoice_row.client_user_id
          and profiles.role = 'client'
          and profiles.status = 'active'
      ) then
        continue;
      end if;

      if invoice_row.due_date = today_utc + 1 then
        reminder_kind := 'Upcoming';
        event_name := 'invoice.due_soon';
        dedupe_key := 'invoice_due_soon:' || invoice_row.id::text || ':' || invoice_row.client_user_id::text || ':' || to_char(invoice_row.due_date, 'YYYY-MM-DD');
      elsif invoice_row.due_date < today_utc then
        if exists (
          select 1
          from public.notifications
          where notifications.recipient_user_id = invoice_row.client_user_id
            and notifications.event_type = 'invoice.overdue'
            and notifications.source_table = 'invoices'
            and notifications.source_id = invoice_row.id::text
            and notifications.created_at > timezone('utc', now()) - interval '24 hours'
        ) then
          continue;
        end if;
        reminder_kind := 'Overdue';
        event_name := 'invoice.overdue';
        dedupe_key := 'invoice_overdue:' || invoice_row.id::text || ':' || invoice_row.client_user_id::text || ':' || to_char(invoice_row.due_date, 'YYYY-MM-DD') || ':' || to_char(today_utc, 'YYYY-MM-DD');
      else
        continue;
      end if;

      select nullif(btrim(regexp_replace(coalesce(projects.name, ''), '[[:cntrl:]]', ' ', 'g')), '')
        into project_label
      from public.projects
      where projects.id = invoice_row.project_id;

      invoice_label := nullif(btrim(regexp_replace(coalesce(invoice_row.invoice_number, ''), '[[:cntrl:]]', ' ', 'g')), '');
      invoice_label := left(coalesce(invoice_label, 'Not available'), 140);

      notice_title := left(
        case when event_name = 'invoice.due_soon' then 'Invoice due soon: ' else 'Invoice overdue: ' end
          || invoice_label,
        160
      );
      notice_body := left(
        case
          when event_name = 'invoice.due_soon' then 'This is a reminder that an invoice is due tomorrow.'
          else 'This is a reminder that an invoice is overdue.'
        end
          || E'\n\n'
          || 'Invoice number: ' || invoice_label || E'\n'
          || 'Project: ' || left(coalesce(project_label, 'Not specified'), 160) || E'\n'
          || 'Invoice total: INR ' || to_char(current_total, 'FM9999999990.00') || E'\n'
          || 'Amount paid: INR ' || to_char(amount_paid, 'FM9999999990.00') || E'\n'
          || 'Remaining balance: INR ' || to_char(amount_due, 'FM9999999990.00') || E'\n'
          || 'Due date: ' || to_char(invoice_row.due_date, 'YYYY-MM-DD') || E'\n'
          || 'Status: ' || reminder_kind
          || E'\n\nPlease review the invoice and arrange the remaining payment.'
          || E'\n\nOpen your invoices: /portal/invoices',
        2000
      );

      created := public.create_notification(
        invoice_row.client_user_id,
        null,
        event_name,
        invoice_row.project_id,
        'invoices',
        invoice_row.id::text,
        notice_title,
        notice_body,
        '/portal/invoices',
        dedupe_key
      );
      if created then
        sent_count := sent_count + 1;
      end if;
    exception
      when others then
        raise warning 'An invoice reminder was skipped. SQLSTATE %', sqlstate;
    end;
  end loop;

  return sent_count;
end;
$$;

revoke all on function public.invoice_due_reminders() from public, anon, authenticated, service_role;

do $$
begin
  if not exists (
    select 1
    from cron.job
    where jobname = 'invoice-due-reminders'
  ) then
    perform cron.schedule(
      'invoice-due-reminders',
      '45 * * * *',
      $reminder$select public.invoice_due_reminders();$reminder$
    );
  end if;
end $$;

commit;
