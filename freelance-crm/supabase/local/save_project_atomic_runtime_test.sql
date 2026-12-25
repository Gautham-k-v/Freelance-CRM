-- Runtime tests for public.save_project_atomic(...).
-- Run this whole script once, as postgres, on freelance_crm_concurrency_test.
-- It has no COMMIT. The last statement is ROLLBACK.
-- Fixture writes run as postgres with cleared JWT claims.
-- Authenticated operations set the three JWT claim settings, then SET LOCAL ROLE authenticated.
-- Production-equivalent triggers and constraints stay enabled.
-- This suite does not prove two concurrent transactions.
-- Do not run it against the working postgres database or a hosted project.

begin;

do $precheck$
declare
  function_oid regprocedure;
  owner_name text;
  security_definer boolean;
  search_path_setting text;
  argument_names text[];
  return_type text;
begin
  if current_database() is distinct from 'freelance_crm_concurrency_test' then
    raise exception 'Run this script only on freelance_crm_concurrency_test. Current database is %.', current_database();
  end if;

  if current_user is distinct from 'postgres' then
    raise exception 'Run this script as postgres. Current user is %.', current_user;
  end if;

  function_oid := to_regprocedure(
    'public.save_project_atomic(text,uuid,text,uuid,uuid,text,uuid,text,integer,numeric,text,text,date,date,text)'
  );
  if function_oid is null
    or to_regprocedure('public.reassign_project_client_expected(text,uuid,uuid)') is null
    or to_regprocedure('public.clear_project_client(text,uuid)') is null
    or to_regprocedure('public.is_admin()') is null
    or to_regclass('public.projects') is null
    or to_regclass('public.leads') is null
    or to_regclass('public.employers') is null
  then
    raise exception 'save_project_atomic or a required helper is missing.';
  end if;

  select
    pg_get_userbyid(proc.proowner),
    proc.prosecdef,
    proc.proargnames,
    pg_get_function_result(proc.oid),
    (
      select btrim(split_part(config_item, '=', 2))
      from unnest(proc.proconfig) as config_item
      where split_part(config_item, '=', 1) = 'search_path'
      limit 1
    )
    into owner_name, security_definer, argument_names, return_type, search_path_setting
  from pg_proc as proc
  where proc.oid = function_oid;

  if owner_name is distinct from 'postgres'
    or security_definer is distinct from true
    or search_path_setting is distinct from 'pg_catalog, public, pg_temp'
    or return_type is distinct from 'integer'
    or argument_names is distinct from array[
      'target_project_id',
      'expected_client_id',
      'client_intent',
      'target_client_id',
      'expected_employer_id',
      'employer_intent',
      'target_employer_id',
      'project_name',
      'project_lead_id',
      'project_budget',
      'project_description',
      'project_status',
      'project_start_date',
      'project_deadline',
      'project_scope'
    ]::text[]
    or not has_function_privilege('authenticated', function_oid, 'EXECUTE')
    or has_function_privilege('anon', function_oid, 'EXECUTE')
    or has_function_privilege('service_role', function_oid, 'EXECUTE')
    or has_function_privilege('public', function_oid, 'EXECUTE')
  then
    raise exception 'save_project_atomic is not in the approved security configuration.';
  end if;

  if has_table_privilege('authenticated', 'public.projects', 'UPDATE')
    or has_column_privilege('authenticated', 'public.projects', 'client_user_id', 'UPDATE')
    or has_column_privilege('authenticated', 'public.projects', 'progress', 'UPDATE')
  then
    raise exception 'The hardened project UPDATE privilege matrix is not installed.';
  end if;
end
$precheck$;

drop table if exists pg_temp.save_ids;
drop table if exists pg_temp.save_results;

create temp table save_ids (
  admin_id uuid,
  inactive_admin_id uuid,
  client_a uuid,
  client_b uuid,
  client_inactive uuid,
  developer_id uuid,
  former_client uuid,
  employer_a uuid,
  employer_b uuid,
  employer_inactive uuid,
  lead_id integer,
  project_ordinary integer,
  project_unchanged integer,
  project_stale_unchanged integer,
  project_replace integer,
  project_assign integer,
  project_clear integer,
  project_stale_replace integer,
  project_stale_clear integer,
  project_inactive_client integer,
  project_nonclient integer,
  project_former_replace integer,
  project_former_clear integer,
  project_grants integer,
  project_same_client integer,
  project_employer_assign integer,
  project_employer_replace integer,
  project_employer_remove integer,
  project_stale_employer_unchanged integer,
  project_stale_employer_set integer,
  project_inactive_employer integer,
  project_nonemployer integer,
  project_combined integer,
  project_employer_preserve integer,
  project_rollback integer,
  project_progress integer,
  project_protected integer,
  project_invalid integer,
  project_unrelated integer,
  task_former_replace uuid,
  task_former_clear uuid,
  task_progress uuid
);

create temp table save_results (
  sort integer primary key,
  test_id text not null,
  result text not null,
  detail text not null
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
  insert into pg_temp.save_results
  values (
    result_sort,
    result_name,
    case when passed then 'PASS' else 'FAIL' end,
    case when passed then pass_detail else fail_detail end
  );
end;
$function$;

create or replace function pg_temp.authenticate(actor uuid, jwt_role text default 'authenticated')
returns void
language plpgsql
as $function$
begin
  if actor is null then
    perform set_config('request.jwt.claims', '{}', true);
    perform set_config('request.jwt.claim.sub', '', true);
  else
    perform set_config(
      'request.jwt.claims',
      json_build_object('sub', actor::text, 'role', jwt_role)::text,
      true
    );
    perform set_config('request.jwt.claim.sub', actor::text, true);
  end if;
  perform set_config('request.jwt.claim.role', coalesce(jwt_role, ''), true);
  execute 'set local role authenticated';
end;
$function$;

create or replace function pg_temp.call_save(
  actor uuid,
  project_id integer,
  expected_client uuid,
  client_intent text,
  target_client uuid,
  expected_employer uuid,
  employer_intent text,
  target_employer uuid,
  project_name text,
  lead_id integer,
  budget numeric,
  description text,
  status text,
  start_date date,
  deadline date,
  scope text,
  as_role text default 'authenticated',
  jwt_role text default 'authenticated'
)
returns table (saved_id integer, err text, write_state text)
language plpgsql
as $function$
begin
  if as_role = 'anon' then
    perform set_config('request.jwt.claims', '{}', true);
    perform set_config('request.jwt.claim.sub', '', true);
    perform set_config('request.jwt.claim.role', 'anon', true);
    execute 'set local role anon';
  else
    perform pg_temp.authenticate(actor, jwt_role);
  end if;

  begin
    saved_id := public.save_project_atomic(
      project_id::text,
      expected_client,
      client_intent,
      target_client,
      expected_employer,
      employer_intent,
      target_employer,
      project_name,
      lead_id,
      budget,
      description,
      status,
      start_date,
      deadline,
      scope
    );
    err := null;
    write_state := null;
  exception
    when others then
      saved_id := null;
      err := sqlerrm;
      write_state := SQLSTATE;
  end;
  return next;
end;
$function$;

create or replace function pg_temp.save_current(
  actor uuid,
  project_id integer,
  client_intent text,
  target_client uuid,
  employer_intent text,
  target_employer uuid,
  project_name text default null
)
returns table (saved_id integer, err text, write_state text)
language plpgsql
as $function$
declare
  project_row public.projects%rowtype;
begin
  perform pg_temp.restore_postgres();
  select * into project_row from public.projects where id = project_id;
  return query
  select *
  from pg_temp.call_save(
    actor,
    project_id,
    project_row.client_user_id,
    client_intent,
    target_client,
    project_row.employer_user_id,
    employer_intent,
    target_employer,
    coalesce(project_name, project_row.name),
    project_row.lead_id,
    project_row.budget,
    project_row.description,
    project_row.status,
    project_row.start_date,
    project_row.deadline,
    project_row.scope
  );
end;
$function$;

do $fixtures$
declare
  ids pg_temp.save_ids%rowtype;
  marker text := 'save-atomic-' || left(gen_random_uuid()::text, 8);
begin
  perform pg_temp.restore_postgres();
  if current_user is distinct from 'postgres' or auth.uid() is not null then
    raise exception 'Fixture setup must run as postgres with no user id. current_user=%, auth.uid()=%', current_user, auth.uid();
  end if;
  perform set_config('search_path', 'pg_temp, public', true);

  ids.admin_id := gen_random_uuid();
  ids.inactive_admin_id := gen_random_uuid();
  ids.client_a := gen_random_uuid();
  ids.client_b := gen_random_uuid();
  ids.client_inactive := gen_random_uuid();
  ids.developer_id := gen_random_uuid();
  ids.former_client := gen_random_uuid();
  ids.employer_a := gen_random_uuid();
  ids.employer_b := gen_random_uuid();
  ids.employer_inactive := gen_random_uuid();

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
    'synthetic-save-atomic-not-a-credential',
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
      (ids.client_inactive, 'client-inactive'),
      (ids.developer_id, 'developer'),
      (ids.former_client, 'former'),
      (ids.employer_a, 'employer-a'),
      (ids.employer_b, 'employer-b'),
      (ids.employer_inactive, 'employer-inactive')
  ) as person(id, label);

  insert into public.profiles (id, email, full_name, role, status)
  select
    users.id,
    users.email,
    'Save atomic ' || users.email,
    case users.id
      when ids.admin_id then 'admin'
      when ids.inactive_admin_id then 'admin'
      when ids.developer_id then 'developer'
      when ids.employer_a then 'employer'
      when ids.employer_b then 'employer'
      when ids.employer_inactive then 'employer'
      else 'client'
    end,
    case
      when users.id in (ids.inactive_admin_id, ids.client_inactive, ids.employer_inactive) then 'inactive'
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
    (ids.client_inactive, marker || ' inactive'),
    (ids.former_client, marker || ' former');

  insert into public.employees (user_id, employee_code)
  values (ids.developer_id, 'SAD-' || left(replace(ids.developer_id::text, '-', ''), 8));

  insert into public.employers (user_id, company_name)
  values
    (ids.employer_a, marker || ' employer A'),
    (ids.employer_b, marker || ' employer B'),
    (ids.employer_inactive, marker || ' employer inactive');

  insert into public.leads (name, status)
  values (marker || ' lead', 'new')
  returning leads.id into ids.lead_id;

  insert into public.projects (lead_id, name, budget, status, client_user_id, employer_user_id, developer_user_id)
  values
    (ids.lead_id, marker || ' ordinary', 10, 'pending', ids.client_a, ids.employer_a, ids.developer_id),
    (ids.lead_id, marker || ' unchanged', 10, 'pending', ids.client_a, ids.employer_a, ids.developer_id),
    (ids.lead_id, marker || ' stale unchanged', 10, 'pending', ids.client_a, ids.employer_a, ids.developer_id),
    (ids.lead_id, marker || ' replace', 10, 'pending', ids.client_a, ids.employer_a, ids.developer_id),
    (ids.lead_id, marker || ' assign', 10, 'pending', null, ids.employer_a, ids.developer_id),
    (ids.lead_id, marker || ' clear', 10, 'pending', ids.client_a, ids.employer_a, ids.developer_id),
    (ids.lead_id, marker || ' stale replace', 10, 'pending', ids.client_a, ids.employer_a, ids.developer_id),
    (ids.lead_id, marker || ' stale clear', 10, 'pending', ids.client_a, ids.employer_a, ids.developer_id),
    (ids.lead_id, marker || ' inactive client', 10, 'pending', ids.client_a, ids.employer_a, ids.developer_id),
    (ids.lead_id, marker || ' nonclient', 10, 'pending', ids.client_a, ids.employer_a, ids.developer_id),
    (ids.lead_id, marker || ' former replace', 10, 'pending', ids.former_client, ids.employer_a, ids.developer_id),
    (ids.lead_id, marker || ' former clear', 10, 'pending', ids.former_client, ids.employer_a, ids.developer_id),
    (ids.lead_id, marker || ' grants', 10, 'pending', ids.client_a, ids.employer_a, ids.developer_id),
    (ids.lead_id, marker || ' same client', 10, 'pending', ids.client_a, ids.employer_a, ids.developer_id),
    (ids.lead_id, marker || ' employer assign', 10, 'pending', ids.client_a, null, ids.developer_id),
    (ids.lead_id, marker || ' employer replace', 10, 'pending', ids.client_a, ids.employer_a, ids.developer_id),
    (ids.lead_id, marker || ' employer remove', 10, 'pending', ids.client_a, ids.employer_a, ids.developer_id),
    (ids.lead_id, marker || ' stale employer unchanged', 10, 'pending', ids.client_a, ids.employer_a, ids.developer_id),
    (ids.lead_id, marker || ' stale employer set', 10, 'pending', ids.client_a, ids.employer_a, ids.developer_id),
    (ids.lead_id, marker || ' inactive employer', 10, 'pending', ids.client_a, ids.employer_a, ids.developer_id),
    (ids.lead_id, marker || ' nonemployer', 10, 'pending', ids.client_a, ids.employer_a, ids.developer_id),
    (ids.lead_id, marker || ' combined', 10, 'pending', ids.client_a, ids.employer_a, ids.developer_id),
    (ids.lead_id, marker || ' employer preserve', 10, 'pending', ids.client_a, ids.employer_a, ids.developer_id),
    (ids.lead_id, marker || ' rollback', 10, 'pending', ids.client_a, ids.employer_a, ids.developer_id),
    (ids.lead_id, marker || ' progress', 10, 'pending', ids.client_a, ids.employer_a, ids.developer_id),
    (ids.lead_id, marker || ' protected', 10, 'pending', ids.client_a, ids.employer_a, ids.developer_id),
    (ids.lead_id, marker || ' invalid', 10, 'pending', ids.client_a, ids.employer_a, ids.developer_id),
    (ids.lead_id, marker || ' unrelated', 10, 'pending', ids.client_b, ids.employer_a, ids.developer_id);

  select id into ids.project_ordinary from public.projects where name = marker || ' ordinary';
  select id into ids.project_unchanged from public.projects where name = marker || ' unchanged';
  select id into ids.project_stale_unchanged from public.projects where name = marker || ' stale unchanged';
  select id into ids.project_replace from public.projects where name = marker || ' replace';
  select id into ids.project_assign from public.projects where name = marker || ' assign';
  select id into ids.project_clear from public.projects where name = marker || ' clear';
  select id into ids.project_stale_replace from public.projects where name = marker || ' stale replace';
  select id into ids.project_stale_clear from public.projects where name = marker || ' stale clear';
  select id into ids.project_inactive_client from public.projects where name = marker || ' inactive client';
  select id into ids.project_nonclient from public.projects where name = marker || ' nonclient';
  select id into ids.project_former_replace from public.projects where name = marker || ' former replace';
  select id into ids.project_former_clear from public.projects where name = marker || ' former clear';
  select id into ids.project_grants from public.projects where name = marker || ' grants';
  select id into ids.project_same_client from public.projects where name = marker || ' same client';
  select id into ids.project_employer_assign from public.projects where name = marker || ' employer assign';
  select id into ids.project_employer_replace from public.projects where name = marker || ' employer replace';
  select id into ids.project_employer_remove from public.projects where name = marker || ' employer remove';
  select id into ids.project_stale_employer_unchanged from public.projects where name = marker || ' stale employer unchanged';
  select id into ids.project_stale_employer_set from public.projects where name = marker || ' stale employer set';
  select id into ids.project_inactive_employer from public.projects where name = marker || ' inactive employer';
  select id into ids.project_nonemployer from public.projects where name = marker || ' nonemployer';
  select id into ids.project_combined from public.projects where name = marker || ' combined';
  select id into ids.project_employer_preserve from public.projects where name = marker || ' employer preserve';
  select id into ids.project_rollback from public.projects where name = marker || ' rollback';
  select id into ids.project_progress from public.projects where name = marker || ' progress';
  select id into ids.project_protected from public.projects where name = marker || ' protected';
  select id into ids.project_invalid from public.projects where name = marker || ' invalid';
  select id into ids.project_unrelated from public.projects where name = marker || ' unrelated';

  insert into public.access_grants (user_id, resource, record_id)
  select person.user_id, 'projects', project_row.id::text
  from public.projects as project_row
  cross join (
    values (ids.client_a), (ids.developer_id)
  ) as person(user_id)
  where project_row.lead_id = ids.lead_id
    and project_row.client_user_id = ids.client_a;

  insert into public.access_grants (user_id, resource, record_id)
  values
    (ids.client_b, 'projects', ids.project_unrelated::text),
    (ids.developer_id, 'projects', ids.project_unrelated::text),
    (ids.developer_id, 'projects', ids.project_assign::text),
    (ids.former_client, 'projects', ids.project_former_replace::text),
    (ids.former_client, 'projects', ids.project_former_clear::text),
    (ids.developer_id, 'projects', ids.project_former_replace::text),
    (ids.developer_id, 'projects', ids.project_former_clear::text);

  insert into public.project_assignments (project_id, user_id)
  select project_row.id, ids.client_a
  from public.projects as project_row
  where project_row.lead_id = ids.lead_id
    and project_row.client_user_id = ids.client_a;

  insert into public.project_assignments (project_id, user_id)
  values
    (ids.project_unrelated, ids.client_b),
    (ids.project_former_replace, ids.former_client),
    (ids.project_former_clear, ids.former_client),
    (ids.project_former_replace, ids.developer_id),
    (ids.project_former_clear, ids.developer_id),
    (ids.project_employer_preserve, ids.developer_id);

  insert into public.tasks (title, project_id, assignee_user_id)
  values (marker || ' former replace task', ids.project_former_replace, ids.former_client)
  returning tasks.id into ids.task_former_replace;

  insert into public.tasks (title, project_id, assignee_user_id)
  values (marker || ' former clear task', ids.project_former_clear, ids.former_client)
  returning tasks.id into ids.task_former_clear;

  insert into public.tasks (title, project_id, assignee_user_id, status)
  values (marker || ' progress task', ids.project_progress, ids.developer_id, 'completed')
  returning tasks.id into ids.task_progress;

  delete from public.clients where clients.user_id = ids.former_client;
  update public.profiles set role = 'developer' where profiles.id = ids.former_client;
  insert into public.employees (user_id, employee_code)
  values (ids.former_client, 'SAF-' || left(replace(ids.former_client::text, '-', ''), 8));

  insert into pg_temp.save_ids values (ids.*);
end
$fixtures$;

do $tests$
declare
  ids pg_temp.save_ids%rowtype;
  saved_id integer;
  err text;
  write_state text;
  project_row public.projects%rowtype;
  before_row public.projects%rowtype;
  grant_count integer;
begin
  select * into ids from pg_temp.save_ids;
  perform pg_temp.restore_postgres();

  perform pg_temp.record_result(
    1, '01 function security metadata',
    (
      select prosecdef
        and pg_get_userbyid(proowner) = 'postgres'
        and pg_get_function_result(oid) = 'integer'
      from pg_proc
      where oid = 'public.save_project_atomic(text,uuid,text,uuid,uuid,text,uuid,text,integer,numeric,text,text,date,date,text)'::regprocedure
    )
    and has_function_privilege('authenticated', 'public.save_project_atomic(text,uuid,text,uuid,uuid,text,uuid,text,integer,numeric,text,text,date,date,text)', 'EXECUTE')
    and not has_function_privilege('anon', 'public.save_project_atomic(text,uuid,text,uuid,uuid,text,uuid,text,integer,numeric,text,text,date,date,text)', 'EXECUTE')
    and not has_function_privilege('service_role', 'public.save_project_atomic(text,uuid,text,uuid,uuid,text,uuid,text,integer,numeric,text,text,date,date,text)', 'EXECUTE')
    and not has_function_privilege('public', 'public.save_project_atomic(text,uuid,text,uuid,uuid,text,uuid,text,integer,numeric,text,text,date,date,text)', 'EXECUTE'),
    'save_project_atomic is postgres-owned SECURITY DEFINER and executable by authenticated only among API roles.',
    'save_project_atomic security metadata or EXECUTE privileges differ from the approved configuration.'
  );

  select * into before_row from public.projects where id = ids.project_ordinary;
  select attempt.saved_id, attempt.err, attempt.write_state
    into saved_id, err, write_state
  from pg_temp.call_save(
    ids.admin_id, ids.project_ordinary, ids.client_a, 'unchanged', null,
    ids.employer_a, 'unchanged', null,
    before_row.name || ' saved', ids.lead_id, 25, 'ordinary description',
    'in_progress', date '2026-01-01', date '2026-02-01', 'ordinary scope'
  ) as attempt;
  perform pg_temp.restore_postgres();
  select * into project_row from public.projects where id = ids.project_ordinary;
  perform pg_temp.record_result(
    2, '02 ordinary project save',
    err is null
      and saved_id = ids.project_ordinary
      and project_row.name = before_row.name || ' saved'
      and project_row.budget = 25
      and project_row.description = 'ordinary description'
      and project_row.status = 'in_progress'
      and project_row.start_date = date '2026-01-01'
      and project_row.deadline = date '2026-02-01'
      and project_row.scope = 'ordinary scope'
      and project_row.client_user_id = ids.client_a
      and project_row.employer_user_id = ids.employer_a,
    'The ordinary allowlisted fields were saved and the associations stayed unchanged.',
    coalesce(err, 'The ordinary project save did not write the expected fields.')
  );

  select attempt.saved_id, attempt.err
    into saved_id, err
  from pg_temp.save_current(
    ids.admin_id, ids.project_unchanged, 'unchanged', ids.client_b, 'unchanged', ids.employer_b,
    (select name || ' unchanged' from public.projects where id = ids.project_unchanged)
  ) as attempt;
  perform pg_temp.restore_postgres();
  select * into project_row from public.projects where id = ids.project_unchanged;
  perform pg_temp.record_result(
    3, '03 unchanged client association',
    err is null
      and project_row.client_user_id = ids.client_a
      and project_row.employer_user_id = ids.employer_a
      and exists (
        select 1 from public.access_grants
        where user_id = ids.client_a and resource = 'projects' and btrim(record_id) = ids.project_unchanged::text
      ),
    'Unchanged intents preserved the current client, employer, and client grant.',
    coalesce(err, 'An unchanged save changed a client or employer association.')
  );

  update public.projects
  set client_user_id = ids.client_b
  where id = ids.project_stale_unchanged;
  delete from public.access_grants
  where user_id = ids.client_a
    and resource = 'projects'
    and btrim(record_id) = ids.project_stale_unchanged::text;
  insert into public.access_grants (user_id, resource, record_id)
  values (ids.client_b, 'projects', ids.project_stale_unchanged::text);
  select attempt.saved_id, attempt.err
    into saved_id, err
  from pg_temp.call_save(
    ids.admin_id, ids.project_stale_unchanged, ids.client_a, 'unchanged', ids.client_a,
    ids.employer_a, 'unchanged', ids.employer_a,
    (select name || ' stale unchanged' from public.projects where id = ids.project_stale_unchanged),
    ids.lead_id, 10, null, 'pending', null, null, null
  ) as attempt;
  perform pg_temp.restore_postgres();
  select * into project_row from public.projects where id = ids.project_stale_unchanged;
  perform pg_temp.record_result(
    4, '04 stale unchanged client selection preserves newer association',
    err is null
      and project_row.client_user_id = ids.client_b
      and exists (
        select 1 from public.access_grants
        where user_id = ids.client_b and resource = 'projects' and btrim(record_id) = ids.project_stale_unchanged::text
      ),
    'A stale unchanged save kept the newer database client association.',
    coalesce(err, 'A stale unchanged save overwrote the newer client association.')
  );

  select attempt.saved_id, attempt.err
    into saved_id, err
  from pg_temp.save_current(
    ids.admin_id, ids.project_replace, 'replace', ids.client_b, 'unchanged', null
  ) as attempt;
  perform pg_temp.restore_postgres();
  select * into project_row from public.projects where id = ids.project_replace;
  perform pg_temp.record_result(
    5, '05 intentional client replacement',
    err is null and project_row.client_user_id = ids.client_b,
    'Intentional replacement stored the new client.',
    coalesce(err, 'Intentional replacement did not store the new client.')
  );

  select attempt.saved_id, attempt.err
    into saved_id, err
  from pg_temp.call_save(
    ids.admin_id, ids.project_assign, null, 'assign', ids.client_a,
    ids.employer_a, 'unchanged', null,
    (select name from public.projects where id = ids.project_assign),
    ids.lead_id, 10, null, 'pending', null, null, null
  ) as attempt;
  perform pg_temp.restore_postgres();
  select * into project_row from public.projects where id = ids.project_assign;
  perform pg_temp.record_result(
    6, '06 first-client assignment',
    err is null
      and project_row.client_user_id = ids.client_a
      and exists (
        select 1 from public.access_grants
        where user_id = ids.client_a and resource = 'projects' and btrim(record_id) = ids.project_assign::text
      ),
    'First-client assignment stored the client and created the grant.',
    coalesce(err, 'First-client assignment did not store the client or grant.')
  );

  select attempt.saved_id, attempt.err
    into saved_id, err
  from pg_temp.save_current(
    ids.admin_id, ids.project_clear, 'clear', null, 'unchanged', null
  ) as attempt;
  perform pg_temp.restore_postgres();
  select * into project_row from public.projects where id = ids.project_clear;
  perform pg_temp.record_result(
    7, '07 intentional client removal',
    err is null
      and project_row.client_user_id is null
      and not exists (
        select 1 from public.access_grants
        where user_id = ids.client_a and resource = 'projects' and btrim(record_id) = ids.project_clear::text
      ),
    'Intentional removal cleared the client and previous grant.',
    coalesce(err, 'Intentional removal left the client or previous grant in place.')
  );

  update public.projects set client_user_id = ids.client_b where id = ids.project_stale_replace;
  select attempt.saved_id, attempt.err
    into saved_id, err
  from pg_temp.call_save(
    ids.admin_id, ids.project_stale_replace, ids.client_a, 'replace', ids.client_b,
    ids.employer_a, 'unchanged', null,
    (select name from public.projects where id = ids.project_stale_replace),
    ids.lead_id, 10, null, 'pending', null, null, null
  ) as attempt;
  perform pg_temp.restore_postgres();
  select * into project_row from public.projects where id = ids.project_stale_replace;
  perform pg_temp.record_result(
    8, '08 stale intentional replacement rejected',
    err like '%client association has changed%'
      and project_row.client_user_id = ids.client_b,
    'A stale replacement was rejected and the newer client remained.',
    coalesce(err, 'A stale replacement was accepted.')
  );

  update public.projects set client_user_id = null where id = ids.project_stale_clear;
  select * into before_row from public.projects where id = ids.project_stale_clear;
  select attempt.saved_id, attempt.err
    into saved_id, err
  from pg_temp.call_save(
    ids.admin_id, ids.project_stale_clear, ids.client_a, 'clear', null,
    ids.employer_a, 'unchanged', null,
    before_row.name || ' attempted stale clear',
    ids.lead_id, 10, null, 'pending', null, null, null
  ) as attempt;
  perform pg_temp.restore_postgres();
  select * into project_row from public.projects where id = ids.project_stale_clear;
  perform pg_temp.record_result(
    9, '09 stale intentional clear rejected when current client is null',
    ids.client_a is not null
      and before_row.client_user_id is null
      and err like '%client association has changed%'
      and project_row.client_user_id is null
      and project_row.name is not distinct from before_row.name
      and (before_row.name || ' attempted stale clear') is distinct from before_row.name,
    'A stale clear was rejected even though the current client was already null.',
    concat_ws(
      '; ',
      case
        when ids.client_a is null then 'expected client was null'
      end,
      case
        when before_row.client_user_id is not null then 'current client was not null before the attempted save'
      end,
      case
        when err is null then 'stale clear was accepted'
        when err not like '%client association has changed%' then 'unexpected error: ' || err
      end,
      case
        when project_row.client_user_id is not null then 'client did not remain null after rejection'
      end,
      case
        when project_row.name is distinct from before_row.name then 'original project name changed'
      end,
      case
        when (before_row.name || ' attempted stale clear') is not distinct from before_row.name then
          'attempted name was not different from the original'
      end
    )
  );

  select attempt.err into err
  from pg_temp.call_save(
    ids.admin_id, ids.project_invalid, ids.client_a, null, null,
    ids.employer_a, 'unchanged', null,
    'invalid intent', ids.lead_id, 10, null, 'pending', null, null, null
  ) as attempt;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    10, '10 null client intent rejected',
    err like '%client change is incomplete%',
    'A null client intent was rejected.',
    coalesce(err, 'A null client intent was accepted.')
  );

  select attempt.err into err
  from pg_temp.call_save(
    ids.admin_id, ids.project_invalid, ids.client_a, 'repair', ids.client_a,
    ids.employer_a, 'unchanged', null,
    'invalid intent', ids.lead_id, 10, null, 'pending', null, null, null
  ) as attempt;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    11, '11 unknown client intent rejected',
    err like '%client change is incomplete%',
    'An unknown client intent was rejected.',
    coalesce(err, 'An unknown client intent was accepted.')
  );

  select attempt.err into err
  from pg_temp.call_save(
    ids.admin_id, ids.project_invalid, ids.client_a, 'assign', ids.client_b,
    ids.employer_a, 'unchanged', null,
    'invalid intent', ids.lead_id, 10, null, 'pending', null, null, null
  ) as attempt;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    12, '12 assign with non-null expected client rejected',
    err like '%client change is incomplete%',
    'Assign with a non-null expected client was rejected.',
    coalesce(err, 'An inconsistent assign intent was accepted.')
  );

  select attempt.err into err
  from pg_temp.call_save(
    ids.admin_id, ids.project_invalid, ids.client_a, 'replace', ids.client_a,
    ids.employer_a, 'unchanged', null,
    'invalid intent', ids.lead_id, 10, null, 'pending', null, null, null
  ) as attempt;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    13, '13 replace with the same client rejected',
    err like '%client change is incomplete%',
    'Replace with the same expected and target client was rejected.',
    coalesce(err, 'A same-client replace intent was accepted.')
  );

  select attempt.err into err
  from pg_temp.call_save(
    ids.admin_id, ids.project_invalid, ids.client_a, 'clear', ids.client_a,
    ids.employer_a, 'unchanged', null,
    'invalid intent', ids.lead_id, 10, null, 'pending', null, null, null
  ) as attempt;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    14, '14 clear with a non-null target rejected',
    err like '%client change is incomplete%',
    'Clear with a non-null target client was rejected.',
    coalesce(err, 'An inconsistent clear intent was accepted.')
  );

  select attempt.err into err
  from pg_temp.save_current(
    ids.admin_id, ids.project_inactive_client, 'replace', ids.client_inactive, 'unchanged', null
  ) as attempt;
  perform pg_temp.restore_postgres();
  select * into project_row from public.projects where id = ids.project_inactive_client;
  perform pg_temp.record_result(
    15, '15 inactive target client rejected',
    err is not null and project_row.client_user_id = ids.client_a,
    'An inactive target client was rejected.',
    coalesce(err, 'An inactive target client was accepted.')
  );

  select attempt.err into err
  from pg_temp.save_current(
    ids.admin_id, ids.project_nonclient, 'replace', ids.developer_id, 'unchanged', null
  ) as attempt;
  perform pg_temp.restore_postgres();
  select * into project_row from public.projects where id = ids.project_nonclient;
  perform pg_temp.record_result(
    16, '16 non-client target rejected',
    err is not null and project_row.client_user_id = ids.client_a,
    'A developer target was rejected as a new client.',
    coalesce(err, 'A non-client target was accepted.')
  );

  select attempt.saved_id, attempt.err
    into saved_id, err
  from pg_temp.save_current(
    ids.admin_id, ids.project_former_replace, 'replace', ids.client_b, 'unchanged', null
  ) as attempt;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    17, '17 historical client now developer membership preserved on replace',
    err is null
      and exists (
        select 1 from public.project_assignments
        where project_id = ids.project_former_replace and user_id = ids.former_client
      )
      and exists (
        select 1 from public.projects
        where id = ids.project_former_replace and developer_user_id = ids.developer_id
      ),
    'Replacement kept the former client developer assignment.',
    coalesce(err, 'Replacement removed a legitimate developer membership.')
  );

  perform pg_temp.record_result(
    18, '18 historical developer task preserved on replace',
    exists (
      select 1 from public.tasks
      where id = ids.task_former_replace and assignee_user_id = ids.former_client
    ),
    'Replacement kept the former client task assignment.',
    'Replacement unassigned the former client task.'
  );

  select attempt.saved_id, attempt.err
    into saved_id, err
  from pg_temp.save_current(
    ids.admin_id, ids.project_grants, 'replace', ids.client_b, 'unchanged', null
  ) as attempt;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    19, '19 previous grant removed and new grant created',
    err is null
      and not exists (
        select 1 from public.access_grants
        where user_id = ids.client_a and resource = 'projects' and btrim(record_id) = ids.project_grants::text
      )
      and exists (
        select 1 from public.access_grants
        where user_id = ids.client_b and resource = 'projects' and btrim(record_id) = ids.project_grants::text
      ),
    'Replacement removed the previous client grant and created the new client grant.',
    coalesce(err, 'Replacement left the previous grant or omitted the new grant.')
  );

  delete from public.access_grants
  where user_id = ids.client_a
    and resource = 'projects'
    and btrim(record_id) = ids.project_same_client::text;
  select attempt.saved_id, attempt.err
    into saved_id, err
  from pg_temp.save_current(
    ids.admin_id, ids.project_same_client, 'unchanged', null, 'unchanged', null
  ) as attempt;
  perform pg_temp.restore_postgres();
  select count(*) into grant_count
  from public.access_grants
  where user_id = ids.client_a
    and resource = 'projects'
    and btrim(record_id) = ids.project_same_client::text;
  perform pg_temp.record_result(
    20, '20 same-client save without silent grant repair',
    err is null
      and grant_count = 0
      and exists (
        select 1 from public.projects
        where id = ids.project_same_client and client_user_id = ids.client_a
      ),
    'A same-client save left the missing grant unrepaired.',
    coalesce(err, 'A same-client save repaired a missing grant or changed the client.')
  );

  select attempt.saved_id, attempt.err
    into saved_id, err
  from pg_temp.save_current(
    ids.admin_id, ids.project_employer_assign, 'unchanged', null, 'set', ids.employer_a
  ) as attempt;
  perform pg_temp.restore_postgres();
  select * into project_row from public.projects where id = ids.project_employer_assign;
  perform pg_temp.record_result(
    21, '21 employer assignment',
    err is null and project_row.employer_user_id = ids.employer_a,
    'A new active employer was assigned.',
    coalesce(err, 'Employer assignment failed.')
  );

  select attempt.saved_id, attempt.err
    into saved_id, err
  from pg_temp.save_current(
    ids.admin_id, ids.project_employer_replace, 'unchanged', null, 'set', ids.employer_b
  ) as attempt;
  perform pg_temp.restore_postgres();
  select * into project_row from public.projects where id = ids.project_employer_replace;
  perform pg_temp.record_result(
    22, '22 employer replacement',
    err is null and project_row.employer_user_id = ids.employer_b,
    'The employer association was replaced.',
    coalesce(err, 'Employer replacement failed.')
  );

  select attempt.saved_id, attempt.err
    into saved_id, err
  from pg_temp.save_current(
    ids.admin_id, ids.project_employer_remove, 'unchanged', null, 'set', null
  ) as attempt;
  perform pg_temp.restore_postgres();
  select * into project_row from public.projects where id = ids.project_employer_remove;
  perform pg_temp.record_result(
    23, '23 employer removal',
    err is null and project_row.employer_user_id is null,
    'The employer association was removed.',
    coalesce(err, 'Employer removal failed.')
  );

  update public.projects
  set employer_user_id = ids.employer_b
  where id = ids.project_stale_employer_unchanged;
  select attempt.saved_id, attempt.err
    into saved_id, err
  from pg_temp.call_save(
    ids.admin_id, ids.project_stale_employer_unchanged, ids.client_a, 'unchanged', null,
    ids.employer_a, 'unchanged', ids.employer_a,
    (select name from public.projects where id = ids.project_stale_employer_unchanged),
    ids.lead_id, 10, null, 'pending', null, null, null
  ) as attempt;
  perform pg_temp.restore_postgres();
  select * into project_row from public.projects where id = ids.project_stale_employer_unchanged;
  perform pg_temp.record_result(
    24, '24 unchanged stale employer selection preserves newer association',
    err is null and project_row.employer_user_id = ids.employer_b,
    'A stale unchanged save kept the newer employer association.',
    coalesce(err, 'A stale unchanged save overwrote the newer employer association.')
  );

  update public.projects
  set employer_user_id = ids.employer_b
  where id = ids.project_stale_employer_set;
  select attempt.err into err
  from pg_temp.call_save(
    ids.admin_id, ids.project_stale_employer_set, ids.client_a, 'unchanged', null,
    ids.employer_a, 'set', ids.employer_a,
    (select name from public.projects where id = ids.project_stale_employer_set),
    ids.lead_id, 10, null, 'pending', null, null, null
  ) as attempt;
  perform pg_temp.restore_postgres();
  select * into project_row from public.projects where id = ids.project_stale_employer_set;
  perform pg_temp.record_result(
    25, '25 stale intentional employer change rejected',
    err like '%employer association has changed%'
      and project_row.employer_user_id = ids.employer_b,
    'A stale employer change was rejected.',
    coalesce(err, 'A stale employer change was accepted.')
  );

  select attempt.err into err
  from pg_temp.save_current(
    ids.admin_id, ids.project_inactive_employer, 'unchanged', null, 'set', ids.employer_inactive
  ) as attempt;
  perform pg_temp.restore_postgres();
  select * into project_row from public.projects where id = ids.project_inactive_employer;
  perform pg_temp.record_result(
    26, '26 inactive employer rejected',
    err like '%active employers%'
      and project_row.employer_user_id = ids.employer_a,
    'An inactive employer was rejected.',
    coalesce(err, 'An inactive employer was accepted.')
  );

  select attempt.err into err
  from pg_temp.save_current(
    ids.admin_id, ids.project_nonemployer, 'unchanged', null, 'set', ids.client_b
  ) as attempt;
  perform pg_temp.restore_postgres();
  select * into project_row from public.projects where id = ids.project_nonemployer;
  perform pg_temp.record_result(
    27, '27 non-employer target rejected',
    err like '%employer account%'
      and project_row.employer_user_id = ids.employer_a,
    'A client target was rejected as a new employer.',
    coalesce(err, 'A non-employer target was accepted.')
  );

  select attempt.saved_id, attempt.err
    into saved_id, err
  from pg_temp.save_current(
    ids.admin_id, ids.project_combined, 'replace', ids.client_b, 'set', ids.employer_b
  ) as attempt;
  perform pg_temp.restore_postgres();
  select * into project_row from public.projects where id = ids.project_combined;
  perform pg_temp.record_result(
    28, '28 combined client and employer changes',
    err is null
      and project_row.client_user_id = ids.client_b
      and project_row.employer_user_id = ids.employer_b,
    'Client and employer changes were saved together.',
    coalesce(err, 'The combined client and employer save failed.')
  );

  select attempt.saved_id, attempt.err
    into saved_id, err
  from pg_temp.save_current(
    ids.admin_id, ids.project_employer_preserve, 'unchanged', null, 'set', ids.employer_b
  ) as attempt;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    29, '29 employer change preserves legitimate client and developer access',
    err is null
      and exists (
        select 1 from public.projects
        where id = ids.project_employer_preserve
          and client_user_id = ids.client_a
          and developer_user_id = ids.developer_id
          and employer_user_id = ids.employer_b
      )
      and exists (
        select 1 from public.access_grants
        where user_id = ids.client_a and resource = 'projects' and btrim(record_id) = ids.project_employer_preserve::text
      )
      and exists (
        select 1 from public.access_grants
        where user_id = ids.developer_id and resource = 'projects' and btrim(record_id) = ids.project_employer_preserve::text
      )
      and exists (
        select 1 from public.project_assignments
        where project_id = ids.project_employer_preserve and user_id = ids.developer_id
      ),
    'Employer replacement kept the client grant, developer grant, and developer assignment.',
    coalesce(err, 'Employer replacement removed legitimate client or developer access.')
  );

  select attempt.err into err
  from pg_temp.call_save(
    null, ids.project_invalid, ids.client_a, 'unchanged', null,
    ids.employer_a, 'unchanged', null,
    'anon save', ids.lead_id, 10, null, 'pending', null, null, null,
    'anon', 'anon'
  ) as attempt;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    30, '30 anonymous caller rejected',
    err is not null,
    'An anonymous caller could not save a project.',
    'An anonymous caller saved a project.'
  );

  select attempt.err into err
  from pg_temp.save_current(
    ids.inactive_admin_id, ids.project_invalid, 'unchanged', null, 'unchanged', null
  ) as attempt;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    31, '31 inactive admin rejected',
    err like '%active admin%',
    'An inactive admin could not save a project.',
    coalesce(err, 'An inactive admin saved a project.')
  );

  select attempt.err into err
  from pg_temp.save_current(
    ids.client_a, ids.project_invalid, 'unchanged', null, 'unchanged', null
  ) as attempt;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    32, '32 client caller rejected',
    err like '%active admin%',
    'A client could not save a project.',
    coalesce(err, 'A client saved a project.')
  );

  select attempt.err into err
  from pg_temp.save_current(
    ids.developer_id, ids.project_invalid, 'unchanged', null, 'unchanged', null
  ) as attempt;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    33, '33 developer caller rejected',
    err like '%active admin%',
    'A developer could not save a project.',
    coalesce(err, 'A developer saved a project.')
  );

  select attempt.err into err
  from pg_temp.save_current(
    ids.employer_a, ids.project_invalid, 'unchanged', null, 'unchanged', null
  ) as attempt;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    34, '34 employer caller rejected',
    err like '%active admin%',
    'An employer could not save a project.',
    coalesce(err, 'An employer saved a project.')
  );

  select * into before_row from public.projects where id = ids.project_protected;
  select attempt.saved_id, attempt.err
    into saved_id, err
  from pg_temp.save_current(
    ids.admin_id, ids.project_protected, 'unchanged', null, 'unchanged', null,
    before_row.name || ' protected'
  ) as attempt;
  perform pg_temp.restore_postgres();
  select * into project_row from public.projects where id = ids.project_protected;
  perform pg_temp.record_result(
    35, '35 protected fields preserved',
    err is null
      and project_row.id = before_row.id
      and project_row.created_at is not distinct from before_row.created_at
      and project_row.progress is not distinct from before_row.progress
      and project_row.developer_user_id is not distinct from before_row.developer_user_id
      and project_row.assigned_to is not distinct from before_row.assigned_to
      and project_row.client_user_id = ids.client_a,
    'Protected project fields stayed unchanged after an ordinary save.',
    coalesce(err, 'An ordinary save changed a protected project field.')
  );

  perform pg_temp.authenticate(ids.admin_id);
  begin
    update public.projects
    set client_user_id = ids.client_b
    where id = ids.project_protected;
    err := null;
  exception
    when others then
      err := sqlerrm;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    36, '36 direct client association update remains denied',
    err is not null
      and exists (
        select 1 from public.projects
        where id = ids.project_protected and client_user_id = ids.client_a
      ),
    'Authenticated UPDATE of client_user_id remained denied.',
    coalesce(err, 'Authenticated UPDATE of client_user_id succeeded.')
  );

  select progress into before_row.progress from public.projects where id = ids.project_progress;
  select attempt.saved_id, attempt.err
    into saved_id, err
  from pg_temp.save_current(
    ids.admin_id, ids.project_progress, 'unchanged', null, 'unchanged', null,
    (select name || ' progress saved' from public.projects where id = ids.project_progress)
  ) as attempt;
  perform pg_temp.restore_postgres();
  select * into project_row from public.projects where id = ids.project_progress;
  perform pg_temp.record_result(
    37, '37 progress remains trigger-owned',
    err is null
      and before_row.progress = 100
      and project_row.progress = 100,
    'The ordinary save kept the calculated progress value.',
    coalesce(err, 'The ordinary save changed progress or the calculated progress was not 100.')
  );

  create function public.save_project_atomic_runtime_fail()
  returns trigger
  language plpgsql
  as $fail$
  begin
    if new.name = 'save-atomic-rollback-sentinel' then
      raise exception 'Induced save failure after relationship writes.';
    end if;
    return new;
  end;
  $fail$;

  create trigger save_project_atomic_runtime_fail
    before update of name on public.projects
    for each row execute function public.save_project_atomic_runtime_fail();

  select * into before_row from public.projects where id = ids.project_rollback;
  select attempt.saved_id, attempt.err
    into saved_id, err
  from pg_temp.call_save(
    ids.admin_id, ids.project_rollback, ids.client_a, 'replace', ids.client_b,
    ids.employer_a, 'unchanged', null,
    'save-atomic-rollback-sentinel', ids.lead_id, 10, null, 'pending', null, null, null
  ) as attempt;
  perform pg_temp.restore_postgres();
  select * into project_row from public.projects where id = ids.project_rollback;
  perform pg_temp.record_result(
    38, '38 failure after relationship writes rolls back all changes',
    err like '%Induced save failure after relationship writes%'
      and project_row.client_user_id = ids.client_a
      and project_row.name = before_row.name
      and exists (
        select 1 from public.access_grants
        where user_id = ids.client_a and resource = 'projects' and btrim(record_id) = ids.project_rollback::text
      )
      and not exists (
        select 1 from public.access_grants
        where user_id = ids.client_b and resource = 'projects' and btrim(record_id) = ids.project_rollback::text
      ),
    'A later ordinary-field failure rolled back the client replacement and grants.',
    coalesce(err, 'The induced failure did not roll back the relationship writes.')
  );

  drop trigger save_project_atomic_runtime_fail on public.projects;
  drop function public.save_project_atomic_runtime_fail();

  select attempt.err into err
  from pg_temp.call_save(
    ids.admin_id, ids.project_invalid, ids.client_a, 'unchanged', null,
    ids.employer_a, 'unchanged', null,
    '   ', ids.lead_id, 10, null, 'pending', null, null, null
  ) as attempt;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    39, '39 empty project name rejected',
    err like '%Project name is required%',
    'An empty project name was rejected.',
    coalesce(err, 'An empty project name was accepted.')
  );

  select attempt.err into err
  from pg_temp.call_save(
    ids.admin_id, ids.project_invalid, ids.client_a, 'unchanged', null,
    ids.employer_a, 'unchanged', null,
    'invalid budget', ids.lead_id, -1, null, 'pending', null, null, null
  ) as attempt;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    40, '40 negative budget rejected',
    err like '%Budget is required%',
    'A negative budget was rejected.',
    coalesce(err, 'A negative budget was accepted.')
  );

  select attempt.err into err
  from pg_temp.call_save(
    ids.admin_id, ids.project_invalid, ids.client_a, 'unchanged', null,
    ids.employer_a, 'unchanged', null,
    'invalid dates', ids.lead_id, 10, null, 'pending', date '2026-03-01', date '2026-02-01', null
  ) as attempt;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    41, '41 invalid date order rejected',
    err like '%Deadline cannot be earlier%',
    'A deadline earlier than the start date was rejected.',
    coalesce(err, 'An invalid date order was accepted.')
  );

  select attempt.err into err
  from pg_temp.call_save(
    ids.admin_id, ids.project_invalid, ids.client_a, 'unchanged', null,
    ids.employer_a, 'unchanged', null,
    'invalid status', ids.lead_id, 10, null, 'archived', null, null, null
  ) as attempt;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    42, '42 invalid status rejected',
    err like '%valid project status%',
    'An unknown project status was rejected.',
    coalesce(err, 'An unknown project status was accepted.')
  );

  select attempt.saved_id, attempt.err
    into saved_id, err
  from pg_temp.save_current(
    ids.admin_id, ids.project_former_clear, 'clear', null, 'unchanged', null
  ) as attempt;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    43, '43 historical client now developer membership preserved on clear',
    err is null
      and exists (
        select 1 from public.projects
        where id = ids.project_former_clear and client_user_id is null
      )
      and exists (
        select 1 from public.project_assignments
        where project_id = ids.project_former_clear and user_id = ids.former_client
      ),
    'Clear-client kept the former client developer assignment.',
    coalesce(err, 'Clear-client removed a legitimate developer membership.')
  );

  perform pg_temp.record_result(
    44, '44 historical developer task preserved on clear',
    exists (
      select 1 from public.tasks
      where id = ids.task_former_clear and assignee_user_id = ids.former_client
    ),
    'Clear-client kept the former client task assignment.',
    'Clear-client unassigned the former client task.'
  );

  select * into project_row from public.projects where id = ids.project_unrelated;
  perform pg_temp.record_result(
    45, '45 unrelated project remains unchanged',
    project_row.client_user_id = ids.client_b
      and project_row.employer_user_id = ids.employer_a
      and project_row.developer_user_id = ids.developer_id,
    'The unrelated project relationships stayed unchanged.',
    'The unrelated project relationships changed.'
  );

  perform pg_temp.record_result(
    46, '46 fixture accounts remain present',
    (
      select count(*) from public.profiles
      where id in (
        ids.admin_id, ids.inactive_admin_id, ids.client_a, ids.client_b, ids.client_inactive,
        ids.developer_id, ids.former_client, ids.employer_a, ids.employer_b, ids.employer_inactive
      )
    ) = 10
    and (
      select count(*) from auth.users
      where id in (
        ids.admin_id, ids.inactive_admin_id, ids.client_a, ids.client_b, ids.client_inactive,
        ids.developer_id, ids.former_client, ids.employer_a, ids.employer_b, ids.employer_inactive
      )
    ) = 10,
    'The synthetic fixture accounts remained present after the save operations.',
    'A synthetic fixture account was removed.'
  );

  if (select count(*) from pg_temp.save_results) <> 46 then
    raise exception 'The test recorded % rows instead of 46. A case was skipped.', (select count(*) from pg_temp.save_results);
  end if;

  if exists (select 1 from pg_temp.save_results where result = 'FAIL') then
    raise notice 'ONE OR MORE TESTS FAILED. The next statement rolls every fixture back.';
  else
    raise notice 'ALL TESTS PASSED. The next statement rolls every fixture back.';
  end if;
end
$tests$;

select sort, result, test_id, detail
from pg_temp.save_results
order by sort;

rollback;
