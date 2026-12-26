-- Runtime tests for the hardened project client write security configuration.
-- Run this whole script once, as postgres, on freelance_crm_concurrency_test.
-- It has no COMMIT. The last statement is ROLLBACK.
-- Direct writes and relationship RPCs are exercised through authenticated,
-- anonymous, and service-role simulation. Fixture writes run as postgres
-- with cleared JWT claims.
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
    or to_regprocedure('public.apply_project_progress(integer)') is null
    or to_regprocedure('public.create_project_atomic(text,integer,numeric,text,text,date,date,text,uuid,uuid)') is null
  then
    raise exception 'A table or helper required by this security test is missing.';
  end if;

  if has_table_privilege('authenticated', 'public.projects', 'UPDATE')
    or has_column_privilege('authenticated', 'public.projects', 'client_user_id', 'UPDATE')
  then
    raise exception 'The hardened project UPDATE privilege matrix is not installed.';
  end if;

  foreach function_oid in array array[
    to_regprocedure('public.reassign_project_client(text,uuid)'),
    to_regprocedure('public.reassign_project_client_expected(text,uuid,uuid)'),
    to_regprocedure('public.clear_project_client(text,uuid)'),
    to_regprocedure('public.revoke_project_access(text,uuid,boolean)')
  ]
  loop
    if function_oid is null then
      raise exception 'A hardened relationship RPC is missing.';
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
      or return_type is distinct from 'void'
      or not has_function_privilege('authenticated', function_oid, 'EXECUTE')
      or has_function_privilege('anon', function_oid, 'EXECUTE')
      or has_function_privilege('service_role', function_oid, 'EXECUTE')
      or has_function_privilege('public', function_oid, 'EXECUTE')
    then
      raise exception 'A relationship RPC is not in the hardened security configuration.';
    end if;
  end loop;
end
$precheck$;

drop table if exists pg_temp.security_results;
drop table if exists pg_temp.security_ids;
drop table if exists pg_temp.security_policies;

create temp table security_ids (
  admin_id uuid,
  inactive_admin_id uuid,
  client_a uuid,
  client_b uuid,
  developer_id uuid,
  employer_id uuid,
  lead_id integer,
  project_main integer,
  project_open integer,
  project_ordinary integer,
  project_progress integer,
  project_reassign integer,
  project_expected integer,
  project_clear integer,
  project_revoke integer,
  project_admin_reassign integer,
  project_admin_expected integer,
  project_admin_clear integer,
  project_admin_revoke integer,
  project_unrelated integer,
  task_progress_a uuid,
  task_progress_b uuid,
  task_restrict uuid
);

create temp table security_results (
  sort integer primary key,
  test_id text not null,
  result text not null,
  detail text not null
);

create temp table security_policies (
  policyname text primary key,
  permissive text,
  roles name[],
  cmd text,
  qual text,
  with_check text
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
  insert into pg_temp.security_results
  values (
    result_sort,
    result_name,
    case when passed then 'PASS' else 'FAIL' end,
    case when passed then pass_detail else fail_detail end
  );
end;
$function$;

create or replace function pg_temp.as_role(
  role_name text,
  actor uuid,
  jwt_role text
)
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
  execute format('set local role %I', role_name);
end;
$function$;

create or replace function pg_temp.try_sql(statement text)
returns table (err text, write_state text)
language plpgsql
as $function$
begin
  begin
    execute statement;
    err := null;
    write_state := null;
  exception
    when others then
      err := sqlerrm;
      write_state := SQLSTATE;
  end;
  return next;
end;
$function$;

do $fixtures$
declare
  ids pg_temp.security_ids%rowtype;
  marker text := 'write-security-' || left(gen_random_uuid()::text, 8);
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
  ids.developer_id := gen_random_uuid();
  ids.employer_id := gen_random_uuid();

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
    'synthetic-write-security-not-a-credential',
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
      (ids.developer_id, 'developer'),
      (ids.employer_id, 'employer')
  ) as person(id, label);

  insert into public.profiles (id, email, full_name, role, status)
  select
    users.id,
    users.email,
    'Write security ' || users.email,
    case users.id
      when ids.admin_id then 'admin'
      when ids.inactive_admin_id then 'admin'
      when ids.developer_id then 'developer'
      when ids.employer_id then 'employer'
      else 'client'
    end,
    case users.id
      when ids.inactive_admin_id then 'inactive'
      else 'active'
    end
  from auth.users as users
  where users.email like marker || '-%@example.invalid'
  on conflict (id) do update
  set email = excluded.email, full_name = excluded.full_name, role = excluded.role, status = excluded.status;

  insert into public.clients (user_id, company_name)
  values
    (ids.client_a, marker || ' A'),
    (ids.client_b, marker || ' B');

  insert into public.employees (user_id, employee_code)
  values (ids.developer_id, 'WSD-' || left(replace(ids.developer_id::text, '-', ''), 8));

  insert into public.employers (user_id, company_name)
  values (ids.employer_id, marker || ' employer');

  insert into public.leads (name, status)
  values (marker || ' lead', 'new')
  returning leads.id into ids.lead_id;

  insert into public.projects (lead_id, name, budget, status, client_user_id, employer_user_id, developer_user_id)
  values
    (ids.lead_id, marker || ' main', 1, 'pending', ids.client_a, ids.employer_id, ids.developer_id),
    (ids.lead_id, marker || ' open', 1, 'pending', null, ids.employer_id, ids.developer_id),
    (ids.lead_id, marker || ' ordinary', 1, 'pending', ids.client_a, ids.employer_id, ids.developer_id),
    (ids.lead_id, marker || ' progress', 1, 'pending', ids.client_a, ids.employer_id, ids.developer_id),
    (ids.lead_id, marker || ' reassign', 1, 'pending', ids.client_a, ids.employer_id, ids.developer_id),
    (ids.lead_id, marker || ' expected', 1, 'pending', ids.client_a, ids.employer_id, ids.developer_id),
    (ids.lead_id, marker || ' clear', 1, 'pending', ids.client_a, ids.employer_id, ids.developer_id),
    (ids.lead_id, marker || ' revoke', 1, 'pending', ids.client_a, ids.employer_id, ids.developer_id),
    (ids.lead_id, marker || ' admin reassign', 1, 'pending', ids.client_a, ids.employer_id, ids.developer_id),
    (ids.lead_id, marker || ' admin expected', 1, 'pending', ids.client_a, ids.employer_id, ids.developer_id),
    (ids.lead_id, marker || ' admin clear', 1, 'pending', ids.client_a, ids.employer_id, ids.developer_id),
    (ids.lead_id, marker || ' admin revoke', 1, 'pending', ids.client_a, ids.employer_id, ids.developer_id),
    (ids.lead_id, marker || ' unrelated', 1, 'pending', ids.client_b, ids.employer_id, ids.developer_id);

  select id into ids.project_main from public.projects where name = marker || ' main';
  select id into ids.project_open from public.projects where name = marker || ' open';
  select id into ids.project_ordinary from public.projects where name = marker || ' ordinary';
  select id into ids.project_progress from public.projects where name = marker || ' progress';
  select id into ids.project_reassign from public.projects where name = marker || ' reassign';
  select id into ids.project_expected from public.projects where name = marker || ' expected';
  select id into ids.project_clear from public.projects where name = marker || ' clear';
  select id into ids.project_revoke from public.projects where name = marker || ' revoke';
  select id into ids.project_admin_reassign from public.projects where name = marker || ' admin reassign';
  select id into ids.project_admin_expected from public.projects where name = marker || ' admin expected';
  select id into ids.project_admin_clear from public.projects where name = marker || ' admin clear';
  select id into ids.project_admin_revoke from public.projects where name = marker || ' admin revoke';
  select id into ids.project_unrelated from public.projects where name = marker || ' unrelated';

  insert into public.access_grants (user_id, resource, record_id)
  select person.user_id, 'projects', project_row.id::text
  from public.projects as project_row
  cross join (
    values
      (ids.client_a),
      (ids.developer_id)
  ) as person(user_id)
  where project_row.name like marker || ' %'
    and project_row.name <> marker || ' open'
    and project_row.name <> marker || ' unrelated';

  insert into public.access_grants (user_id, resource, record_id)
  values
    (ids.client_b, 'projects', ids.project_unrelated::text),
    (ids.developer_id, 'projects', ids.project_unrelated::text),
    (ids.developer_id, 'projects', ids.project_open::text);

  insert into public.project_assignments (project_id, user_id)
  select project_row.id, person.user_id
  from public.projects as project_row
  cross join (
    values
      (ids.client_a),
      (ids.developer_id)
  ) as person(user_id)
  where project_row.name like marker || ' %'
    and project_row.name <> marker || ' open'
    and project_row.name <> marker || ' unrelated';

  insert into public.project_assignments (project_id, user_id)
  values
    (ids.project_unrelated, ids.client_b),
    (ids.project_unrelated, ids.developer_id),
    (ids.project_open, ids.developer_id);

  insert into public.tasks (title, project_id, assignee_user_id, status)
  values (marker || ' progress a', ids.project_progress, ids.developer_id, 'todo')
  returning tasks.id into ids.task_progress_a;
  insert into public.tasks (title, project_id, assignee_user_id, status)
  values (marker || ' progress b', ids.project_progress, ids.developer_id, 'todo')
  returning tasks.id into ids.task_progress_b;
  insert into public.tasks (title, project_id, assignee_user_id, status)
  values (marker || ' restrict', ids.project_main, ids.developer_id, 'todo')
  returning tasks.id into ids.task_restrict;

  insert into pg_temp.security_policies
  select policyname, permissive, roles, cmd, qual, with_check
  from pg_policies
  where schemaname = 'public' and tablename = 'projects';

  insert into pg_temp.security_ids
  select (ids).*;
end
$fixtures$;

do $tests$
declare
  ids pg_temp.security_ids%rowtype;
  marker text;
  err text;
  write_state text;
  project_row record;
  before_name text;
  expected_progress integer;
  actual_progress integer;
  completed_count integer;
  total_count integer;
  new_id integer;
  function_oid regprocedure;
  owner_name text;
  security_definer boolean;
  search_path_setting text;
  argument_names text[];
  caller record;
  rpc_name text;
  rpc_sql text;
  case_sort integer;
  shadow_client uuid;
  ordinary_ok boolean;
  column_name text;
  approved_columns text[] := array[
    'lead_id', 'name', 'description', 'budget', 'status', 'start_date',
    'deadline', 'assigned_to', 'updated_at', 'employer_user_id',
    'developer_user_id', 'scope'
  ];
begin
  perform pg_temp.restore_postgres();
  perform set_config('search_path', 'pg_temp, public', true);

  select * into ids from pg_temp.security_ids;
  if not found then
    raise exception 'The fixture row was not written to pg_temp.security_ids.';
  end if;

  select name into marker from public.projects where id = ids.project_main;
  marker := split_part(marker, ' main', 1);

  perform pg_temp.record_result(
    1, '1 authenticated no table-level UPDATE',
    not has_table_privilege('authenticated', 'public.projects', 'UPDATE'),
    'authenticated has no table-level UPDATE on public.projects.',
    'authenticated still has table-level UPDATE on public.projects.'
  );

  perform pg_temp.record_result(
    2, '2 authenticated cannot UPDATE client_user_id',
    not has_column_privilege('authenticated', 'public.projects', 'client_user_id', 'UPDATE'),
    'authenticated cannot UPDATE public.projects.client_user_id.',
    'authenticated can still UPDATE public.projects.client_user_id.'
  );

  perform pg_temp.record_result(
    3, '3 authenticated cannot UPDATE progress',
    not has_column_privilege('authenticated', 'public.projects', 'progress', 'UPDATE'),
    'authenticated cannot UPDATE public.projects.progress.',
    'authenticated can still UPDATE public.projects.progress.'
  );

  perform pg_temp.record_result(
    4, '4 authenticated cannot UPDATE id',
    not has_column_privilege('authenticated', 'public.projects', 'id', 'UPDATE'),
    'authenticated cannot UPDATE public.projects.id.',
    'authenticated can still UPDATE public.projects.id.'
  );

  perform pg_temp.record_result(
    5, '5 authenticated cannot UPDATE created_at',
    not has_column_privilege('authenticated', 'public.projects', 'created_at', 'UPDATE'),
    'authenticated cannot UPDATE public.projects.created_at.',
    'authenticated can still UPDATE public.projects.created_at.'
  );

  ordinary_ok := true;
  foreach column_name in array approved_columns
  loop
    if not has_column_privilege('authenticated', 'public.projects', column_name, 'UPDATE') then
      ordinary_ok := false;
    end if;
  end loop;
  perform pg_temp.record_result(
    6, '6 authenticated can UPDATE ordinary columns',
    ordinary_ok,
    'authenticated can UPDATE every approved ordinary project column.',
    'authenticated cannot UPDATE one or more approved ordinary project columns.'
  );

  perform pg_temp.record_result(
    7, '7 authenticated INSERT and DELETE remain',
    not has_table_privilege('authenticated', 'public.projects', 'INSERT')
      and has_column_privilege('authenticated', 'public.projects', 'name', 'INSERT')
      and not has_column_privilege('authenticated', 'public.projects', 'client_user_id', 'INSERT')
      and has_table_privilege('authenticated', 'public.projects', 'DELETE')
      and has_column_privilege('authenticated', 'public.projects', 'name', 'SELECT')
      and has_column_privilege('authenticated', 'public.projects', 'client_user_id', 'SELECT'),
    'authenticated still has ordinary project INSERT, DELETE, and SELECT privileges.',
    'authenticated lost an existing INSERT, DELETE, or SELECT privilege.'
  );

  perform pg_temp.record_result(
    8, '8 anonymous no project UPDATE',
    not has_table_privilege('anon', 'public.projects', 'UPDATE')
      and not has_any_column_privilege('anon', 'public.projects', 'UPDATE'),
    'anon has no project UPDATE privilege.',
    'anon can UPDATE public.projects.'
  );

  perform pg_temp.record_result(
    9, '9 service-role no project UPDATE',
    not has_table_privilege('service_role', 'public.projects', 'UPDATE')
      and not has_any_column_privilege('service_role', 'public.projects', 'UPDATE'),
    'service_role has no project UPDATE privilege.',
    'service_role can UPDATE public.projects.'
  );

  perform pg_temp.record_result(
    10, '10 PUBLIC grants do not restore UPDATE',
    not exists (
      select 1
      from pg_class as class_row
      cross join lateral aclexplode(coalesce(class_row.relacl, acldefault('r', class_row.relowner))) as acl
      where class_row.oid = 'public.projects'::regclass
        and acl.grantee = 0
        and acl.privilege_type = 'UPDATE'
    )
    and not exists (
      select 1
      from pg_attribute as attribute_row
      cross join lateral aclexplode(attribute_row.attacl) as acl
      where attribute_row.attrelid = 'public.projects'::regclass
        and attribute_row.attacl is not null
        and acl.grantee = 0
        and acl.privilege_type = 'UPDATE'
    ),
    'PUBLIC has no table or column UPDATE privilege on public.projects.',
    'PUBLIC still has a project UPDATE privilege.'
  );

  perform pg_temp.record_result(
    11, '11 inherited roles do not restore UPDATE',
    not exists (
      select 1
      from pg_roles as granted_role
      where granted_role.rolname is distinct from 'authenticated'
        and pg_has_role('authenticated', granted_role.oid, 'USAGE')
        and (
          has_table_privilege(granted_role.oid, 'public.projects', 'UPDATE')
          or has_column_privilege(granted_role.oid, 'public.projects', 'client_user_id', 'UPDATE')
        )
    ),
    'authenticated does not inherit a prohibited project UPDATE privilege.',
    'authenticated inherits a prohibited project UPDATE privilege.'
  );

  perform pg_temp.as_role('authenticated', ids.admin_id, 'authenticated');
  select attempt.err, attempt.write_state into err, write_state
  from pg_temp.try_sql(
    format('update public.projects set client_user_id = %L where id = %s', ids.client_b, ids.project_main)
  ) as attempt;
  perform pg_temp.restore_postgres();
  select client_user_id, developer_user_id, employer_user_id into project_row
  from public.projects where id = ids.project_main;
  perform pg_temp.record_result(
    12, '12 admin cannot directly replace the current client',
    write_state = '42501'
      and project_row.client_user_id = ids.client_a
      and project_row.developer_user_id = ids.developer_id
      and project_row.employer_user_id = ids.employer_id
      and exists (
        select 1 from public.access_grants
        where user_id = ids.client_a and resource = 'projects' and btrim(record_id) = ids.project_main::text
      ),
    'The active admin direct replacement was rejected with SQLSTATE 42501 and the relationships stayed.',
    coalesce(err, 'The active admin directly replaced the current client.')
  );

  perform pg_temp.as_role('authenticated', ids.admin_id, 'authenticated');
  select attempt.err, attempt.write_state into err, write_state
  from pg_temp.try_sql(
    format('update public.projects set client_user_id = null where id = %s', ids.project_main)
  ) as attempt;
  perform pg_temp.restore_postgres();
  select client_user_id into project_row from public.projects where id = ids.project_main;
  perform pg_temp.record_result(
    13, '13 admin cannot directly clear the current client',
    write_state = '42501' and project_row.client_user_id = ids.client_a,
    'The active admin direct clear was rejected with SQLSTATE 42501 and the client stayed.',
    coalesce(err, 'The active admin directly cleared the current client.')
  );

  perform pg_temp.as_role('authenticated', ids.admin_id, 'authenticated');
  select attempt.err, attempt.write_state into err, write_state
  from pg_temp.try_sql(
    format('update public.projects set client_user_id = %L where id = %s', ids.client_b, ids.project_open)
  ) as attempt;
  perform pg_temp.restore_postgres();
  select client_user_id into project_row from public.projects where id = ids.project_open;
  perform pg_temp.record_result(
    14, '14 admin cannot directly assign the first client',
    write_state = '42501' and project_row.client_user_id is null,
    'The active admin direct first assignment was rejected with SQLSTATE 42501 and the project stayed unlinked.',
    coalesce(err, 'The active admin directly assigned the first client.')
  );

  perform pg_temp.as_role('authenticated', ids.admin_id, 'authenticated');
  select attempt.err, attempt.write_state into err, write_state
  from pg_temp.try_sql(
    format('update public.projects set client_user_id = %L where id = %s', ids.client_a, ids.project_main)
  ) as attempt;
  perform pg_temp.restore_postgres();
  select client_user_id into project_row from public.projects where id = ids.project_main;
  perform pg_temp.record_result(
    15, '15 admin cannot explicitly write an unchanged client',
    write_state = '42501' and project_row.client_user_id = ids.client_a,
    'The unchanged authenticated client write was rejected with SQLSTATE 42501.',
    coalesce(err, 'The unchanged authenticated client write was accepted.')
  );

  select name into before_name from public.projects where id = ids.project_main;
  perform pg_temp.as_role('authenticated', ids.admin_id, 'authenticated');
  select attempt.err, attempt.write_state into err, write_state
  from pg_temp.try_sql(
    format(
      'update public.projects set name = %L, client_user_id = %L where id = %s',
      marker || ' mixed',
      ids.client_b,
      ids.project_main
    )
  ) as attempt;
  perform pg_temp.restore_postgres();
  select name, client_user_id, developer_user_id, employer_user_id into project_row
  from public.projects where id = ids.project_main;
  perform pg_temp.record_result(
    16, '16 mixed name and client UPDATE fails atomically',
    write_state = '42501'
      and project_row.name = before_name
      and project_row.client_user_id = ids.client_a,
    'The mixed UPDATE failed with SQLSTATE 42501.',
    coalesce(err, 'The mixed UPDATE was accepted.')
  );

  perform pg_temp.record_result(
    17, '17 rejected mixed UPDATE changes neither name nor relationships',
    project_row.name = before_name
      and project_row.client_user_id = ids.client_a
      and project_row.developer_user_id = ids.developer_id
      and project_row.employer_user_id = ids.employer_id
      and exists (
        select 1 from public.access_grants
        where user_id = ids.client_a and resource = 'projects' and btrim(record_id) = ids.project_main::text
      ),
    'The rejected mixed UPDATE left the name and relationships unchanged.',
    'The rejected mixed UPDATE changed the name or a relationship.'
  );

  select progress into expected_progress from public.projects where id = ids.project_main;
  perform pg_temp.as_role('authenticated', ids.admin_id, 'authenticated');
  select attempt.err, attempt.write_state into err, write_state
  from pg_temp.try_sql(
    format('update public.projects set progress = 40 where id = %s', ids.project_main)
  ) as attempt;
  perform pg_temp.restore_postgres();
  select progress into actual_progress from public.projects where id = ids.project_main;
  perform pg_temp.record_result(
    18, '18 direct progress UPDATE is rejected',
    write_state = '42501' and actual_progress is not distinct from expected_progress,
    'The direct progress UPDATE was rejected with SQLSTATE 42501 and progress stayed unchanged.',
    coalesce(err, 'The direct progress UPDATE was accepted or changed progress.')
  );

  perform pg_temp.as_role('service_role', null, 'service_role');
  select attempt.err, attempt.write_state into err, write_state
  from pg_temp.try_sql(
    format('update public.projects set client_user_id = %L where id = %s', ids.client_b, ids.project_main)
  ) as attempt;
  perform pg_temp.restore_postgres();
  select client_user_id into project_row from public.projects where id = ids.project_main;
  perform pg_temp.record_result(
    19, '19 service-role direct client UPDATE is rejected',
    write_state = '42501' and project_row.client_user_id = ids.client_a,
    'The service-role direct client UPDATE was rejected with SQLSTATE 42501.',
    coalesce(err, 'The service-role direct client UPDATE was accepted.')
  );

  perform pg_temp.as_role('anon', null, 'anon');
  select attempt.err, attempt.write_state into err, write_state
  from pg_temp.try_sql(
    format('update public.projects set client_user_id = %L where id = %s', ids.client_b, ids.project_main)
  ) as attempt;
  perform pg_temp.restore_postgres();
  select client_user_id into project_row from public.projects where id = ids.project_main;
  perform pg_temp.record_result(
    20, '20 anonymous direct client UPDATE is rejected',
    write_state = '42501' and project_row.client_user_id = ids.client_a,
    'The anonymous direct client UPDATE was rejected with SQLSTATE 42501.',
    coalesce(err, 'The anonymous direct client UPDATE was accepted.')
  );

  perform pg_temp.as_role('authenticated', ids.admin_id, 'authenticated');
  select attempt.err, attempt.write_state into err, write_state
  from pg_temp.try_sql(
    format('update public.projects set name = %L where id = %s', marker || ' ordinary renamed', ids.project_ordinary)
  ) as attempt;
  perform pg_temp.restore_postgres();
  select name, client_user_id into project_row from public.projects where id = ids.project_ordinary;
  perform pg_temp.record_result(
    21, '21 admin can update an ordinary project field',
    err is null and project_row.name = marker || ' ordinary renamed',
    'The active admin updated an ordinary project field.',
    coalesce(err, 'The ordinary field update failed.')
  );

  perform pg_temp.record_result(
    22, '22 ordinary update preserves client and grants',
    project_row.client_user_id = ids.client_a
      and exists (
        select 1 from public.access_grants
        where user_id = ids.client_a and resource = 'projects' and btrim(record_id) = ids.project_ordinary::text
      ),
    'The ordinary field update preserved the client association and grant.',
    'The ordinary field update changed the client association or grant.'
  );

  perform pg_temp.as_role('authenticated', ids.admin_id, 'authenticated');
  begin
    new_id := public.create_project_atomic(
      marker || ' created eligible',
      ids.lead_id,
      1,
      null,
      'pending',
      null,
      null,
      null,
      ids.client_b,
      ids.employer_id
    );
    err := null;
    write_state := null;
  exception
    when others then
      new_id := null;
      err := sqlerrm;
      write_state := SQLSTATE;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    23, '23 admin can create a project with an eligible client',
    err is null
      and exists (
        select 1 from public.projects
        where id = new_id and client_user_id = ids.client_b
      ),
    'The active admin created a project with an eligible client.',
    coalesce(err, 'The eligible project create failed.')
  );

  perform pg_temp.record_result(
    24, '24 project creation creates the required client grant',
    new_id is not null
      and exists (
        select 1 from public.access_grants
        where user_id = ids.client_b and resource = 'projects' and btrim(record_id) = new_id::text
      ),
    'Atomic project creation created the required client access grant.',
    'Atomic project creation left the client without the required access grant.'
  );

  perform pg_temp.as_role('authenticated', ids.admin_id, 'authenticated');
  begin
    insert into public.projects (lead_id, name, budget, status, employer_user_id, developer_user_id)
    values (ids.lead_id, marker || ' created open', 1, 'pending', ids.employer_id, ids.developer_id)
    returning id into new_id;
    err := null;
  exception
    when others then
      new_id := null;
      err := sqlerrm;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    25, '25 admin can create a project without a client',
    err is null
      and exists (
        select 1 from public.projects
        where id = new_id and client_user_id is null
      ),
    'The active admin created a project without a client.',
    coalesce(err, 'The unlinked project insert failed.')
  );

  perform pg_temp.as_role('authenticated', ids.admin_id, 'authenticated');
  begin
    perform public.create_project_atomic(
      marker || ' created inactive',
      ids.lead_id,
      1,
      null,
      'pending',
      null,
      null,
      null,
      ids.inactive_admin_id,
      ids.employer_id
    );
    err := null;
  exception
    when others then
      err := sqlerrm;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    26, '26 ineligible client insert remains rejected',
    err is not null
      and strpos(lower(err), 'choose a client account') > 0
      and not exists (select 1 from public.projects where name = marker || ' created inactive'),
    'Project creation with an ineligible client remained rejected by eligibility.',
    coalesce(err, 'The ineligible client create was accepted.')
  );

  perform pg_temp.as_role('authenticated', ids.developer_id, 'authenticated');
  begin
    update public.tasks
    set status = 'completed'
    where id = ids.task_progress_a;
    err := null;
    write_state := null;
  exception
    when others then
      err := sqlerrm;
      write_state := SQLSTATE;
  end;
  perform pg_temp.restore_postgres();
  select
    count(*) filter (where status = 'completed'),
    count(*)
    into completed_count, total_count
  from public.tasks
  where project_id = ids.project_progress;
  if total_count = 0 then
    expected_progress := null;
  else
    expected_progress := round((completed_count::numeric / total_count) * 100)::integer;
  end if;
  select progress into actual_progress from public.projects where id = ids.project_progress;
  perform pg_temp.record_result(
    27, '27 task status update synchronizes progress',
    err is null
      and actual_progress is not distinct from expected_progress
      and expected_progress = 50,
    'The authorized developer status update synchronized progress with the installed calculation.',
    coalesce(err, 'Task progress did not match the installed calculation.')
  );

  case_sort := 28;
  for rpc_name, rpc_sql in
    select *
    from (
      values
        ('reassign', format('select public.reassign_project_client(%L, %L)', ids.project_reassign::text, ids.client_b)),
        ('expected', format('select public.reassign_project_client_expected(%L, %L, %L)', ids.project_expected::text, ids.client_a, ids.client_b)),
        ('clear', format('select public.clear_project_client(%L, %L)', ids.project_clear::text, ids.client_a)),
        ('revoke', format('select public.revoke_project_access(%L, %L, true)', ids.project_revoke::text, ids.client_a))
    ) as rpc(name, statement)
  loop
    for caller in
      select *
      from (
        values
          ('authenticated', null::uuid, 'authenticated', 'unsigned', 'Sign in before'),
          ('authenticated', ids.client_a, 'authenticated', 'client', 'active admin is required'),
          ('authenticated', ids.developer_id, 'authenticated', 'developer', 'active admin is required'),
          ('authenticated', ids.employer_id, 'authenticated', 'employer', 'active admin is required'),
          ('authenticated', ids.inactive_admin_id, 'authenticated', 'inactive admin', 'active admin is required'),
          ('anon', null::uuid, 'anon', 'anonymous', 'permission denied'),
          ('service_role', null::uuid, 'service_role', 'service-role', 'permission denied')
      ) as callers(role_name, actor, jwt_role, label, expected_text)
    loop
      perform pg_temp.as_role(caller.role_name, caller.actor, caller.jwt_role);
      select attempt.err, attempt.write_state into err, write_state
      from pg_temp.try_sql(rpc_sql) as attempt;
      perform pg_temp.restore_postgres();

      if current_user is distinct from 'postgres' or auth.uid() is not null then
        raise exception 'Relationship restoration must run as postgres with no user id.';
      end if;

      perform pg_temp.record_result(
        case_sort,
        case_sort::text || ' ' || rpc_name || ' rejects ' || caller.label,
        err is not null
          and (
            (caller.role_name in ('anon', 'service_role') and write_state = '42501')
            or (
              caller.role_name = 'authenticated'
              and strpos(lower(err), lower(caller.expected_text)) > 0
            )
          )
          and exists (
            select 1 from public.projects
            where id = case rpc_name
              when 'reassign' then ids.project_reassign
              when 'expected' then ids.project_expected
              when 'clear' then ids.project_clear
              else ids.project_revoke
            end
              and client_user_id = ids.client_a
              and developer_user_id = ids.developer_id
              and employer_user_id = ids.employer_id
          )
          and exists (
            select 1 from public.access_grants
            where user_id = ids.client_a
              and resource = 'projects'
              and btrim(record_id) = (
                case rpc_name
                  when 'reassign' then ids.project_reassign
                  when 'expected' then ids.project_expected
                  when 'clear' then ids.project_clear
                  else ids.project_revoke
                end
              )::text
          ),
        'The unauthorized ' || rpc_name || ' call by ' || caller.label || ' was rejected and the relationships stayed.',
        coalesce(err, 'The unauthorized ' || rpc_name || ' call by ' || caller.label || ' was accepted.')
      );
      case_sort := case_sort + 1;
    end loop;
  end loop;

  perform pg_temp.as_role('authenticated', ids.admin_id, 'authenticated');
  select attempt.err, attempt.write_state into err, write_state
  from pg_temp.try_sql(
    format('select public.reassign_project_client(%L, %L)', ids.project_admin_reassign::text, ids.client_b)
  ) as attempt;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    56, '56 active admin can reassign a project client',
    err is null
      and exists (
        select 1 from public.projects
        where id = ids.project_admin_reassign and client_user_id = ids.client_b
      ),
    'The active admin executed reassign_project_client successfully.',
    coalesce(err, 'The active admin reassignment failed.')
  );

  perform pg_temp.as_role('authenticated', ids.admin_id, 'authenticated');
  select attempt.err, attempt.write_state into err, write_state
  from pg_temp.try_sql(
    format(
      'select public.reassign_project_client_expected(%L, %L, %L)',
      ids.project_admin_expected::text,
      ids.client_a,
      ids.client_b
    )
  ) as attempt;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    57, '57 active admin can run guarded reassignment',
    err is null
      and exists (
        select 1 from public.projects
        where id = ids.project_admin_expected and client_user_id = ids.client_b
      ),
    'The active admin executed reassign_project_client_expected successfully.',
    coalesce(err, 'The active admin guarded reassignment failed.')
  );

  perform pg_temp.as_role('authenticated', ids.admin_id, 'authenticated');
  select attempt.err, attempt.write_state into err, write_state
  from pg_temp.try_sql(
    format('select public.clear_project_client(%L, %L)', ids.project_admin_clear::text, ids.client_a)
  ) as attempt;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    58, '58 active admin can clear a project client',
    err is null
      and exists (
        select 1 from public.projects
        where id = ids.project_admin_clear and client_user_id is null
      ),
    'The active admin executed clear_project_client successfully.',
    coalesce(err, 'The active admin clear-client call failed.')
  );

  perform pg_temp.as_role('authenticated', ids.admin_id, 'authenticated');
  select attempt.err, attempt.write_state into err, write_state
  from pg_temp.try_sql(
    format('select public.revoke_project_access(%L, %L, true)', ids.project_admin_revoke::text, ids.client_a)
  ) as attempt;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    59, '59 active admin can revoke project access',
    err is null
      and exists (
        select 1 from public.projects
        where id = ids.project_admin_revoke and client_user_id is null
      )
      and not exists (
        select 1 from public.access_grants
        where user_id = ids.client_a and resource = 'projects' and btrim(record_id) = ids.project_admin_revoke::text
      ),
    'The active admin executed revoke_project_access successfully.',
    coalesce(err, 'The active admin revocation failed.')
  );

  ordinary_ok := true;
  foreach function_oid in array array[
    to_regprocedure('public.reassign_project_client(text,uuid)'),
    to_regprocedure('public.reassign_project_client_expected(text,uuid,uuid)'),
    to_regprocedure('public.clear_project_client(text,uuid)'),
    to_regprocedure('public.revoke_project_access(text,uuid,boolean)')
  ]
  loop
    select
      pg_get_userbyid(proc.proowner),
      proc.prosecdef,
      proc.proargnames,
      (
        select btrim(split_part(config_item, '=', 2))
        from unnest(proc.proconfig) as config_item
        where split_part(config_item, '=', 1) = 'search_path'
        limit 1
      )
      into owner_name, security_definer, argument_names, search_path_setting
    from pg_proc as proc
    where proc.oid = function_oid;

    if owner_name is distinct from 'postgres'
      or security_definer is distinct from true
      or search_path_setting is distinct from 'pg_catalog, public, pg_temp'
      or not has_function_privilege('authenticated', function_oid, 'EXECUTE')
      or has_function_privilege('anon', function_oid, 'EXECUTE')
      or has_function_privilege('service_role', function_oid, 'EXECUTE')
      or has_function_privilege('public', function_oid, 'EXECUTE')
    then
      ordinary_ok := false;
    end if;
  end loop;

  perform pg_temp.record_result(
    60, '60 RPC catalog security configuration',
    ordinary_ok
      and (
        select count(*)
        from pg_proc as proc
        join pg_namespace as namespace_row on namespace_row.oid = proc.pronamespace
        where namespace_row.nspname = 'public'
          and proc.proname in (
            'reassign_project_client',
            'reassign_project_client_expected',
            'clear_project_client',
            'revoke_project_access'
          )
      ) = 4
      and to_regprocedure('public.reassign_project_client(text,uuid)') is not null
      and to_regprocedure('public.reassign_project_client_expected(text,uuid,uuid)') is not null
      and to_regprocedure('public.clear_project_client(text,uuid)') is not null
      and to_regprocedure('public.revoke_project_access(text,uuid,boolean)') is not null,
    'All four RPCs have the expected owner, SECURITY DEFINER mode, search_path, signatures, and EXECUTE privileges.',
    'A relationship RPC catalog check failed.'
  );

  create temp table projects (
    id integer,
    client_user_id uuid,
    name text
  );
  create temp table access_grants (
    user_id uuid,
    resource text,
    record_id text
  );
  create temp table profiles (
    id uuid,
    role text,
    status text
  );
  create temp table project_assignments (
    project_id integer,
    user_id uuid
  );
  insert into pg_temp.projects values (ids.project_main, ids.client_a, 'shadow project');
  insert into pg_temp.profiles values (ids.admin_id, 'client', 'inactive');

  perform pg_temp.as_role('authenticated', ids.admin_id, 'authenticated');
  select attempt.err, attempt.write_state into err, write_state
  from pg_temp.try_sql(
    format('select public.reassign_project_client(%L, %L)', ids.project_main::text, ids.client_b)
  ) as attempt;
  perform pg_temp.restore_postgres();
  select client_user_id into shadow_client from pg_temp.projects where id = ids.project_main;
  select client_user_id into project_row from public.projects where id = ids.project_main;
  perform pg_temp.record_result(
    61, '61 temporary shadow tables do not redirect RPCs',
    err is null
      and project_row.client_user_id = ids.client_b
      and shadow_client = ids.client_a
      and exists (select 1 from pg_temp.projects where name = 'shadow project'),
    'The privileged RPC updated the public project fixture and left the temporary shadow tables unused as application data.',
    coalesce(err, 'The RPC followed a temporary shadow table or failed to update the public fixture.')
  );

  perform pg_temp.record_result(
    62, '62 eligibility trigger remains enabled',
    exists (
      select 1 from pg_trigger
      where tgrelid = 'public.projects'::regclass
        and tgname = 'projects_guard_client_eligibility'
        and not tgisinternal
        and tgenabled <> 'D'
    ),
    'projects_guard_client_eligibility remains enabled.',
    'projects_guard_client_eligibility is missing or disabled.'
  );

  perform pg_temp.record_result(
    63, '63 progress trigger remains enabled',
    exists (
      select 1 from pg_trigger
      where tgrelid = 'public.projects'::regclass
        and tgname = 'projects_guard_progress'
        and not tgisinternal
        and tgenabled <> 'D'
    ),
    'projects_guard_progress remains enabled.',
    'projects_guard_progress is missing or disabled.'
  );

  perform pg_temp.record_result(
    64, '64 project RLS policies remain unchanged',
    not exists (
      select 1
      from pg_temp.security_policies as before_row
      full join (
        select policyname, permissive, roles, cmd, qual, with_check
        from pg_policies
        where schemaname = 'public' and tablename = 'projects'
      ) as after_row
        on after_row.policyname = before_row.policyname
      where before_row.policyname is null
        or after_row.policyname is null
        or before_row.permissive is distinct from after_row.permissive
        or before_row.roles is distinct from after_row.roles
        or before_row.cmd is distinct from after_row.cmd
        or before_row.qual is distinct from after_row.qual
        or before_row.with_check is distinct from after_row.with_check
    ),
    'The project RLS policy definitions are unchanged.',
    'A project RLS policy definition changed during this test.'
  );

  perform pg_temp.as_role('authenticated', ids.developer_id, 'authenticated');
  begin
    update public.tasks
    set title = marker || ' hijacked'
    where id = ids.task_restrict;
    err := null;
  exception
    when others then
      err := sqlerrm;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    65, '65 developer task update restrictions remain effective',
    err is not null
      and strpos(lower(err), 'assigned developers can change only the task status') > 0
      and exists (
        select 1 from public.tasks
        where id = ids.task_restrict and title = marker || ' restrict'
      ),
    'The developer title change was rejected and the task title stayed.',
    coalesce(err, 'The developer changed a restricted task column.')
  );

  select client_user_id, developer_user_id, employer_user_id into project_row
  from public.projects where id = ids.project_unrelated;
  perform pg_temp.record_result(
    66, '66 unrelated project remains unchanged',
    project_row.client_user_id = ids.client_b
      and project_row.developer_user_id = ids.developer_id
      and project_row.employer_user_id = ids.employer_id,
    'The unrelated project relationships stayed unchanged.',
    'The unrelated project relationships changed.'
  );

  perform pg_temp.record_result(
    67, '67 fixture accounts remain present',
    (
      select count(*) from public.profiles
      where id in (
        ids.admin_id, ids.inactive_admin_id, ids.client_a, ids.client_b, ids.developer_id, ids.employer_id
      )
    ) = 6
    and (
      select count(*) from auth.users
      where id in (
        ids.admin_id, ids.inactive_admin_id, ids.client_a, ids.client_b, ids.developer_id, ids.employer_id
      )
    ) = 6,
    'The synthetic fixture accounts remained present after the relationship operations.',
    'A synthetic fixture account was removed.'
  );

  if (select count(*) from pg_temp.security_results) <> 67 then
    raise exception 'The test recorded % rows instead of 67. A case was skipped.', (select count(*) from pg_temp.security_results);
  end if;

  if exists (select 1 from pg_temp.security_results where result = 'FAIL') then
    raise notice 'ONE OR MORE TESTS FAILED. The next statement rolls every fixture back.';
  else
    raise notice 'ALL TESTS PASSED. The next statement rolls every fixture back.';
  end if;
end
$tests$;

select sort, result, test_id, detail
from pg_temp.security_results
order by sort;

rollback;
