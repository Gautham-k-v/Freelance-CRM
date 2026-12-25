-- Runtime tests for public.reassign_project_client(text, uuid).
-- Run this whole script once in the local SQL Editor, as postgres.
-- It has no COMMIT. The last statement is ROLLBACK.
-- If the script stops on an error before that line, run rollback; before any
-- other statement in the same session.
-- Do not run it against the hosted project.

begin;

do $precheck$
declare
  function_oid regprocedure;
  body text;
  security_definer boolean;
  search_path_setting text;
  owner_name text;
begin
  if current_database() is distinct from 'freelance_crm_concurrency_test' then
    raise exception 'Run this script only on freelance_crm_concurrency_test. Current database is %.', current_database();
  end if;

  if current_user is distinct from 'postgres' then
    raise exception 'Run this script as postgres in the local SQL Editor. Current user is %.', current_user;
  end if;

  -- Identity-argument text on this server includes the parameter names, so a
  -- comparison with 'text, uuid' matches nothing and leaves the variables null.
  function_oid := to_regprocedure('public.reassign_project_client(text,uuid)');
  if function_oid is null then
    raise exception 'public.reassign_project_client(text, uuid) is not installed.';
  end if;

  select
    proc.prosecdef,
    pg_get_userbyid(proc.proowner),
    pg_get_functiondef(proc.oid),
    (
      select btrim(split_part(config_item, '=', 2))
      from unnest(proc.proconfig) as config_item
      where split_part(config_item, '=', 1) = 'search_path'
      limit 1
    )
    into security_definer, owner_name, body, search_path_setting
  from pg_proc as proc
  where proc.oid = function_oid;

  if not found or security_definer is null or body is null then
    raise exception 'reassign_project_client catalog row could not be read.';
  end if;

  if owner_name is distinct from 'postgres' then
    raise exception 'reassign_project_client owner must be postgres.';
  end if;

  if security_definer is distinct from true then
    raise exception 'reassign_project_client must be security definer.';
  end if;

  if search_path_setting is distinct from 'pg_catalog, public, pg_temp' then
    raise exception 'reassign_project_client search_path must be pg_catalog, public, pg_temp.';
  end if;

  if not has_function_privilege('authenticated', function_oid, 'EXECUTE')
    or has_function_privilege('anon', function_oid, 'EXECUTE')
    or has_function_privilege('service_role', function_oid, 'EXECUTE')
    or has_function_privilege('public', function_oid, 'EXECUTE')
  then
    raise exception 'reassign_project_client execution is not limited to authenticated.';
  end if;

  if position('developer_user_id = case' in regexp_replace(lower(body), '\s+', ' ', 'g')) = 0
    or position('when previous_client is not null' in regexp_replace(lower(body), '\s+', ' ', 'g')) = 0
    or position('previous_client is distinct from target_client_id' in lower(body)) = 0
    or position('previous_developer is not distinct from previous_client' in lower(body)) = 0
    or position('then null' in regexp_replace(lower(body), '\s+', ' ', 'g')) = 0
    or position('else previous_developer' in lower(body)) = 0
    or position('for update' in lower(body)) = 0
  then
    raise exception 'reassign_project_client does not conditionally clear developer_user_id.';
  end if;

  if position('developer_user_id = null' in regexp_replace(lower(body), '\s+', ' ', 'g')) > 0
    or position('previous_developer = previous_client' in lower(body)) > 0
    or position('previous_developer is not distinct from target_client_id' in lower(body)) > 0
  then
    raise exception 'reassign_project_client does not conditionally clear developer_user_id.';
  end if;

  if position('previous_role = ''client''' in lower(body)) = 0 then
    raise exception 'reassign_project_client no longer limits assignment removal to role client.';
  end if;

  if position('employer_user_id' in lower(body)) > 0 then
    raise exception 'reassign_project_client mentions employer_user_id.';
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
    raise exception 'A table or helper required by this test is missing.';
  end if;
end
$precheck$;

-- Preserve rows until ROLLBACK. ON COMMIT DROP removes the table at the first
-- commit, and the later DO blocks then fail with relation "reassign_ids" does
-- not exist. These tables live in pg_temp. The final ROLLBACK drops them and
-- undoes every fixture write made in this transaction.
drop table if exists pg_temp.reassign_results;
drop table if exists pg_temp.reassign_ids;

create temp table reassign_ids (
  admin_id uuid,
  client_a uuid,
  client_b uuid,
  developer_d uuid,
  former_client uuid,
  employer_id uuid,
  project_normal integer,
  project_conflict integer,
  project_unrelated integer,
  project_former integer,
  project_same integer,
  project_employer integer,
  project_unauth integer,
  project_access integer,
  task_unrelated uuid,
  task_former uuid,
  lead_id integer
);

create temp table reassign_results (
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

create or replace function pg_temp.call_reassign(
  actor uuid,
  project_id integer,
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
    perform public.reassign_project_client(project_id::text, client_id);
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

create or replace function pg_temp.call_reassign_unsigned(
  project_id integer,
  client_id uuid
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
    perform public.reassign_project_client(project_id::text, client_id);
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

create or replace function pg_temp.observe(
  actor uuid,
  project_id integer
)
returns table (
  can_read boolean,
  project_rows integer,
  assignment_rows integer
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
  select count(*)::integer
    into project_rows
  from public.projects
  where projects.id = observe.project_id;
  select count(*)::integer
    into assignment_rows
  from public.project_assignments
  where project_assignments.project_id = observe.project_id
    and project_assignments.user_id = observe.actor;

  perform pg_temp.restore_postgres();
  return next;
exception
  when others then
    perform pg_temp.restore_postgres();
    raise;
end;
$function$;

do $fixtures$
declare
  ids pg_temp.reassign_ids%rowtype;
  marker text := 'reassign-runtime-' || left(gen_random_uuid()::text, 8);
begin
  perform pg_temp.restore_postgres();
  if current_user is distinct from 'postgres' or auth.uid() is not null then
    raise exception 'Fixture setup must run as postgres with no user id. current_user=%, auth.uid()=%', current_user, auth.uid();
  end if;
  perform set_config('search_path', 'pg_temp, public', true);

  if to_regclass('pg_temp.reassign_ids') is null
    or to_regclass('pg_temp.reassign_results') is null
  then
    raise exception 'The pg_temp fixture tables are not visible. Run this whole script as one execution, from begin through rollback.';
  end if;

  ids.admin_id := gen_random_uuid();
  ids.client_a := gen_random_uuid();
  ids.client_b := gen_random_uuid();
  ids.developer_d := gen_random_uuid();
  ids.former_client := gen_random_uuid();
  ids.employer_id := gen_random_uuid();

  -- profile_password_is_ready requires a confirmed email and a non-empty
  -- encrypted_password before pending_approval can become active. This value
  -- is a synthetic marker, not a password and not a bcrypt login hash.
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
    'synthetic-reassign-runtime-not-a-credential',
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
      (ids.client_a, 'client-a'),
      (ids.client_b, 'client-b'),
      (ids.developer_d, 'developer-d'),
      (ids.former_client, 'former-client'),
      (ids.employer_id, 'employer')
  ) as person(id, label);

  insert into public.profiles (id, email, full_name, role, status)
  select
    users.id,
    users.email,
    'Reassign runtime ' || users.email,
    case users.id
      when ids.admin_id then 'admin'
      when ids.developer_d then 'developer'
      when ids.employer_id then 'employer'
      else 'client'
    end,
    'active'
  from auth.users as users
  where users.id in (
    ids.admin_id,
    ids.client_a,
    ids.client_b,
    ids.developer_d,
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
    (ids.client_a, marker || ' A'),
    (ids.client_b, marker || ' B'),
    (ids.former_client, marker || ' former');

  insert into public.employees (user_id, employee_code)
  values (ids.developer_d, 'RTD-' || left(replace(ids.developer_d::text, '-', ''), 8));

  insert into public.employers (user_id, company_name)
  values (ids.employer_id, marker || ' employer');

  insert into public.leads (name, status)
  values (marker || ' lead', 'new')
  returning leads.id into ids.lead_id;

  -- The former client is still an active client. developer_user_id matches
  -- that client so the later reassignment cleanup assertion still applies.
  insert into public.projects (
    lead_id, name, budget, status, client_user_id, employer_user_id, developer_user_id
  )
  values (
    ids.lead_id, marker || ' former', 1, 'pending',
    ids.former_client, ids.employer_id, ids.former_client
  )
  returning projects.id into ids.project_former;

  insert into public.access_grants (user_id, resource, record_id)
  values (ids.former_client, 'projects', ids.project_former::text);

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
  values (ids.former_client, 'RTF-' || left(replace(ids.former_client::text, '-', ''), 8));

  if not exists (
    select 1
    from public.projects
    where projects.id = ids.project_former
      and projects.client_user_id = ids.former_client
      and projects.developer_user_id = ids.former_client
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
    lead_id,
    name,
    budget,
    status,
    client_user_id,
    employer_user_id,
    developer_user_id
  )
  values
    (ids.lead_id, marker || ' normal', 1, 'pending', ids.client_a, ids.employer_id, null),
    (ids.lead_id, marker || ' conflict', 1, 'pending', ids.client_a, ids.employer_id, ids.client_a),
    (ids.lead_id, marker || ' unrelated', 1, 'pending', ids.client_a, ids.employer_id, ids.developer_d),
    (ids.lead_id, marker || ' same', 1, 'pending', ids.client_b, ids.employer_id, ids.client_b),
    (ids.lead_id, marker || ' employer', 1, 'pending', ids.client_a, ids.employer_id, null),
    (ids.lead_id, marker || ' unauth', 1, 'pending', ids.client_a, ids.employer_id, ids.developer_d),
    (ids.lead_id, marker || ' access', 1, 'pending', ids.client_a, ids.employer_id, null);

  select project_row.id
    into ids.project_normal
  from public.projects as project_row
  where project_row.name = marker || ' normal';
  select project_row.id into ids.project_conflict
  from public.projects as project_row
  where project_row.name = marker || ' conflict';
  select project_row.id into ids.project_unrelated
  from public.projects as project_row
  where project_row.name = marker || ' unrelated';
  select project_row.id into ids.project_former
  from public.projects as project_row
  where project_row.name = marker || ' former';
  select project_row.id into ids.project_same
  from public.projects as project_row
  where project_row.name = marker || ' same';
  select project_row.id into ids.project_employer
  from public.projects as project_row
  where project_row.name = marker || ' employer';
  select project_row.id into ids.project_unauth
  from public.projects as project_row
  where project_row.name = marker || ' unauth';
  select project_row.id into ids.project_access
  from public.projects as project_row
  where project_row.name = marker || ' access';

  insert into public.access_grants (user_id, resource, record_id)
  values
    (ids.client_a, 'projects', ids.project_normal::text),
    (ids.client_a, 'projects', ids.project_conflict::text),
    (ids.client_a, 'projects', ids.project_unrelated::text),
    (ids.client_b, 'projects', ids.project_same::text),
    (ids.client_a, 'projects', ids.project_employer::text),
    (ids.client_a, 'projects', ids.project_unauth::text),
    (ids.client_a, 'projects', ids.project_access::text);

  insert into public.project_assignments (project_id, user_id)
  values
    (ids.project_normal, ids.client_a),
    (ids.project_conflict, ids.client_a),
    (ids.project_unrelated, ids.client_a),
    (ids.project_unrelated, ids.developer_d),
    (ids.project_same, ids.client_b),
    (ids.project_employer, ids.client_a),
    (ids.project_unauth, ids.client_a),
    (ids.project_access, ids.client_a);

  insert into public.tasks (title, project_id, assignee_user_id)
  values (marker || ' unrelated task', ids.project_unrelated, ids.developer_d)
  returning tasks.id into ids.task_unrelated;

  insert into pg_temp.reassign_ids
  select (ids).*;
end
$fixtures$;

do $tests$
declare
  ids pg_temp.reassign_ids%rowtype;
  err text;
  seen record;
  project_row record;
  grant_exists boolean;
  assignment_exists boolean;
  task_assignee uuid;
  employee_exists boolean;
begin
  perform pg_temp.restore_postgres();
  perform set_config('search_path', 'pg_temp, public', true);

  if to_regclass('pg_temp.reassign_ids') is null then
    raise exception 'pg_temp.reassign_ids is not visible to the test block.';
  end if;

  select * into ids from pg_temp.reassign_ids;
  if not found then
    raise exception 'The fixture row was not written to pg_temp.reassign_ids.';
  end if;

  err := pg_temp.call_reassign(ids.admin_id, ids.project_normal, ids.client_b);
  perform pg_temp.restore_postgres();
  select
    projects.client_user_id,
    projects.developer_user_id,
    projects.employer_user_id
    into project_row
  from public.projects
  where projects.id = ids.project_normal;
  grant_exists := exists (
    select 1 from public.access_grants
    where user_id = ids.client_a
      and resource = 'projects'
      and btrim(record_id) = ids.project_normal::text
  );
  assignment_exists := exists (
    select 1 from public.project_assignments
    where project_id = ids.project_normal
      and user_id = ids.client_a
  );
  if err is null
    and project_row.client_user_id = ids.client_b
    and project_row.developer_user_id is null
    and project_row.employer_user_id = ids.employer_id
    and not grant_exists
    and not assignment_exists
    and exists (
      select 1 from public.access_grants
      where user_id = ids.client_b
        and resource = 'projects'
        and btrim(record_id) = ids.project_normal::text
    )
  then
    insert into pg_temp.reassign_results values (
      1, '1 normal client reassignment', 'PASS',
      'Client moved, previous grant and client assignment removed, developer column stayed empty, employer kept.'
    );
  else
    insert into pg_temp.reassign_results values (
      1, '1 normal client reassignment', 'FAIL',
      coalesce(err, 'Unexpected row, grant, or assignment state after a normal reassignment.')
    );
  end if;

  err := pg_temp.call_reassign(ids.admin_id, ids.project_conflict, ids.client_b);
  perform pg_temp.restore_postgres();
  select
    projects.client_user_id,
    projects.developer_user_id,
    projects.employer_user_id
    into project_row
  from public.projects
  where projects.id = ids.project_conflict;
  assignment_exists := exists (
    select 1 from public.project_assignments
    where project_id = ids.project_conflict
      and user_id = ids.client_a
  );
  if err is null
    and project_row.client_user_id = ids.client_b
    and project_row.developer_user_id is null
    and project_row.employer_user_id = ids.employer_id
    and not assignment_exists
  then
    insert into pg_temp.reassign_results values (
      2, '2 previous client stored as developer', 'PASS',
      'developer_user_id matched the previous client and was cleared. Employer kept.'
    );
  else
    insert into pg_temp.reassign_results values (
      2, '2 previous client stored as developer', 'FAIL',
      coalesce(err, 'developer_user_id was not cleared, or another column changed.')
    );
  end if;

  err := pg_temp.call_reassign(ids.admin_id, ids.project_unrelated, ids.client_b);
  perform pg_temp.restore_postgres();
  select
    projects.client_user_id,
    projects.developer_user_id,
    projects.employer_user_id
    into project_row
  from public.projects
  where projects.id = ids.project_unrelated;
  select tasks.assignee_user_id
    into task_assignee
  from public.tasks
  where tasks.id = ids.task_unrelated;
  if err is null
    and project_row.client_user_id = ids.client_b
    and project_row.developer_user_id = ids.developer_d
    and project_row.employer_user_id = ids.employer_id
    and task_assignee = ids.developer_d
    and exists (
      select 1 from public.project_assignments
      where project_id = ids.project_unrelated
        and user_id = ids.developer_d
    )
    and not exists (
      select 1 from public.project_assignments
      where project_id = ids.project_unrelated
        and user_id = ids.client_a
    )
  then
    insert into pg_temp.reassign_results values (
      3, '3 unrelated developer preserved', 'PASS',
      'developer_user_id, that developer assignment, and that developer task stayed. Previous client assignment was removed.'
    );
  else
    insert into pg_temp.reassign_results values (
      3, '3 unrelated developer preserved', 'FAIL',
      coalesce(err, 'An unrelated developer, assignment, or task was changed.')
    );
  end if;

  err := pg_temp.call_reassign(ids.admin_id, ids.project_former, ids.client_b);
  perform pg_temp.restore_postgres();
  select
    projects.client_user_id,
    projects.developer_user_id,
    projects.employer_user_id
    into project_row
  from public.projects
  where projects.id = ids.project_former;
  select tasks.assignee_user_id
    into task_assignee
  from public.tasks
  where tasks.id = ids.task_former;
  employee_exists := exists (
    select 1 from public.employees
    where employees.user_id = ids.former_client
  );
  select observe.can_read, observe.project_rows, observe.assignment_rows
    into seen
  from pg_temp.observe(ids.former_client, ids.project_former);
  perform pg_temp.restore_postgres();
  if err is null
    and project_row.client_user_id = ids.client_b
    and project_row.developer_user_id is null
    and project_row.employer_user_id = ids.employer_id
    and task_assignee = ids.former_client
    and employee_exists
    and seen.assignment_rows = 1
    and seen.can_read
    and seen.project_rows = 1
    and not exists (
      select 1 from public.access_grants
      where user_id = ids.former_client
        and resource = 'projects'
        and btrim(record_id) = ids.project_former::text
    )
  then
    insert into pg_temp.reassign_results values (
      4, '4 former client who is now a developer', 'PASS',
      'developer_user_id cleared and the old grant removed. Assignment, task assignee, and project read through membership remain.'
    );
  else
    insert into pg_temp.reassign_results values (
      4, '4 former client who is now a developer', 'FAIL',
      coalesce(err, 'A legitimate developer assignment or task was removed, or developer_user_id was kept.')
    );
  end if;

  err := pg_temp.call_reassign(ids.admin_id, ids.project_same, ids.client_b);
  perform pg_temp.restore_postgres();
  select
    projects.client_user_id,
    projects.developer_user_id,
    projects.employer_user_id
    into project_row
  from public.projects
  where projects.id = ids.project_same;
  if err is null
    and project_row.client_user_id = ids.client_b
    and project_row.developer_user_id = ids.client_b
    and project_row.employer_user_id = ids.employer_id
    and exists (
      select 1 from public.access_grants
      where user_id = ids.client_b
        and resource = 'projects'
        and btrim(record_id) = ids.project_same::text
    )
    and exists (
      select 1 from public.project_assignments
      where project_id = ids.project_same
        and user_id = ids.client_b
    )
  then
    insert into pg_temp.reassign_results values (
      5, '5 same-client reassignment', 'PASS',
      'Client, conflicting developer_user_id, grant, assignment, and employer stayed in place.'
    );
  else
    insert into pg_temp.reassign_results values (
      5, '5 same-client reassignment', 'FAIL',
      coalesce(err, 'A same-client call changed developer_user_id, the grant, the assignment, or the employer.')
    );
  end if;

  err := pg_temp.call_reassign(ids.admin_id, ids.project_employer, ids.client_b);
  perform pg_temp.restore_postgres();
  select
    projects.client_user_id,
    projects.employer_user_id,
    projects.developer_user_id
    into project_row
  from public.projects
  where projects.id = ids.project_employer;
  if err is null
    and project_row.client_user_id = ids.client_b
    and project_row.employer_user_id = ids.employer_id
    and project_row.developer_user_id is null
  then
    insert into pg_temp.reassign_results values (
      6, '6 employer association preserved', 'PASS',
      'employer_user_id stayed on the employer profile while the client changed.'
    );
  else
    insert into pg_temp.reassign_results values (
      6, '6 employer association preserved', 'FAIL',
      coalesce(err, 'employer_user_id changed during client reassignment.')
    );
  end if;

  err := pg_temp.call_reassign_unsigned(ids.project_unauth, ids.client_b);
  perform pg_temp.restore_postgres();
  if err is not null and position('Sign in before reassigning' in err) > 0 then
    insert into pg_temp.reassign_results values (
      7, '7a unsigned request rejected', 'PASS',
      'Authenticated role without a user id was rejected before any client change.'
    );
  else
    insert into pg_temp.reassign_results values (
      7, '7a unsigned request rejected', 'FAIL',
      coalesce(err, 'Unsigned request was accepted.')
    );
  end if;

  err := pg_temp.call_reassign(ids.client_a, ids.project_unauth, ids.client_b);
  perform pg_temp.restore_postgres();
  select
    projects.client_user_id,
    projects.developer_user_id,
    projects.employer_user_id
    into project_row
  from public.projects
  where projects.id = ids.project_unauth;
  if err is not null
    and position('active admin is required' in err) > 0
    and project_row.client_user_id = ids.client_a
    and project_row.developer_user_id = ids.developer_d
    and project_row.employer_user_id = ids.employer_id
    and exists (
      select 1 from public.access_grants
      where user_id = ids.client_a
        and resource = 'projects'
        and btrim(record_id) = ids.project_unauth::text
    )
  then
    insert into pg_temp.reassign_results values (
      8, '7b active client rejected', 'PASS',
      'An active non-admin client was rejected and the project row and grant stayed unchanged.'
    );
  else
    insert into pg_temp.reassign_results values (
      8, '7b active client rejected', 'FAIL',
      coalesce(err, 'Non-admin call was accepted or the unauthorized project changed.')
    );
  end if;

  select observe.can_read, observe.project_rows, observe.assignment_rows
    into seen
  from pg_temp.observe(ids.client_a, ids.project_access);
  perform pg_temp.restore_postgres();
  if not seen.can_read or seen.project_rows <> 1 then
    insert into pg_temp.reassign_results values (
      9, '8 previous client loses project access', 'FAIL',
      'Before reassignment the active client could not read the project, so the after check is not meaningful.'
    );
  else
    err := pg_temp.call_reassign(ids.admin_id, ids.project_access, ids.client_b);
    perform pg_temp.restore_postgres();
    select observe.can_read, observe.project_rows, observe.assignment_rows
      into seen
    from pg_temp.observe(ids.client_a, ids.project_access);
    perform pg_temp.restore_postgres();
    if err is not null or seen.can_read or seen.project_rows <> 0 or seen.assignment_rows <> 0 then
      insert into pg_temp.reassign_results values (
        9, '8 previous client loses project access', 'FAIL',
        coalesce(err, 'Previous client can still read the project through can_read_record or RLS.')
      );
    else
      select observe.can_read, observe.project_rows, observe.assignment_rows
        into seen
      from pg_temp.observe(ids.client_b, ids.project_access);
      perform pg_temp.restore_postgres();
      if seen.can_read and seen.project_rows = 1 then
        insert into pg_temp.reassign_results values (
          9, '8 previous client loses project access', 'PASS',
          'Previous active client lost can_read_record and RLS visibility. The new client can read the project.'
        );
      else
        insert into pg_temp.reassign_results values (
          9, '8 previous client loses project access', 'FAIL',
          'Previous client lost access, but the new client cannot read the project.'
        );
      end if;
    end if;
  end if;

  if exists (select 1 from pg_temp.reassign_results where result = 'FAIL') then
    raise notice 'ONE OR MORE TESTS FAILED. The next statement rolls every fixture back.';
  else
    raise notice 'ALL TESTS PASSED. The next statement rolls every fixture back.';
  end if;
end
$tests$;

select sort, result, test_id, detail
from pg_temp.reassign_results
order by sort;

rollback;
