-- Phase 17 controlled repository lifecycle checks. Ends with ROLLBACK.
-- Simulated rename, transfer, removal, and revocation are not genuine GitHub lifecycle events.

begin;

do $$
begin
  if current_database() is distinct from 'postgres' then
    raise exception 'Phase 17 GitHub lifecycle checks run on working-local postgres.';
  end if;
end $$;

create temporary table phase17_github_lifecycle_results (
  name text primary key,
  passed boolean not null,
  detail text
);

do $$
declare
  admin_id uuid;
  client_id uuid;
  fixture_project integer;
  connection_row public.project_github_connections%rowtype;
  activity_count integer;
begin
  select id into admin_id from public.profiles where role = 'admin' and status = 'active' limit 1;
  select user_id into client_id from public.clients limit 1;

  insert into public.projects (name, lead_id, budget, status, client_user_id)
  values ('Phase 17 lifecycle fixture', 2, 0, 'pending', client_id)
  returning id into fixture_project;

  perform set_config('request.jwt.claim.sub', admin_id::text, true);
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claims', json_build_object('sub', admin_id, 'role', 'authenticated')::text, true);

  connection_row := public.github_connect_project(fixture_project, 'octocat', 'Hello-World', 1296269);
  insert into phase17_github_lifecycle_results values (
    'stable_repo_id_stored',
    connection_row.github_repo_id = 1296269,
    connection_row.github_repo_id::text
  );

  perform public.github_upsert_activity(
    fixture_project, 'commit', 'dddddddddddddddddddddddddddddddddddddddd',
    'Lifecycle fixture', 'Dev User', timezone('utc', now()),
    'https://github.com/octocat/Hello-World/commit/dddddddddddddddddddddddddddddddddddddddd',
    null
  );

  perform public.github_claim_project_sync(fixture_project);
  connection_row := public.github_finish_project_sync(fixture_project, 'octocat', 'Hello-World-Renamed', 1296269);
  insert into phase17_github_lifecycle_results values (
    'rename_keeps_repo_id',
    connection_row.repo_name = 'Hello-World-Renamed'
      and connection_row.github_repo_id = 1296269
      and connection_row.html_url = 'https://github.com/octocat/Hello-World-Renamed',
    connection_row.repo_name
  );

  perform public.github_claim_project_sync(fixture_project);
  connection_row := public.github_finish_project_sync(fixture_project, 'octocat-transferred', 'Hello-World-Renamed', 1296269);
  insert into phase17_github_lifecycle_results values (
    'transfer_keeps_repo_id',
    connection_row.owner = 'octocat-transferred' and connection_row.github_repo_id = 1296269,
    connection_row.owner
  );

  select count(*) into activity_count from public.project_github_activity where project_id = fixture_project;
  insert into phase17_github_lifecycle_results values ('rename_preserves_activity', activity_count = 1, activity_count::text);

  perform public.github_claim_project_sync(fixture_project);
  connection_row := public.github_fail_project_sync(fixture_project, 'not_found');
  insert into phase17_github_lifecycle_results values (
    'removed_from_installation_stale',
    connection_row.status = 'active'
      and connection_row.last_sync_status = 'authorization_required'
      and connection_row.last_error_code = 'not_found',
    connection_row.last_sync_status
  );

  perform public.github_claim_project_sync(fixture_project);
  connection_row := public.github_fail_project_sync(fixture_project, 'authorization_required');
  insert into phase17_github_lifecycle_results values (
    'revoked_installation_status',
    connection_row.last_error_code = 'authorization_required'
      and connection_row.github_repo_id = 1296269,
    connection_row.last_error_code
  );

  connection_row := public.github_disconnect_project(fixture_project);
  insert into phase17_github_lifecycle_results values ('disconnect_after_stale', connection_row.status = 'disconnected', connection_row.status);

  connection_row := public.github_connect_project(fixture_project, 'octocat', 'Hello-World', 1296269);
  insert into phase17_github_lifecycle_results values (
    'safe_reconnect_revalidates_id',
    connection_row.status = 'active' and connection_row.github_repo_id = 1296269,
    connection_row.status
  );

  perform public.github_claim_project_sync(fixture_project);
  connection_row := public.github_finish_project_sync(fixture_project, 'octocat', 'Hello-World', 1296269);
  insert into phase17_github_lifecycle_results values (
    'reconnect_sync_recovers',
    connection_row.last_sync_status = 'succeeded' and connection_row.sync_attempt_count = 0,
    connection_row.last_sync_status
  );
end $$;

select name, passed, detail from phase17_github_lifecycle_results order by name;

do $$
begin
  if exists (select 1 from phase17_github_lifecycle_results where not passed) then
    raise exception 'Phase 17 GitHub lifecycle checks failed.';
  end if;
end $$;

rollback;
