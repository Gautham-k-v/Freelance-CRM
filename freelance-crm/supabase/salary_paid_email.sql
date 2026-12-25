-- Salary paid confirmation for the employee on the record.
-- Run this file once in the Supabase SQL Editor after supabase/salary_management.sql
-- and supabase/email_outbox.sql.
-- It adds public.salary_records_notify_paid and one insert/update trigger.
-- It does not change salary policies, salary amounts, the email outbox, or the email worker.
-- It does not grant execute on public.create_notification.
-- It does not insert sample rows.

begin;

do $$
begin
  if to_regclass('public.salary_records') is null
    or to_regclass('public.profiles') is null
    or to_regclass('public.notifications') is null
  then
    raise exception 'Salary paid email needs salary records, profiles, and notifications.';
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
      and table_name = 'salary_records'
      and column_name = 'status'
      and udt_name = 'text'
  ) or not exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'salary_records'
      and column_name = 'net_amount'
      and udt_name = 'numeric'
  ) or not exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'salary_records'
      and column_name = 'employee_user_id'
      and udt_name = 'uuid'
  ) or not exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'salary_records'
      and column_name = 'paid_on'
      and udt_name = 'date'
  ) then
    raise exception 'A salary status, net amount, employee, or payment date column was not found. Salary paid email was not created.';
  end if;
end $$;

-- Status values are pending, scheduled, paid, and cancelled.
-- A notice is sent only when a row first becomes paid.
-- Paid rows cannot leave paid, so a later notes edit does not send again.
create or replace function public.salary_records_notify_paid()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  actor uuid := auth.uid();
  developer_name text;
  method_label text;
  period_label text;
  notice_body text;
begin
  if tg_op is null or tg_op not in ('INSERT', 'UPDATE') then
    raise exception 'salary_records_notify_paid can only run as a trigger.';
  end if;

  if actor is null or pg_trigger_depth() > 1 then
    return null;
  end if;

  if tg_op = 'INSERT' then
    if new.status is distinct from 'paid' then
      return null;
    end if;
  elsif old.status = 'paid' or new.status is distinct from 'paid' then
    return null;
  end if;

  if new.employee_user_id is null or new.employee_user_id = actor then
    return null;
  end if;

  if not exists (
    select 1
    from public.profiles
    where profiles.id = new.employee_user_id
      and profiles.role = 'developer'
      and profiles.status = 'active'
  ) then
    return null;
  end if;

  select nullif(btrim(regexp_replace(coalesce(profiles.full_name, ''), '[[:cntrl:]]', ' ', 'g')), '')
    into developer_name
  from public.profiles
  where profiles.id = new.employee_user_id;

  developer_name := left(coalesce(developer_name, 'Not available'), 160);
  method_label := case coalesce(new.payment_method, '')
    when 'bank_transfer' then 'Bank transfer'
    when 'upi' then 'UPI'
    when 'cash' then 'Cash'
    when 'card' then 'Card'
    when 'cheque' then 'Cheque'
    when 'other' then 'Other'
    else 'Not specified'
  end;
  period_label := to_char(new.period_start, 'YYYY-MM-DD') || ' to ' || to_char(new.period_end, 'YYYY-MM-DD');

  notice_body := left(
    'Your salary has been marked paid.'
      || E'\n\n'
      || 'Name: ' || developer_name || E'\n'
      || 'Salary amount: INR ' || to_char(coalesce(new.net_amount, 0), 'FM9999999990.00') || E'\n'
      || 'Period: ' || period_label || E'\n'
      || 'Payment date: ' || coalesce(to_char(new.paid_on, 'YYYY-MM-DD'), 'Not stored') || E'\n'
      || 'Payment method: ' || method_label || E'\n'
      || 'Status: Paid'
      || E'\n\nOpen your salary: /work/salary',
    2000
  );

  begin
    perform public.create_notification(
      new.employee_user_id,
      actor,
      'salary.paid',
      null,
      'salary_records',
      new.id::text,
      'Salary paid',
      notice_body,
      '/work/salary',
      'salary_paid:' || new.id::text || ':' || new.employee_user_id::text
    );
  exception
    when others then
      raise warning 'The salary record was saved, and its notification was not created. SQLSTATE %', sqlstate;
  end;

  return null;
end;
$$;

revoke all on function public.salary_records_notify_paid() from public, anon, authenticated, service_role;

drop trigger if exists salary_records_notify_paid on public.salary_records;
create trigger salary_records_notify_paid
  after insert or update on public.salary_records
  for each row execute function public.salary_records_notify_paid();

commit;
