-- Phase 16A timezone reminder checks. Ends with ROLLBACK.
-- Does not print emails or secrets.

begin;

create temporary table phase16a_timezone_results (
  name text primary key,
  passed boolean not null,
  detail text
);

insert into phase16a_timezone_results
select 'iana_kolkata', public.is_iana_timezone('Asia/Kolkata'), 'Asia/Kolkata';

insert into phase16a_timezone_results
select 'iana_los_angeles', public.is_iana_timezone('America/Los_Angeles'), 'America/Los_Angeles';

insert into phase16a_timezone_results
select 'iana_auckland', public.is_iana_timezone('Pacific/Auckland'), 'Pacific/Auckland';

insert into phase16a_timezone_results
select 'reject_invalid', not public.is_iana_timezone('Not/AZone'), 'Not/AZone';

insert into phase16a_timezone_results
select 'reject_blank', not public.is_iana_timezone(''), 'blank';

insert into phase16a_timezone_results
select
  'kolkata_midnight',
  public.local_calendar_date('Asia/Kolkata', '2026-12-29 18:30:00+00') = date '2026-12-30'
    and public.local_calendar_date('UTC', '2026-12-29 18:30:00+00') = date '2026-12-29',
  public.local_calendar_date('Asia/Kolkata', '2026-12-29 18:30:00+00')::text;

insert into phase16a_timezone_results
select
  'los_angeles_negative_offset',
  public.local_calendar_date('America/Los_Angeles', '2026-12-30 07:30:00+00') = date '2026-12-29',
  public.local_calendar_date('America/Los_Angeles', '2026-12-30 07:30:00+00')::text;

insert into phase16a_timezone_results
select
  'auckland_positive_offset',
  public.local_calendar_date('Pacific/Auckland', '2026-12-29 12:00:00+00') = date '2026-12-30',
  public.local_calendar_date('Pacific/Auckland', '2026-12-29 12:00:00+00')::text;

insert into phase16a_timezone_results
select
  'new_york_dst_before',
  public.local_calendar_date('America/New_York', '2026-03-08 06:30:00+00') = date '2026-03-08',
  public.local_calendar_date('America/New_York', '2026-03-08 06:30:00+00')::text;

insert into phase16a_timezone_results
select
  'new_york_dst_after',
  public.local_calendar_date('America/New_York', '2026-03-08 07:30:00+00') = date '2026-03-08',
  public.local_calendar_date('America/New_York', '2026-03-08 07:30:00+00')::text;

insert into phase16a_timezone_results
select
  'date_only_not_shifted',
  public.date_only_reminder_kind(date '2026-12-30', 'Asia/Kolkata', '2026-12-29 18:30:00+00') is null
    and public.date_only_reminder_kind(date '2026-12-31', 'Asia/Kolkata', '2026-12-29 18:30:00+00') = 'due_soon'
    and public.date_only_reminder_kind(date '2026-12-29', 'Asia/Kolkata', '2026-12-29 18:30:00+00') = 'overdue',
  coalesce(public.date_only_reminder_kind(date '2026-12-31', 'Asia/Kolkata', '2026-12-29 18:30:00+00'), 'null');

insert into phase16a_timezone_results
select
  'utc_due_soon_differs_from_kolkata',
  public.date_only_reminder_kind(date '2026-12-30', 'UTC', '2026-12-29 18:30:00+00') = 'due_soon'
    and public.date_only_reminder_kind(date '2026-12-30', 'Asia/Kolkata', '2026-12-29 18:30:00+00') is null,
  'kolkata local date is already 2026-12-30';

do $$
declare
  target uuid;
  rejected boolean := false;
begin
  select id into target from public.profiles order by created_at limit 1;
  if target is null then
    insert into phase16a_timezone_results values ('invalid_timezone_write', false, 'missing profile');
    return;
  end if;
  begin
    update public.profiles set timezone = 'Not/AZone' where id = target;
  exception
    when others then
      rejected := true;
  end;
  insert into phase16a_timezone_results
  values ('invalid_timezone_write', rejected, case when rejected then 'rejected' else 'accepted' end);
end $$;

do $$
declare
  target uuid;
  saved text;
begin
  select id into target
  from public.profiles
  where role = 'admin' and status = 'active'
  order by created_at
  limit 1;
  if target is null then
    insert into phase16a_timezone_results values ('authenticated_timezone_write', false, 'missing admin');
    return;
  end if;
  perform set_config('request.jwt.claim.sub', target::text, true);
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claims', json_build_object('sub', target, 'role', 'authenticated')::text, true);
  set local role authenticated;
  update public.profiles set timezone = 'Asia/Kolkata' where id = target;
  select timezone into saved from public.profiles where id = target;
  reset role;
  insert into phase16a_timezone_results
  values ('authenticated_timezone_write', saved = 'Asia/Kolkata', coalesce(saved, 'missing'));
end $$;

insert into phase16a_timezone_results
select
  'meeting_reminders_untouched',
  to_regprocedure('public.deliver_meeting_reminders()') is not null,
  'deliver_meeting_reminders';

select name, passed, detail
from phase16a_timezone_results
order by name;

select case when bool_and(passed) then 'PHASE16A TIMEZONE CHECKS PASSED' else 'PHASE16A TIMEZONE CHECKS FAILED' end as result
from phase16a_timezone_results;

rollback;
