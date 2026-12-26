-- Runtime tests for public.projects_guard_client_eligibility().
-- Run this whole script once, as postgres, through one local psql connection.
-- It has no COMMIT. The last statement is ROLLBACK.
-- Authenticated direct client-column writes must fail with SQLSTATE 42501.
-- Privileged postgres fixture writes verify the eligibility trigger separately.
-- Existence checks after those writes run as postgres so a rejected insert
-- cannot hide behind RLS.
-- This is one session. It does not prove two concurrent transactions, and it
-- does not prove the trigger holds a profile active until commit.
-- Do not run it against the hosted project.

begin;

do $precheck$
declare
  trigger_function regprocedure := to_regprocedure('public.projects_guard_client_eligibility()');
  client_column smallint;
  trigger_type smallint;
  trigger_enabled text;
  first_column smallint;
  second_column smallint;
  function_owner name;
  function_definer boolean;
  function_config text[];
  missing_policy text;
begin
  if current_database() is distinct from 'freelance_crm_concurrency_test' then
    raise exception 'Run this script only on freelance_crm_concurrency_test. Current database is %.', current_database();
  end if;

  if current_user is distinct from 'postgres' then
    raise exception 'Run this script as postgres. Current user is %.', current_user;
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
    or to_regprocedure('public.reassign_project_client(text,uuid)') is null
    or to_regprocedure('public.revoke_project_access(text,uuid,boolean)') is null
    or to_regprocedure('public.clear_project_client(text,uuid)') is null
    or to_regprocedure('public.reassign_project_client_expected(text,uuid,uuid)') is null
    or to_regprocedure('public.create_project_atomic(text,integer,numeric,text,text,date,date,text,uuid,uuid)') is null
  then
    raise exception 'A table, helper, or existing RPC required by the eligibility test is missing.';
  end if;

  if trigger_function is null then
    raise exception 'public.projects_guard_client_eligibility() is not installed.';
  end if;

  select attribute.attnum
    into client_column
  from pg_attribute as attribute
  where attribute.attrelid = 'public.projects'::regclass
    and attribute.attname = 'client_user_id'
    and not attribute.attisdropped;

  select
    project_trigger.tgtype,
    project_trigger.tgenabled::text,
    project_trigger.tgattr[0],
    project_trigger.tgattr[1]
    into trigger_type, trigger_enabled, first_column, second_column
  from pg_trigger as project_trigger
  where project_trigger.tgrelid = 'public.projects'::regclass
    and project_trigger.tgname = 'projects_guard_client_eligibility'
    and not project_trigger.tgisinternal
    and project_trigger.tgfoid = trigger_function;

  if trigger_type is distinct from 23::smallint
    or trigger_enabled is distinct from 'O'
    or client_column is null
    or first_column is distinct from client_column
    or second_column is not null
  then
    raise exception 'projects_guard_client_eligibility is not the installed before-row insert or update of client_user_id trigger.';
  end if;

  select owner_role.rolname, routine.prosecdef, routine.proconfig
    into function_owner, function_definer, function_config
  from pg_proc as routine
  join pg_roles as owner_role on owner_role.oid = routine.proowner
  where routine.oid = trigger_function;

  if function_owner is distinct from 'postgres'
    or function_definer is distinct from false
    or function_config is distinct from array['search_path=public']::text[]
  then
    raise exception 'projects_guard_client_eligibility() is not an invoker function owned by postgres with search_path public.';
  end if;

  if has_table_privilege('authenticated', 'public.projects', 'INSERT')
    or not has_column_privilege('authenticated', 'public.projects', 'name', 'INSERT')
    or has_column_privilege('authenticated', 'public.projects', 'client_user_id', 'INSERT')
  then
    raise exception 'authenticated project INSERT privileges are not the approved column allowlist.';
  end if;

  if has_table_privilege('authenticated', 'public.projects', 'UPDATE')
    or has_column_privilege('authenticated', 'public.projects', 'client_user_id', 'UPDATE')
  then
    raise exception 'authenticated still has a prohibited project UPDATE privilege.';
  end if;

  if not has_column_privilege('authenticated', 'public.projects', 'name', 'UPDATE')
    or not has_column_privilege('authenticated', 'public.projects', 'status', 'UPDATE')
    or not has_column_privilege('authenticated', 'public.projects', 'employer_user_id', 'UPDATE')
    or not has_column_privilege('authenticated', 'public.projects', 'developer_user_id', 'UPDATE')
  then
    raise exception 'authenticated cannot update an ordinary project column.';
  end if;

  select required.policy_name
    into missing_policy
  from (
    values
      ('public', 'projects', 'crm_admin_write'),
      ('public', 'projects', 'crm_member_select'),
      ('public', 'profiles', 'profiles_select'),
      ('public', 'access_grants', 'grants_admin_write'),
      ('public', 'project_assignments', 'project_assignments_admin_delete')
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
    raise exception 'Required RLS policy % is not installed.', missing_policy;
  end if;
end
$precheck$;

drop table if exists pg_temp.eligibility_results;
drop table if exists pg_temp.eligibility_ids;
drop table if exists pg_temp.eligibility_definitions;

create temp table eligibility_ids (
  admin_id uuid,
  client_a uuid,
  client_b uuid,
  client_c uuid,
  client_inactive uuid,
  client_verify uuid,
  client_approval uuid,
  client_rejected uuid,
  client_hist uuid,
  client_clear uuid,
  client_replace uuid,
  developer_id uuid,
  employer_id uuid,
  former_id uuid,
  missing_id uuid,
  lead_id integer,
  project_open integer,
  project_swap integer,
  project_guard integer,
  project_remove integer,
  project_hist integer,
  project_clear integer,
  project_replace integer,
  project_former integer,
  project_rpc integer,
  project_wrap integer,
  project_unrelated integer,
  project_priv_open integer,
  project_priv_active integer,
  project_priv_hist integer,
  task_hist uuid,
  task_hist_dev uuid,
  task_clear uuid,
  task_replace uuid,
  task_former uuid,
  task_guard uuid,
  task_guard_dev uuid,
  task_rpc uuid,
  task_rpc_dev uuid,
  task_wrap uuid,
  task_wrap_dev uuid
);

create temp table eligibility_results (
  sort integer primary key,
  test_id text not null,
  result text not null,
  detail text not null
);

create temp table eligibility_definitions (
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
  insert into pg_temp.eligibility_results
  values (
    result_sort,
    result_name,
    case when passed then 'PASS' else 'FAIL' end,
    case when passed then pass_detail else fail_detail end
  );
end;
$function$;

create or replace function pg_temp.insert_project(
  actor uuid,
  target_lead integer,
  project_name text,
  client_id uuid,
  employer_id uuid,
  developer_id uuid
)
returns table (project_id integer, err text)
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
exception
  when others then
    perform pg_temp.restore_postgres();
    project_id := null;
    err := sqlerrm;
    return next;
end;
$function$;

create or replace function pg_temp.set_client(
  actor uuid,
  target_project integer,
  client_id uuid
)
returns table (err text, write_state text)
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

  begin
    update public.projects
    set client_user_id = client_id
    where projects.id = target_project;
    err := null;
    write_state := null;
  exception
    when others then
      err := sqlerrm;
      write_state := SQLSTATE;
  end;

  perform pg_temp.restore_postgres();
  return next;
exception
  when others then
    perform pg_temp.restore_postgres();
    err := sqlerrm;
    write_state := SQLSTATE;
    return next;
end;
$function$;

create or replace function pg_temp.privileged_set_client(
  target_project integer,
  client_id uuid
)
returns table (err text, write_state text)
language plpgsql
as $function$
begin
  perform pg_temp.restore_postgres();
  if current_user is distinct from 'postgres' or auth.uid() is not null then
    err := 'Privileged eligibility write must run as postgres with no user id.';
    write_state := 'P0001';
    return next;
    return;
  end if;

  begin
    update public.projects
    set client_user_id = client_id
    where projects.id = target_project;
    err := null;
    write_state := null;
  exception
    when others then
      err := sqlerrm;
      write_state := SQLSTATE;
  end;

  perform pg_temp.restore_postgres();
  return next;
end;
$function$;

create or replace function pg_temp.set_name(
  actor uuid,
  target_project integer,
  project_name text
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
    update public.projects
    set name = project_name
    where projects.id = target_project;
    err := null;
  exception
    when others then
      err := sqlerrm;
  end;

  perform pg_temp.restore_postgres();
  return err;
exception
  when others then
    perform pg_temp.restore_postgres();
    return sqlerrm;
end;
$function$;

create or replace function pg_temp.call_reassign(
  actor uuid,
  target_project integer,
  client_id uuid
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
    perform public.reassign_project_client(target_project::text, client_id);
    err := null;
  exception
    when others then
      err := sqlerrm;
  end;

  perform pg_temp.restore_postgres();
  return err;
exception
  when others then
    perform pg_temp.restore_postgres();
    return sqlerrm;
end;
$function$;

create or replace function pg_temp.call_expected(
  actor uuid,
  target_project integer,
  expected_client uuid,
  client_id uuid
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
    perform public.reassign_project_client_expected(target_project::text, expected_client, client_id);
    err := null;
  exception
    when others then
      err := sqlerrm;
  end;

  perform pg_temp.restore_postgres();
  return err;
exception
  when others then
    perform pg_temp.restore_postgres();
    return sqlerrm;
end;
$function$;

create or replace function pg_temp.call_clear(
  actor uuid,
  target_project integer,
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
    perform public.clear_project_client(target_project::text, expected_client);
    err := null;
  exception
    when others then
      err := sqlerrm;
  end;

  perform pg_temp.restore_postgres();
  return err;
exception
  when others then
    perform pg_temp.restore_postgres();
    return sqlerrm;
end;
$function$;

create or replace function pg_temp.visibility(
  actor uuid,
  target_project integer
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

  can_read := public.can_read_record('projects', target_project::text);
  select count(*)::integer into project_rows
  from public.projects
  where projects.id = target_project;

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
  ids pg_temp.eligibility_ids%rowtype;
  marker text := 'eligibility-runtime-' || left(gen_random_uuid()::text, 8);
begin
  perform pg_temp.restore_postgres();
  perform set_config('search_path', 'pg_temp, public', true);

  if current_user is distinct from 'postgres' or auth.uid() is not null then
    raise exception 'Fixture setup must run as postgres with no user id. current_user=%, auth.uid()=%', current_user, auth.uid();
  end if;

  if to_regclass('pg_temp.eligibility_ids') is null
    or to_regclass('pg_temp.eligibility_results') is null
    or to_regclass('pg_temp.eligibility_definitions') is null
  then
    raise exception 'The pg_temp fixture tables are not visible. Run this whole script as one execution, from begin through rollback.';
  end if;

  ids.admin_id := gen_random_uuid();
  ids.client_a := gen_random_uuid();
  ids.client_b := gen_random_uuid();
  ids.client_c := gen_random_uuid();
  ids.client_inactive := gen_random_uuid();
  ids.client_verify := gen_random_uuid();
  ids.client_approval := gen_random_uuid();
  ids.client_rejected := gen_random_uuid();
  ids.client_hist := gen_random_uuid();
  ids.client_clear := gen_random_uuid();
  ids.client_replace := gen_random_uuid();
  ids.developer_id := gen_random_uuid();
  ids.employer_id := gen_random_uuid();
  ids.former_id := gen_random_uuid();
  ids.missing_id := gen_random_uuid();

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
    'synthetic-eligibility-runtime-not-a-credential',
    timezone('utc', now()),
    '{"provider":"email","providers":["email"]}'::jsonb,
    '{}'::jsonb,
    timezone('utc', now()),
    timezone('utc', now()),
    '', '', '', ''
  from (
    values
      (ids.admin_id, 'admin'),
      (ids.client_a, 'client-a'),
      (ids.client_b, 'client-b'),
      (ids.client_c, 'client-c'),
      (ids.client_inactive, 'client-inactive'),
      (ids.client_verify, 'client-verify'),
      (ids.client_approval, 'client-approval'),
      (ids.client_rejected, 'client-rejected'),
      (ids.client_hist, 'client-hist'),
      (ids.client_clear, 'client-clear'),
      (ids.client_replace, 'client-replace'),
      (ids.developer_id, 'developer'),
      (ids.employer_id, 'employer'),
      (ids.former_id, 'former')
  ) as person(id, label);

  -- auth.uid() is null, so profiles_guard_account_access returns before its
  -- status transition matrix. The status check constraint still allows only
  -- the five legal statuses. pending_verification has no authenticated path
  -- from the default pending_approval status, so it is set on this path.
  insert into public.profiles (id, email, full_name, role, status)
  select
    users.id,
    users.email,
    'Eligibility runtime ' || users.email,
    case users.id
      when ids.admin_id then 'admin'
      when ids.developer_id then 'developer'
      when ids.employer_id then 'employer'
      else 'client'
    end,
    case users.id
      when ids.client_inactive then 'inactive'
      when ids.client_verify then 'pending_verification'
      when ids.client_approval then 'pending_approval'
      when ids.client_rejected then 'rejected'
      else 'active'
    end
  from auth.users as users
  where users.email like marker || '-%@example.invalid'
  on conflict (id) do update
  set email = excluded.email, full_name = excluded.full_name, role = excluded.role, status = excluded.status;

  insert into public.clients (user_id, company_name)
  values
    (ids.client_a, marker || ' A'),
    (ids.client_b, marker || ' B'),
    (ids.client_c, marker || ' C'),
    (ids.client_inactive, marker || ' inactive'),
    (ids.client_verify, marker || ' verify'),
    (ids.client_approval, marker || ' approval'),
    (ids.client_rejected, marker || ' rejected'),
    (ids.client_hist, marker || ' hist'),
    (ids.client_clear, marker || ' clear'),
    (ids.client_replace, marker || ' replace'),
    (ids.former_id, marker || ' former');

  insert into public.employees (user_id, employee_code)
  values (ids.developer_id, 'ELD-' || left(replace(ids.developer_id::text, '-', ''), 8));

  insert into public.employers (user_id, company_name)
  values (ids.employer_id, marker || ' employer');

  insert into public.leads (name, status)
  values (marker || ' lead', 'new')
  returning leads.id into ids.lead_id;

  insert into public.projects (lead_id, name, budget, status, client_user_id, employer_user_id, developer_user_id)
  values
    (ids.lead_id, marker || ' open', 1, 'pending', null, ids.employer_id, ids.developer_id),
    (ids.lead_id, marker || ' swap', 1, 'pending', ids.client_a, ids.employer_id, ids.developer_id),
    (ids.lead_id, marker || ' guard', 1, 'pending', ids.client_a, ids.employer_id, ids.developer_id),
    (ids.lead_id, marker || ' remove', 1, 'pending', ids.client_a, ids.employer_id, ids.developer_id),
    (ids.lead_id, marker || ' hist', 1, 'pending', ids.client_hist, ids.employer_id, ids.developer_id),
    (ids.lead_id, marker || ' clear', 1, 'pending', ids.client_clear, ids.employer_id, ids.developer_id),
    (ids.lead_id, marker || ' replace', 1, 'pending', ids.client_replace, ids.employer_id, ids.developer_id),
    (ids.lead_id, marker || ' former', 1, 'pending', ids.former_id, ids.employer_id, ids.developer_id),
    (ids.lead_id, marker || ' rpc', 1, 'pending', ids.client_a, ids.employer_id, ids.developer_id),
    (ids.lead_id, marker || ' wrap', 1, 'pending', ids.client_a, ids.employer_id, ids.developer_id),
    (ids.lead_id, marker || ' unrelated', 1, 'pending', ids.client_b, ids.employer_id, ids.developer_id),
    (ids.lead_id, marker || ' priv open', 1, 'pending', null, ids.employer_id, ids.developer_id),
    (ids.lead_id, marker || ' priv active', 1, 'pending', ids.client_a, ids.employer_id, ids.developer_id),
    (ids.lead_id, marker || ' priv hist', 1, 'pending', ids.client_hist, ids.employer_id, ids.developer_id);

  select project_row.id into ids.project_open from public.projects as project_row where project_row.name = marker || ' open';
  select project_row.id into ids.project_swap from public.projects as project_row where project_row.name = marker || ' swap';
  select project_row.id into ids.project_guard from public.projects as project_row where project_row.name = marker || ' guard';
  select project_row.id into ids.project_remove from public.projects as project_row where project_row.name = marker || ' remove';
  select project_row.id into ids.project_hist from public.projects as project_row where project_row.name = marker || ' hist';
  select project_row.id into ids.project_clear from public.projects as project_row where project_row.name = marker || ' clear';
  select project_row.id into ids.project_replace from public.projects as project_row where project_row.name = marker || ' replace';
  select project_row.id into ids.project_former from public.projects as project_row where project_row.name = marker || ' former';
  select project_row.id into ids.project_rpc from public.projects as project_row where project_row.name = marker || ' rpc';
  select project_row.id into ids.project_wrap from public.projects as project_row where project_row.name = marker || ' wrap';
  select project_row.id into ids.project_unrelated from public.projects as project_row where project_row.name = marker || ' unrelated';
  select project_row.id into ids.project_priv_open from public.projects as project_row where project_row.name = marker || ' priv open';
  select project_row.id into ids.project_priv_active from public.projects as project_row where project_row.name = marker || ' priv active';
  select project_row.id into ids.project_priv_hist from public.projects as project_row where project_row.name = marker || ' priv hist';

  insert into public.access_grants (user_id, resource, record_id)
  values
    (ids.client_a, 'projects', ids.project_swap::text),
    (ids.developer_id, 'projects', ids.project_swap::text),
    (ids.client_a, 'projects', ids.project_guard::text),
    (ids.developer_id, 'projects', ids.project_guard::text),
    (ids.client_a, 'projects', ids.project_remove::text),
    (ids.developer_id, 'projects', ids.project_remove::text),
    (ids.client_hist, 'projects', ids.project_hist::text),
    (ids.developer_id, 'projects', ids.project_hist::text),
    (ids.client_clear, 'projects', ids.project_clear::text),
    (ids.developer_id, 'projects', ids.project_clear::text),
    (ids.client_replace, 'projects', ids.project_replace::text),
    (ids.developer_id, 'projects', ids.project_replace::text),
    (ids.former_id, 'projects', ids.project_former::text),
    (ids.developer_id, 'projects', ids.project_former::text),
    (ids.client_a, 'projects', ids.project_rpc::text),
    (ids.developer_id, 'projects', ids.project_rpc::text),
    (ids.client_a, 'projects', ids.project_wrap::text),
    (ids.developer_id, 'projects', ids.project_wrap::text),
    (ids.client_b, 'projects', ids.project_unrelated::text),
    (ids.developer_id, 'projects', ids.project_unrelated::text),
    (ids.client_a, 'projects', ids.project_priv_active::text),
    (ids.developer_id, 'projects', ids.project_priv_active::text),
    (ids.client_hist, 'projects', ids.project_priv_hist::text),
    (ids.developer_id, 'projects', ids.project_priv_hist::text);

  insert into public.project_assignments (project_id, user_id)
  values
    (ids.project_swap, ids.client_a),
    (ids.project_swap, ids.developer_id),
    (ids.project_guard, ids.client_a),
    (ids.project_guard, ids.developer_id),
    (ids.project_remove, ids.client_a),
    (ids.project_remove, ids.developer_id),
    (ids.project_hist, ids.client_hist),
    (ids.project_hist, ids.developer_id),
    (ids.project_clear, ids.client_clear),
    (ids.project_clear, ids.developer_id),
    (ids.project_replace, ids.client_replace),
    (ids.project_replace, ids.developer_id),
    (ids.project_former, ids.former_id),
    (ids.project_former, ids.developer_id),
    (ids.project_rpc, ids.client_a),
    (ids.project_rpc, ids.developer_id),
    (ids.project_wrap, ids.client_a),
    (ids.project_wrap, ids.developer_id),
    (ids.project_unrelated, ids.client_b),
    (ids.project_unrelated, ids.developer_id),
    (ids.project_priv_active, ids.client_a),
    (ids.project_priv_active, ids.developer_id),
    (ids.project_priv_hist, ids.client_hist),
    (ids.project_priv_hist, ids.developer_id);

  insert into public.tasks (title, project_id, assignee_user_id)
  values (marker || ' hist client task', ids.project_hist, ids.client_hist)
  returning tasks.id into ids.task_hist;
  insert into public.tasks (title, project_id, assignee_user_id)
  values (marker || ' hist developer task', ids.project_hist, ids.developer_id)
  returning tasks.id into ids.task_hist_dev;
  insert into public.tasks (title, project_id, assignee_user_id)
  values (marker || ' clear task', ids.project_clear, ids.client_clear)
  returning tasks.id into ids.task_clear;
  insert into public.tasks (title, project_id, assignee_user_id)
  values (marker || ' replace task', ids.project_replace, ids.client_replace)
  returning tasks.id into ids.task_replace;
  insert into public.tasks (title, project_id, assignee_user_id)
  values (marker || ' former task', ids.project_former, ids.former_id)
  returning tasks.id into ids.task_former;
  insert into public.tasks (title, project_id, assignee_user_id)
  values (marker || ' guard client task', ids.project_guard, ids.client_a)
  returning tasks.id into ids.task_guard;
  insert into public.tasks (title, project_id, assignee_user_id)
  values (marker || ' guard developer task', ids.project_guard, ids.developer_id)
  returning tasks.id into ids.task_guard_dev;
  insert into public.tasks (title, project_id, assignee_user_id)
  values (marker || ' rpc client task', ids.project_rpc, ids.client_a)
  returning tasks.id into ids.task_rpc;
  insert into public.tasks (title, project_id, assignee_user_id)
  values (marker || ' rpc developer task', ids.project_rpc, ids.developer_id)
  returning tasks.id into ids.task_rpc_dev;
  insert into public.tasks (title, project_id, assignee_user_id)
  values (marker || ' wrap client task', ids.project_wrap, ids.client_a)
  returning tasks.id into ids.task_wrap;
  insert into public.tasks (title, project_id, assignee_user_id)
  values (marker || ' wrap developer task', ids.project_wrap, ids.developer_id)
  returning tasks.id into ids.task_wrap_dev;

  perform pg_temp.restore_postgres();
  if current_user is distinct from 'postgres' or auth.uid() is not null then
    raise exception 'Historical status changes must run as postgres with no user id. current_user=%, auth.uid()=%', current_user, auth.uid();
  end if;

  update public.profiles
  set status = 'inactive'
  where profiles.id in (ids.client_clear, ids.client_replace);

  delete from public.clients
  where clients.user_id = ids.former_id;

  update public.profiles
  set role = 'developer'
  where profiles.id = ids.former_id;

  insert into public.employees (user_id, employee_code)
  values (ids.former_id, 'ELF-' || left(replace(ids.former_id::text, '-', ''), 8));

  if not exists (
    select 1
    from public.projects
    where projects.id = ids.project_former
      and projects.client_user_id = ids.former_id
      and projects.developer_user_id = ids.developer_id
      and projects.employer_user_id = ids.employer_id
  ) or not exists (
    select 1
    from public.profiles
    where profiles.id = ids.former_id
      and profiles.role = 'developer'
      and profiles.status = 'active'
  ) or not exists (
    select 1
    from public.profiles
    where profiles.id = ids.client_clear
      and profiles.role = 'client'
      and profiles.status = 'inactive'
  ) or not exists (
    select 1
    from public.projects
    where projects.id = ids.project_clear
      and projects.client_user_id = ids.client_clear
  ) or not exists (
    select 1
    from public.profiles
    where profiles.id = ids.client_hist
      and profiles.role = 'client'
      and profiles.status = 'active'
  ) then
    raise exception 'A historical client association was not preserved through deactivation or the former-client role change.';
  end if;

  insert into pg_temp.eligibility_ids
  select (ids).*;
end
$fixtures$;

do $tests$
declare
  ids pg_temp.eligibility_ids%rowtype;
  marker text;
  err text;
  write_state text;
  new_id integer;
  task_assignee uuid;
  other_assignee uuid;
  project_row record;
  seen_before record;
  seen_after record;
  grant_count integer;
  grant_count_after integer;
  unrelated_client uuid;
  function_oid oid;
begin
  perform pg_temp.restore_postgres();
  perform set_config('search_path', 'pg_temp, public', true);

  select * into ids from pg_temp.eligibility_ids;
  if not found then
    raise exception 'The fixture row was not written to pg_temp.eligibility_ids.';
  end if;

  select projects.name into marker
  from public.projects
  where projects.id = ids.project_hist;
  marker := split_part(marker, ' hist', 1);

  insert into pg_temp.eligibility_definitions
  select 'reassign_project_client', pg_get_functiondef(to_regprocedure('public.reassign_project_client(text,uuid)'))
  union all
  select 'revoke_project_access', pg_get_functiondef(to_regprocedure('public.revoke_project_access(text,uuid,boolean)'))
  union all
  select 'clear_project_client', pg_get_functiondef(to_regprocedure('public.clear_project_client(text,uuid)'))
  union all
  select 'reassign_project_client_expected', pg_get_functiondef(to_regprocedure('public.reassign_project_client_expected(text,uuid,uuid)'));

  select inserted.project_id, inserted.err
    into new_id, err
  from pg_temp.insert_project(
    ids.admin_id, ids.lead_id, marker || ' inserted active',
    ids.client_b, ids.employer_id, ids.developer_id
  ) as inserted;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    1, '1 insert active client',
    err is null
      and exists (
        select 1
        from public.projects
        where projects.id = new_id
          and projects.client_user_id = ids.client_b
          and projects.employer_user_id = ids.employer_id
      )
      and exists (
        select 1 from public.access_grants
        where user_id = ids.client_b
          and resource = 'projects'
          and btrim(record_id) = new_id::text
      ),
    'Atomic project creation stored the active client and created the required grant.',
    coalesce(err, 'The created client, employer, or grant was unexpected.')
  );

  select inserted.project_id, inserted.err
    into new_id, err
  from pg_temp.insert_project(
    ids.admin_id, ids.lead_id, marker || ' inserted null',
    null, ids.employer_id, ids.developer_id
  ) as inserted;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    2, '2 insert null client',
    err is null
      and exists (
        select 1
        from public.projects
        where projects.id = new_id
          and projects.client_user_id is null
      ),
    'The administrator insert stored a null client.',
    coalesce(err, 'The inserted client was not null.')
  );

  select inserted.err into err
  from pg_temp.insert_project(
    ids.admin_id, ids.lead_id, marker || ' inserted inactive',
    ids.client_inactive, ids.employer_id, ids.developer_id
  ) as inserted;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    3, '3 insert inactive client',
    err is not null
      and strpos(lower(err), 'choose a client account') > 0
      and not exists (select 1 from public.projects where name = marker || ' inserted inactive'),
    'The inactive-client insert was rejected and no project row was created.',
    coalesce(err, 'The inactive-client insert was accepted.')
  );

  select inserted.err into err
  from pg_temp.insert_project(
    ids.admin_id, ids.lead_id, marker || ' inserted verify',
    ids.client_verify, ids.employer_id, ids.developer_id
  ) as inserted;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    4, '4 insert pending verification client',
    err is not null
      and strpos(lower(err), 'choose a client account') > 0
      and not exists (select 1 from public.projects where name = marker || ' inserted verify'),
    'The pending-verification insert was rejected and no project row was created.',
    coalesce(err, 'The pending-verification insert was accepted.')
  );

  select inserted.err into err
  from pg_temp.insert_project(
    ids.admin_id, ids.lead_id, marker || ' inserted approval',
    ids.client_approval, ids.employer_id, ids.developer_id
  ) as inserted;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    5, '5 insert pending approval client',
    err is not null
      and strpos(lower(err), 'choose a client account') > 0
      and not exists (select 1 from public.projects where name = marker || ' inserted approval'),
    'The pending-approval insert was rejected and no project row was created.',
    coalesce(err, 'The pending-approval insert was accepted.')
  );

  select inserted.err into err
  from pg_temp.insert_project(
    ids.admin_id, ids.lead_id, marker || ' inserted rejected',
    ids.client_rejected, ids.employer_id, ids.developer_id
  ) as inserted;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    6, '6 insert rejected client',
    err is not null
      and strpos(lower(err), 'choose a client account') > 0
      and not exists (select 1 from public.projects where name = marker || ' inserted rejected'),
    'The rejected-client insert was rejected and no project row was created.',
    coalesce(err, 'The rejected-client insert was accepted.')
  );

  select inserted.err into err
  from pg_temp.insert_project(
    ids.admin_id, ids.lead_id, marker || ' inserted developer',
    ids.developer_id, ids.employer_id, ids.developer_id
  ) as inserted;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    7, '7 insert developer as client',
    err is not null
      and strpos(lower(err), 'choose a client account') > 0
      and not exists (select 1 from public.projects where name = marker || ' inserted developer'),
    'The developer insert was rejected and no project row was created.',
    coalesce(err, 'The developer insert was accepted.')
  );

  select inserted.err into err
  from pg_temp.insert_project(
    ids.admin_id, ids.lead_id, marker || ' inserted employer',
    ids.employer_id, ids.employer_id, ids.developer_id
  ) as inserted;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    8, '8 insert employer as client',
    err is not null
      and strpos(lower(err), 'choose a client account') > 0
      and not exists (select 1 from public.projects where name = marker || ' inserted employer'),
    'The employer insert was rejected and no project row was created.',
    coalesce(err, 'The employer insert was accepted.')
  );

  select inserted.err into err
  from pg_temp.insert_project(
    ids.admin_id, ids.lead_id, marker || ' inserted admin',
    ids.admin_id, ids.employer_id, ids.developer_id
  ) as inserted;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    9, '9 insert administrator as client',
    err is not null
      and strpos(lower(err), 'choose a client account') > 0
      and not exists (select 1 from public.projects where name = marker || ' inserted admin'),
    'The administrator insert was rejected and no project row was created.',
    coalesce(err, 'The administrator insert was accepted.')
  );

  select inserted.err into err
  from pg_temp.insert_project(
    ids.admin_id, ids.lead_id, marker || ' inserted missing',
    ids.missing_id, ids.employer_id, ids.developer_id
  ) as inserted;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    10, '10 insert missing profile',
    err is not null
      and strpos(lower(err), 'choose a client account') > 0
      and not exists (select 1 from public.projects where name = marker || ' inserted missing'),
    'The missing-profile insert was rejected by eligibility and no project row was created.',
    coalesce(err, 'The missing-profile insert was accepted.')
  );

  select denied.err, denied.write_state into err, write_state
  from pg_temp.set_client(ids.admin_id, ids.project_open, ids.client_b) as denied;
  perform pg_temp.restore_postgres();
  select projects.client_user_id, projects.developer_user_id, projects.employer_user_id
    into project_row
  from public.projects
  where projects.id = ids.project_open;
  perform pg_temp.record_result(
    11, '11 assign active client to unlinked project',
    write_state = '42501'
      and project_row.client_user_id is null
      and project_row.developer_user_id = ids.developer_id
      and project_row.employer_user_id = ids.employer_id
      and not exists (
        select 1 from public.access_grants
        where user_id = ids.client_b
          and resource = 'projects'
          and btrim(record_id) = ids.project_open::text
      ),
    'The authenticated direct assignment was rejected with SQLSTATE 42501 and the unlinked project stayed unchanged.',
    coalesce(err, 'The authenticated direct assignment was accepted or changed the unlinked project.')
  );

  select denied.err, denied.write_state into err, write_state
  from pg_temp.set_client(ids.admin_id, ids.project_swap, ids.client_c) as denied;
  perform pg_temp.restore_postgres();
  select projects.client_user_id, projects.developer_user_id, projects.employer_user_id
    into project_row
  from public.projects
  where projects.id = ids.project_swap;
  perform pg_temp.record_result(
    12, '12 replace client with another active client',
    write_state = '42501'
      and project_row.client_user_id = ids.client_a
      and project_row.developer_user_id = ids.developer_id
      and project_row.employer_user_id = ids.employer_id
      and exists (
        select 1 from public.access_grants
        where user_id = ids.client_a
          and resource = 'projects'
          and btrim(record_id) = ids.project_swap::text
      )
      and not exists (
        select 1 from public.access_grants
        where user_id = ids.client_c
          and resource = 'projects'
          and btrim(record_id) = ids.project_swap::text
      ),
    'The authenticated direct replacement was rejected with SQLSTATE 42501 and the previous relationships stayed.',
    coalesce(err, 'The authenticated direct replacement was accepted or changed a relationship.')
  );

  select denied.err, denied.write_state into err, write_state
  from pg_temp.set_client(ids.admin_id, ids.project_guard, ids.client_inactive) as denied;
  perform pg_temp.restore_postgres();
  select projects.client_user_id, projects.developer_user_id, projects.employer_user_id
    into project_row
  from public.projects
  where projects.id = ids.project_guard;
  select tasks.assignee_user_id into task_assignee from public.tasks where tasks.id = ids.task_guard;
  perform pg_temp.record_result(
    13, '13 replace client with inactive client',
    write_state = '42501'
      and project_row.client_user_id = ids.client_a
      and project_row.developer_user_id = ids.developer_id
      and project_row.employer_user_id = ids.employer_id
      and task_assignee = ids.client_a,
    'The authenticated inactive replacement was rejected with SQLSTATE 42501 before eligibility validation, and the guard project stayed unchanged.',
    coalesce(err, 'The authenticated inactive replacement was accepted or changed the guard project.')
  );

  select denied.err, denied.write_state into err, write_state
  from pg_temp.set_client(ids.admin_id, ids.project_guard, ids.client_verify) as denied;
  perform pg_temp.restore_postgres();
  select projects.client_user_id, projects.developer_user_id, projects.employer_user_id
    into project_row
  from public.projects
  where projects.id = ids.project_guard;
  perform pg_temp.record_result(
    14, '14 replace client with pending verification client',
    write_state = '42501'
      and project_row.client_user_id = ids.client_a
      and project_row.developer_user_id = ids.developer_id
      and project_row.employer_user_id = ids.employer_id
      and exists (
        select 1 from public.access_grants
        where user_id = ids.client_a and resource = 'projects' and btrim(record_id) = ids.project_guard::text
      ),
    'The authenticated pending-verification replacement was rejected with SQLSTATE 42501 and the previous relationships stayed.',
    coalesce(err, 'The authenticated pending-verification replacement was accepted or changed a relationship.')
  );

  select denied.err, denied.write_state into err, write_state
  from pg_temp.set_client(ids.admin_id, ids.project_guard, ids.client_approval) as denied;
  perform pg_temp.restore_postgres();
  select projects.client_user_id, projects.developer_user_id, projects.employer_user_id
    into project_row
  from public.projects
  where projects.id = ids.project_guard;
  perform pg_temp.record_result(
    15, '15 replace client with pending approval client',
    write_state = '42501'
      and project_row.client_user_id = ids.client_a
      and project_row.developer_user_id = ids.developer_id
      and project_row.employer_user_id = ids.employer_id
      and exists (
        select 1 from public.access_grants
        where user_id = ids.client_a and resource = 'projects' and btrim(record_id) = ids.project_guard::text
      ),
    'The authenticated pending-approval replacement was rejected with SQLSTATE 42501 and the previous relationships stayed.',
    coalesce(err, 'The authenticated pending-approval replacement was accepted or changed a relationship.')
  );

  select denied.err, denied.write_state into err, write_state
  from pg_temp.set_client(ids.admin_id, ids.project_guard, ids.client_rejected) as denied;
  perform pg_temp.restore_postgres();
  select projects.client_user_id, projects.developer_user_id, projects.employer_user_id
    into project_row
  from public.projects
  where projects.id = ids.project_guard;
  perform pg_temp.record_result(
    16, '16 replace client with rejected client',
    write_state = '42501'
      and project_row.client_user_id = ids.client_a
      and project_row.developer_user_id = ids.developer_id
      and project_row.employer_user_id = ids.employer_id
      and exists (
        select 1 from public.access_grants
        where user_id = ids.client_a and resource = 'projects' and btrim(record_id) = ids.project_guard::text
      ),
    'The authenticated rejected-client replacement was rejected with SQLSTATE 42501 and the previous relationships stayed.',
    coalesce(err, 'The authenticated rejected-client replacement was accepted or changed a relationship.')
  );

  select denied.err, denied.write_state into err, write_state
  from pg_temp.set_client(ids.admin_id, ids.project_guard, ids.developer_id) as denied;
  perform pg_temp.restore_postgres();
  select projects.client_user_id, projects.developer_user_id, projects.employer_user_id
    into project_row
  from public.projects
  where projects.id = ids.project_guard;
  select tasks.assignee_user_id into task_assignee from public.tasks where tasks.id = ids.task_guard_dev;
  perform pg_temp.record_result(
    17, '17 replace client with non-client profile',
    write_state = '42501'
      and project_row.client_user_id = ids.client_a
      and project_row.developer_user_id = ids.developer_id
      and project_row.employer_user_id = ids.employer_id
      and exists (
        select 1 from public.access_grants
        where user_id = ids.client_a and resource = 'projects' and btrim(record_id) = ids.project_guard::text
      )
      and exists (
        select 1 from public.project_assignments
        where project_id = ids.project_guard and user_id = ids.client_a
      )
      and task_assignee = ids.developer_id,
    'The authenticated non-client replacement was rejected with SQLSTATE 42501 and the guard relationships stayed.',
    coalesce(err, 'The authenticated non-client replacement was accepted or changed a guard relationship.')
  );

  select denied.err, denied.write_state into err, write_state
  from pg_temp.set_client(ids.admin_id, ids.project_remove, null) as denied;
  perform pg_temp.restore_postgres();
  select projects.client_user_id, projects.developer_user_id, projects.employer_user_id
    into project_row
  from public.projects
  where projects.id = ids.project_remove;
  perform pg_temp.record_result(
    18, '18 clear client by direct update',
    write_state = '42501'
      and project_row.client_user_id = ids.client_a
      and project_row.developer_user_id = ids.developer_id
      and project_row.employer_user_id = ids.employer_id
      and exists (
        select 1 from public.access_grants
        where user_id = ids.client_a and resource = 'projects' and btrim(record_id) = ids.project_remove::text
      ),
    'The authenticated direct clear was rejected with SQLSTATE 42501 and the previous client and grant stayed.',
    coalesce(err, 'The authenticated direct clear was accepted or changed more than the denied write.')
  );

  select * into seen_before
  from pg_temp.visibility(ids.client_hist, ids.project_hist);
  perform pg_temp.restore_postgres();
  if current_user is distinct from 'postgres' or auth.uid() is not null then
    raise exception 'Deactivation must run as postgres with no user id. current_user=%, auth.uid()=%', current_user, auth.uid();
  end if;
  update public.profiles
  set status = 'inactive'
  where profiles.id = ids.client_hist;
  select projects.client_user_id, projects.developer_user_id, projects.employer_user_id
    into project_row
  from public.projects
  where projects.id = ids.project_hist;
  select tasks.assignee_user_id into task_assignee from public.tasks where tasks.id = ids.task_hist;
  perform pg_temp.record_result(
    19, '19 deactivation preserves the association',
    project_row.client_user_id = ids.client_hist
      and project_row.developer_user_id = ids.developer_id
      and project_row.employer_user_id = ids.employer_id
      and exists (
        select 1 from public.access_grants
        where user_id = ids.client_hist and resource = 'projects' and btrim(record_id) = ids.project_hist::text
      )
      and exists (
        select 1 from public.project_assignments
        where project_id = ids.project_hist and user_id = ids.client_hist
      )
      and exists (
        select 1 from public.project_assignments
        where project_id = ids.project_hist and user_id = ids.developer_id
      )
      and task_assignee = ids.client_hist
      and exists (
        select 1 from public.profiles
        where id = ids.client_hist and status = 'inactive' and role = 'client'
      ),
    'Deactivation left the client, grant, membership, task, developer, and employer in place.',
    'Deactivation changed a historical project relationship.'
  );

  select denied.err, denied.write_state into err, write_state
  from pg_temp.set_client(ids.admin_id, ids.project_hist, ids.client_hist) as denied;
  perform pg_temp.restore_postgres();
  select projects.client_user_id, projects.developer_user_id, projects.employer_user_id
    into project_row
  from public.projects
  where projects.id = ids.project_hist;
  perform pg_temp.record_result(
    20, '20 repeat unchanged inactive client',
    write_state = '42501'
      and project_row.client_user_id = ids.client_hist
      and project_row.developer_user_id = ids.developer_id
      and project_row.employer_user_id = ids.employer_id,
    'Repeating the inactive client id as authenticated was rejected with SQLSTATE 42501 and the historical association stayed.',
    coalesce(err, 'The authenticated unchanged inactive-client write was accepted or changed the historical project.')
  );

  select denied.err, denied.write_state into err, write_state
  from pg_temp.privileged_set_client(ids.project_priv_hist, ids.client_hist) as denied;
  perform pg_temp.restore_postgres();
  select projects.client_user_id, projects.developer_user_id, projects.employer_user_id
    into project_row
  from public.projects
  where projects.id = ids.project_priv_hist;
  perform pg_temp.record_result(
    40, '40 privileged unchanged historical inactive association accepted',
    err is null
      and project_row.client_user_id = ids.client_hist
      and project_row.developer_user_id = ids.developer_id
      and project_row.employer_user_id = ids.employer_id
      and exists (
        select 1 from public.profiles
        where id = ids.client_hist and status = 'inactive' and role = 'client'
      ),
    'A postgres fixture write kept an unchanged historical inactive client association.',
    coalesce(err, 'The privileged unchanged historical association was rejected or changed.')
  );

  err := pg_temp.set_name(ids.admin_id, ids.project_hist, marker || ' hist renamed');
  perform pg_temp.restore_postgres();
  select projects.name, projects.client_user_id
    into project_row
  from public.projects
  where projects.id = ids.project_hist;
  perform pg_temp.record_result(
    21, '21 update unrelated field',
    err is null
      and project_row.name = marker || ' hist renamed'
      and project_row.client_user_id = ids.client_hist,
    'A name update that does not mention client_user_id succeeded.',
    coalesce(err, 'The unrelated update changed the client or did not save the name.')
  );

  err := pg_temp.call_reassign(ids.admin_id, ids.project_hist, ids.client_hist);
  perform pg_temp.restore_postgres();
  select projects.client_user_id, projects.developer_user_id, projects.employer_user_id
    into project_row
  from public.projects
  where projects.id = ids.project_hist;
  select tasks.assignee_user_id into task_assignee from public.tasks where tasks.id = ids.task_hist_dev;
  perform pg_temp.record_result(
    22, '22 same-client reassignment of inactive client',
    err is null
      and project_row.client_user_id = ids.client_hist
      and project_row.developer_user_id = ids.developer_id
      and project_row.employer_user_id = ids.employer_id
      and exists (
        select 1 from public.access_grants
        where user_id = ids.client_hist and resource = 'projects' and btrim(record_id) = ids.project_hist::text
      )
      and exists (
        select 1 from public.project_assignments
        where project_id = ids.project_hist and user_id = ids.client_hist
      )
      and task_assignee = ids.developer_id,
    'The same-client call kept the inactive association, grant, membership, task, and developer.',
    coalesce(err, 'The same-client call changed a historical relationship.')
  );

  err := pg_temp.call_clear(ids.admin_id, ids.project_clear, ids.client_clear);
  perform pg_temp.restore_postgres();
  select projects.client_user_id, projects.developer_user_id, projects.employer_user_id
    into project_row
  from public.projects
  where projects.id = ids.project_clear;
  select tasks.assignee_user_id into task_assignee from public.tasks where tasks.id = ids.task_clear;
  perform pg_temp.record_result(
    23, '23 clear inactive client',
    err is null
      and project_row.client_user_id is null
      and project_row.developer_user_id = ids.developer_id
      and project_row.employer_user_id = ids.employer_id
      and not exists (
        select 1 from public.access_grants
        where user_id = ids.client_clear and resource = 'projects' and btrim(record_id) = ids.project_clear::text
      )
      and not exists (
        select 1 from public.project_assignments
        where project_id = ids.project_clear and user_id = ids.client_clear
      )
      and task_assignee = ids.client_clear,
    'Clearing the inactive client removed the column, grant, and client membership, and left the task, developer, and employer.',
    coalesce(err, 'The inactive client was not cleared with the expected relationship result.')
  );

  err := pg_temp.call_expected(ids.admin_id, ids.project_replace, ids.client_replace, ids.client_b);
  perform pg_temp.restore_postgres();
  select projects.client_user_id, projects.developer_user_id, projects.employer_user_id
    into project_row
  from public.projects
  where projects.id = ids.project_replace;
  select tasks.assignee_user_id into task_assignee from public.tasks where tasks.id = ids.task_replace;
  perform pg_temp.record_result(
    24, '24 replace inactive client with active client',
    err is null
      and project_row.client_user_id = ids.client_b
      and project_row.developer_user_id = ids.developer_id
      and project_row.employer_user_id = ids.employer_id
      and not exists (
        select 1 from public.access_grants
        where user_id = ids.client_replace and resource = 'projects' and btrim(record_id) = ids.project_replace::text
      )
      and exists (
        select 1 from public.access_grants
        where user_id = ids.client_b and resource = 'projects' and btrim(record_id) = ids.project_replace::text
      )
      and exists (
        select 1 from public.project_assignments
        where project_id = ids.project_replace and user_id = ids.developer_id
      )
      and task_assignee = ids.client_replace,
    'The guarded call replaced the inactive client with an active client and kept the developer, employer, and task.',
    coalesce(err, 'The inactive client was not replaced by the active client as expected.')
  );

  select projects.client_user_id, projects.developer_user_id, projects.employer_user_id
    into project_row
  from public.projects
  where projects.id = ids.project_former;
  select tasks.assignee_user_id into task_assignee from public.tasks where tasks.id = ids.task_former;
  perform pg_temp.record_result(
    25, '25 former client association remains',
    project_row.client_user_id = ids.former_id
      and project_row.developer_user_id = ids.developer_id
      and project_row.employer_user_id = ids.employer_id
      and exists (
        select 1 from public.profiles
        where id = ids.former_id and role = 'developer' and status = 'active'
      )
      and exists (
        select 1 from public.access_grants
        where user_id = ids.former_id and resource = 'projects' and btrim(record_id) = ids.project_former::text
      )
      and exists (
        select 1 from public.project_assignments
        where project_id = ids.project_former and user_id = ids.former_id
      )
      and task_assignee = ids.former_id,
    'The former client remains the historical project client after becoming an active developer.',
    'The former-client association, grant, membership, or task did not survive the role change.'
  );

  select inserted.err into err
  from pg_temp.insert_project(
    ids.admin_id, ids.lead_id, marker || ' inserted former',
    ids.former_id, ids.employer_id, ids.developer_id
  ) as inserted;
  perform pg_temp.restore_postgres();
  select projects.client_user_id into project_row
  from public.projects
  where projects.id = ids.project_former;
  perform pg_temp.record_result(
    26, '26 reject former client as a new client',
    err is not null
      and strpos(lower(err), 'choose a client account') > 0
      and not exists (select 1 from public.projects where name = marker || ' inserted former')
      and project_row.client_user_id = ids.former_id,
    'A new assignment of the former client was rejected and the historical project stayed.',
    coalesce(err, 'The former client was accepted as a new project client.')
  );

  select * into seen_after
  from pg_temp.visibility(ids.client_hist, ids.project_hist);
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    27, '27 inactive client cannot read the project',
    seen_before.err is null
      and seen_before.can_read is true
      and seen_before.project_rows = 1
      and seen_after.err is null
      and seen_after.can_read is false
      and seen_after.project_rows = 0,
    'The client could read the project while active and cannot read it while inactive.',
    coalesce(seen_before.err, seen_after.err, 'Visibility did not change from allowed to denied across deactivation.')
  );

  select count(*)::integer into grant_count
  from public.access_grants
  where user_id = ids.client_hist
    and resource = 'projects'
    and btrim(record_id) = ids.project_hist::text;
  perform pg_temp.restore_postgres();
  if current_user is distinct from 'postgres' or auth.uid() is not null then
    raise exception 'Reactivation must run as postgres with no user id. current_user=%, auth.uid()=%', current_user, auth.uid();
  end if;
  update public.profiles
  set status = 'active'
  where profiles.id = ids.client_hist;
  select count(*)::integer into grant_count_after
  from public.access_grants
  where user_id = ids.client_hist
    and resource = 'projects'
    and btrim(record_id) = ids.project_hist::text;
  select projects.client_user_id into project_row
  from public.projects
  where projects.id = ids.project_hist;
  select * into seen_after
  from pg_temp.visibility(ids.client_hist, ids.project_hist);
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    28, '28 reactivation restores existing access',
    project_row.client_user_id = ids.client_hist
      and grant_count = 1
      and grant_count_after = 1
      and seen_after.err is null
      and seen_after.can_read is true
      and seen_after.project_rows = 1,
    'Reactivation restored read access through the existing association and did not add a grant.',
    coalesce(seen_after.err, 'Reactivation did not restore access, or it created another grant or client association.')
  );

  select projects.client_user_id into unrelated_client
  from public.projects
  where projects.id = ids.project_unrelated;
  err := pg_temp.call_reassign(ids.admin_id, ids.project_rpc, ids.client_inactive);
  perform pg_temp.restore_postgres();
  select projects.client_user_id, projects.developer_user_id, projects.employer_user_id
    into project_row
  from public.projects
  where projects.id = ids.project_rpc;
  select tasks.assignee_user_id into task_assignee from public.tasks where tasks.id = ids.task_rpc;
  select tasks.assignee_user_id into other_assignee from public.tasks where tasks.id = ids.task_rpc_dev;
  perform pg_temp.record_result(
    29, '29 original reassignment rolls back an inactive target',
    err is not null
      and strpos(lower(err), 'choose a client account') > 0
      and project_row.client_user_id = ids.client_a
      and project_row.developer_user_id = ids.developer_id
      and project_row.employer_user_id = ids.employer_id
      and exists (
        select 1 from public.access_grants
        where user_id = ids.client_a and resource = 'projects' and btrim(record_id) = ids.project_rpc::text
      )
      and not exists (
        select 1 from public.access_grants
        where user_id = ids.client_inactive and resource = 'projects' and btrim(record_id) = ids.project_rpc::text
      )
      and exists (
        select 1 from public.project_assignments
        where project_id = ids.project_rpc and user_id = ids.client_a
      )
      and exists (
        select 1 from public.project_assignments
        where project_id = ids.project_rpc and user_id = ids.developer_id
      )
      and task_assignee = ids.client_a
      and other_assignee = ids.developer_id
      and unrelated_client = ids.client_b,
    'The inactive target was rejected and the previous client, grants, memberships, tasks, developer, employer, and unrelated project stayed.',
    coalesce(err, 'The original reassignment accepted the inactive client or left cleanup behind.')
  );

  err := pg_temp.call_expected(ids.admin_id, ids.project_wrap, ids.client_a, ids.client_inactive);
  perform pg_temp.restore_postgres();
  select projects.client_user_id, projects.developer_user_id, projects.employer_user_id
    into project_row
  from public.projects
  where projects.id = ids.project_wrap;
  select tasks.assignee_user_id into task_assignee from public.tasks where tasks.id = ids.task_wrap;
  select tasks.assignee_user_id into other_assignee from public.tasks where tasks.id = ids.task_wrap_dev;
  select projects.client_user_id into unrelated_client
  from public.projects
  where projects.id = ids.project_unrelated;
  perform pg_temp.record_result(
    30, '30 guarded reassignment rolls back an inactive target',
    err is not null
      and strpos(lower(err), 'choose a client account') > 0
      and project_row.client_user_id = ids.client_a
      and project_row.developer_user_id = ids.developer_id
      and project_row.employer_user_id = ids.employer_id
      and exists (
        select 1 from public.access_grants
        where user_id = ids.client_a and resource = 'projects' and btrim(record_id) = ids.project_wrap::text
      )
      and not exists (
        select 1 from public.access_grants
        where user_id = ids.client_inactive and resource = 'projects' and btrim(record_id) = ids.project_wrap::text
      )
      and exists (
        select 1 from public.project_assignments
        where project_id = ids.project_wrap and user_id = ids.client_a
      )
      and exists (
        select 1 from public.project_assignments
        where project_id = ids.project_wrap and user_id = ids.developer_id
      )
      and task_assignee = ids.client_a
      and other_assignee = ids.developer_id
      and unrelated_client = ids.client_b,
    'The guarded inactive target was rejected and the previous relationships stayed.',
    coalesce(err, 'The guarded reassignment accepted the inactive client or left cleanup behind.')
  );

  function_oid := to_regprocedure('public.projects_guard_client_eligibility()');
  perform pg_temp.record_result(
    31, '31 trigger execution privileges',
    function_oid is not null
      and has_function_privilege('postgres', function_oid, 'EXECUTE')
      and has_function_privilege('authenticated', function_oid, 'EXECUTE')
      and not has_function_privilege('anon', function_oid, 'EXECUTE')
      and not has_function_privilege('service_role', function_oid, 'EXECUTE')
      and not has_function_privilege('public', function_oid, 'EXECUTE'),
    'postgres and authenticated can execute the trigger function. anon, service_role, and public cannot.',
    'The trigger function execution privileges are not limited to postgres and authenticated.'
  );

  perform pg_temp.record_result(
    32, '32 existing RPC definitions unchanged',
    pg_get_functiondef(to_regprocedure('public.reassign_project_client(text,uuid)'))
      is not distinct from (select definition from pg_temp.eligibility_definitions where function_name = 'reassign_project_client')
      and pg_get_functiondef(to_regprocedure('public.revoke_project_access(text,uuid,boolean)'))
      is not distinct from (select definition from pg_temp.eligibility_definitions where function_name = 'revoke_project_access')
      and pg_get_functiondef(to_regprocedure('public.clear_project_client(text,uuid)'))
      is not distinct from (select definition from pg_temp.eligibility_definitions where function_name = 'clear_project_client')
      and pg_get_functiondef(to_regprocedure('public.reassign_project_client_expected(text,uuid,uuid)'))
      is not distinct from (select definition from pg_temp.eligibility_definitions where function_name = 'reassign_project_client_expected'),
    'The captured definitions of all four existing RPCs are unchanged.',
    'One of the four existing RPC definitions changed during this test.'
  );

  select denied.err, denied.write_state into err, write_state
  from pg_temp.privileged_set_client(ids.project_priv_open, ids.client_b) as denied;
  perform pg_temp.restore_postgres();
  select projects.client_user_id, projects.developer_user_id, projects.employer_user_id
    into project_row
  from public.projects
  where projects.id = ids.project_priv_open;
  perform pg_temp.record_result(
    33, '33 privileged active client association accepted',
    err is null
      and project_row.client_user_id = ids.client_b
      and project_row.developer_user_id = ids.developer_id
      and project_row.employer_user_id = ids.employer_id,
    'A postgres fixture write accepted a new active client association through the eligibility trigger.',
    coalesce(err, 'The privileged active-client association was rejected or changed another column.')
  );

  select denied.err, denied.write_state into err, write_state
  from pg_temp.privileged_set_client(ids.project_priv_active, ids.client_inactive) as denied;
  perform pg_temp.restore_postgres();
  select projects.client_user_id into project_row
  from public.projects
  where projects.id = ids.project_priv_active;
  perform pg_temp.record_result(
    34, '34 privileged inactive client association rejected',
    err is not null
      and strpos(lower(err), 'choose a client account') > 0
      and project_row.client_user_id = ids.client_a,
    'A postgres fixture write was rejected by eligibility for an inactive client.',
    coalesce(err, 'The privileged inactive-client association was accepted.')
  );

  select denied.err, denied.write_state into err, write_state
  from pg_temp.privileged_set_client(ids.project_priv_active, ids.client_verify) as denied;
  perform pg_temp.restore_postgres();
  select projects.client_user_id into project_row
  from public.projects
  where projects.id = ids.project_priv_active;
  perform pg_temp.record_result(
    35, '35 privileged pending-verification client rejected',
    err is not null
      and strpos(lower(err), 'choose a client account') > 0
      and project_row.client_user_id = ids.client_a,
    'A postgres fixture write was rejected by eligibility for a pending-verification client.',
    coalesce(err, 'The privileged pending-verification association was accepted.')
  );

  select denied.err, denied.write_state into err, write_state
  from pg_temp.privileged_set_client(ids.project_priv_active, ids.client_approval) as denied;
  perform pg_temp.restore_postgres();
  select projects.client_user_id into project_row
  from public.projects
  where projects.id = ids.project_priv_active;
  perform pg_temp.record_result(
    36, '36 privileged pending-approval client rejected',
    err is not null
      and strpos(lower(err), 'choose a client account') > 0
      and project_row.client_user_id = ids.client_a,
    'A postgres fixture write was rejected by eligibility for a pending-approval client.',
    coalesce(err, 'The privileged pending-approval association was accepted.')
  );

  select denied.err, denied.write_state into err, write_state
  from pg_temp.privileged_set_client(ids.project_priv_active, ids.client_rejected) as denied;
  perform pg_temp.restore_postgres();
  select projects.client_user_id into project_row
  from public.projects
  where projects.id = ids.project_priv_active;
  perform pg_temp.record_result(
    37, '37 privileged rejected client rejected',
    err is not null
      and strpos(lower(err), 'choose a client account') > 0
      and project_row.client_user_id = ids.client_a,
    'A postgres fixture write was rejected by eligibility for a rejected client.',
    coalesce(err, 'The privileged rejected-client association was accepted.')
  );

  select denied.err, denied.write_state into err, write_state
  from pg_temp.privileged_set_client(ids.project_priv_active, ids.developer_id) as denied;
  perform pg_temp.restore_postgres();
  select projects.client_user_id, projects.developer_user_id, projects.employer_user_id
    into project_row
  from public.projects
  where projects.id = ids.project_priv_active;
  perform pg_temp.record_result(
    38, '38 privileged non-client profile rejected',
    err is not null
      and strpos(lower(err), 'choose a client account') > 0
      and project_row.client_user_id = ids.client_a
      and project_row.developer_user_id = ids.developer_id
      and project_row.employer_user_id = ids.employer_id,
    'A postgres fixture write was rejected by eligibility for a non-client profile.',
    coalesce(err, 'The privileged non-client association was accepted.')
  );

  select denied.err, denied.write_state into err, write_state
  from pg_temp.privileged_set_client(ids.project_priv_active, null) as denied;
  perform pg_temp.restore_postgres();
  select projects.client_user_id, projects.developer_user_id, projects.employer_user_id
    into project_row
  from public.projects
  where projects.id = ids.project_priv_active;
  perform pg_temp.record_result(
    39, '39 privileged null association accepted',
    err is null
      and project_row.client_user_id is null
      and project_row.developer_user_id = ids.developer_id
      and project_row.employer_user_id = ids.employer_id,
    'A postgres fixture write accepted a null client association through the eligibility trigger.',
    coalesce(err, 'The privileged null association was rejected or changed another column.')
  );

  if (select count(*) from pg_temp.eligibility_results) <> 40 then
    raise exception 'The test recorded % rows instead of 40. A case was skipped.', (select count(*) from pg_temp.eligibility_results);
  end if;

  if exists (select 1 from pg_temp.eligibility_results where result = 'FAIL') then
    raise notice 'ONE OR MORE TESTS FAILED. The next statement rolls every fixture back.';
  else
    raise notice 'ALL TESTS PASSED. The next statement rolls every fixture back.';
  end if;
end
$tests$;

select sort, result, test_id, detail
from pg_temp.eligibility_results
order by sort;

rollback;
