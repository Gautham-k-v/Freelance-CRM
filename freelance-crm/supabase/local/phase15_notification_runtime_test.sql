-- Phase 15 disposable runtime checks.
-- Creates fixture rows, then deletes only those fixture rows.
-- Does not update or delete the six original notifications or outbox rows.

begin;

do $test$
declare
  original_notifications integer;
  original_outbox integer;
  fixture_recipient uuid := '2961ec50-09c4-40a4-874a-e53a354d2dc4';
  created boolean;
  claimed integer;
  first_id uuid;
  second_id uuid;
begin
  select count(*) into original_notifications from public.notifications;
  select count(*) into original_outbox from public.email_outbox;
  if original_notifications < 6 or original_outbox < 6 then
    raise exception 'Original notification baseline is missing.';
  end if;

  created := public.create_notification(
    fixture_recipient,
    null,
    'task.assigned',
    1,
    'tasks',
    'phase15fixture1',
    'Phase 15 fixture assignment',
    'Disposable fixture notice.',
    '/work/tasks',
    'phase15:fixture:assigned:1'
  );
  if not created then
    raise exception 'Fixture notification was not created.';
  end if;

  created := public.create_notification(
    fixture_recipient,
    null,
    'task.assigned',
    1,
    'tasks',
    'phase15fixture1',
    'Phase 15 fixture assignment',
    'Disposable fixture notice.',
    '/work/tasks',
    'phase15:fixture:assigned:1'
  );
  if created then
    raise exception 'Duplicate fixture notification was created.';
  end if;

  insert into public.notification_preferences (user_id, in_app_activity, email_activity)
  values (fixture_recipient, false, false)
  on conflict (user_id) do update
    set in_app_activity = false, email_activity = false, updated_at = now();

  created := public.create_notification(
    fixture_recipient,
    null,
    'task.status',
    1,
    'tasks',
    'phase15fixture2',
    'Phase 15 fixture status',
    'Disposable fixture notice.',
    '/work/tasks',
    'phase15:fixture:status:1'
  );
  if created then
    raise exception 'Optional activity preference was not enforced.';
  end if;

  created := public.create_notification(
    fixture_recipient,
    null,
    'account.approved',
    null,
    'profiles',
    'phase15fixture3',
    'Account approved',
    'Mandatory account notice.',
    '/login',
    'phase15:fixture:approved:1'
  );
  if not created then
    raise exception 'Mandatory account notice was suppressed.';
  end if;

  select count(*) into claimed
  from public.claim_email_outbox_for_domain(5, 'example.invalid');
  if claimed <> 0 then
    raise exception 'Isolated claim touched a non-fixture domain.';
  end if;

  if exists (
    select 1 from public.email_outbox
    where id in (
      'bc163ffc-ea46-457b-b734-d7a61a2e5b69',
      '4347cf5f-32f6-401f-8730-49937cc3ec9b',
      'be380aa5-5bd6-4418-8ca5-853b84deb5f8',
      '26f49b2e-9a89-4b6e-bc8b-6cd8bfad736a',
      'd24a2182-4fd0-49aa-b3a2-ee818d0582fd',
      '0929b83b-e97d-4d35-ab72-2afba6228f01'
    )
    and (status is distinct from 'pending' or attempt_count is distinct from 0)
  ) then
    raise exception 'An original outbox row was claimed or modified.';
  end if;

  delete from public.email_outbox
  where dedupe_key like 'phase15:fixture:%';
  delete from public.notification_email_status
  where notification_id in (select id from public.notifications where dedupe_key like 'phase15:fixture:%');
  delete from public.notifications
  where dedupe_key like 'phase15:fixture:%';
  delete from public.notification_preferences
  where user_id = fixture_recipient;

  if (select count(*) from public.notifications) <> original_notifications then
    raise exception 'Fixture cleanup changed the notification count.';
  end if;
  if (select count(*) from public.email_outbox) <> original_outbox then
    raise exception 'Fixture cleanup changed the outbox count.';
  end if;
end
$test$;

rollback;
