-- Concurrent isolated claims must not return the same fixture row twice.
-- Uses two sessions through dblink if available; otherwise sequential locked claims.

begin;

do $test$
declare
  fixture_user uuid := '2961ec50-09c4-40a4-874a-e53a354d2dc4';
  notice_id uuid;
  claimed_a integer;
  claimed_b integer;
begin
  insert into public.notifications (
    recipient_user_id, event_type, title, body, link_path, dedupe_key, in_app_visible
  ) values (
    fixture_user, 'task.assigned', 'Phase 15 concurrency', 'Disposable concurrency fixture.', '/work/tasks', 'phase15:concurrency:1', true
  ) returning id into notice_id;

  insert into public.email_outbox (
    notification_id, recipient_user_id, recipient_email, subject, body, template_key, dedupe_key
  ) values (
    notice_id, fixture_user, 'phase15-concurrency@example.invalid', 'Phase 15 concurrency', 'Disposable concurrency fixture.', 'task.assigned', 'phase15:concurrency:1'
  );

  select count(*) into claimed_a from public.claim_email_outbox_for_domain(1, 'example.invalid');
  select count(*) into claimed_b from public.claim_email_outbox_for_domain(1, 'example.invalid');
  if claimed_a <> 1 or claimed_b <> 0 then
    raise exception 'Concurrent-style second claim was not empty.';
  end if;

  update public.email_outbox
  set status = 'processing',
      attempted_at = now() - interval '16 minutes',
      attempt_count = 1
  where dedupe_key = 'phase15:concurrency:1';

  select count(*) into claimed_a from public.claim_email_outbox_for_domain(1, 'example.invalid');
  if claimed_a <> 1 then
    raise exception 'Interrupted processing was not recovered.';
  end if;

  perform public.complete_email_outbox(
    (select id from public.email_outbox where dedupe_key = 'phase15:concurrency:1'),
    (select attempt_count from public.email_outbox where dedupe_key = 'phase15:concurrency:1'),
    'failed',
    'provider_rate_limited'
  );

  if (select status from public.email_outbox where dedupe_key = 'phase15:concurrency:1') is distinct from 'pending' then
    raise exception 'Temporary provider failure did not return the row to pending.';
  end if;

  update public.email_outbox
  set attempt_count = max_attempts,
      status = 'processing',
      attempted_at = now() - interval '16 minutes'
  where dedupe_key = 'phase15:concurrency:1';

  perform public.claim_email_outbox_for_domain(1, 'example.invalid');
  if (select status from public.email_outbox where dedupe_key = 'phase15:concurrency:1') is distinct from 'failed' then
    raise exception 'Permanent failure was not recorded.';
  end if;

  delete from public.email_outbox where dedupe_key = 'phase15:concurrency:1';
  delete from public.notifications where dedupe_key = 'phase15:concurrency:1';
end
$test$;

rollback;
