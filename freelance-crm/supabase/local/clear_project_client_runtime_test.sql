-- Runtime tests for public.clear_project_client(text, uuid).
-- Run this whole script once, as postgres, through one local psql connection.
-- It has no COMMIT. The last statement is ROLLBACK.
-- If the script stops on an error before that line, run rollback; before any
-- other statement in the same session.
-- Cases 12 and 13 check a stale expected client in this session. They do not
-- prove how two sessions interact through the row lock.
-- Do not run it against the hosted project.

begin;

do $precheck$
declare
  function_oid regprocedure;
  body text;
  security_definer boolean;
  search_path_setting text;
  missing_policy text;
begin
  if current_database() is distinct from 'freelance_crm_concurrency_test' then
    raise exception 'Run this script only on freelance_crm_concurrency_test. Current database is %.', current_database();
  end if;

  if current_user is distinct from 'postgres' then
    raise exception 'Run this script as postgres. Current user is %.', current_user;
  end if;

  if to_regprocedure('public.clear_project_client(text)') is not null then
    raise exception 'The one-argument clear_project_client overload is still installed.';
  end if;

  function_oid := to_regprocedure('public.clear_project_client(text,uuid)');
  if function_oid is null then
    raise exception 'public.clear_project_client(text, uuid) is not installed.';
  end if;

  select
    proc.prosecdef,
    pg_get_functiondef(proc.oid),
    (
      select btrim(split_part(config_item, '=', 2))
      from unnest(proc.proconfig) as config_item
      where split_part(config_item, '=', 1) = 'search_path'
      limit 1
    )
    into security_definer, body, search_path_setting
  from pg_proc as proc
  where proc.oid = function_oid;

  if not found or security_definer is null or body is null then
    raise exception 'clear_project_client catalog row could not be read.';
  end if;

  if security_definer is distinct from true then
    raise exception 'clear_project_client must be security definer.';
  end if;

  if btrim(search_path_setting) is distinct from 'pg_catalog, public, pg_temp' then
    raise exception 'clear_project_client search_path must be pg_catalog, public, pg_temp.';
  end if;

  if pg_get_userbyid((select proowner from pg_proc where oid = function_oid)) is distinct from 'postgres' then
    raise exception 'clear_project_client owner must be postgres.';
  end if;

  if not has_function_privilege('authenticated', function_oid, 'EXECUTE')
    or has_function_privilege('anon', function_oid, 'EXECUTE')
    or has_function_privilege('service_role', function_oid, 'EXECUTE')
    or has_function_privilege('public', function_oid, 'EXECUTE')
  then
    raise exception 'clear_project_client execution is not limited to authenticated.';
  end if;

  if strpos(lower(body), 'for update') = 0
    or strpos(lower(body), 'expected_client_id is distinct from previous_client') = 0
    or strpos(lower(body), 'client association has changed') = 0
    or strpos(lower(body), 'previous_role = ''client''') = 0
    or strpos(lower(body), 'client_user_id = null') = 0
    or strpos(lower(body), 'developer_user_id') = 0
    or strpos(lower(body), 'previous_developer is not distinct from previous_client') = 0
  then
    raise exception 'clear_project_client is missing the installed clear behavior.';
  end if;

  if strpos(lower(body), 'employer_user_id') > 0
    or strpos(lower(body), 'assignee_user_id') > 0
  then
    raise exception 'clear_project_client mentions employer_user_id or assignee_user_id.';
  end if;

  if to_regprocedure('public.reassign_project_client(text,uuid)') is null
    or to_regprocedure('public.revoke_project_access(text,uuid,boolean)') is null
  then
    raise exception 'The verified reassignment or revocation function is not installed.';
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
    raise exception 'A table or helper required by this clear-client test is missing.';
  end if;

  select required.policy_name
    into missing_policy
  from (
    values
      ('public', 'projects', 'crm_member_select'),
      ('public', 'tasks', 'tasks_select')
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

drop table if exists pg_temp.clear_results;
drop table if exists pg_temp.clear_ids;
drop table if exists pg_temp.clear_definitions;

create temp table clear_ids (
  admin_id uuid,
  inactive_admin_id uuid,
  client_main uuid,
  client_other uuid,
  developer_other uuid,
  former_client uuid,
  employer_id uuid,
  lead_id integer,
  project_main integer,
  project_other integer,
  project_former integer,
  project_empty integer,
  project_mismatch integer,
  project_reject integer,
  task_client uuid,
  task_other uuid,
  task_former uuid,
  task_other_project uuid,
  task_mismatch uuid
);

create temp table clear_results (
  sort integer primary key,
  test_id text not null,
  result text not null,
  detail text not null
);

create temp table clear_definitions (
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

create or replace function pg_temp.call_clear(
  actor uuid,
  project_id text,
  expected_client uuid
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
    perform public.clear_project_client(project_id, expected_client);
    err := null;
  exception
    when others then
      err := sqlerrm;
  end;

  perform pg_temp.restore_postgres();
  return err;
end;
$function$;

create or replace function pg_temp.call_clear_unsigned(
  project_id text,
  expected_client uuid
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
    perform public.clear_project_client(project_id, expected_client);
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
  project_id integer,
  task_id uuid
)
returns table (
  can_read boolean,
  project_rows integer,
  task_rows integer,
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
  select count(*)::integer into task_rows
  from public.tasks
  where tasks.id = visibility.task_id;

  err := null;
  perform pg_temp.restore_postgres();
  return next;
exception
  when others then
    perform pg_temp.restore_postgres();
    can_read := null;
    project_rows := null;
    task_rows := null;
    err := sqlerrm;
    return next;
end;
$function$;

do $fixtures$
declare
  ids pg_temp.clear_ids%rowtype;
  marker text := 'clear-runtime-' || left(gen_random_uuid()::text, 8);
begin
  perform pg_temp.restore_postgres();
  if current_user is distinct from 'postgres' or auth.uid() is not null then
    raise exception 'Fixture setup must run as postgres with no user id. current_user=%, auth.uid()=%', current_user, auth.uid();
  end if;
  perform set_config('search_path', 'pg_temp, public', true);

  if to_regclass('pg_temp.clear_ids') is null
    or to_regclass('pg_temp.clear_results') is null
    or to_regclass('pg_temp.clear_definitions') is null
  then
    raise exception 'The pg_temp fixture tables are not visible. Run this whole script as one execution, from begin through rollback.';
  end if;

  ids.admin_id := gen_random_uuid();
  ids.inactive_admin_id := gen_random_uuid();
  ids.client_main := gen_random_uuid();
  ids.client_other := gen_random_uuid();
  ids.developer_other := gen_random_uuid();
  ids.former_client := gen_random_uuid();
  ids.employer_id := gen_random_uuid();

  insert into auth.users (
    instance_id,
    id,
    aud,
    role,
    email,
    encrypted_password,
    email_confirmed_at,
    raw_app_meta_data,
    raw_user_meta_data,
    created_at,
    updated_at,
    confirmation_token,
    email_change,
    email_change_token_new,
    recovery_token
  )
  select
    '00000000-0000-0000-0000-000000000000'::uuid,
    person.id,
    'authenticated',
    'authenticated',
    marker || '-' || person.label || '@example.invalid',
    'synthetic-clear-runtime-not-a-credential',
    timezone('utc', now()),
    '{"provider":"email","providers":["email"]}'::jsonb,
    '{}'::jsonb,
    timezone('utc', now()),
    timezone('utc', now()),
    '',
    '',
    '',
    ''
  from (
    values
      (ids.admin_id, 'admin'),
      (ids.inactive_admin_id, 'inactive-admin'),
      (ids.client_main, 'client-main'),
      (ids.client_other, 'client-other'),
      (ids.developer_other, 'developer-other'),
      (ids.former_client, 'former-client'),
      (ids.employer_id, 'employer')
  ) as person(id, label);

  insert into public.profiles (id, email, full_name, role, status)
  select
    users.id,
    users.email,
    'Clear runtime ' || users.email,
    case users.id
      when ids.admin_id then 'admin'
      when ids.inactive_admin_id then 'admin'
      when ids.developer_other then 'developer'
      when ids.employer_id then 'employer'
      else 'client'
    end,
    case when users.id = ids.inactive_admin_id then 'inactive' else 'active' end
  from auth.users as users
  where users.id in (
    ids.admin_id,
    ids.inactive_admin_id,
    ids.client_main,
    ids.client_other,
    ids.developer_other,
    ids.former_client,
    ids.employer_id
  )
  on conflict (id) do update
  set
    email = excluded.email,
    full_name = excluded.full_name,
    role = excluded.role,
    status = excluded.status;

  insert into public.clients (user_id, company_name)
  values
    (ids.client_main, marker || ' main'),
    (ids.client_other, marker || ' other'),
    (ids.former_client, marker || ' former');

  insert into public.employees (user_id, employee_code)
  values (ids.developer_other, 'CLO-' || left(replace(ids.developer_other::text, '-', ''), 8));

  insert into public.employers (user_id, company_name)
  values (ids.employer_id, marker || ' employer');

  insert into public.leads (name, status)
  values (marker || ' lead', 'new')
  returning leads.id into ids.lead_id;

  -- The former client is still an active client. The other developer column
  -- stays so the membership assertion can tell the two relationships apart.
  insert into public.projects (
    lead_id, name, budget, status, client_user_id, employer_user_id, developer_user_id
  )
  values (
    ids.lead_id, marker || ' former', 1, 'pending',
    ids.former_client, ids.employer_id, ids.developer_other
  )
  returning projects.id into ids.project_former;

  insert into public.access_grants (user_id, resource, record_id)
  values
    (ids.former_client, 'projects', ids.project_former::text),
    (ids.developer_other, 'projects', ids.project_former::text);

  insert into public.project_assignments (project_id, user_id)
  values (ids.project_former, ids.former_client);

  insert into public.tasks (title, project_id, assignee_user_id)
  values (marker || ' former task', ids.project_former, ids.former_client)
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
  values (ids.former_client, 'CLF-' || left(replace(ids.former_client::text, '-', ''), 8));

  if not exists (
    select 1
    from public.projects
    where projects.id = ids.project_former
      and projects.client_user_id = ids.former_client
      and projects.developer_user_id = ids.developer_other
  ) or not exists (
    select 1
    from public.profiles
    where profiles.id = ids.former_client
      and profiles.role = 'developer'
      and profiles.status = 'active'
  ) then
    raise exception 'The former client did not remain the historical project client after becoming an active developer.';
  end if;

  insert into public.projects (
    lead_id, name, budget, status, client_user_id, employer_user_id, developer_user_id
  )
  values (
    ids.lead_id, marker || ' main', 1, 'pending',
    ids.client_main, ids.employer_id, ids.client_main
  )
  returning projects.id into ids.project_main;

  insert into public.projects (
    lead_id, name, budget, status, client_user_id, employer_user_id, developer_user_id
  )
  values (
    ids.lead_id, marker || ' other', 1, 'pending',
    ids.client_main, ids.employer_id, ids.developer_other
  )
  returning projects.id into ids.project_other;

  insert into public.projects (
    lead_id, name, budget, status, client_user_id, employer_user_id, developer_user_id
  )
  values (
    ids.lead_id, marker || ' empty', 1, 'pending',
    null, ids.employer_id, ids.developer_other
  )
  returning projects.id into ids.project_empty;

  insert into public.projects (
    lead_id, name, budget, status, client_user_id, employer_user_id, developer_user_id
  )
  values (
    ids.lead_id, marker || ' mismatch', 1, 'pending',
    ids.client_other, ids.employer_id, ids.developer_other
  )
  returning projects.id into ids.project_mismatch;

  insert into public.projects (
    lead_id, name, budget, status, client_user_id, employer_user_id, developer_user_id
  )
  values (
    ids.lead_id, marker || ' reject', 1, 'pending',
    ids.client_main, ids.employer_id, ids.developer_other
  )
  returning projects.id into ids.project_reject;

  insert into public.access_grants (user_id, resource, record_id)
  values
    (ids.client_main, 'projects', ids.project_main::text),
    (ids.developer_other, 'projects', ids.project_main::text),
    (ids.client_main, 'projects', ids.project_other::text),
    (ids.developer_other, 'projects', ids.project_other::text),
    (ids.developer_other, 'projects', ids.project_empty::text),
    (ids.client_other, 'projects', ids.project_mismatch::text),
    (ids.developer_other, 'projects', ids.project_mismatch::text),
    (ids.client_main, 'projects', ids.project_reject::text),
    (ids.developer_other, 'projects', ids.project_reject::text);

  insert into public.project_assignments (project_id, user_id)
  values
    (ids.project_main, ids.client_main),
    (ids.project_main, ids.developer_other),
    (ids.project_other, ids.developer_other),
    (ids.project_empty, ids.developer_other),
    (ids.project_mismatch, ids.client_other),
    (ids.project_reject, ids.client_main);

  insert into public.tasks (title, project_id, assignee_user_id)
  values (marker || ' client task', ids.project_main, ids.client_main)
  returning tasks.id into ids.task_client;
  insert into public.tasks (title, project_id, assignee_user_id)
  values (marker || ' other task', ids.project_main, ids.developer_other)
  returning tasks.id into ids.task_other;
  insert into public.tasks (title, project_id, assignee_user_id)
  values (marker || ' other project task', ids.project_other, ids.developer_other)
  returning tasks.id into ids.task_other_project;
  insert into public.tasks (title, project_id, assignee_user_id)
  values (marker || ' mismatch task', ids.project_mismatch, ids.client_other)
  returning tasks.id into ids.task_mismatch;

  insert into pg_temp.clear_ids
  select (ids).*;
end
$fixtures$;

do $tests$
declare
  ids pg_temp.clear_ids%rowtype;
  err text;
  seen record;
  before_client record;
  before_former record;
  after_client record;
  after_former record;
  after_role record;
  project_row record;
  task_assignee uuid;
  former_task uuid;
  mismatch_task uuid;
  conversion_err text;
  access_path text;
  policy_expr text;
  reassign_oid regprocedure;
  revoke_oid regprocedure;
  function_oid regprocedure;
  authenticated_execute boolean;
  anon_execute boolean;
  service_execute boolean;
  public_execute boolean;
  malformed_ok boolean;
  free_project_id text;
begin
  perform pg_temp.restore_postgres();
  perform set_config('search_path', 'pg_temp, public', true);

  select * into ids from pg_temp.clear_ids;
  if not found then
    raise exception 'The fixture row was not written to pg_temp.clear_ids.';
  end if;

  reassign_oid := to_regprocedure('public.reassign_project_client(text,uuid)');
  revoke_oid := to_regprocedure('public.revoke_project_access(text,uuid,boolean)');
  if reassign_oid is not null then
    insert into pg_temp.clear_definitions
    values ('reassign_project_client', pg_get_functiondef(reassign_oid));
  end if;
  if revoke_oid is not null then
    insert into pg_temp.clear_definitions
    values ('revoke_project_access', pg_get_functiondef(revoke_oid));
  end if;

  function_oid := to_regprocedure('public.clear_project_client(text,uuid)');
  authenticated_execute := has_function_privilege('authenticated', function_oid, 'EXECUTE');
  anon_execute := has_function_privilege('anon', function_oid, 'EXECUTE');
  service_execute := has_function_privilege('service_role', function_oid, 'EXECUTE');
  public_execute := has_function_privilege('public', function_oid, 'EXECUTE');
  if authenticated_execute
    and not anon_execute
    and not service_execute
    and not public_execute
  then
    insert into pg_temp.clear_results values (
      21, '21 execution privileges', 'PASS',
      'authenticated can execute clear_project_client(text, uuid). anon, service_role, and public cannot.'
    );
  else
    insert into pg_temp.clear_results values (
      21, '21 execution privileges', 'FAIL',
      'Privilege result authenticated=' || authenticated_execute::text
        || ', anon=' || anon_execute::text
        || ', service_role=' || service_execute::text
        || ', public=' || public_execute::text || '.'
    );
  end if;

  select * into before_client
  from pg_temp.visibility(ids.client_main, ids.project_main, ids.task_client);
  perform pg_temp.restore_postgres();
  select * into before_former
  from pg_temp.visibility(ids.former_client, ids.project_former, ids.task_former);
  perform pg_temp.restore_postgres();

  err := pg_temp.call_clear(ids.admin_id, ids.project_main::text, ids.client_main);
  perform pg_temp.restore_postgres();
  select projects.client_user_id, projects.developer_user_id, projects.employer_user_id
    into project_row
  from public.projects
  where projects.id = ids.project_main;
  select tasks.assignee_user_id into task_assignee
  from public.tasks
  where tasks.id = ids.task_client;
  select tasks.assignee_user_id into former_task
  from public.tasks
  where tasks.id = ids.task_other;

  if err is null
    and project_row.client_user_id is null
    and not exists (
      select 1 from public.access_grants
      where user_id = ids.client_main
        and resource = 'projects'
        and btrim(record_id) = ids.project_main::text
    )
    and not exists (
      select 1 from public.project_assignments
      where project_id = ids.project_main
        and user_id = ids.client_main
    )
  then
    insert into pg_temp.clear_results values (
      1, '1 current client removal', 'PASS',
      'The client grant, client assignment, and client_user_id were removed.'
    );
  else
    insert into pg_temp.clear_results values (
      1, '1 current client removal', 'FAIL',
      coalesce(err, 'The client grant, assignment, or client_user_id remained.')
    );
  end if;

  if err is null and project_row.developer_user_id is null then
    insert into pg_temp.clear_results values (
      2, '2 conflicting developer column', 'PASS',
      'developer_user_id matched the removed client and is now null.'
    );
  else
    insert into pg_temp.clear_results values (
      2, '2 conflicting developer column', 'FAIL',
      coalesce(err, 'developer_user_id was not cleared.')
    );
  end if;

  if exists (
      select 1 from public.access_grants
      where user_id = ids.developer_other
        and resource = 'projects'
        and btrim(record_id) = ids.project_main::text
    )
    and exists (
      select 1 from public.project_assignments
      where project_id = ids.project_main
        and user_id = ids.developer_other
    )
    and former_task = ids.developer_other
    and exists (
      select 1 from public.projects
      where id = ids.project_other
        and developer_user_id = ids.developer_other
    )
  then
    insert into pg_temp.clear_results values (
      3, '3 unrelated developer preserved', 'PASS',
      'The other developer kept the grant, assignment, and task on the cleared project, and developer_user_id on the other project.'
    );
  else
    insert into pg_temp.clear_results values (
      3, '3 unrelated developer preserved', 'FAIL',
      'Clearing the client changed the unrelated developer grant, assignment, task, or column.'
    );
  end if;

  if task_assignee = ids.client_main and former_task = ids.developer_other then
    insert into pg_temp.clear_results values (
      5, '5 task assignees preserved', 'PASS',
      'The removed client and the unrelated developer remain the assignees of their tasks.'
    );
  else
    insert into pg_temp.clear_results values (
      5, '5 task assignees preserved', 'FAIL',
      'A task assignee changed during client removal.'
    );
  end if;

  if project_row.employer_user_id = ids.employer_id then
    insert into pg_temp.clear_results values (
      6, '6 employer association preserved', 'PASS',
      'employer_user_id stayed on the cleared project.'
    );
  else
    insert into pg_temp.clear_results values (
      6, '6 employer association preserved', 'FAIL',
      'employer_user_id changed during client removal.'
    );
  end if;

  if exists (
      select 1 from public.projects
      where id = ids.project_other
        and client_user_id = ids.client_main
        and developer_user_id = ids.developer_other
        and employer_user_id = ids.employer_id
    )
    and exists (
      select 1 from public.access_grants
      where user_id = ids.client_main
        and resource = 'projects'
        and btrim(record_id) = ids.project_other::text
    )
    and exists (
      select 1 from public.access_grants
      where user_id = ids.developer_other
        and resource = 'projects'
        and btrim(record_id) = ids.project_other::text
    )
    and exists (
      select 1 from public.tasks
      where id = ids.task_other_project
        and assignee_user_id = ids.developer_other
    )
  then
    insert into pg_temp.clear_results values (
      7, '7 unrelated project preserved', 'PASS',
      'The other project, its client, developer column, grants, and task stayed unchanged.'
    );
  else
    insert into pg_temp.clear_results values (
      7, '7 unrelated project preserved', 'FAIL',
      'Clearing one project changed another project or its grants.'
    );
  end if;

  if exists (
      select 1 from public.profiles
      where id = ids.client_main
        and role = 'client'
        and status = 'active'
    )
    and exists (
      select 1 from auth.users
      where id = ids.client_main
        and email_confirmed_at is not null
    )
    and exists (
      select 1 from public.clients
      where user_id = ids.client_main
    )
  then
    insert into pg_temp.clear_results values (
      8, '8 account profile and client record', 'PASS',
      'The removed client still has an Auth user, an active client profile, and a client record.'
    );
  else
    insert into pg_temp.clear_results values (
      8, '8 account profile and client record', 'FAIL',
      'Client removal changed the Auth user, profile, or client record.'
    );
  end if;

  err := pg_temp.call_clear(ids.admin_id, ids.project_former::text, ids.former_client);
  perform pg_temp.restore_postgres();
  select projects.client_user_id, projects.developer_user_id, projects.employer_user_id
    into project_row
  from public.projects
  where projects.id = ids.project_former;
  select tasks.assignee_user_id into task_assignee
  from public.tasks
  where tasks.id = ids.task_former;
  if err is null
    and project_row.client_user_id is null
    and project_row.developer_user_id = ids.developer_other
    and project_row.employer_user_id = ids.employer_id
    and task_assignee = ids.former_client
    and not exists (
      select 1 from public.access_grants
      where user_id = ids.former_client
        and resource = 'projects'
        and btrim(record_id) = ids.project_former::text
    )
    and exists (
      select 1 from public.project_assignments
      where project_id = ids.project_former
        and user_id = ids.former_client
    )
    and exists (
      select 1 from public.access_grants
      where user_id = ids.developer_other
        and resource = 'projects'
        and btrim(record_id) = ids.project_former::text
    )
  then
    insert into pg_temp.clear_results values (
      4, '4 former client developer membership', 'PASS',
      'The former client lost the grant and client column, kept the assignment and task, and the other developer column stayed.'
    );
  else
    insert into pg_temp.clear_results values (
      4, '4 former client developer membership', 'FAIL',
      coalesce(err, 'Former-client cleanup changed membership, the task, or the unrelated developer.')
    );
  end if;

  select * into after_former
  from pg_temp.visibility(ids.former_client, ids.project_former, ids.task_former);
  perform pg_temp.restore_postgres();
  if before_former.err is not null
    or before_former.can_read is not true
    or before_former.project_rows <> 1
  then
    insert into pg_temp.clear_results values (
      20, '20 former developer visibility', 'FAIL',
      coalesce(before_former.err, 'The former client could not read the project before removal, so the membership check is not meaningful.')
    );
  elsif after_former.err is null
    and after_former.can_read is true
    and after_former.project_rows = 1
    and exists (
      select 1 from public.project_assignments
      where project_id = ids.project_former
        and user_id = ids.former_client
    )
  then
    insert into pg_temp.clear_results values (
      20, '20 former developer visibility', 'PASS',
      'The former client can still read the project through the retained membership.'
    );
  else
    insert into pg_temp.clear_results values (
      20, '20 former developer visibility', 'FAIL',
      coalesce(after_former.err, 'The former client lost project visibility or no longer has the membership.')
    );
  end if;

  err := pg_temp.call_clear(ids.admin_id, ids.project_main::text, ids.client_main);
  perform pg_temp.restore_postgres();
  select tasks.assignee_user_id into task_assignee
  from public.tasks
  where tasks.id = ids.task_client;
  select tasks.assignee_user_id into former_task
  from public.tasks
  where tasks.id = ids.task_other;
  if err is null
    and task_assignee = ids.client_main
    and former_task = ids.developer_other
    and exists (
      select 1 from public.projects
      where id = ids.project_main
        and client_user_id is null
        and employer_user_id = ids.employer_id
    )
    and exists (
      select 1 from public.project_assignments
      where project_id = ids.project_main
        and user_id = ids.developer_other
    )
    and exists (
      select 1 from public.projects
      where id = ids.project_other
        and client_user_id = ids.client_main
    )
  then
    insert into pg_temp.clear_results values (
      9, '9 repeated removal', 'PASS',
      'The second call succeeded and left the tasks, unrelated developer, employer, and other project unchanged.'
    );
  else
    insert into pg_temp.clear_results values (
      9, '9 repeated removal', 'FAIL',
      coalesce(err, 'Repeating the clear changed a task, developer, employer, or unrelated project.')
    );
  end if;

  err := pg_temp.call_clear(ids.admin_id, ids.project_empty::text, null);
  perform pg_temp.restore_postgres();
  if err is null
    and exists (
      select 1 from public.projects
      where id = ids.project_empty
        and client_user_id is null
        and developer_user_id = ids.developer_other
        and employer_user_id = ids.employer_id
    )
    and exists (
      select 1 from public.access_grants
      where user_id = ids.developer_other
        and resource = 'projects'
        and btrim(record_id) = ids.project_empty::text
    )
    and exists (
      select 1 from public.project_assignments
      where project_id = ids.project_empty
        and user_id = ids.developer_other
    )
  then
    insert into pg_temp.clear_results values (
      10, '10 null expected on empty project', 'PASS',
      'A null expected client returned without changing the empty project, its developer, grant, or assignment.'
    );
  else
    insert into pg_temp.clear_results values (
      10, '10 null expected on empty project', 'FAIL',
      coalesce(err, 'A null expected client changed a project that already had no client.')
    );
  end if;

  err := pg_temp.call_clear(ids.admin_id, ids.project_empty::text, ids.client_main);
  perform pg_temp.restore_postgres();
  if err is null
    and exists (
      select 1 from public.projects
      where id = ids.project_empty
        and client_user_id is null
        and developer_user_id = ids.developer_other
        and employer_user_id = ids.employer_id
    )
    and exists (
      select 1 from public.access_grants
      where user_id = ids.developer_other
        and resource = 'projects'
        and btrim(record_id) = ids.project_empty::text
    )
  then
    insert into pg_temp.clear_results values (
      11, '11 stale expected on empty project', 'PASS',
      'A stale expected client returned without writing because the locked client was already null. This is one session, not a concurrent lock test.'
    );
  else
    insert into pg_temp.clear_results values (
      11, '11 stale expected on empty project', 'FAIL',
      coalesce(err, 'A stale expected client changed a project that already had no client.')
    );
  end if;

  err := pg_temp.call_clear(ids.admin_id, ids.project_mismatch::text, ids.client_main);
  perform pg_temp.restore_postgres();
  select projects.client_user_id, projects.developer_user_id, projects.employer_user_id
    into project_row
  from public.projects
  where projects.id = ids.project_mismatch;
  select tasks.assignee_user_id into mismatch_task
  from public.tasks
  where tasks.id = ids.task_mismatch;
  if err is not null
    and strpos(lower(err), 'client association has changed') > 0
    and project_row.client_user_id = ids.client_other
    and project_row.developer_user_id = ids.developer_other
    and project_row.employer_user_id = ids.employer_id
    and mismatch_task = ids.client_other
    and exists (
      select 1 from public.access_grants
      where user_id = ids.client_other
        and resource = 'projects'
        and btrim(record_id) = ids.project_mismatch::text
    )
    and exists (
      select 1 from public.project_assignments
      where project_id = ids.project_mismatch
        and user_id = ids.client_other
    )
  then
    insert into pg_temp.clear_results values (
      12, '12 mismatched expected client', 'PASS',
      'A different expected client was rejected and the grant, assignment, columns, and task stayed. This is one session, not a concurrent lock test.'
    );
  else
    insert into pg_temp.clear_results values (
      12, '12 mismatched expected client', 'FAIL',
      coalesce(err, 'The mismatched call was accepted or changed the project.')
    );
  end if;

  err := pg_temp.call_clear(ids.admin_id, ids.project_mismatch::text, null);
  perform pg_temp.restore_postgres();
  select projects.client_user_id, projects.developer_user_id, projects.employer_user_id
    into project_row
  from public.projects
  where projects.id = ids.project_mismatch;
  if err is not null
    and strpos(lower(err), 'client association has changed') > 0
    and project_row.client_user_id = ids.client_other
    and project_row.developer_user_id = ids.developer_other
    and project_row.employer_user_id = ids.employer_id
    and exists (
      select 1 from public.project_assignments
      where project_id = ids.project_mismatch
        and user_id = ids.client_other
    )
  then
    insert into pg_temp.clear_results values (
      13, '13 null expected with current client', 'PASS',
      'A null expected client was rejected while a client was still associated. No row changed.'
    );
  else
    insert into pg_temp.clear_results values (
      13, '13 null expected with current client', 'FAIL',
      coalesce(err, 'A null expected client was accepted or changed the current client.')
    );
  end if;

  err := pg_temp.call_clear_unsigned(ids.project_reject::text, ids.client_main);
  perform pg_temp.restore_postgres();
  select projects.client_user_id, projects.developer_user_id, projects.employer_user_id
    into project_row
  from public.projects
  where projects.id = ids.project_reject;
  if err is not null
    and strpos(lower(err), 'sign in before clearing') > 0
    and project_row.client_user_id = ids.client_main
    and project_row.developer_user_id = ids.developer_other
    and project_row.employer_user_id = ids.employer_id
    and exists (
      select 1 from public.access_grants
      where user_id = ids.client_main
        and resource = 'projects'
        and btrim(record_id) = ids.project_reject::text
    )
  then
    insert into pg_temp.clear_results values (
      14, '14 unsigned request rejected', 'PASS',
      'Authenticated role without a user id was rejected and the project stayed unchanged.'
    );
  else
    insert into pg_temp.clear_results values (
      14, '14 unsigned request rejected', 'FAIL',
      coalesce(err, 'The unsigned request was accepted or changed the project.')
    );
  end if;

  err := pg_temp.call_clear(ids.client_other, ids.project_reject::text, ids.client_main);
  perform pg_temp.restore_postgres();
  if err is not null
    and strpos(lower(err), 'active admin is required') > 0
    and exists (
      select 1 from public.project_assignments
      where project_id = ids.project_reject
        and user_id = ids.client_main
    )
  then
    insert into pg_temp.clear_results values (
      15, '15 active client rejected', 'PASS',
      'An active client was rejected and the target membership stayed.'
    );
  else
    insert into pg_temp.clear_results values (
      15, '15 active client rejected', 'FAIL',
      coalesce(err, 'The client call was accepted or removed membership.')
    );
  end if;

  err := pg_temp.call_clear(ids.developer_other, ids.project_reject::text, ids.client_main);
  perform pg_temp.restore_postgres();
  if err is not null
    and strpos(lower(err), 'active admin is required') > 0
    and exists (
      select 1 from public.projects
      where id = ids.project_reject
        and client_user_id = ids.client_main
        and developer_user_id = ids.developer_other
    )
  then
    insert into pg_temp.clear_results values (
      16, '16 active developer rejected', 'PASS',
      'An active developer was rejected and the client and developer columns stayed.'
    );
  else
    insert into pg_temp.clear_results values (
      16, '16 active developer rejected', 'FAIL',
      coalesce(err, 'The developer call was accepted or changed the project.')
    );
  end if;

  err := pg_temp.call_clear(ids.inactive_admin_id, ids.project_reject::text, ids.client_main);
  perform pg_temp.restore_postgres();
  if err is not null
    and strpos(lower(err), 'active admin is required') > 0
    and exists (
      select 1 from public.access_grants
      where user_id = ids.client_main
        and resource = 'projects'
        and btrim(record_id) = ids.project_reject::text
    )
    and exists (
      select 1 from public.projects
      where id = ids.project_reject
        and employer_user_id = ids.employer_id
    )
  then
    insert into pg_temp.clear_results values (
      17, '17 inactive administrator rejected', 'PASS',
      'An inactive administrator was rejected and the grant and employer stayed.'
    );
  else
    insert into pg_temp.clear_results values (
      17, '17 inactive administrator rejected', 'FAIL',
      coalesce(err, 'The inactive administrator call was accepted or changed the project.')
    );
  end if;

  select candidate::text
    into free_project_id
  from generate_series(900000000, 900000050) as candidate
  where not exists (
    select 1 from public.projects
    where projects.id = candidate
  )
  limit 1;
  malformed_ok := free_project_id is not null;
  foreach err in array array[
    pg_temp.call_clear(ids.admin_id, 'abc', ids.client_main),
    pg_temp.call_clear(ids.admin_id, '', ids.client_main),
    pg_temp.call_clear(ids.admin_id, '01', ids.client_main),
    pg_temp.call_clear(ids.admin_id, '2147483648', ids.client_main),
    pg_temp.call_clear(ids.admin_id, null, ids.client_main),
    pg_temp.call_clear(ids.admin_id, free_project_id, ids.client_main)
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
        and client_user_id = ids.client_main
        and developer_user_id = ids.developer_other
        and employer_user_id = ids.employer_id
    )
    and exists (
      select 1 from public.tasks
      where id = ids.task_mismatch
        and assignee_user_id = ids.client_other
    )
  then
    insert into pg_temp.clear_results values (
      18, '18 malformed and missing project ids', 'PASS',
      'Malformed ids and one unused project id were rejected. The rejection project and mismatch task stayed unchanged.'
    );
  else
    insert into pg_temp.clear_results values (
      18, '18 malformed and missing project ids', 'FAIL',
      'A malformed or missing project id was accepted or an existing row changed.'
    );
  end if;

  select * into after_client
  from pg_temp.visibility(ids.client_main, ids.project_main, ids.task_client);
  perform pg_temp.restore_postgres();
  if before_client.err is not null
    or before_client.can_read is not true
    or before_client.project_rows <> 1
  then
    insert into pg_temp.clear_results values (
      19, '19 removed client project visibility', 'FAIL',
      coalesce(before_client.err, 'The client could not read the project before removal, so the after check is not meaningful.')
    );
  elsif after_client.err is null
    and after_client.can_read is false
    and after_client.project_rows = 0
  then
    insert into pg_temp.clear_results values (
      19, '19 removed client project visibility', 'PASS',
      'After removal, can_read_record is false and the project SELECT returns no row.'
    );
  else
    insert into pg_temp.clear_results values (
      19, '19 removed client project visibility', 'FAIL',
      coalesce(after_client.err, 'The removed client can still read the project.')
    );
  end if;

  conversion_err := null;
  perform pg_temp.restore_postgres();
  begin
    delete from public.clients
    where clients.user_id = ids.client_main;
    update public.profiles
    set role = 'developer'
    where profiles.id = ids.client_main;
    insert into public.employees (user_id, employee_code)
    values (ids.client_main, 'CLD-' || left(replace(ids.client_main::text, '-', ''), 8));
  exception
    when others then
      conversion_err := sqlerrm;
  end;

  select tasks.assignee_user_id into task_assignee
  from public.tasks
  where tasks.id = ids.task_client;
  select * into after_role
  from pg_temp.visibility(ids.client_main, ids.project_main, ids.task_client);
  perform pg_temp.restore_postgres();

  access_path := '';
  if exists (
    select 1 from public.access_grants
    where user_id = ids.client_main
      and resource = 'projects'
      and btrim(record_id) = ids.project_main::text
  ) then
    access_path := access_path || ' access_grants';
  end if;
  if exists (
    select 1 from public.project_assignments
    where project_id = ids.project_main
      and user_id = ids.client_main
  ) then
    access_path := access_path || ' project_assignments';
  end if;
  if exists (
    select 1 from public.projects
    where id = ids.project_main
      and client_user_id = ids.client_main
  ) then
    access_path := access_path || ' client_user_id';
  end if;
  if exists (
    select 1 from public.projects
    where id = ids.project_main
      and developer_user_id = ids.client_main
  ) then
    access_path := access_path || ' developer_user_id';
  end if;
  if after_role.can_read is true then
    access_path := access_path || ' can_read_record';
  end if;
  if after_role.project_rows > 0 then
    access_path := access_path || ' projects SELECT';
  end if;
  if after_role.task_rows > 0 then
    access_path := access_path || ' tasks_select';
    select pg_catalog.pg_get_expr(policy_row.polqual, policy_row.polrelid)
      into policy_expr
    from pg_catalog.pg_policy as policy_row
    where policy_row.polrelid = 'public.tasks'::regclass
      and policy_row.polname = 'tasks_select';
  end if;

  if conversion_err is not null then
    insert into pg_temp.clear_results values (
      23, '23 role change without new project access', 'FAIL',
      'The removed client could not be changed to a developer for the visibility check: ' || conversion_err
    );
  elsif task_assignee is distinct from ids.client_main then
    insert into pg_temp.clear_results values (
      23, '23 role change without new project access', 'FAIL',
      'The task assignee was not retained, so the role change cannot show whether an assignee alone restores access.'
    );
  elsif after_role.err is not null then
    insert into pg_temp.clear_results values (
      23, '23 role change without new project access', 'FAIL',
      after_role.err
    );
  elsif after_role.can_read is true
    or after_role.project_rows > 0
    or after_role.task_rows > 0
  then
    insert into pg_temp.clear_results values (
      23, '23 role change without new project access', 'FAIL',
      'Visibility returned after the role change. Access path:' || coalesce(nullif(access_path, ''), ' none identified')
        || '. tasks_select=' || coalesce(policy_expr, 'not read') || '.'
    );
  elsif not exists (
    select 1 from public.profiles
    where id = ids.client_main
      and role = 'developer'
      and status = 'active'
  ) then
    insert into pg_temp.clear_results values (
      23, '23 role change without new project access', 'FAIL',
      'The profile was not an active developer after the role change, so the visibility result is not meaningful.'
    );
  else
    insert into pg_temp.clear_results values (
      23, '23 role change without new project access', 'PASS',
      'The retained task assignee did not restore can_read_record, project SELECT, or task SELECT after the user became a developer. No grant, membership, or developer column was added.'
    );
  end if;

  if reassign_oid is null or revoke_oid is null then
    insert into pg_temp.clear_results values (
      22, '22 verified definitions unchanged', 'FAIL',
      'A verified function was missing, so its definition could not be compared.'
    );
  elsif pg_get_functiondef(to_regprocedure('public.reassign_project_client(text,uuid)'))
      is distinct from (
        select definition from pg_temp.clear_definitions where function_name = 'reassign_project_client'
      )
    or pg_get_functiondef(to_regprocedure('public.revoke_project_access(text,uuid,boolean)'))
      is distinct from (
        select definition from pg_temp.clear_definitions where function_name = 'revoke_project_access'
      )
  then
    insert into pg_temp.clear_results values (
      22, '22 verified definitions unchanged', 'FAIL',
      'reassign_project_client or revoke_project_access changed during this test.'
    );
  else
    insert into pg_temp.clear_results values (
      22, '22 verified definitions unchanged', 'PASS',
      'The captured definitions of reassign_project_client and revoke_project_access are unchanged.'
    );
  end if;

  if (select count(*) from pg_temp.clear_results) <> 23 then
    raise exception 'The test recorded % rows instead of 23. A case was skipped.', (select count(*) from pg_temp.clear_results);
  end if;

  if exists (select 1 from pg_temp.clear_results where result = 'FAIL') then
    raise notice 'ONE OR MORE TESTS FAILED. The next statement rolls every fixture back.';
  else
    raise notice 'ALL TESTS PASSED. The next statement rolls every fixture back.';
  end if;
end
$tests$;

select sort, result, test_id, detail
from pg_temp.clear_results
order by sort;

rollback;
