-- Runtime tests for public.reassign_project_client_expected(text, uuid, uuid).
-- Run this whole script once, as postgres, through one local psql connection.
-- It has no COMMIT. The last statement is ROLLBACK.
-- Stale expected-client cases run in this one session. They do not prove how
-- two concurrent transactions interact through the row lock.
-- Do not run it against the hosted project.

begin;

do $precheck$
declare
  function_oid regprocedure;
  body text;
  security_definer boolean;
  search_path_setting text;
  owner_name text;
  argument_names text[];
  identity_arguments text;
  missing_policy text;
begin
  if current_database() is distinct from 'freelance_crm_concurrency_test' then
    raise exception 'Run this script only on freelance_crm_concurrency_test. Current database is %.', current_database();
  end if;

  if current_user is distinct from 'postgres' then
    raise exception 'Run this script as postgres. Current user is %.', current_user;
  end if;

  function_oid := to_regprocedure('public.reassign_project_client_expected(text,uuid,uuid)');
  if function_oid is null then
    raise exception 'public.reassign_project_client_expected(text, uuid, uuid) is not installed.';
  end if;

  select
    proc.prosecdef,
    pg_get_userbyid(proc.proowner),
    proc.proargnames,
    pg_get_function_identity_arguments(proc.oid),
    pg_get_functiondef(proc.oid),
    (
      select btrim(split_part(config_item, '=', 2))
      from unnest(proc.proconfig) as config_item
      where split_part(config_item, '=', 1) = 'search_path'
      limit 1
    )
    into security_definer, owner_name, argument_names, identity_arguments, body, search_path_setting
  from pg_proc as proc
  where proc.oid = function_oid;

  if not found or security_definer is null or body is null then
    raise exception 'reassign_project_client_expected catalog row could not be read.';
  end if;

  if owner_name is distinct from 'postgres' then
    raise exception 'reassign_project_client_expected owner must be postgres.';
  end if;

  if security_definer is distinct from true then
    raise exception 'reassign_project_client_expected must be security definer.';
  end if;

  if btrim(search_path_setting) is distinct from 'pg_catalog, public, pg_temp' then
    raise exception 'reassign_project_client_expected search_path must be pg_catalog, public, pg_temp.';
  end if;

  if not has_function_privilege('authenticated', function_oid, 'EXECUTE')
    or has_function_privilege('anon', function_oid, 'EXECUTE')
    or has_function_privilege('service_role', function_oid, 'EXECUTE')
    or has_function_privilege('public', function_oid, 'EXECUTE')
  then
    raise exception 'reassign_project_client_expected execution is not limited to authenticated.';
  end if;

  if argument_names is distinct from array['target_project_id', 'expected_client_id', 'target_client_id']::text[]
    or identity_arguments is distinct from 'target_project_id text, expected_client_id uuid, target_client_id uuid'
  then
    raise exception 'reassign_project_client_expected arguments are not target_project_id text, expected_client_id uuid, target_client_id uuid.';
  end if;

  if strpos(lower(body), 'for update') = 0
    or strpos(lower(body), 'is distinct from') = 0
    or strpos(lower(body), 'reassign_project_client') = 0
  then
    raise exception 'reassign_project_client_expected is missing the lock, comparison, or verified reassignment call.';
  end if;

  if to_regprocedure('public.reassign_project_client(text,uuid)') is null
    or to_regprocedure('public.revoke_project_access(text,uuid,boolean)') is null
    or to_regprocedure('public.clear_project_client(text,uuid)') is null
  then
    raise exception 'A verified reassignment, revocation, or clear-client function is not installed.';
  end if;

  if to_regclass('public.projects') is null
    or to_regclass('public.profiles') is null
    or to_regclass('public.access_grants') is null
    or to_regclass('public.project_assignments') is null
    or to_regclass('public.tasks') is null
    or to_regclass('public.leads') is null
    or to_regclass('public.clients') is null
    or to_regclass('public.employees') is null
    or to_regclass('public.employers') is null
    or to_regprocedure('public.can_read_record(text,text)') is null
    or to_regprocedure('public.is_admin()') is null
    or to_regprocedure('auth.uid()') is null
    or to_regprocedure('auth.role()') is null
  then
    raise exception 'A table or helper required by this guarded reassignment test is missing.';
  end if;

  select required.policy_name
    into missing_policy
  from (
    values
      ('public', 'projects', 'crm_member_select'),
      ('public', 'projects', 'crm_admin_write'),
      ('public', 'access_grants', 'grants_admin_write'),
      ('public', 'project_assignments', 'project_assignments_admin_delete'),
      ('public', 'profiles', 'profiles_select')
  ) as required(schema_name, table_name, policy_name)
  where not exists (
    select 1
    from pg_policies
    where schemaname = required.schema_name
      and tablename = required.table_name
      and policyname = required.policy_name
  )
  limit 1;

  if missing_policy is not null then
    raise exception 'Required RLS policy % is not installed. This test does not treat a missing policy as a pass.', missing_policy;
  end if;
end
$precheck$;

drop table if exists pg_temp.expected_results;
drop table if exists pg_temp.expected_ids;
drop table if exists pg_temp.expected_definitions;

create temp table expected_ids (
  admin_id uuid,
  inactive_admin_id uuid,
  client_a uuid,
  client_b uuid,
  client_c uuid,
  client_inactive uuid,
  developer_d uuid,
  former_client uuid,
  employer_id uuid,
  missing_profile uuid,
  lead_id integer,
  project_move integer,
  project_other integer,
  project_former integer,
  project_open integer,
  project_linked integer,
  project_client_b integer,
  project_clear integer,
  project_same integer,
  project_reject integer,
  project_role integer,
  task_a uuid,
  task_d uuid,
  task_former uuid,
  task_open uuid,
  task_same uuid,
  task_reject uuid,
  task_role uuid
);

create temp table expected_results (
  sort integer primary key,
  test_id text not null,
  result text not null,
  detail text not null
);

create temp table expected_definitions (
  function_name text primary key,
  definition text not null
);

create or replace function pg_temp.restore_postgres()
returns void
language plpgsql
as $function$
begin
  execute 'reset role';
  perform set_config('request.jwt.claims', '{}', true);
  perform set_config('request.jwt.claim.sub', '', true);
  perform set_config('request.jwt.claim.role', '', true);
end;
$function$;

create or replace function pg_temp.call_expected(
  actor uuid,
  project_id text,
  expected_client uuid,
  target_client uuid
)
returns text
language plpgsql
as $function$
declare
  err text;
begin
  perform set_config(
    'request.jwt.claims',
    json_build_object('sub', actor::text, 'role', 'authenticated')::text,
    true
  );
  perform set_config('request.jwt.claim.sub', actor::text, true);
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  execute 'set local role authenticated';

  begin
    perform public.reassign_project_client_expected(project_id, expected_client, target_client);
    err := null;
  exception
    when others then
      err := sqlerrm;
  end;

  perform pg_temp.restore_postgres();
  return err;
end;
$function$;

create or replace function pg_temp.call_expected_unsigned(
  project_id text,
  expected_client uuid,
  target_client uuid
)
returns text
language plpgsql
as $function$
declare
  err text;
begin
  perform set_config('request.jwt.claims', '{}', true);
  perform set_config('request.jwt.claim.sub', '', true);
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  execute 'set local role authenticated';

  begin
    perform public.reassign_project_client_expected(project_id, expected_client, target_client);
    err := null;
  exception
    when others then
      err := sqlerrm;
  end;

  perform pg_temp.restore_postgres();
  return err;
end;
$function$;

create or replace function pg_temp.visibility(
  actor uuid,
  project_id integer
)
returns table (
  can_read boolean,
  project_rows integer,
  err text
)
language plpgsql
as $function$
begin
  perform set_config(
    'request.jwt.claims',
    json_build_object('sub', actor::text, 'role', 'authenticated')::text,
    true
  );
  perform set_config('request.jwt.claim.sub', actor::text, true);
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  execute 'set local role authenticated';

  can_read := public.can_read_record('projects', project_id::text);
  select count(*)::integer into project_rows
  from public.projects
  where projects.id = visibility.project_id;

  err := null;
  perform pg_temp.restore_postgres();
  return next;
exception
  when others then
    perform pg_temp.restore_postgres();
    can_read := null;
    project_rows := null;
    err := sqlerrm;
    return next;
end;
$function$;

do $fixtures$
declare
  ids pg_temp.expected_ids%rowtype;
  marker text := 'expected-runtime-' || left(gen_random_uuid()::text, 8);
begin
  perform pg_temp.restore_postgres();
  perform set_config('search_path', 'pg_temp, public', true);

  if current_user is distinct from 'postgres' or auth.uid() is not null then
    raise exception 'Fixture setup must run as postgres with no user id. current_user=%, auth.uid()=%', current_user, auth.uid();
  end if;

  if to_regclass('pg_temp.expected_ids') is null
    or to_regclass('pg_temp.expected_results') is null
    or to_regclass('pg_temp.expected_definitions') is null
  then
    raise exception 'The pg_temp fixture tables are not visible. Run this whole script as one execution, from begin through rollback.';
  end if;

  ids.admin_id := gen_random_uuid();
  ids.inactive_admin_id := gen_random_uuid();
  ids.client_a := gen_random_uuid();
  ids.client_b := gen_random_uuid();
  ids.client_c := gen_random_uuid();
  ids.client_inactive := gen_random_uuid();
  ids.developer_d := gen_random_uuid();
  ids.former_client := gen_random_uuid();
  ids.employer_id := gen_random_uuid();
  ids.missing_profile := gen_random_uuid();

  insert into auth.users (
    instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
    raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
    confirmation_token, email_change, email_change_token_new, recovery_token
  )
  select
    '00000000-0000-0000-0000-000000000000'::uuid,
    person.id,
    'authenticated',
    'authenticated',
    marker || '-' || person.label || '@example.invalid',
    'synthetic-expected-runtime-not-a-credential',
    timezone('utc', now()),
    '{"provider":"email","providers":["email"]}'::jsonb,
    '{}'::jsonb,
    timezone('utc', now()),
    timezone('utc', now()),
    '', '', '', ''
  from (
    values
      (ids.admin_id, 'admin'),
      (ids.inactive_admin_id, 'inactive-admin'),
      (ids.client_a, 'client-a'),
      (ids.client_b, 'client-b'),
      (ids.client_c, 'client-c'),
      (ids.client_inactive, 'client-inactive'),
      (ids.developer_d, 'developer'),
      (ids.former_client, 'former'),
      (ids.employer_id, 'employer')
  ) as person(id, label);

  insert into public.profiles (id, email, full_name, role, status)
  select
    users.id,
    users.email,
    'Expected runtime ' || users.email,
    case users.id
      when ids.admin_id then 'admin'
      when ids.inactive_admin_id then 'admin'
      when ids.developer_d then 'developer'
      when ids.employer_id then 'employer'
      else 'client'
    end,
    case
      when users.id in (ids.inactive_admin_id, ids.client_inactive) then 'inactive'
      else 'active'
    end
  from auth.users as users
  where users.id in (
    ids.admin_id, ids.inactive_admin_id, ids.client_a, ids.client_b, ids.client_c,
    ids.client_inactive, ids.developer_d, ids.former_client, ids.employer_id
  )
  on conflict (id) do update
  set email = excluded.email, full_name = excluded.full_name, role = excluded.role, status = excluded.status;

  insert into public.clients (user_id, company_name)
  values
    (ids.client_a, marker || ' A'),
    (ids.client_b, marker || ' B'),
    (ids.client_c, marker || ' C'),
    (ids.client_inactive, marker || ' inactive'),
    (ids.former_client, marker || ' former');

  insert into public.employees (user_id, employee_code)
  values (ids.developer_d, 'EXD-' || left(replace(ids.developer_d::text, '-', ''), 8));

  insert into public.employers (user_id, company_name)
  values (ids.employer_id, marker || ' employer');

  insert into public.leads (name, status)
  values (marker || ' lead', 'new')
  returning leads.id into ids.lead_id;

  -- The former client is still an active client here. The eligibility trigger
  -- accepts this association. The role change comes after the project exists.
  insert into public.projects (lead_id, name, budget, status, client_user_id, employer_user_id, developer_user_id)
  values (ids.lead_id, marker || ' former', 1, 'pending', ids.former_client, ids.employer_id, ids.developer_d)
  returning projects.id into ids.project_former;

  insert into public.access_grants (user_id, resource, record_id)
  values
    (ids.former_client, 'projects', ids.project_former::text),
    (ids.developer_d, 'projects', ids.project_former::text);

  insert into public.project_assignments (project_id, user_id)
  values (ids.project_former, ids.former_client);

  insert into public.tasks (title, project_id, assignee_user_id)
  values (marker || ' task former', ids.project_former, ids.former_client)
  returning tasks.id into ids.task_former;

  perform pg_temp.restore_postgres();
  if current_user is distinct from 'postgres' or auth.uid() is not null then
    raise exception 'The former-client role transition must run as postgres with no user id. current_user=%, auth.uid()=%', current_user, auth.uid();
  end if;

  delete from public.clients
  where clients.user_id = ids.former_client;

  update public.profiles
  set role = 'developer'
  where profiles.id = ids.former_client;

  insert into public.employees (user_id, employee_code)
  values (ids.former_client, 'EXF-' || left(replace(ids.former_client::text, '-', ''), 8));

  if not exists (
    select 1
    from public.projects
    where projects.id = ids.project_former
      and projects.client_user_id = ids.former_client
  ) or not exists (
    select 1
    from public.profiles
    where profiles.id = ids.former_client
      and profiles.role = 'developer'
      and profiles.status = 'active'
  ) then
    raise exception 'The former client did not remain the historical project client after becoming an active developer.';
  end if;

  insert into public.projects (lead_id, name, budget, status, client_user_id, employer_user_id, developer_user_id)
  values (ids.lead_id, marker || ' move', 1, 'pending', ids.client_a, ids.employer_id, ids.client_a)
  returning projects.id into ids.project_move;

  insert into public.projects (lead_id, name, budget, status, client_user_id, employer_user_id, developer_user_id)
  values (ids.lead_id, marker || ' other', 1, 'pending', ids.client_a, ids.employer_id, ids.developer_d)
  returning projects.id into ids.project_other;

  insert into public.projects (lead_id, name, budget, status, client_user_id, employer_user_id, developer_user_id)
  values (ids.lead_id, marker || ' open', 1, 'pending', null, ids.employer_id, ids.developer_d)
  returning projects.id into ids.project_open;

  insert into public.projects (lead_id, name, budget, status, client_user_id, employer_user_id, developer_user_id)
  values (ids.lead_id, marker || ' linked', 1, 'pending', ids.client_a, ids.employer_id, ids.developer_d)
  returning projects.id into ids.project_linked;

  insert into public.projects (lead_id, name, budget, status, client_user_id, employer_user_id, developer_user_id)
  values (ids.lead_id, marker || ' client-b', 1, 'pending', ids.client_b, ids.employer_id, ids.developer_d)
  returning projects.id into ids.project_client_b;

  insert into public.projects (lead_id, name, budget, status, client_user_id, employer_user_id, developer_user_id)
  values (ids.lead_id, marker || ' clear', 1, 'pending', null, ids.employer_id, ids.developer_d)
  returning projects.id into ids.project_clear;

  insert into public.projects (lead_id, name, budget, status, client_user_id, employer_user_id, developer_user_id)
  values (ids.lead_id, marker || ' same', 1, 'pending', ids.client_a, ids.employer_id, ids.client_a)
  returning projects.id into ids.project_same;

  insert into public.projects (lead_id, name, budget, status, client_user_id, employer_user_id, developer_user_id)
  values (ids.lead_id, marker || ' reject', 1, 'pending', ids.client_a, ids.employer_id, ids.developer_d)
  returning projects.id into ids.project_reject;

  insert into public.projects (lead_id, name, budget, status, client_user_id, employer_user_id, developer_user_id)
  values (ids.lead_id, marker || ' role', 1, 'pending', ids.client_a, ids.employer_id, ids.developer_d)
  returning projects.id into ids.project_role;

  insert into public.access_grants (user_id, resource, record_id)
  values
    (ids.client_a, 'projects', ids.project_move::text),
    (ids.developer_d, 'projects', ids.project_move::text),
    (ids.client_a, 'projects', ids.project_other::text),
    (ids.developer_d, 'projects', ids.project_other::text),
    (ids.developer_d, 'projects', ids.project_open::text),
    (ids.client_a, 'projects', ids.project_linked::text),
    (ids.developer_d, 'projects', ids.project_linked::text),
    (ids.client_b, 'projects', ids.project_client_b::text),
    (ids.developer_d, 'projects', ids.project_client_b::text),
    (ids.developer_d, 'projects', ids.project_clear::text),
    (ids.client_a, 'projects', ids.project_same::text),
    (ids.client_a, 'projects', ids.project_reject::text),
    (ids.developer_d, 'projects', ids.project_reject::text),
    (ids.client_a, 'projects', ids.project_role::text),
    (ids.developer_d, 'projects', ids.project_role::text);

  insert into public.project_assignments (project_id, user_id)
  values
    (ids.project_move, ids.client_a),
    (ids.project_move, ids.developer_d),
    (ids.project_other, ids.developer_d),
    (ids.project_open, ids.developer_d),
    (ids.project_linked, ids.client_a),
    (ids.project_client_b, ids.client_b),
    (ids.project_same, ids.client_a),
    (ids.project_reject, ids.client_a),
    (ids.project_role, ids.client_a);

  insert into public.tasks (title, project_id, assignee_user_id)
  values (marker || ' task a', ids.project_move, ids.client_a)
  returning tasks.id into ids.task_a;
  insert into public.tasks (title, project_id, assignee_user_id)
  values (marker || ' task d', ids.project_move, ids.developer_d)
  returning tasks.id into ids.task_d;
  insert into public.tasks (title, project_id, assignee_user_id)
  values (marker || ' task open', ids.project_open, ids.developer_d)
  returning tasks.id into ids.task_open;
  insert into public.tasks (title, project_id, assignee_user_id)
  values (marker || ' task same', ids.project_same, ids.client_a)
  returning tasks.id into ids.task_same;
  insert into public.tasks (title, project_id, assignee_user_id)
  values (marker || ' task reject', ids.project_reject, ids.client_a)
  returning tasks.id into ids.task_reject;
  insert into public.tasks (title, project_id, assignee_user_id)
  values (marker || ' task role', ids.project_role, ids.client_a)
  returning tasks.id into ids.task_role;

  insert into pg_temp.expected_ids
  select (ids).*;
end
$fixtures$;

do $tests$
declare
  ids pg_temp.expected_ids%rowtype;
  err text;
  err_developer text;
  err_employer text;
  err_inactive text;
  seen_before_a record;
  seen_before_b record;
  seen_after_a record;
  seen_after_b record;
  project_row record;
  task_assignee uuid;
  other_task uuid;
  function_oid regprocedure;
  reassign_oid regprocedure;
  revoke_oid regprocedure;
  clear_oid regprocedure;
  authenticated_execute boolean;
  anon_execute boolean;
  service_execute boolean;
  public_execute boolean;
  malformed_ok boolean;
  free_project_id text;
begin
  perform pg_temp.restore_postgres();
  perform set_config('search_path', 'pg_temp, public', true);
  if current_user is distinct from 'postgres' or auth.uid() is not null then
    raise exception 'The test block must start as postgres with no user id. current_user=%, auth.uid()=%', current_user, auth.uid();
  end if;

  select * into ids from pg_temp.expected_ids;
  if not found then
    raise exception 'The fixture row was not written to pg_temp.expected_ids.';
  end if;

  reassign_oid := to_regprocedure('public.reassign_project_client(text,uuid)');
  revoke_oid := to_regprocedure('public.revoke_project_access(text,uuid,boolean)');
  clear_oid := to_regprocedure('public.clear_project_client(text,uuid)');
  if reassign_oid is not null then
    insert into pg_temp.expected_definitions values ('reassign_project_client', pg_get_functiondef(reassign_oid));
  end if;
  if revoke_oid is not null then
    insert into pg_temp.expected_definitions values ('revoke_project_access', pg_get_functiondef(revoke_oid));
  end if;
  if clear_oid is not null then
    insert into pg_temp.expected_definitions values ('clear_project_client', pg_get_functiondef(clear_oid));
  end if;

  function_oid := to_regprocedure('public.reassign_project_client_expected(text,uuid,uuid)');
  authenticated_execute := has_function_privilege('authenticated', function_oid, 'EXECUTE');
  anon_execute := has_function_privilege('anon', function_oid, 'EXECUTE');
  service_execute := has_function_privilege('service_role', function_oid, 'EXECUTE');
  public_execute := has_function_privilege('public', function_oid, 'EXECUTE');
  if authenticated_execute and not anon_execute and not service_execute and not public_execute then
    insert into pg_temp.expected_results values (
      24, '24 execution privileges', 'PASS',
      'authenticated can execute the wrapper. anon, service_role, and public cannot.'
    );
  else
    insert into pg_temp.expected_results values (
      24, '24 execution privileges', 'FAIL',
      'Privilege result authenticated=' || authenticated_execute::text
        || ', anon=' || anon_execute::text
        || ', service_role=' || service_execute::text
        || ', public=' || public_execute::text || '.'
    );
  end if;

  select * into seen_before_a from pg_temp.visibility(ids.client_a, ids.project_move);
  perform pg_temp.restore_postgres();
  select * into seen_before_b from pg_temp.visibility(ids.client_b, ids.project_move);
  perform pg_temp.restore_postgres();

  err := pg_temp.call_expected(ids.admin_id, ids.project_move::text, ids.client_a, ids.client_b);
  perform pg_temp.restore_postgres();
  select projects.client_user_id, projects.developer_user_id, projects.employer_user_id
    into project_row
  from public.projects
  where projects.id = ids.project_move;
  select tasks.assignee_user_id into task_assignee from public.tasks where tasks.id = ids.task_a;
  select tasks.assignee_user_id into other_task from public.tasks where tasks.id = ids.task_d;

  if err is null
    and project_row.client_user_id = ids.client_b
    and not exists (
      select 1 from public.access_grants
      where user_id = ids.client_a and resource = 'projects' and btrim(record_id) = ids.project_move::text
    )
    and exists (
      select 1 from public.access_grants
      where user_id = ids.client_b and resource = 'projects' and btrim(record_id) = ids.project_move::text
    )
  then
    insert into pg_temp.expected_results values (
      1, '1 matching expected reassignment', 'PASS',
      'Client A became client B. The old project grant is gone and the new grant exists.'
    );
  else
    insert into pg_temp.expected_results values (
      1, '1 matching expected reassignment', 'FAIL',
      coalesce(err, 'The client, old grant, or new grant did not match the reassignment.')
    );
  end if;

  if err is null and project_row.developer_user_id is null then
    insert into pg_temp.expected_results values (
      2, '2 conflicting developer column', 'PASS',
      'developer_user_id matched client A and is now null.'
    );
  else
    insert into pg_temp.expected_results values (
      2, '2 conflicting developer column', 'FAIL',
      coalesce(err, 'The conflicting developer_user_id was not cleared.')
    );
  end if;

  if exists (
      select 1 from public.access_grants
      where user_id = ids.developer_d and resource = 'projects' and btrim(record_id) = ids.project_move::text
    )
    and exists (
      select 1 from public.project_assignments
      where project_id = ids.project_move and user_id = ids.developer_d
    )
    and other_task = ids.developer_d
    and exists (
      select 1 from public.projects
      where id = ids.project_other and developer_user_id = ids.developer_d
    )
  then
    insert into pg_temp.expected_results values (
      3, '3 unrelated developer preserved', 'PASS',
      'The other developer kept the grant, assignment, and task, and the developer column on the other project.'
    );
  else
    insert into pg_temp.expected_results values (
      3, '3 unrelated developer preserved', 'FAIL',
      'Reassignment changed the unrelated developer grant, assignment, task, or column.'
    );
  end if;

  if project_row.employer_user_id = ids.employer_id then
    insert into pg_temp.expected_results values (
      5, '5 employer association preserved', 'PASS',
      'employer_user_id stayed on the reassigned project.'
    );
  else
    insert into pg_temp.expected_results values (
      5, '5 employer association preserved', 'FAIL',
      'employer_user_id changed during reassignment.'
    );
  end if;

  if exists (
      select 1 from public.projects
      where id = ids.project_other
        and client_user_id = ids.client_a
        and developer_user_id = ids.developer_d
        and employer_user_id = ids.employer_id
    )
    and exists (
      select 1 from public.access_grants
      where user_id = ids.client_a and resource = 'projects' and btrim(record_id) = ids.project_other::text
    )
    and exists (
      select 1 from public.project_assignments
      where project_id = ids.project_other and user_id = ids.developer_d
    )
  then
    insert into pg_temp.expected_results values (
      6, '6 unrelated project preserved', 'PASS',
      'The other project kept client A, the developer column, both grants, and the developer assignment.'
    );
  else
    insert into pg_temp.expected_results values (
      6, '6 unrelated project preserved', 'FAIL',
      'Reassignment changed an unrelated project or its relationships.'
    );
  end if;

  err := pg_temp.call_expected(ids.admin_id, ids.project_former::text, ids.former_client, ids.client_c);
  perform pg_temp.restore_postgres();
  select projects.client_user_id, projects.developer_user_id, projects.employer_user_id
    into project_row from public.projects where projects.id = ids.project_former;
  select tasks.assignee_user_id into task_assignee from public.tasks where tasks.id = ids.task_former;
  if err is null
    and project_row.client_user_id = ids.client_c
    and project_row.developer_user_id = ids.developer_d
    and project_row.employer_user_id = ids.employer_id
    and task_assignee = ids.former_client
    and not exists (
      select 1 from public.access_grants
      where user_id = ids.former_client and resource = 'projects' and btrim(record_id) = ids.project_former::text
    )
    and exists (
      select 1 from public.project_assignments
      where project_id = ids.project_former and user_id = ids.former_client
    )
    and exists (
      select 1 from public.access_grants
      where user_id = ids.developer_d and resource = 'projects' and btrim(record_id) = ids.project_former::text
    )
  then
    insert into pg_temp.expected_results values (
      4, '4 former developer membership', 'PASS',
      'The former client kept the assignment and task. The grant moved, and the unrelated developer column stayed.'
    );
  else
    insert into pg_temp.expected_results values (
      4, '4 former developer membership', 'FAIL',
      coalesce(err, 'The former developer lost membership or a task, or another relationship changed.')
    );
  end if;

  err := pg_temp.call_expected(ids.admin_id, ids.project_open::text, null, ids.client_c);
  perform pg_temp.restore_postgres();
  select projects.client_user_id, projects.developer_user_id, projects.employer_user_id
    into project_row from public.projects where projects.id = ids.project_open;
  select tasks.assignee_user_id into task_assignee from public.tasks where tasks.id = ids.task_open;
  if err is null
    and project_row.client_user_id = ids.client_c
    and exists (
      select 1 from public.access_grants
      where user_id = ids.client_c and resource = 'projects' and btrim(record_id) = ids.project_open::text
    )
  then
    insert into pg_temp.expected_results values (
      7, '7 first client on unlinked project', 'PASS',
      'A null expected client assigned client C and created that client grant.'
    );
  else
    insert into pg_temp.expected_results values (
      7, '7 first client on unlinked project', 'FAIL',
      coalesce(err, 'The first client or grant was not saved on the unlinked project.')
    );
  end if;

  if err is null
    and project_row.developer_user_id = ids.developer_d
    and project_row.employer_user_id = ids.employer_id
    and task_assignee = ids.developer_d
    and exists (
      select 1 from public.access_grants
      where user_id = ids.developer_d and resource = 'projects' and btrim(record_id) = ids.project_open::text
    )
    and exists (
      select 1 from public.project_assignments
      where project_id = ids.project_open and user_id = ids.developer_d
    )
  then
    insert into pg_temp.expected_results values (
      8, '8 first assignment preserves developer', 'PASS',
      'The existing developer column, grant, assignment, task, and employer stayed on the newly linked project.'
    );
  else
    insert into pg_temp.expected_results values (
      8, '8 first assignment preserves developer', 'FAIL',
      coalesce(err, 'First-client assignment changed the developer relationship, task, or employer.')
    );
  end if;

  err := pg_temp.call_expected(ids.admin_id, ids.project_linked::text, null, ids.client_c);
  perform pg_temp.restore_postgres();
  select projects.client_user_id, projects.developer_user_id, projects.employer_user_id
    into project_row from public.projects where projects.id = ids.project_linked;
  if err is not null
    and strpos(lower(err), 'client association has changed') > 0
    and project_row.client_user_id = ids.client_a
    and project_row.developer_user_id = ids.developer_d
    and project_row.employer_user_id = ids.employer_id
    and exists (
      select 1 from public.access_grants
      where user_id = ids.client_a and resource = 'projects' and btrim(record_id) = ids.project_linked::text
    )
    and exists (
      select 1 from public.project_assignments
      where project_id = ids.project_linked and user_id = ids.client_a
    )
  then
    insert into pg_temp.expected_results values (
      9, '9 null expected with current client', 'PASS',
      'A null expected client was rejected. Client A, the developer, employer, grant, and assignment stayed. This is one session, not a concurrent lock test.'
    );
  else
    insert into pg_temp.expected_results values (
      9, '9 null expected with current client', 'FAIL',
      coalesce(err, 'A null expected client was accepted or changed the linked project.')
    );
  end if;

  err := pg_temp.call_expected(ids.admin_id, ids.project_client_b::text, ids.client_a, ids.client_c);
  perform pg_temp.restore_postgres();
  select projects.client_user_id, projects.developer_user_id, projects.employer_user_id
    into project_row from public.projects where projects.id = ids.project_client_b;
  if err is not null
    and strpos(lower(err), 'client association has changed') > 0
    and project_row.client_user_id = ids.client_b
    and project_row.developer_user_id = ids.developer_d
    and exists (
      select 1 from public.access_grants
      where user_id = ids.client_b and resource = 'projects' and btrim(record_id) = ids.project_client_b::text
    )
    and exists (
      select 1 from public.project_assignments
      where project_id = ids.project_client_b and user_id = ids.client_b
    )
    and not exists (
      select 1 from public.access_grants
      where user_id = ids.client_c and resource = 'projects' and btrim(record_id) = ids.project_client_b::text
    )
  then
    insert into pg_temp.expected_results values (
      10, '10 expected A against locked B', 'PASS',
      'Expected client A was rejected while client B was locked. Grants and membership stayed. This is one session, not a concurrent lock test.'
    );
  else
    insert into pg_temp.expected_results values (
      10, '10 expected A against locked B', 'FAIL',
      coalesce(err, 'The mismatched expected client was accepted or changed client B.')
    );
  end if;

  err := pg_temp.call_expected(ids.admin_id, ids.project_clear::text, ids.client_a, ids.client_c);
  perform pg_temp.restore_postgres();
  select projects.client_user_id, projects.developer_user_id, projects.employer_user_id
    into project_row from public.projects where projects.id = ids.project_clear;
  if err is not null
    and strpos(lower(err), 'client association has changed') > 0
    and project_row.client_user_id is null
    and project_row.developer_user_id = ids.developer_d
    and project_row.employer_user_id = ids.employer_id
    and exists (
      select 1 from public.access_grants
      where user_id = ids.developer_d and resource = 'projects' and btrim(record_id) = ids.project_clear::text
    )
    and not exists (
      select 1 from public.access_grants
      where user_id = ids.client_c and resource = 'projects' and btrim(record_id) = ids.project_clear::text
    )
  then
    insert into pg_temp.expected_results values (
      11, '11 expected client on unlinked project', 'PASS',
      'A non-null expected client was rejected on an unlinked project. The developer grant and columns stayed.'
    );
  else
    insert into pg_temp.expected_results values (
      11, '11 expected client on unlinked project', 'FAIL',
      coalesce(err, 'A non-null expected client was accepted on an unlinked project.')
    );
  end if;

  err := pg_temp.call_expected(ids.admin_id, ids.project_reject::text, ids.client_a, null);
  perform pg_temp.restore_postgres();
  select projects.client_user_id, projects.developer_user_id, projects.employer_user_id
    into project_row from public.projects where projects.id = ids.project_reject;
  select tasks.assignee_user_id into task_assignee from public.tasks where tasks.id = ids.task_reject;
  if err is not null
    and strpos(lower(err), 'a client is required') > 0
    and project_row.client_user_id = ids.client_a
    and project_row.developer_user_id = ids.developer_d
    and project_row.employer_user_id = ids.employer_id
    and task_assignee = ids.client_a
    and exists (
      select 1 from public.access_grants
      where user_id = ids.client_a and resource = 'projects' and btrim(record_id) = ids.project_reject::text
    )
    and exists (
      select 1 from public.project_assignments
      where project_id = ids.project_reject and user_id = ids.client_a
    )
  then
    insert into pg_temp.expected_results values (
      12, '12 null target client', 'PASS',
      'A null new client was rejected. Client, developer, employer, grant, assignment, and task stayed.'
    );
  else
    insert into pg_temp.expected_results values (
      12, '12 null target client', 'FAIL',
      coalesce(err, 'A null new client was accepted or changed the rejection project.')
    );
  end if;

  err := pg_temp.call_expected(ids.admin_id, ids.project_same::text, ids.client_a, ids.client_a);
  perform pg_temp.restore_postgres();
  select projects.client_user_id, projects.developer_user_id, projects.employer_user_id
    into project_row from public.projects where projects.id = ids.project_same;
  select tasks.assignee_user_id into task_assignee from public.tasks where tasks.id = ids.task_same;
  if err is null
    and project_row.client_user_id = ids.client_a
    and project_row.developer_user_id = ids.client_a
    and project_row.employer_user_id = ids.employer_id
    and task_assignee = ids.client_a
    and exists (
      select 1 from public.access_grants
      where user_id = ids.client_a and resource = 'projects' and btrim(record_id) = ids.project_same::text
    )
    and exists (
      select 1 from public.project_assignments
      where project_id = ids.project_same and user_id = ids.client_a
    )
  then
    insert into pg_temp.expected_results values (
      13, '13 same-client request', 'PASS',
      'The same client stayed, including the developer column, grant, assignment, and task.'
    );
  else
    insert into pg_temp.expected_results values (
      13, '13 same-client request', 'FAIL',
      coalesce(err, 'The same-client call removed membership, a task, or the developer column.')
    );
  end if;

  err := pg_temp.call_expected(ids.admin_id, ids.project_move::text, ids.client_a, ids.client_b);
  perform pg_temp.restore_postgres();
  select projects.client_user_id, projects.developer_user_id, projects.employer_user_id
    into project_row from public.projects where projects.id = ids.project_move;
  select tasks.assignee_user_id into task_assignee from public.tasks where tasks.id = ids.task_a;
  select tasks.assignee_user_id into other_task from public.tasks where tasks.id = ids.task_d;
  if err is not null
    and strpos(lower(err), 'client association has changed') > 0
    and project_row.client_user_id = ids.client_b
    and project_row.developer_user_id is null
    and project_row.employer_user_id = ids.employer_id
    and task_assignee = ids.client_a
    and other_task = ids.developer_d
    and exists (
      select 1 from public.access_grants
      where user_id = ids.client_b and resource = 'projects' and btrim(record_id) = ids.project_move::text
    )
    and not exists (
      select 1 from public.access_grants
      where user_id = ids.client_a and resource = 'projects' and btrim(record_id) = ids.project_move::text
    )
  then
    insert into pg_temp.expected_results values (
      14, '14 retry with original expected client', 'PASS',
      'Repeating the call with client A as the expected client was rejected. Client B, the grants, and both tasks stayed.'
    );
  else
    insert into pg_temp.expected_results values (
      14, '14 retry with original expected client', 'FAIL',
      coalesce(err, 'The original expected client was accepted again or the saved reassignment changed.')
    );
  end if;

  err := pg_temp.call_expected(ids.admin_id, ids.project_move::text, ids.client_b, ids.client_b);
  perform pg_temp.restore_postgres();
  select projects.client_user_id, projects.developer_user_id, projects.employer_user_id
    into project_row from public.projects where projects.id = ids.project_move;
  select tasks.assignee_user_id into task_assignee from public.tasks where tasks.id = ids.task_a;
  select tasks.assignee_user_id into other_task from public.tasks where tasks.id = ids.task_d;
  if err is null
    and project_row.client_user_id = ids.client_b
    and project_row.developer_user_id is null
    and project_row.employer_user_id = ids.employer_id
    and task_assignee = ids.client_a
    and other_task = ids.developer_d
    and exists (
      select 1 from public.access_grants
      where user_id = ids.client_b and resource = 'projects' and btrim(record_id) = ids.project_move::text
    )
    and exists (
      select 1 from public.project_assignments
      where project_id = ids.project_move and user_id = ids.developer_d
    )
    and exists (
      select 1 from public.projects
      where id = ids.project_former and client_user_id = ids.client_c
    )
  then
    insert into pg_temp.expected_results values (
      15, '15 retry with saved client', 'PASS',
      'Expected and target client B succeeded. Grants, developer membership, tasks, employer, and the other reassignment stayed.'
    );
  else
    insert into pg_temp.expected_results values (
      15, '15 retry with saved client', 'FAIL',
      coalesce(err, 'The saved-client retry changed a grant, membership, task, employer, or another project.')
    );
  end if;

  err := pg_temp.call_expected(ids.admin_id, ids.project_reject::text, ids.client_a, ids.missing_profile);
  perform pg_temp.restore_postgres();
  select projects.client_user_id, projects.developer_user_id, projects.employer_user_id
    into project_row from public.projects where projects.id = ids.project_reject;
  select tasks.assignee_user_id into task_assignee from public.tasks where tasks.id = ids.task_reject;
  if err is not null
    and strpos(lower(err), 'choose a client account') > 0
    and project_row.client_user_id = ids.client_a
    and project_row.developer_user_id = ids.developer_d
    and project_row.employer_user_id = ids.employer_id
    and task_assignee = ids.client_a
    and exists (
      select 1 from public.access_grants
      where user_id = ids.client_a and resource = 'projects' and btrim(record_id) = ids.project_reject::text
    )
    and exists (
      select 1 from public.project_assignments
      where project_id = ids.project_reject and user_id = ids.client_a
    )
  then
    insert into pg_temp.expected_results values (
      16, '16 nonexistent target profile', 'PASS',
      'A profile that does not exist was rejected. Client, developer, employer, grant, assignment, and task stayed.'
    );
  else
    insert into pg_temp.expected_results values (
      16, '16 nonexistent target profile', 'FAIL',
      coalesce(err, 'A missing profile was accepted or the rejection project changed.')
    );
  end if;

  err_developer := pg_temp.call_expected(ids.admin_id, ids.project_role::text, ids.client_a, ids.developer_d);
  perform pg_temp.restore_postgres();
  err_employer := pg_temp.call_expected(ids.admin_id, ids.project_role::text, ids.client_a, ids.employer_id);
  perform pg_temp.restore_postgres();
  err_inactive := pg_temp.call_expected(ids.admin_id, ids.project_role::text, ids.client_a, ids.client_inactive);
  perform pg_temp.restore_postgres();
  select projects.client_user_id, projects.developer_user_id, projects.employer_user_id
    into project_row from public.projects where projects.id = ids.project_role;
  select tasks.assignee_user_id into task_assignee from public.tasks where tasks.id = ids.task_role;
  if err_developer is not null
    and strpos(lower(err_developer), 'choose a client account') > 0
    and err_employer is not null
    and strpos(lower(err_employer), 'choose a client account') > 0
    and err_inactive is not null
    and strpos(lower(err_inactive), 'choose a client account') > 0
    and project_row.client_user_id = ids.client_a
    and project_row.developer_user_id = ids.developer_d
    and project_row.employer_user_id = ids.employer_id
    and task_assignee = ids.client_a
    and exists (
      select 1 from public.access_grants
      where user_id = ids.client_a and resource = 'projects' and btrim(record_id) = ids.project_role::text
    )
    and exists (
      select 1 from public.project_assignments
      where project_id = ids.project_role and user_id = ids.client_a
    )
  then
    insert into pg_temp.expected_results values (
      17, '17 inactive and non-client targets', 'PASS',
      'Developer, employer, and inactive-client targets were rejected. The role project relationships stayed.'
    );
  else
    insert into pg_temp.expected_results values (
      17, '17 inactive and non-client targets', 'FAIL',
      'developer=' || coalesce(err_developer, 'accepted')
        || '; employer=' || coalesce(err_employer, 'accepted')
        || '; inactive=' || coalesce(err_inactive, 'accepted')
        || '; client=' || coalesce(project_row.client_user_id::text, 'null') || '.'
    );
  end if;

  select candidate::text into free_project_id
  from generate_series(900000000, 900000050) as candidate
  where not exists (select 1 from public.projects where projects.id = candidate)
  limit 1;
  malformed_ok := free_project_id is not null;
  foreach err in array array[
    pg_temp.call_expected(ids.admin_id, 'abc', ids.client_a, ids.client_b),
    pg_temp.call_expected(ids.admin_id, '', ids.client_a, ids.client_b),
    pg_temp.call_expected(ids.admin_id, '01', ids.client_a, ids.client_b),
    pg_temp.call_expected(ids.admin_id, '2147483648', ids.client_a, ids.client_b),
    pg_temp.call_expected(ids.admin_id, null, ids.client_a, ids.client_b),
    pg_temp.call_expected(ids.admin_id, free_project_id, ids.client_a, ids.client_b)
  ]
  loop
    perform pg_temp.restore_postgres();
    if err is null or strpos(lower(err), 'not found') = 0 then
      malformed_ok := false;
    end if;
  end loop;
  perform pg_temp.restore_postgres();
  if malformed_ok
    and exists (
      select 1 from public.projects
      where id = ids.project_reject
        and client_user_id = ids.client_a
        and developer_user_id = ids.developer_d
        and employer_user_id = ids.employer_id
    )
    and exists (
      select 1 from public.tasks
      where id = ids.task_reject and assignee_user_id = ids.client_a
    )
    and exists (
      select 1 from public.project_assignments
      where project_id = ids.project_reject and user_id = ids.client_a
    )
  then
    insert into pg_temp.expected_results values (
      18, '18 malformed and missing project ids', 'PASS',
      'Malformed, null, and one unused project id were rejected. The rejection project stayed unchanged.'
    );
  else
    insert into pg_temp.expected_results values (
      18, '18 malformed and missing project ids', 'FAIL',
      'A malformed or missing project id was accepted or an existing relationship changed.'
    );
  end if;

  err := pg_temp.call_expected_unsigned(ids.project_reject::text, ids.client_a, ids.client_b);
  perform pg_temp.restore_postgres();
  if err is not null
    and strpos(lower(err), 'sign in before reassigning') > 0
    and exists (
      select 1 from public.projects
      where id = ids.project_reject
        and client_user_id = ids.client_a
        and developer_user_id = ids.developer_d
        and employer_user_id = ids.employer_id
    )
    and exists (
      select 1 from public.access_grants
      where user_id = ids.client_a and resource = 'projects' and btrim(record_id) = ids.project_reject::text
    )
  then
    insert into pg_temp.expected_results values (
      19, '19 unsigned request rejected', 'PASS',
      'Authenticated role without a user id was rejected and the rejection project stayed.'
    );
  else
    insert into pg_temp.expected_results values (
      19, '19 unsigned request rejected', 'FAIL',
      coalesce(err, 'The unsigned request was accepted or changed the project.')
    );
  end if;

  err := pg_temp.call_expected(ids.client_b, ids.project_reject::text, ids.client_a, ids.client_c);
  perform pg_temp.restore_postgres();
  if err is not null
    and strpos(lower(err), 'active admin is required') > 0
    and exists (
      select 1 from public.project_assignments
      where project_id = ids.project_reject and user_id = ids.client_a
    )
    and exists (
      select 1 from public.projects
      where id = ids.project_reject and client_user_id = ids.client_a
    )
  then
    insert into pg_temp.expected_results values (
      20, '20 active client rejected', 'PASS',
      'An active client was rejected and the target membership and client stayed.'
    );
  else
    insert into pg_temp.expected_results values (
      20, '20 active client rejected', 'FAIL',
      coalesce(err, 'The client call was accepted or changed the project.')
    );
  end if;

  err := pg_temp.call_expected(ids.developer_d, ids.project_reject::text, ids.client_a, ids.client_c);
  perform pg_temp.restore_postgres();
  if err is not null
    and strpos(lower(err), 'active admin is required') > 0
    and exists (
      select 1 from public.projects
      where id = ids.project_reject
        and client_user_id = ids.client_a
        and developer_user_id = ids.developer_d
    )
  then
    insert into pg_temp.expected_results values (
      21, '21 active developer rejected', 'PASS',
      'An active developer was rejected and the client and developer columns stayed.'
    );
  else
    insert into pg_temp.expected_results values (
      21, '21 active developer rejected', 'FAIL',
      coalesce(err, 'The developer call was accepted or changed the project.')
    );
  end if;

  err := pg_temp.call_expected(ids.inactive_admin_id, ids.project_reject::text, ids.client_a, ids.client_c);
  perform pg_temp.restore_postgres();
  select tasks.assignee_user_id into task_assignee from public.tasks where tasks.id = ids.task_reject;
  if err is not null
    and strpos(lower(err), 'active admin is required') > 0
    and task_assignee = ids.client_a
    and exists (
      select 1 from public.projects
      where id = ids.project_reject and employer_user_id = ids.employer_id and client_user_id = ids.client_a
    )
  then
    insert into pg_temp.expected_results values (
      22, '22 inactive administrator rejected', 'PASS',
      'An inactive administrator was rejected. The client, employer, and task stayed.'
    );
  else
    insert into pg_temp.expected_results values (
      22, '22 inactive administrator rejected', 'FAIL',
      coalesce(err, 'The inactive administrator call was accepted or changed the project.')
    );
  end if;

  select * into seen_after_a from pg_temp.visibility(ids.client_a, ids.project_move);
  perform pg_temp.restore_postgres();
  select * into seen_after_b from pg_temp.visibility(ids.client_b, ids.project_move);
  perform pg_temp.restore_postgres();
  if seen_before_a.err is not null
    or seen_before_b.err is not null
    or seen_before_a.can_read is not true
    or seen_before_a.project_rows <> 1
    or seen_before_b.can_read is true
    or seen_before_b.project_rows <> 0
  then
    insert into pg_temp.expected_results values (
      23, '23 client visibility swap', 'FAIL',
      coalesce(seen_before_a.err, seen_before_b.err, 'Client A could not read the project before reassignment, or client B already could, so the after check is not meaningful.')
    );
  elsif seen_after_a.err is null
    and seen_after_b.err is null
    and seen_after_a.can_read is false
    and seen_after_a.project_rows = 0
    and seen_after_b.can_read is true
    and seen_after_b.project_rows = 1
  then
    insert into pg_temp.expected_results values (
      23, '23 client visibility swap', 'PASS',
      'Client A lost can_read_record and project SELECT. Client B gained both.'
    );
  else
    insert into pg_temp.expected_results values (
      23, '23 client visibility swap', 'FAIL',
      coalesce(seen_after_a.err, seen_after_b.err, 'The previous client can still read the project, or the new client cannot.')
    );
  end if;

  if reassign_oid is null or revoke_oid is null or clear_oid is null then
    insert into pg_temp.expected_results values (
      25, '25 verified definitions unchanged', 'FAIL',
      'A verified function was missing, so its definition could not be compared.'
    );
  elsif pg_get_functiondef(to_regprocedure('public.reassign_project_client(text,uuid)'))
      is distinct from (select definition from pg_temp.expected_definitions where function_name = 'reassign_project_client')
    or pg_get_functiondef(to_regprocedure('public.revoke_project_access(text,uuid,boolean)'))
      is distinct from (select definition from pg_temp.expected_definitions where function_name = 'revoke_project_access')
    or pg_get_functiondef(to_regprocedure('public.clear_project_client(text,uuid)'))
      is distinct from (select definition from pg_temp.expected_definitions where function_name = 'clear_project_client')
  then
    insert into pg_temp.expected_results values (
      25, '25 verified definitions unchanged', 'FAIL',
      'reassign_project_client, revoke_project_access, or clear_project_client changed during this test.'
    );
  else
    insert into pg_temp.expected_results values (
      25, '25 verified definitions unchanged', 'PASS',
      'The captured definitions of the three verified functions are unchanged.'
    );
  end if;

  if (select count(*) from pg_temp.expected_results) <> 25 then
    raise exception 'The test recorded % rows instead of 25. A case was skipped.', (select count(*) from pg_temp.expected_results);
  end if;

  if exists (select 1 from pg_temp.expected_results where result = 'FAIL') then
    raise notice 'ONE OR MORE TESTS FAILED. The next statement rolls every fixture back.';
  else
    raise notice 'ALL TESTS PASSED. The next statement rolls every fixture back.';
  end if;
end
$tests$;

select sort, result, test_id, detail
from pg_temp.expected_results
order by sort;

rollback;
