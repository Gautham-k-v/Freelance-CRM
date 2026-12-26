-- Runtime tests for the installed project-client eligibility concurrency correction.
-- Run this whole script once, as postgres, on freelance_crm_concurrency_test.
-- It has no COMMIT. The last statement is ROLLBACK.
-- Fixture writes run as postgres with cleared JWT claims.
-- Authenticated operations set the three JWT claim settings, then SET LOCAL ROLE authenticated.
-- Historical pending, rejected, and pending-verification current-client fixtures
-- are created by a valid active assignment, then a postgres status write with
-- auth.uid() null. Authenticated status transitions cannot reach those statuses
-- after assignment. Production triggers stay enabled.
-- This suite does not prove two concurrent transactions.
-- Do not run it against the working postgres database or a hosted project.

begin;

do $precheck$
begin
  if current_database() is distinct from 'freelance_crm_concurrency_test' then
    raise exception 'Run this script only on freelance_crm_concurrency_test. Current database is %.', current_database();
  end if;

  if current_user is distinct from 'postgres' then
    raise exception 'Run this script as postgres. Current user is %.', current_user;
  end if;

  if to_regprocedure('public.projects_guard_client_eligibility()') is null
    or to_regprocedure('public.reassign_project_client(text,uuid)') is null
    or to_regprocedure('public.clear_project_client(text,uuid)') is null
    or to_regprocedure('public.reassign_project_client_expected(text,uuid,uuid)') is null
    or to_regprocedure('public.revoke_project_access(text,uuid,boolean)') is null
    or to_regprocedure('public.can_read_record(text,text)') is null
    or to_regprocedure('public.create_project_atomic(text,integer,numeric,text,text,date,date,text,uuid,uuid)') is null
  then
    raise exception 'A required eligibility or relationship function is missing.';
  end if;
end
$precheck$;

drop table if exists pg_temp.conc_elig_ids;
drop table if exists pg_temp.conc_elig_results;

create temp table conc_elig_ids (
  admin_id uuid,
  other_admin_id uuid,
  client_id uuid,
  client_b uuid,
  developer_id uuid,
  employer_id uuid,
  former_id uuid,
  lead_id integer,
  project_same integer,
  project_hist integer,
  project_reassign integer,
  project_former integer,
  project_clear integer,
  project_stale integer,
  project_unrelated integer,
  task_same uuid,
  task_reassign uuid,
  task_former uuid,
  task_dev uuid
);

create temp table conc_elig_results (
  sort integer,
  test_id text,
  result text,
  detail text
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

create or replace function pg_temp.record_result(
  result_sort integer,
  result_name text,
  passed boolean,
  pass_detail text,
  fail_detail text
)
returns void
language plpgsql
as $function$
begin
  insert into pg_temp.conc_elig_results
  values (
    result_sort,
    result_name,
    case when passed then 'PASS' else 'FAIL' end,
    case when passed then pass_detail else fail_detail end
  );
end;
$function$;

create or replace function pg_temp.authenticate(actor uuid)
returns void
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
end;
$function$;

create or replace function pg_temp.call_reassign(actor uuid, target_project integer, target_client uuid)
returns text
language plpgsql
as $function$
declare
  err text;
begin
  perform pg_temp.authenticate(actor);
  begin
    perform public.reassign_project_client(target_project::text, target_client);
    err := null;
  exception
    when others then
      err := sqlerrm;
  end;
  perform pg_temp.restore_postgres();
  return err;
end;
$function$;

create or replace function pg_temp.call_expected(actor uuid, target_project integer, expected_client uuid, target_client uuid)
returns text
language plpgsql
as $function$
declare
  err text;
begin
  perform pg_temp.authenticate(actor);
  begin
    perform public.reassign_project_client_expected(target_project::text, expected_client, target_client);
    err := null;
  exception
    when others then
      err := sqlerrm;
  end;
  perform pg_temp.restore_postgres();
  return err;
end;
$function$;

create or replace function pg_temp.call_clear(actor uuid, target_project integer, expected_client uuid)
returns text
language plpgsql
as $function$
declare
  err text;
begin
  perform pg_temp.authenticate(actor);
  begin
    perform public.clear_project_client(target_project::text, expected_client);
    err := null;
  exception
    when others then
      err := sqlerrm;
  end;
  perform pg_temp.restore_postgres();
  return err;
end;
$function$;

create or replace function pg_temp.insert_project(actor uuid, target_lead integer, project_name text, client_id uuid, employer_id uuid, developer_id uuid)
returns table (project_id integer, err text)
language plpgsql
as $function$
begin
  perform pg_temp.authenticate(actor);
  begin
    if client_id is not null then
      project_id := public.create_project_atomic(
        project_name, target_lead, 1, null, 'pending', null, null, null, client_id, employer_id
      );
    else
      insert into public.projects (
        lead_id, name, budget, status, employer_user_id, developer_user_id
      )
      values (
        target_lead, project_name, 1, 'pending', employer_id, developer_id
      )
      returning projects.id into project_id;
    end if;
    err := null;
  exception
    when others then
      project_id := null;
      err := sqlerrm;
  end;
  perform pg_temp.restore_postgres();
  return next;
end;
$function$;

create or replace function pg_temp.observe(actor uuid, target_project integer)
returns table (can_read boolean, project_rows integer)
language plpgsql
as $function$
begin
  perform pg_temp.authenticate(actor);
  can_read := public.can_read_record('projects', target_project::text);
  select count(*)::integer into project_rows
  from public.projects
  where projects.id = target_project;
  perform pg_temp.restore_postgres();
  return next;
end;
$function$;

do $fixtures$
declare
  ids pg_temp.conc_elig_ids%rowtype;
  marker text := 'elig-conc-' || left(gen_random_uuid()::text, 8);
begin
  perform pg_temp.restore_postgres();
  if current_user is distinct from 'postgres' or auth.uid() is not null then
    raise exception 'Fixture setup must run as postgres with no user id.';
  end if;

  ids.admin_id := gen_random_uuid();
  ids.other_admin_id := gen_random_uuid();
  ids.client_id := gen_random_uuid();
  ids.client_b := gen_random_uuid();
  ids.developer_id := gen_random_uuid();
  ids.employer_id := gen_random_uuid();
  ids.former_id := gen_random_uuid();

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
    'synthetic-eligibility-concurrency-not-a-credential',
    timezone('utc', now()),
    '{"provider":"email","providers":["email"]}'::jsonb,
    '{}'::jsonb,
    timezone('utc', now()),
    timezone('utc', now()),
    '', '', '', ''
  from (
    values
      (ids.admin_id, 'admin'),
      (ids.other_admin_id, 'other'),
      (ids.client_id, 'client'),
      (ids.client_b, 'client-b'),
      (ids.developer_id, 'developer'),
      (ids.employer_id, 'employer'),
      (ids.former_id, 'former')
  ) as person(id, label);

  insert into public.profiles (id, email, full_name, role, status)
  select
    users.id,
    users.email,
    'Eligibility concurrency ' || users.email,
    case users.id
      when ids.admin_id then 'admin'
      when ids.other_admin_id then 'client'
      when ids.developer_id then 'developer'
      when ids.employer_id then 'employer'
      else 'client'
    end,
    'active'
  from auth.users as users
  where users.email like marker || '-%@example.invalid'
  on conflict (id) do update
  set email = excluded.email, full_name = excluded.full_name, role = excluded.role, status = excluded.status;

  insert into public.clients (user_id, company_name)
  values
    (ids.other_admin_id, marker || ' other'),
    (ids.client_id, marker || ' client'),
    (ids.client_b, marker || ' client-b'),
    (ids.former_id, marker || ' former');

  insert into public.employees (user_id, employee_code)
  values (ids.developer_id, 'ECC-' || left(replace(ids.developer_id::text, '-', ''), 8));

  insert into public.employers (user_id, company_name)
  values (ids.employer_id, marker || ' employer');

  insert into public.leads (name, status)
  values (marker || ' lead', 'new')
  returning leads.id into ids.lead_id;

  insert into public.projects (lead_id, name, budget, status, client_user_id, employer_user_id, developer_user_id)
  values
    (ids.lead_id, marker || ' same', 1, 'pending', ids.client_id, ids.employer_id, ids.developer_id),
    (ids.lead_id, marker || ' hist', 1, 'pending', ids.client_id, ids.employer_id, ids.developer_id),
    (ids.lead_id, marker || ' reassign', 1, 'pending', ids.client_id, ids.employer_id, ids.developer_id),
    (ids.lead_id, marker || ' former', 1, 'pending', ids.former_id, ids.employer_id, ids.developer_id),
    (ids.lead_id, marker || ' clear', 1, 'pending', ids.former_id, ids.employer_id, ids.developer_id),
    (ids.lead_id, marker || ' stale', 1, 'pending', ids.client_id, ids.employer_id, ids.developer_id),
    (ids.lead_id, marker || ' unrelated', 1, 'pending', ids.client_b, ids.employer_id, ids.developer_id);

  select projects.id into ids.project_same from public.projects where name = marker || ' same';
  select projects.id into ids.project_hist from public.projects where name = marker || ' hist';
  select projects.id into ids.project_reassign from public.projects where name = marker || ' reassign';
  select projects.id into ids.project_former from public.projects where name = marker || ' former';
  select projects.id into ids.project_clear from public.projects where name = marker || ' clear';
  select projects.id into ids.project_stale from public.projects where name = marker || ' stale';
  select projects.id into ids.project_unrelated from public.projects where name = marker || ' unrelated';

  insert into public.access_grants (user_id, resource, record_id)
  values
    (ids.client_id, 'projects', ids.project_same::text),
    (ids.developer_id, 'projects', ids.project_same::text),
    (ids.client_id, 'projects', ids.project_hist::text),
    (ids.developer_id, 'projects', ids.project_hist::text),
    (ids.client_id, 'projects', ids.project_reassign::text),
    (ids.developer_id, 'projects', ids.project_reassign::text),
    (ids.former_id, 'projects', ids.project_former::text),
    (ids.developer_id, 'projects', ids.project_former::text),
    (ids.former_id, 'projects', ids.project_clear::text),
    (ids.developer_id, 'projects', ids.project_clear::text),
    (ids.client_id, 'projects', ids.project_stale::text),
    (ids.developer_id, 'projects', ids.project_stale::text),
    (ids.client_b, 'projects', ids.project_unrelated::text),
    (ids.developer_id, 'projects', ids.project_unrelated::text);

  insert into public.project_assignments (project_id, user_id)
  values
    (ids.project_same, ids.client_id),
    (ids.project_same, ids.developer_id),
    (ids.project_hist, ids.client_id),
    (ids.project_hist, ids.developer_id),
    (ids.project_reassign, ids.client_id),
    (ids.project_reassign, ids.developer_id),
    (ids.project_former, ids.former_id),
    (ids.project_former, ids.developer_id),
    (ids.project_clear, ids.former_id),
    (ids.project_clear, ids.developer_id),
    (ids.project_stale, ids.client_id),
    (ids.project_stale, ids.developer_id),
    (ids.project_unrelated, ids.client_b),
    (ids.project_unrelated, ids.developer_id);

  insert into public.tasks (title, project_id, assignee_user_id)
  values (marker || ' same task', ids.project_same, ids.client_id)
  returning tasks.id into ids.task_same;
  insert into public.tasks (title, project_id, assignee_user_id)
  values (marker || ' reassign task', ids.project_reassign, ids.client_id)
  returning tasks.id into ids.task_reassign;
  insert into public.tasks (title, project_id, assignee_user_id)
  values (marker || ' former task', ids.project_former, ids.former_id)
  returning tasks.id into ids.task_former;
  insert into public.tasks (title, project_id, assignee_user_id)
  values (marker || ' developer task', ids.project_reassign, ids.developer_id)
  returning tasks.id into ids.task_dev;

  insert into pg_temp.conc_elig_ids values (ids.*);
end
$fixtures$;

do $tests$
declare
  ids pg_temp.conc_elig_ids%rowtype;
  marker text;
  err text;
  new_id integer;
  body text;
  function_oid oid;
  function_owner name;
  function_definer boolean;
  function_config text[];
  seen record;
  project_row record;
  unrelated_client uuid;
  task_assignee uuid;
begin
  perform pg_temp.restore_postgres();
  select * into ids from pg_temp.conc_elig_ids;
  select projects.name into marker from public.projects where projects.id = ids.project_same;
  marker := split_part(marker, ' same', 1);

  function_oid := to_regprocedure('public.projects_guard_client_eligibility()');
  select owner_role.rolname, routine.prosecdef, routine.proconfig, pg_get_functiondef(routine.oid)
    into function_owner, function_definer, function_config, body
  from pg_proc as routine
  join pg_roles as owner_role on owner_role.oid = routine.proowner
  where routine.oid = function_oid;
  perform pg_temp.record_result(
    1, '1 eligibility function locking definition',
    function_owner = 'postgres'
      and function_definer is false
      and function_config = array['search_path=public']::text[]
      and position('for share' in lower(body)) > 0
      and position('for update' in lower(body)) = 0
      and has_function_privilege('authenticated', function_oid, 'EXECUTE')
      and has_function_privilege('postgres', function_oid, 'EXECUTE')
      and not has_function_privilege('anon', function_oid, 'EXECUTE')
      and not has_function_privilege('service_role', function_oid, 'EXECUTE'),
    'The eligibility trigger is an invoker function with FOR SHARE, search_path public, and preserved EXECUTE privileges.',
    'The eligibility trigger definition, security mode, or privileges are not the reviewed locking definition.'
  );

  function_oid := to_regprocedure('public.reassign_project_client(text,uuid)');
  select pg_get_functiondef(function_oid) into body;
  perform pg_temp.record_result(
    2, '2 reassignment locking definition',
    (select prosecdef and pg_get_userbyid(proowner) = 'postgres' from pg_proc where oid = function_oid)
      and position('for update' in lower(body)) > 0
      and position('for share' in lower(body)) > 0
      and position('for update' in lower(body)) < position('for share' in lower(body))
      and position('previous_client < target_client_id' in lower(body)) > 0
      and has_function_privilege('authenticated', function_oid, 'EXECUTE'),
    'Reassignment locks the project before the involved profiles and uses ascending UUID order.',
    'Reassignment is missing project-first FOR SHARE locking or the reviewed UUID order.'
  );

  function_oid := to_regprocedure('public.clear_project_client(text,uuid)');
  select pg_get_functiondef(function_oid) into body;
  perform pg_temp.record_result(
    3, '3 clear-client locking definition',
    (select prosecdef and pg_get_userbyid(proowner) = 'postgres' from pg_proc where oid = function_oid)
      and position('for update' in lower(body)) > 0
      and position('for share' in lower(body)) > 0
      and position('for update' in lower(body)) < position('for share' in lower(body)),
    'Clear-client locks the project before the previous profile.',
    'Clear-client is missing project-first FOR SHARE locking.'
  );

  function_oid := to_regprocedure('public.reassign_project_client_expected(text,uuid,uuid)');
  select pg_get_functiondef(function_oid) into body;
  perform pg_temp.record_result(
    4, '4 guarded wrapper remains project-first',
    position('for update' in lower(body)) > 0
      and position('for share' in lower(body)) = 0
      and position('reassign_project_client' in lower(body)) > 0,
    'The guarded wrapper still locks the project and calls the inner reassignment RPC.',
    'The guarded wrapper definition changed.'
  );

  perform pg_temp.record_result(
    5, '5 eligibility trigger attachment',
    exists (
      select 1 from pg_trigger
      where tgrelid = 'public.projects'::regclass
        and tgname = 'projects_guard_client_eligibility'
        and tgenabled = 'O'
        and not tgisinternal
    ),
    'The eligibility trigger remains attached and enabled.',
    'The eligibility trigger is missing or disabled.'
  );

  perform pg_temp.record_result(
    6, '6 profile-grant foreign key',
    exists (
      select 1 from pg_constraint
      where conname = 'access_grants_profile_user_id_fkey'
        and conrelid = 'public.access_grants'::regclass
        and confrelid = 'public.profiles'::regclass
        and convalidated
        and confdeltype = 'c'
    ),
    'The validated profile-grant foreign key remains installed.',
    'The profile-grant foreign key is missing or unvalidated.'
  );

  perform pg_temp.record_result(
    7, '7 direct-write restrictions',
    not has_table_privilege('authenticated', 'public.projects', 'UPDATE')
      and not has_column_privilege('authenticated', 'public.projects', 'client_user_id', 'UPDATE')
      and not has_table_privilege('authenticated', 'public.projects', 'INSERT')
      and has_column_privilege('authenticated', 'public.projects', 'name', 'INSERT')
      and not has_column_privilege('authenticated', 'public.projects', 'client_user_id', 'INSERT'),
    'Authenticated ordinary project INSERT remains available and client_user_id INSERT and UPDATE remain revoked.',
    'The hardened project write restrictions changed.'
  );

  perform pg_temp.record_result(
    8, '8 existing profile privileges for FOR SHARE',
    has_table_privilege('authenticated', 'public.profiles', 'SELECT')
      and has_table_privilege('authenticated', 'public.profiles', 'UPDATE')
      and exists (
        select 1 from pg_policies
        where schemaname = 'public' and tablename = 'profiles' and policyname = 'profiles_select'
      )
      and exists (
        select 1 from pg_policies
        where schemaname = 'public' and tablename = 'profiles' and policyname = 'profiles_update_admin'
      ),
    'Authenticated profile SELECT and UPDATE privileges and the admin policies remain in place.',
    'A profile privilege or policy required by INVOKER FOR SHARE is missing.'
  );

  delete from public.access_grants
  where user_id = ids.client_id and resource = 'projects' and btrim(record_id) = ids.project_same::text;
  err := pg_temp.call_reassign(ids.admin_id, ids.project_same, ids.client_id);
  perform pg_temp.record_result(
    9, '9 active same-client missing grant restored',
    err is null
      and exists (
        select 1 from public.access_grants
        where user_id = ids.client_id and resource = 'projects' and btrim(record_id) = ids.project_same::text
      ),
    'The active same-client request restored the missing grant.',
    coalesce(err, 'The active same-client request did not restore the missing grant.')
  );

  update public.profiles set status = 'inactive' where id = ids.client_id;
  delete from public.access_grants
  where user_id = ids.client_id and resource = 'projects' and btrim(record_id) = ids.project_same::text;
  err := pg_temp.call_reassign(ids.admin_id, ids.project_same, ids.client_id);
  select * into seen from pg_temp.observe(ids.client_id, ids.project_same);
  perform pg_temp.record_result(
    10, '10 inactive same-client missing grant not created',
    err is null
      and exists (select 1 from public.projects where id = ids.project_same and client_user_id = ids.client_id)
      and not exists (
        select 1 from public.access_grants
        where user_id = ids.client_id and resource = 'projects' and btrim(record_id) = ids.project_same::text
      )
      and seen.can_read is false,
    'The inactive same-client request kept the association and did not create a grant.',
    coalesce(err, 'The inactive same-client request created a grant or removed the association.')
  );

  update public.profiles set status = 'rejected' where id = ids.client_id;
  err := pg_temp.call_reassign(ids.admin_id, ids.project_same, ids.client_id);
  perform pg_temp.record_result(
    11, '11 rejected same-client missing grant not created',
    err is null
      and exists (select 1 from public.projects where id = ids.project_same and client_user_id = ids.client_id)
      and not exists (
        select 1 from public.access_grants
        where user_id = ids.client_id and resource = 'projects' and btrim(record_id) = ids.project_same::text
      ),
    'The rejected same-client request kept the association and did not create a grant.',
    coalesce(err, 'The rejected same-client request created a grant or removed the association.')
  );

  update public.profiles set status = 'pending_approval' where id = ids.client_id;
  err := pg_temp.call_reassign(ids.admin_id, ids.project_same, ids.client_id);
  perform pg_temp.record_result(
    12, '12 pending-approval same-client missing grant not created',
    err is null
      and exists (select 1 from public.projects where id = ids.project_same and client_user_id = ids.client_id)
      and not exists (
        select 1 from public.access_grants
        where user_id = ids.client_id and resource = 'projects' and btrim(record_id) = ids.project_same::text
      ),
    'The pending-approval same-client request kept the association and did not create a grant.',
    coalesce(err, 'The pending-approval same-client request created a grant or removed the association.')
  );

  update public.profiles set status = 'pending_verification' where id = ids.client_id;
  err := pg_temp.call_reassign(ids.admin_id, ids.project_same, ids.client_id);
  perform pg_temp.record_result(
    13, '13 pending-verification same-client missing grant not created',
    err is null
      and exists (select 1 from public.projects where id = ids.project_same and client_user_id = ids.client_id)
      and not exists (
        select 1 from public.access_grants
        where user_id = ids.client_id and resource = 'projects' and btrim(record_id) = ids.project_same::text
      ),
    'The pending-verification same-client request kept the association and did not create a grant.',
    coalesce(err, 'The pending-verification same-client request created a grant or removed the association.')
  );

  update public.profiles set status = 'inactive' where id = ids.client_id;
  err := pg_temp.call_reassign(ids.admin_id, ids.project_hist, ids.client_id);
  perform pg_temp.record_result(
    14, '14 historical inactive grant preserved',
    err is null
      and exists (select 1 from public.projects where id = ids.project_hist and client_user_id = ids.client_id)
      and exists (
        select 1 from public.access_grants
        where user_id = ids.client_id and resource = 'projects' and btrim(record_id) = ids.project_hist::text
      ),
    'The historical inactive same-client request preserved the existing grant.',
    coalesce(err, 'The historical inactive grant or association changed.')
  );

  update public.profiles set status = 'active' where id = ids.client_id;
  err := pg_temp.call_reassign(ids.admin_id, ids.project_same, ids.client_id);
  select projects.developer_user_id, projects.employer_user_id into project_row
  from public.projects where projects.id = ids.project_same;
  select tasks.assignee_user_id into task_assignee from public.tasks where tasks.id = ids.task_same;
  perform pg_temp.record_result(
    15, '15 same-client preserves membership and associations',
    err is null
      and project_row.developer_user_id = ids.developer_id
      and project_row.employer_user_id = ids.employer_id
      and task_assignee = ids.client_id
      and exists (
        select 1 from public.project_assignments
        where project_id = ids.project_same and user_id = ids.client_id
      )
      and exists (
        select 1 from public.project_assignments
        where project_id = ids.project_same and user_id = ids.developer_id
      ),
    'The same-client request preserved membership, tasks, developer, and employer.',
    coalesce(err, 'The same-client request changed membership, a task, developer, or employer.')
  );

  err := pg_temp.call_reassign(ids.admin_id, ids.project_same, ids.developer_id);
  perform pg_temp.record_result(
    16, '16 developer same-client remains rejected',
    err is not null
      and strpos(lower(err), 'choose a client account') > 0
      and exists (select 1 from public.projects where id = ids.project_same and client_user_id = ids.client_id),
    'A developer target remained rejected.',
    coalesce(err, 'A developer target was accepted.')
  );

  err := pg_temp.call_reassign(ids.admin_id, ids.project_same, ids.employer_id);
  perform pg_temp.record_result(
    17, '17 employer same-client remains rejected',
    err is not null
      and strpos(lower(err), 'choose a client account') > 0
      and exists (select 1 from public.projects where id = ids.project_same and client_user_id = ids.client_id),
    'An employer target remained rejected.',
    coalesce(err, 'An employer target was accepted.')
  );

  select inserted.project_id, inserted.err into new_id, err
  from pg_temp.insert_project(ids.admin_id, ids.lead_id, marker || ' inserted active', ids.client_b, ids.employer_id, ids.developer_id) as inserted;
  perform pg_temp.record_result(
    18, '18 admin INSERT active client',
    err is null
      and new_id is not null
      and exists (select 1 from public.projects where id = new_id and client_user_id = ids.client_b),
    'An active admin created a project for an active client through create_project_atomic.',
    coalesce(err, 'The active-client create failed.')
  );

  perform pg_temp.record_result(
    19, '19 INVOKER FOR SHARE uses existing privileges',
    has_table_privilege('authenticated', 'public.profiles', 'SELECT')
      and has_table_privilege('authenticated', 'public.profiles', 'UPDATE')
      and err is null,
    'The successful admin create used the existing profile SELECT and UPDATE privileges.',
    'The admin create or the existing profile privileges were not available.'
  );

  update public.profiles set status = 'inactive' where id = ids.client_b;
  select inserted.project_id, inserted.err into new_id, err
  from pg_temp.insert_project(ids.admin_id, ids.lead_id, marker || ' inserted inactive', ids.client_b, ids.employer_id, ids.developer_id) as inserted;
  perform pg_temp.record_result(
    20, '20 INSERT ineligible client rejected',
    err is not null
      and strpos(lower(err), 'choose a client account') > 0
      and not exists (select 1 from public.projects where name = marker || ' inserted inactive'),
    'The inactive-client create was rejected and no project row was created.',
    coalesce(err, 'The inactive-client create was accepted.')
  );
  update public.profiles set status = 'active' where id = ids.client_b;

  select inserted.project_id, inserted.err into new_id, err
  from pg_temp.insert_project(ids.other_admin_id, ids.lead_id, marker || ' inserted nonadmin', ids.client_b, ids.employer_id, ids.developer_id) as inserted;
  perform pg_temp.record_result(
    21, '21 non-admin INSERT rejected',
    err is not null
      and not exists (select 1 from public.projects where name = marker || ' inserted nonadmin'),
    'A non-admin project insert remained rejected.',
    coalesce(err, 'A non-admin project insert was accepted.')
  );

  perform pg_temp.record_result(
    22, '22 no new profile privileges',
    not has_table_privilege('anon', 'public.profiles', 'SELECT')
      and not has_table_privilege('anon', 'public.profiles', 'UPDATE')
      and has_table_privilege('authenticated', 'public.profiles', 'SELECT')
      and has_table_privilege('authenticated', 'public.profiles', 'UPDATE'),
    'No new profile privilege was added for anon, and authenticated kept the existing grants.',
    'Profile privileges changed.'
  );

  update public.profiles set status = 'inactive' where id = ids.client_b;
  err := pg_temp.call_expected(ids.admin_id, ids.project_reassign, ids.client_id, ids.client_b);
  select projects.client_user_id, projects.developer_user_id, projects.employer_user_id into project_row
  from public.projects where projects.id = ids.project_reassign;
  perform pg_temp.record_result(
    23, '23 changed association requires active client',
    err is not null
      and strpos(lower(err), 'choose a client account') > 0
      and project_row.client_user_id = ids.client_id
      and exists (
        select 1 from public.access_grants
        where user_id = ids.client_id and resource = 'projects' and btrim(record_id) = ids.project_reassign::text
      )
      and exists (
        select 1 from public.project_assignments
        where project_id = ids.project_reassign and user_id = ids.client_id
      ),
    'The inactive target was rejected and the original grant and membership stayed.',
    coalesce(err, 'The inactive target was accepted or original relationships changed.')
  );
  update public.profiles set status = 'active' where id = ids.client_b;

  delete from public.clients where user_id = ids.former_id;
  update public.profiles set role = 'developer' where id = ids.former_id;
  insert into public.employees (user_id, employee_code)
  values (ids.former_id, 'ECF-' || left(replace(ids.former_id::text, '-', ''), 8));
  err := pg_temp.call_reassign(ids.admin_id, ids.project_former, ids.client_b);
  select * into seen from pg_temp.observe(ids.former_id, ids.project_former);
  select tasks.assignee_user_id into task_assignee from public.tasks where tasks.id = ids.task_former;
  perform pg_temp.record_result(
    24, '24 previous developer membership preserved',
    err is null
      and exists (select 1 from public.projects where id = ids.project_former and client_user_id = ids.client_b)
      and exists (
        select 1 from public.project_assignments
        where project_id = ids.project_former and user_id = ids.former_id
      )
      and task_assignee = ids.former_id
      and seen.can_read
      and not exists (
        select 1 from public.access_grants
        where user_id = ids.former_id and resource = 'projects' and btrim(record_id) = ids.project_former::text
      ),
    'Reassignment kept the former client developer membership and task, and removed the old grant.',
    coalesce(err, 'A legitimate developer assignment or task was removed.')
  );

  err := pg_temp.call_reassign(ids.admin_id, ids.project_reassign, ids.client_b);
  select tasks.assignee_user_id into task_assignee from public.tasks where tasks.id = ids.task_reassign;
  select projects.client_user_id into unrelated_client from public.projects where id = ids.project_unrelated;
  perform pg_temp.record_result(
    25, '25 previous client membership removed',
    err is null
      and exists (select 1 from public.projects where id = ids.project_reassign and client_user_id = ids.client_b)
      and not exists (
        select 1 from public.project_assignments
        where project_id = ids.project_reassign and user_id = ids.client_id
      )
      and exists (
        select 1 from public.project_assignments
        where project_id = ids.project_reassign and user_id = ids.developer_id
      ),
    'The previous client assignment was removed and the developer assignment stayed.',
    coalesce(err, 'The previous client assignment remained or the developer assignment was removed.')
  );

  perform pg_temp.record_result(
    26, '26 task assignments unchanged',
    task_assignee = ids.client_id
      and exists (select 1 from public.tasks where id = ids.task_dev and assignee_user_id = ids.developer_id)
      and unrelated_client = ids.client_b,
    'Task assignees and the unrelated project stayed unchanged.',
    'A task assignee or the unrelated project changed.'
  );

  update public.profiles set status = 'inactive' where id = ids.client_id;
  perform pg_temp.record_result(
    27, '27 historical inactive association preserved',
    exists (select 1 from public.projects where id = ids.project_hist and client_user_id = ids.client_id)
      and exists (
        select 1 from public.access_grants
        where user_id = ids.client_id and resource = 'projects' and btrim(record_id) = ids.project_hist::text
      ),
    'Deactivation left the historical inactive association and grant in place.',
    'Deactivation changed a historical association.'
  );

  err := pg_temp.call_expected(ids.admin_id, ids.project_stale, ids.client_b, ids.client_b);
  perform pg_temp.record_result(
    28, '28 stale expected client rejected',
    err is not null
      and strpos(lower(err), 'client association has changed') > 0
      and exists (select 1 from public.projects where id = ids.project_stale and client_user_id = ids.client_id),
    'The stale guarded request was rejected and the project stayed unchanged.',
    coalesce(err, 'The stale guarded request was accepted.')
  );

  err := pg_temp.call_reassign(ids.admin_id, ids.project_stale, ids.developer_id);
  perform pg_temp.record_result(
    29, '29 failed reassignment preserves grants',
    err is not null
      and exists (
        select 1 from public.access_grants
        where user_id = ids.client_id and resource = 'projects' and btrim(record_id) = ids.project_stale::text
      )
      and exists (select 1 from public.projects where id = ids.project_stale and client_user_id = ids.client_id),
    'The failed reassignment preserved the original grant and association.',
    coalesce(err, 'The failed reassignment changed the original grant or association.')
  );

  update public.profiles set status = 'inactive' where id = ids.client_b;
  err := pg_temp.call_reassign(ids.admin_id, ids.project_stale, ids.client_b);
  perform pg_temp.record_result(
    30, '30 unguarded inactive target rejected',
    err is not null
      and strpos(lower(err), 'choose a client account') > 0
      and exists (select 1 from public.projects where id = ids.project_stale and client_user_id = ids.client_id)
      and exists (
        select 1 from public.access_grants
        where user_id = ids.client_id and resource = 'projects' and btrim(record_id) = ids.project_stale::text
      ),
    'Unguarded reassignment rejected the inactive target and left the original association and grant.',
    coalesce(err, 'Unguarded reassignment accepted the inactive target or changed the original grant.')
  );
  update public.profiles set status = 'active' where id = ids.client_b;

  err := pg_temp.call_clear(ids.admin_id, ids.project_clear, ids.former_id);
  select * into seen from pg_temp.observe(ids.former_id, ids.project_clear);
  perform pg_temp.record_result(
    31, '31 clear preserves developer membership',
    err is null
      and exists (select 1 from public.projects where id = ids.project_clear and client_user_id is null)
      and exists (
        select 1 from public.project_assignments
        where project_id = ids.project_clear and user_id = ids.former_id
      )
      and seen.can_read,
    'Clear-client kept the former client developer membership.',
    coalesce(err, 'Clear-client removed a legitimate developer assignment.')
  );

  err := pg_temp.call_reassign(ids.other_admin_id, ids.project_unrelated, ids.client_id);
  perform pg_temp.record_result(
    32, '32 non-admin reassignment rejected',
    err is not null
      and exists (select 1 from public.projects where id = ids.project_unrelated and client_user_id = ids.client_b),
    'A non-admin reassignment remained rejected.',
    coalesce(err, 'A non-admin reassignment was accepted.')
  );
end
$tests$;

select sort, result, test_id, detail
from pg_temp.conc_elig_results
order by sort;

rollback;
