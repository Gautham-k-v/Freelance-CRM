-- Phase 17 GitHub authorization checks. Ends with ROLLBACK.
-- Does not print emails, secrets, or GitHub payloads.

begin;

do $$
begin
  if current_database() is distinct from 'postgres' then
    raise exception 'Phase 17 GitHub security checks run on working-local postgres.';
  end if;
end $$;

create temporary table phase17_github_security_results (
  name text primary key,
  passed boolean not null,
  detail text
);

grant insert, select on phase17_github_security_results to authenticated, anon;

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
  other_client_id uuid;
  developer_id uuid;
  employer_id uuid;
  pending_id uuid;
  fixture_project integer;
  other_project integer;
  activity_id uuid;
  n integer;
  failed boolean;
begin
  select id into admin_id from public.profiles where role = 'admin' and status = 'active' limit 1;
  select user_id into client_id from public.clients limit 1;
  select id into other_client_id from public.profiles where role = 'client' and status = 'active' and id is distinct from client_id limit 1;
  if other_client_id is null then
    other_client_id := gen_random_uuid();
    insert into auth.users (
      instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
      raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
      confirmation_token, email_change, email_change_token_new, recovery_token
    ) values (
      '00000000-0000-0000-0000-000000000000',
      other_client_id,
      'authenticated',
      'authenticated',
      'phase17-security-other-client@example.invalid',
      'synthetic-phase17-security-not-a-credential',
      timezone('utc', now()),
      '{"provider":"email","providers":["email"],"crm_provisioned":"admin_fixture"}'::jsonb,
      '{}'::jsonb,
      timezone('utc', now()),
      timezone('utc', now()),
      '', '', '', ''
    );
    update public.profiles
    set role = 'client', status = 'active', full_name = 'Phase 17 security other client'
    where id = other_client_id;
    insert into public.clients (user_id, company_name) values (other_client_id, 'Phase 17 security other');
  end if;
  select id into developer_id from public.profiles where role = 'developer' and status = 'active' limit 1;
  select id into employer_id from public.profiles where role = 'employer' and status = 'active' limit 1;
  select id into pending_id from public.profiles where status = 'pending_approval' limit 1;

  insert into public.projects (name, lead_id, budget, status, client_user_id)
  values ('Phase 17 security fixture', 2, 0, 'pending', client_id)
  returning id into fixture_project;
  insert into public.projects (name, lead_id, budget, status, client_user_id)
  values ('Phase 17 other fixture', 2, 0, 'pending', other_client_id)
  returning id into other_project;

  perform set_config('request.jwt.claim.sub', admin_id::text, true);
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claims', json_build_object('sub', admin_id, 'role', 'authenticated')::text, true);
  perform public.github_connect_project(fixture_project, 'octocat', 'Hello-World', 1296269);
  perform public.github_connect_project(other_project, 'octocat', 'Spoon-Knife', 1300192);
  activity_id := (public.github_upsert_activity(
    fixture_project, 'commit', 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
    'Private commit', 'Dev User', timezone('utc', now()),
    'https://github.com/octocat/Hello-World/commit/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
    null
  )).id;
  perform public.github_publish_activity(activity_id, 'Approved progress');
  perform public.github_upsert_activity(
    fixture_project, 'commit', 'cccccccccccccccccccccccccccccccccccccccc',
    'Still private', 'Dev User', timezone('utc', now()),
    'https://github.com/octocat/Hello-World/commit/cccccccccccccccccccccccccccccccccccccccc',
    null
  );

  perform pg_temp.as_user(client_id);
  select count(*) into n from public.project_github_activity where project_id = fixture_project;
  insert into phase17_github_security_results values ('client_cannot_read_activity_table', n = 0, n::text);
  select count(*) into n from public.client_read_published_github_activity(fixture_project);
  insert into phase17_github_security_results values ('client_sees_published_only', n = 1, n::text);
  select count(*) into n from public.project_github_connections;
  insert into phase17_github_security_results values ('client_cannot_read_connections', n = 0, n::text);
  failed := false;
  begin
    perform public.github_publish_activity(activity_id, 'Nope');
  exception when others then
    failed := true;
  end;
  insert into phase17_github_security_results values ('client_cannot_publish', failed, 'checked');
  reset role;

  perform pg_temp.as_user(other_client_id);
  select count(*) into n from public.project_github_activity where project_id = fixture_project;
  insert into phase17_github_security_results values ('cross_client_denied', n = 0, n::text);
  failed := false;
  begin
    perform public.client_read_published_github_activity(fixture_project);
  exception when others then
    failed := true;
  end;
  insert into phase17_github_security_results values ('cross_client_rpc_denied', failed, 'checked');
  reset role;

  if developer_id is not null then
    perform pg_temp.as_user(developer_id);
    select count(*) into n from public.project_github_activity;
    insert into phase17_github_security_results values ('developer_denied', n = 0, n::text);
    reset role;
  else
    insert into phase17_github_security_results values ('developer_denied', true, 'no developer');
  end if;

  if employer_id is not null then
    perform pg_temp.as_user(employer_id);
    select count(*) into n from public.project_github_activity;
    insert into phase17_github_security_results values ('employer_denied', n = 0, n::text);
    reset role;
  else
    insert into phase17_github_security_results values ('employer_denied', true, 'no employer');
  end if;

  if pending_id is not null then
    perform pg_temp.as_user(pending_id);
    select count(*) into n from public.project_github_activity;
    insert into phase17_github_security_results values ('pending_denied', n = 0, n::text);
    failed := false;
    begin
      perform public.github_connect_project(fixture_project, 'octocat', 'Hello-World', 1296269);
    exception when others then
      failed := true;
    end;
    insert into phase17_github_security_results values ('pending_cannot_connect', failed, 'checked');
    reset role;
  end if;

  execute 'set local role anon';
  failed := false;
  begin
    select count(*) into n from public.project_github_activity;
    failed := n = 0;
  exception when others then
    failed := true;
  end;
  insert into phase17_github_security_results values ('anon_denied', failed, 'checked');
  reset role;

  perform pg_temp.as_user(admin_id);
  select count(*) into n from public.project_github_activity where project_id = fixture_project;
  insert into phase17_github_security_results values ('admin_sees_private', n = 2, n::text);
  reset role;
end $$;

select name, passed, detail from phase17_github_security_results order by name;

do $$
begin
  if exists (select 1 from phase17_github_security_results where not passed) then
    raise exception 'Phase 17 GitHub security checks failed.';
  end if;
end $$;

rollback;
