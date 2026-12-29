-- Phase 16A-FINAL timezone-change and scheduler checks. Ends with ROLLBACK.
-- Does not print emails, tokens, or secrets.

begin;

create temporary table phase16a_final_tz_results (
  name text primary key,
  passed boolean not null,
  detail text
);

do $$
declare
  client_id uuid;
  v_invoice_id uuid;
  due_keep date;
  meeting_start timestamptz;
  pending_before integer;
  pending_after integer;
  reminder_utc integer;
  reminder_kolkata integer;
  media_before integer;
  media_after integer;
  original_tz text;
begin
  select user_id into client_id from public.clients order by created_at limit 1;
  select timezone into original_tz from public.profiles where id = client_id;
  select scheduled_start into meeting_start
  from public.meetings
  where id = '861ad771-e74e-404f-8f61-b68f0af4e86a';
  select count(*) into pending_before
  from public.email_outbox
  where status = 'pending' and attempt_count = 0;
  select count(*) into media_before from public.meeting_media_commands;

  insert into public.invoices (client_user_id, due_date, tax_rate, notes)
  values (client_id, public.local_calendar_date('UTC', now()) + 1, 0, 'phase16a-final-tz')
  returning id into v_invoice_id;
  insert into public.invoice_items (invoice_id, description, quantity, unit_price)
  values (v_invoice_id, 'Phase 16A final timezone fixture', 1, 25.00);
  update public.invoices set status = 'sent' where invoices.id = v_invoice_id;
  select due_date into due_keep from public.invoices where invoices.id = v_invoice_id;

  update public.profiles set timezone = 'UTC' where id = client_id;
  reminder_utc := case
    when public.date_only_reminder_kind(date '2026-12-30', public.profile_reminder_timezone(client_id), '2026-12-29 18:30:00+00') = 'due_soon' then 1
    else 0
  end;

  update public.profiles set timezone = 'Asia/Kolkata' where id = client_id;
  reminder_kolkata := case
    when public.date_only_reminder_kind(date '2026-12-30', public.profile_reminder_timezone(client_id), '2026-12-29 18:30:00+00') is null then 1
    else 0
  end;

  insert into phase16a_final_tz_results
  values (
    'timezone_change_uses_new_local_date',
    reminder_utc = 1 and reminder_kolkata = 1,
    reminder_utc::text || '/' || reminder_kolkata::text
  );

  insert into phase16a_final_tz_results
  select 'date_only_deadline_unchanged', due_date = due_keep, due_date::text
  from public.invoices where invoices.id = v_invoice_id;

  perform public.run_notification_reminders();
  select count(*) into pending_after
  from public.email_outbox
  where id in (
    'bc163ffc-ea46-457b-b734-d7a61a2e5b69',
    '4347cf5f-32f6-401f-8730-49937cc3ec9b',
    'be380aa5-5bd6-4418-8ca5-853b84deb5f8',
    '26f49b2e-9a89-4b6e-bc8b-6cd8bfad736a',
    'd24a2182-4fd0-49aa-b3a2-ee818d0582fd',
    '0929b83b-e97d-4d35-ab72-2afba6228f01'
  ) and status = 'pending' and attempt_count = 0;
  insert into phase16a_final_tz_results
  values ('original_outbox_untouched', pending_before = 6 and pending_after = 6, pending_after::text);

  insert into phase16a_final_tz_results
  select
    'meeting_timestamp_unchanged',
    scheduled_start is not distinct from meeting_start,
    'waiting meeting'
  from public.meetings
  where id = '861ad771-e74e-404f-8f61-b68f0af4e86a';

  update public.profiles set timezone = coalesce(original_tz, 'UTC') where id = client_id;
  select count(*) into media_after from public.meeting_media_commands;
  insert into phase16a_final_tz_results
  values ('timezone_update_does_not_enqueue_media', media_after = media_before, media_after::text);
end $$;

select name, passed, detail from phase16a_final_tz_results order by name;
select case when bool_and(passed) then 'PHASE16A FINAL TIMEZONE CHECKS PASSED' else 'PHASE16A FINAL TIMEZONE CHECKS FAILED' end as result
from phase16a_final_tz_results;

rollback;
