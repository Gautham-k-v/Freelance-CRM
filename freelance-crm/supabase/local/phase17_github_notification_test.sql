-- Phase 17 GitHub authorization-failure notification checks. Ends with ROLLBACK.
-- Simulated provider error codes are not genuine GitHub revocation evidence.
-- Does not print emails, secrets, tokens, or GitHub payloads.

begin;

do $$
begin
  if current_database() is distinct from 'postgres' then
    raise exception 'Phase 17 GitHub notification checks run on working-local postgres.';
  end if;
end $$;

create temporary table phase17_github_notification_results (
  name text primary key,
  passed boolean not null,
  detail text
);

grant insert, select on phase17_github_notification_results to authenticated, anon;

create or replace function pg_temp.as_user(target uuid)
returns void
language plpgsql
as $$
begin
  perform set_config('request.jwt.claim.sub', target::text, true);
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claims', json_build_object('sub', target, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
end;
$$;

grant execute on function pg_temp.as_user(uuid) to authenticated, anon;

do $$
declare
  admin_id uuid;
  client_id uuid;
  developer_id uuid;
  employer_id uuid;
  fixture_project integer;
  connection_row public.project_github_connections%rowtype;
  pending_before text;
  pending_after text;
  n integer;
begin
  select id into admin_id from public.profiles where role = 'admin' and status = 'active' limit 1;
  select user_id into client_id from public.clients limit 1;
  select id into developer_id from public.profiles where role = 'developer' and status = 'active' limit 1;
  select id into employer_id from public.profiles where role = 'employer' and status = 'active' limit 1;
  select coalesce(string_agg(id::text, ',' order by id), '') into pending_before
  from public.email_outbox
  where status = 'pending' and attempt_count = 0;

  insert into public.projects (name, lead_id, budget, status, client_user_id)
  values ('Phase 17 notification fixture', 2, 0, 'pending', client_id)
  returning id into fixture_project;

  perform set_config('request.jwt.claim.sub', admin_id::text, true);
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claims', json_build_object('sub', admin_id, 'role', 'authenticated')::text, true);
  perform public.github_connect_project(fixture_project, 'octocat', 'Hello-World', 1296269);

  perform public.github_claim_project_sync(fixture_project);
  connection_row := public.github_fail_project_sync(fixture_project, 'authorization_required');
  select count(*) into n from public.notifications
  where event_type = 'github.authorization_revoked' and project_id = fixture_project;
  insert into phase17_github_notification_results values (
    'temporary_auth_no_notify',
    n = 0 and connection_row.last_sync_status = 'authorization_required' and connection_row.sync_attempt_count = 1,
    n::text
  );

  perform public.github_claim_project_sync(fixture_project);
  connection_row := public.github_fail_project_sync(fixture_project, 'authorization_required');
  select count(*) into n from public.notifications
  where event_type = 'github.authorization_revoked' and project_id = fixture_project;
  insert into phase17_github_notification_results values (
    'second_auth_still_temporary',
    n = 0 and connection_row.sync_attempt_count = 2,
    n::text
  );

  perform public.github_claim_project_sync(fixture_project);
  connection_row := public.github_fail_project_sync(fixture_project, 'authorization_required');
  select count(*) into n from public.notifications
  where recipient_user_id = admin_id
    and event_type = 'github.authorization_revoked'
    and project_id = fixture_project;
  insert into phase17_github_notification_results values (
    'persistent_auth_admin_notify',
    n = 1 and connection_row.sync_attempt_count = 3,
    n::text
  );

  perform public.github_claim_project_sync(fixture_project);
  perform public.github_fail_project_sync(fixture_project, 'authorization_required');
  select count(*) into n from public.notifications
  where event_type = 'github.authorization_revoked' and project_id = fixture_project;
  insert into phase17_github_notification_results values ('auth_notify_deduped', n = 1, n::text);

  select count(*) into n from public.notifications
  where project_id = fixture_project
    and (
      title ilike '%token%'
      or body ilike '%token%'
      or title ilike '%secret%'
      or body ilike '%private%'
      or body ilike '%Hello-World%'
    );
  insert into phase17_github_notification_results values ('auth_notice_sanitized', n = 0, n::text);

  perform public.github_claim_project_sync(fixture_project);
  connection_row := public.github_finish_project_sync(fixture_project, 'octocat', 'Hello-World', 1296269);
  insert into phase17_github_notification_results values (
    'recovery_resets_attempts',
    connection_row.last_sync_status = 'succeeded' and connection_row.sync_attempt_count = 0 and connection_row.last_error_code is null,
    connection_row.last_sync_status
  );

  perform public.github_claim_project_sync(fixture_project);
  connection_row := public.github_fail_project_sync(fixture_project, 'not_found');
  select count(*) into n from public.notifications
  where event_type = 'github.authorization_revoked' and project_id = fixture_project;
  insert into phase17_github_notification_results values (
    'removed_repo_temporary_no_spam',
    n = 1 and connection_row.last_error_code = 'not_found' and connection_row.sync_attempt_count = 1,
    connection_row.last_sync_status
  );

  perform public.github_claim_project_sync(fixture_project);
  perform public.github_fail_project_sync(fixture_project, 'not_found');
  perform public.github_claim_project_sync(fixture_project);
  connection_row := public.github_fail_project_sync(fixture_project, 'revoked');
  select count(*) into n from public.notifications
  where event_type = 'github.authorization_revoked' and project_id = fixture_project;
  insert into phase17_github_notification_results values (
    'revoked_persistent_deduped',
    n = 1 and connection_row.last_error_code = 'revoked' and connection_row.last_sync_status = 'authorization_required',
    n::text
  );

  perform public.github_claim_project_sync(fixture_project);
  connection_row := public.github_finish_project_sync(fixture_project, 'octocat', 'Hello-World', 1296269);
  insert into phase17_github_notification_results values (
    'recovery_after_revocation_status',
    connection_row.last_sync_status = 'succeeded' and connection_row.sync_attempt_count = 0,
    connection_row.last_sync_status
  );

  perform public.github_claim_project_sync(fixture_project);
  perform public.github_fail_project_sync(fixture_project, 'provider_unavailable');
  perform public.github_claim_project_sync(fixture_project);
  perform public.github_fail_project_sync(fixture_project, 'provider_unavailable');
  select count(*) into n from public.notifications
  where event_type = 'github.sync_failed' and project_id = fixture_project;
  insert into phase17_github_notification_results values ('repeated_sync_not_yet_persistent', n = 0, n::text);

  perform public.github_claim_project_sync(fixture_project);
  connection_row := public.github_fail_project_sync(fixture_project, 'provider_unavailable');
  select count(*) into n from public.notifications
  where recipient_user_id = admin_id and event_type = 'github.sync_failed' and project_id = fixture_project;
  insert into phase17_github_notification_results values (
    'repeated_sync_admin_notify',
    n = 1 and connection_row.last_sync_status = 'failed',
    n::text
  );

  perform public.github_claim_project_sync(fixture_project);
  perform public.github_fail_project_sync(fixture_project, 'provider_unavailable');
  select count(*) into n from public.notifications
  where event_type = 'github.sync_failed' and project_id = fixture_project;
  insert into phase17_github_notification_results values ('sync_failed_deduped', n = 1, n::text);

  if client_id is not null then
    perform pg_temp.as_user(client_id);
    select count(*) into n from public.notifications
    where project_id = fixture_project and event_type in ('github.authorization_revoked', 'github.sync_failed');
    insert into phase17_github_notification_results values ('client_no_failure_notice', n = 0, n::text);
    reset role;
  end if;
  if developer_id is not null then
    perform pg_temp.as_user(developer_id);
    select count(*) into n from public.notifications
    where project_id = fixture_project and event_type in ('github.authorization_revoked', 'github.sync_failed');
    insert into phase17_github_notification_results values ('developer_no_failure_notice', n = 0, n::text);
    reset role;
  end if;
  if employer_id is not null then
    perform pg_temp.as_user(employer_id);
    select count(*) into n from public.notifications
    where project_id = fixture_project and event_type in ('github.authorization_revoked', 'github.sync_failed');
    insert into phase17_github_notification_results values ('employer_no_failure_notice', n = 0, n::text);
    reset role;
  end if;

  select coalesce(string_agg(id::text, ',' order by id), '') into pending_after
  from public.email_outbox
  where status = 'pending' and attempt_count = 0
    and id::text = any (string_to_array(pending_before, ','));
  insert into phase17_github_notification_results values (
    'original_pending_outbox_untouched',
    pending_after = pending_before,
    pending_after
  );
end $$;

select name, passed, detail from phase17_github_notification_results order by name;

do $$
begin
  if exists (select 1 from phase17_github_notification_results where not passed) then
    raise exception 'Phase 17 GitHub notification checks failed.';
  end if;
end $$;

rollback;
