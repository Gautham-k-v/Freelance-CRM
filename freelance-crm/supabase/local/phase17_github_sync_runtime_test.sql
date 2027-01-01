-- Phase 17 GitHub synchronization checks. Ends with ROLLBACK.
-- Uses fixture projects and simulated provider identifiers. This is not genuine GitHub evidence.

begin;

do $$
begin
  if current_database() is distinct from 'postgres' then
    raise exception 'Phase 17 GitHub runtime checks run on working-local postgres.';
  end if;
end $$;

create temporary table phase17_github_results (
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
  claimed public.project_github_connections%rowtype;
  activity_row public.project_github_activity%rowtype;
  again public.project_github_activity%rowtype;
  published public.project_github_activity%rowtype;
  failed boolean;
  n integer;
begin
  select id into admin_id from public.profiles where role = 'admin' and status = 'active' limit 1;
  select user_id into client_id from public.clients limit 1;

  insert into public.projects (name, lead_id, budget, status, client_user_id)
  values ('Phase 17 GitHub fixture', 2, 0, 'pending', client_id)
  returning id into fixture_project;

  perform set_config('request.jwt.claim.sub', admin_id::text, true);
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claims', json_build_object('sub', admin_id, 'role', 'authenticated')::text, true);

  connection_row := public.github_connect_project(fixture_project, 'octocat', 'Hello-World', 1296269);
  insert into phase17_github_results values ('connected', connection_row.status = 'active' and connection_row.github_repo_id = 1296269, connection_row.html_url);

  activity_row := public.github_upsert_activity(
    fixture_project, 'commit', 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
    '<b>Ship login</b>', 'Dev User', timezone('utc', now()),
    'https://github.com/octocat/Hello-World/commit/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
    null
  );
  insert into phase17_github_results values ('commit_private', activity_row.client_visible is false, activity_row.title);
  insert into phase17_github_results values ('commit_sanitized', activity_row.title = 'Ship login', activity_row.title);

  again := public.github_upsert_activity(
    fixture_project, 'commit', 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
    'Ship login again', 'Dev User', timezone('utc', now()) + interval '1 minute',
    'https://github.com/octocat/Hello-World/commit/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
    null
  );
  select count(*) into n from public.project_github_activity where project_id = fixture_project and activity_type = 'commit';
  insert into phase17_github_results values ('commit_deduped', n = 1 and again.id = activity_row.id, n::text);

  activity_row := public.github_upsert_activity(
    fixture_project, 'pull_request', '17',
    'Add receipts', 'Dev User', timezone('utc', now()),
    'https://github.com/octocat/Hello-World/pull/17',
    'open'
  );
  again := public.github_upsert_activity(
    fixture_project, 'pull_request', '17',
    'Add receipts', 'Dev User', timezone('utc', now()) + interval '2 minutes',
    'https://github.com/octocat/Hello-World/pull/17',
    'merged'
  );
  select count(*) into n from public.project_github_activity where project_id = fixture_project and activity_type = 'pull_request';
  insert into phase17_github_results values ('pr_state_updated', n = 1 and again.pull_request_state = 'merged', again.pull_request_state);

  claimed := public.github_claim_project_sync(fixture_project);
  insert into phase17_github_results values ('claimed', claimed.last_sync_status = 'synchronizing', claimed.last_sync_status);

  failed := false;
  begin
    perform public.github_claim_project_sync(fixture_project);
  exception when others then
    failed := true;
  end;
  insert into phase17_github_results values ('overlap_rejected', failed, 'checked');

  connection_row := public.github_finish_project_sync(fixture_project, 'octocat', 'Hello-World', 1296269);
  insert into phase17_github_results values ('finished', connection_row.last_sync_status = 'succeeded' and connection_row.last_synced_at is not null, connection_row.last_sync_status);

  published := public.github_publish_activity(again.id, 'Receipt work merged');
  insert into phase17_github_results values ('published', published.client_visible is true and published.client_summary = 'Receipt work merged', published.client_summary);

  again := public.github_upsert_activity(
    fixture_project, 'pull_request', '17',
    'Add receipts later', 'Dev User', timezone('utc', now()) + interval '3 minutes',
    'https://github.com/octocat/Hello-World/pull/17',
    'merged'
  );
  insert into phase17_github_results values ('refresh_keeps_publication', again.client_visible is true and again.client_summary = 'Receipt work merged', again.client_summary);

  published := public.github_unpublish_activity(again.id);
  insert into phase17_github_results values ('unpublished', published.client_visible is false, published.client_visible::text);

  connection_row := public.github_disconnect_project(fixture_project);
  insert into phase17_github_results values ('disconnected', connection_row.status = 'disconnected', connection_row.status);
  select count(*) into n from public.project_github_activity where project_id = fixture_project;
  insert into phase17_github_results values ('activity_preserved', n = 2, n::text);

  failed := false;
  begin
    perform public.github_connect_project(fixture_project, 'octocat', 'Hello-World', null);
  exception when others then
    failed := true;
  end;
  insert into phase17_github_results values ('repo_id_required', failed, 'checked');
end $$;

select name, passed, detail from phase17_github_results order by name;

do $$
begin
  if exists (select 1 from phase17_github_results where not passed) then
    raise exception 'Phase 17 GitHub runtime checks failed.';
  end if;
end $$;

rollback;
