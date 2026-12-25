-- Runtime tests for public.revoke_project_access(text, uuid, boolean).
-- Run this whole script once, as postgres, through one local psql connection.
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
  missing_policy text;
begin
  if current_database() is distinct from 'freelance_crm_concurrency_test' then
    raise exception 'Run this script only on freelance_crm_concurrency_test. Current database is %.', current_database();
  end if;

  if current_user is distinct from 'postgres' then
    raise exception 'Run this script as postgres. Current user is %.', current_user;
  end if;

  function_oid := to_regprocedure('public.revoke_project_access(text,uuid,boolean)');
  if function_oid is null then
    raise exception 'public.revoke_project_access(text, uuid, boolean) is not installed.';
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
    raise exception 'revoke_project_access catalog row could not be read.';
  end if;

  if security_definer is distinct from true then
    raise exception 'revoke_project_access must be security definer.';
  end if;

  if btrim(search_path_setting) is distinct from 'pg_catalog, public, pg_temp' then
    raise exception 'revoke_project_access search_path must be pg_catalog, public, pg_temp.';
  end if;

  if pg_get_userbyid((select proowner from pg_proc where oid = function_oid)) is distinct from 'postgres' then
    raise exception 'revoke_project_access owner must be postgres.';
  end if;

  if not has_function_privilege('authenticated', function_oid, 'EXECUTE')
    or has_function_privilege('anon', function_oid, 'EXECUTE')
    or has_function_privilege('service_role', function_oid, 'EXECUTE')
    or has_function_privilege('public', function_oid, 'EXECUTE')
  then
    raise exception 'revoke_project_access execution is not limited to authenticated.';
  end if;

  if position('client_user_id' in body) = 0
    or position('developer_user_id' in body) = 0
    or position('assignee_user_id' in body) = 0
    or position('remove_assignment' in body) = 0
    or position('active admin is required' in body) = 0
  then
    raise exception 'revoke_project_access is missing the installed removal behavior.';
  end if;

  if position('employer_user_id' in body) > 0 then
    raise exception 'revoke_project_access mentions employer_user_id.';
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
    or to_regclass('public.project_messages') is null
    or to_regclass('public.project_milestones') is null
    or to_regclass('public.project_updates') is null
    or to_regclass('storage.objects') is null
    or to_regclass('storage.buckets') is null
    or to_regprocedure('public.can_read_record(text,text)') is null
    or to_regprocedure('public.is_admin()') is null
    or to_regprocedure('auth.uid()') is null
    or to_regprocedure('auth.role()') is null
  then
    raise exception 'A table or helper required by this revocation test is missing.';
  end if;

  if not exists (select 1 from storage.buckets where id = 'project-files') then
    raise exception 'The project-files bucket is not installed.';
  end if;

  select required.policy_name
    into missing_policy
  from (
    values
      ('public', 'projects', 'crm_member_select'),
      ('public', 'tasks', 'tasks_select'),
      ('public', 'project_messages', 'project_messages_select'),
      ('public', 'project_milestones', 'project_milestones_select'),
      ('public', 'project_updates', 'project_updates_select'),
      ('storage', 'objects', 'project_files_select')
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

drop table if exists pg_temp.revoke_results;
drop table if exists pg_temp.revoke_ids;

create temp table revoke_ids (
  admin_id uuid,
  inactive_admin_id uuid,
  client_id uuid,
  developer_full uuid,
  developer_other uuid,
  developer_partial uuid,
  employer_id uuid,
  lead_id integer,
  project_dev integer,
  project_client integer,
  project_partial integer,
  project_other integer,
  project_employer integer,
  project_reject integer,
  task_full uuid,
  task_other uuid,
  task_client uuid,
  task_partial uuid,
  task_other_project uuid,
  message_id uuid,
  milestone_id uuid,
  update_id uuid,
  file_name text,
  storage_error text
);

create temp table revoke_results (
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

create or replace function pg_temp.call_revoke(
  actor uuid,
  project_id integer,
  target_user uuid,
  remove_assignment boolean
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
    perform public.revoke_project_access(project_id::text, target_user, remove_assignment);
    err := null;
  exception
    when others then
      err := sqlerrm;
  end;

  perform pg_temp.restore_postgres();
  return err;
end;
$function$;

create or replace function pg_temp.call_revoke_unsigned(
  project_id integer,
  target_user uuid,
  remove_assignment boolean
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
    perform public.revoke_project_access(project_id::text, target_user, remove_assignment);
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
  task_id uuid,
  message_id uuid,
  milestone_id uuid,
  update_id uuid,
  object_name text
)
returns table (
  can_read boolean,
  project_rows integer,
  task_rows integer,
  message_rows integer,
  milestone_rows integer,
  update_rows integer,
  file_rows integer,
  err text,
  file_err text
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
  select count(*)::integer into message_rows
  from public.project_messages
  where project_messages.id = visibility.message_id;
  select count(*)::integer into milestone_rows
  from public.project_milestones
  where project_milestones.id = visibility.milestone_id;
  select count(*)::integer into update_rows
  from public.project_updates
  where project_updates.id = visibility.update_id;

  err := null;
  file_err := null;
  begin
    if object_name is null or btrim(object_name) = '' then
      file_rows := 0;
    else
      select count(*)::integer into file_rows
      from storage.objects
      where bucket_id = 'project-files'
        and name = object_name
        and metadata is not null;
    end if;
  exception
    when others then
      file_rows := null;
      file_err := sqlerrm;
  end;

  perform pg_temp.restore_postgres();
  return next;
exception
  when others then
    perform pg_temp.restore_postgres();
    can_read := null;
    project_rows := null;
    task_rows := null;
    message_rows := null;
    milestone_rows := null;
    update_rows := null;
    file_rows := null;
    err := sqlerrm;
    file_err := null;
    return next;
end;
$function$;

do $fixtures$
declare
  ids pg_temp.revoke_ids%rowtype;
  marker text := 'revoke-runtime-' || left(gen_random_uuid()::text, 8);
begin
  perform pg_temp.restore_postgres();
  if current_user is distinct from 'postgres' or auth.uid() is not null then
    raise exception 'Fixture setup must run as postgres with no user id. current_user=%, auth.uid()=%', current_user, auth.uid();
  end if;
  perform set_config('search_path', 'pg_temp, public', true);

  if to_regclass('pg_temp.revoke_ids') is null
    or to_regclass('pg_temp.revoke_results') is null
  then
    raise exception 'The pg_temp fixture tables are not visible. Run this whole script as one execution, from begin through rollback.';
  end if;

  ids.admin_id := gen_random_uuid();
  ids.inactive_admin_id := gen_random_uuid();
  ids.client_id := gen_random_uuid();
  ids.developer_full := gen_random_uuid();
  ids.developer_other := gen_random_uuid();
  ids.developer_partial := gen_random_uuid();
  ids.employer_id := gen_random_uuid();
  ids.storage_error := '';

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
    'synthetic-revoke-runtime-not-a-credential',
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
      (ids.client_id, 'client'),
      (ids.developer_full, 'developer-full'),
      (ids.developer_other, 'developer-other'),
      (ids.developer_partial, 'developer-partial'),
      (ids.employer_id, 'employer')
  ) as person(id, label);

  insert into public.profiles (id, email, full_name, role, status)
  select
    users.id,
    users.email,
    'Revoke runtime ' || users.email,
    case users.id
      when ids.admin_id then 'admin'
      when ids.inactive_admin_id then 'admin'
      when ids.developer_full then 'developer'
      when ids.developer_other then 'developer'
      when ids.developer_partial then 'developer'
      else 'client'
    end,
    case when users.id = ids.inactive_admin_id then 'inactive' else 'active' end
  from auth.users as users
  where users.id in (
    ids.admin_id,
    ids.inactive_admin_id,
    ids.client_id,
    ids.developer_full,
    ids.developer_other,
    ids.developer_partial,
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
    (ids.client_id, marker || ' client'),
    (ids.employer_id, marker || ' future employer');

  insert into public.employees (user_id, employee_code)
  values
    (ids.developer_full, 'RVF-' || left(replace(ids.developer_full::text, '-', ''), 8)),
    (ids.developer_other, 'RVO-' || left(replace(ids.developer_other::text, '-', ''), 8)),
    (ids.developer_partial, 'RVP-' || left(replace(ids.developer_partial::text, '-', ''), 8));

  insert into public.leads (name, status)
  values (marker || ' lead', 'new')
  returning leads.id into ids.lead_id;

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
    (ids.lead_id, marker || ' dev', 1, 'pending', ids.client_id, ids.employer_id, ids.developer_full),
    (ids.lead_id, marker || ' client', 1, 'pending', ids.client_id, ids.employer_id, ids.client_id),
    (ids.lead_id, marker || ' partial', 1, 'pending', ids.client_id, ids.employer_id, ids.developer_partial),
    (ids.lead_id, marker || ' other', 1, 'pending', ids.client_id, ids.employer_id, ids.developer_full),
    (ids.lead_id, marker || ' employer', 1, 'pending', ids.client_id, ids.employer_id, ids.developer_other),
    (ids.lead_id, marker || ' reject', 1, 'pending', ids.client_id, ids.employer_id, ids.developer_full);

  select project_row.id into ids.project_dev
  from public.projects as project_row
  where project_row.name = marker || ' dev';
  select project_row.id into ids.project_client
  from public.projects as project_row
  where project_row.name = marker || ' client';
  select project_row.id into ids.project_partial
  from public.projects as project_row
  where project_row.name = marker || ' partial';
  select project_row.id into ids.project_other
  from public.projects as project_row
  where project_row.name = marker || ' other';
  select project_row.id into ids.project_employer
  from public.projects as project_row
  where project_row.name = marker || ' employer';
  select project_row.id into ids.project_reject
  from public.projects as project_row
  where project_row.name = marker || ' reject';

  insert into public.access_grants (user_id, resource, record_id)
  values
    (ids.developer_full, 'projects', ids.project_dev::text),
    (ids.developer_other, 'projects', ids.project_dev::text),
    (ids.client_id, 'projects', ids.project_client::text),
    (ids.developer_partial, 'projects', ids.project_partial::text),
    (ids.developer_full, 'projects', ids.project_other::text),
    (ids.employer_id, 'projects', ids.project_employer::text),
    (ids.developer_full, 'projects', ids.project_reject::text);

  delete from public.clients
  where clients.user_id = ids.employer_id;

  update public.profiles
  set role = 'employer'
  where profiles.id = ids.employer_id;

  insert into public.employers (user_id, company_name)
  values (ids.employer_id, marker || ' employer');

  insert into public.project_assignments (project_id, user_id)
  values
    (ids.project_dev, ids.developer_full),
    (ids.project_dev, ids.developer_other),
    (ids.project_client, ids.client_id),
    (ids.project_client, ids.developer_other),
    (ids.project_partial, ids.developer_partial),
    (ids.project_other, ids.developer_full),
    (ids.project_employer, ids.developer_other),
    (ids.project_reject, ids.developer_full);

  insert into public.tasks (title, project_id, assignee_user_id)
  values (marker || ' full task', ids.project_dev, ids.developer_full)
  returning tasks.id into ids.task_full;
  insert into public.tasks (title, project_id, assignee_user_id)
  values (marker || ' other task', ids.project_dev, ids.developer_other)
  returning tasks.id into ids.task_other;
  insert into public.tasks (title, project_id, assignee_user_id)
  values (marker || ' client task', ids.project_client, ids.client_id)
  returning tasks.id into ids.task_client;
  insert into public.tasks (title, project_id, assignee_user_id)
  values (marker || ' partial task', ids.project_partial, ids.developer_partial)
  returning tasks.id into ids.task_partial;
  insert into public.tasks (title, project_id, assignee_user_id)
  values (marker || ' other project task', ids.project_other, ids.developer_full)
  returning tasks.id into ids.task_other_project;

  insert into public.project_messages (project_ref, project_id, author_id, body)
  values (ids.project_dev::text, ids.project_dev, ids.admin_id, 'Revoke runtime message')
  returning project_messages.id into ids.message_id;

  insert into public.project_milestones (project_ref, project_id, title, status)
  values (ids.project_dev::text, ids.project_dev, 'Revoke runtime milestone', 'pending')
  returning project_milestones.id into ids.milestone_id;

  insert into public.project_updates (project_ref, project_id, author_id, body)
  values (ids.project_dev::text, ids.project_dev, ids.admin_id, 'Revoke runtime update')
  returning project_updates.id into ids.update_id;

  ids.file_name := ids.project_dev::text || '/' || ids.developer_full::text || '/revoke-runtime.txt';
  begin
    insert into storage.objects (bucket_id, name, owner_id, metadata)
    values (
      'project-files',
      ids.file_name,
      ids.developer_full::text,
      '{"size": 4, "mimetype": "text/plain"}'::jsonb
    );
  exception
    when others then
      ids.file_name := '';
      ids.storage_error := sqlerrm;
  end;

  insert into pg_temp.revoke_ids
  select (ids).*;
end
$fixtures$;

do $tests$
declare
  ids pg_temp.revoke_ids%rowtype;
  err text;
  seen record;
  before_seen record;
  project_row record;
  grant_exists boolean;
  assignment_exists boolean;
  task_assignee uuid;
  profile_exists boolean;
  account_exists boolean;
  employee_exists boolean;
begin
  perform pg_temp.restore_postgres();
  perform set_config('search_path', 'pg_temp, public', true);

  select * into ids from pg_temp.revoke_ids;
  if not found then
    raise exception 'The fixture row was not written to pg_temp.revoke_ids.';
  end if;

  select * into before_seen
  from pg_temp.visibility(
    ids.developer_full,
    ids.project_dev,
    ids.task_full,
    ids.message_id,
    ids.milestone_id,
    ids.update_id,
    nullif(ids.file_name, '')
  );
  perform pg_temp.restore_postgres();

  err := pg_temp.call_revoke(ids.admin_id, ids.project_dev, ids.developer_full, true);
  perform pg_temp.restore_postgres();
  select projects.client_user_id, projects.developer_user_id, projects.employer_user_id
    into project_row
  from public.projects
  where projects.id = ids.project_dev;
  select tasks.assignee_user_id into task_assignee
  from public.tasks
  where tasks.id = ids.task_full;
  if err is null
    and project_row.developer_user_id is null
    and project_row.client_user_id = ids.client_id
    and project_row.employer_user_id = ids.employer_id
    and task_assignee is null
    and not exists (
      select 1 from public.access_grants
      where user_id = ids.developer_full
        and resource = 'projects'
        and btrim(record_id) = ids.project_dev::text
    )
    and not exists (
      select 1 from public.project_assignments
      where project_id = ids.project_dev
        and user_id = ids.developer_full
    )
  then
    insert into pg_temp.revoke_results values (
      1, '1 full developer revocation', 'PASS',
      'Grant, membership, developer_user_id, and that developer''s task on the target project were removed. Client and employer stayed.'
    );
  else
    insert into pg_temp.revoke_results values (
      1, '1 full developer revocation', 'FAIL',
      coalesce(err, 'Full developer revocation left a grant, membership, developer column, or task assignee.')
    );
  end if;

  err := pg_temp.call_revoke(ids.admin_id, ids.project_client, ids.client_id, true);
  perform pg_temp.restore_postgres();
  select projects.client_user_id, projects.developer_user_id, projects.employer_user_id
    into project_row
  from public.projects
  where projects.id = ids.project_client;
  select tasks.assignee_user_id into task_assignee
  from public.tasks
  where tasks.id = ids.task_client;
  if err is null
    and project_row.client_user_id is null
    and project_row.developer_user_id is null
    and project_row.employer_user_id = ids.employer_id
    and task_assignee is null
    and not exists (
      select 1 from public.access_grants
      where user_id = ids.client_id
        and resource = 'projects'
        and btrim(record_id) = ids.project_client::text
    )
    and not exists (
      select 1 from public.project_assignments
      where project_id = ids.project_client
        and user_id = ids.client_id
    )
    and exists (
      select 1 from public.project_assignments
      where project_id = ids.project_client
        and user_id = ids.developer_other
    )
  then
    insert into pg_temp.revoke_results values (
      2, '2 full client revocation', 'PASS',
      'Client grant, client column, conflicting developer column, membership, and client task were removed. Employer and the other developer stayed.'
    );
  else
    insert into pg_temp.revoke_results values (
      2, '2 full client revocation', 'FAIL',
      coalesce(err, 'Client revocation left a client path, conflicting developer column, membership, or task.')
    );
  end if;

  err := pg_temp.call_revoke(ids.admin_id, ids.project_partial, ids.developer_partial, false);
  perform pg_temp.restore_postgres();
  select projects.developer_user_id, projects.employer_user_id
    into project_row
  from public.projects
  where projects.id = ids.project_partial;
  select tasks.assignee_user_id into task_assignee
  from public.tasks
  where tasks.id = ids.task_partial;
  if err is null
    and project_row.developer_user_id is null
    and project_row.employer_user_id = ids.employer_id
    and task_assignee = ids.developer_partial
    and not exists (
      select 1 from public.access_grants
      where user_id = ids.developer_partial
        and resource = 'projects'
        and btrim(record_id) = ids.project_partial::text
    )
    and exists (
      select 1 from public.project_assignments
      where project_id = ids.project_partial
        and user_id = ids.developer_partial
    )
  then
    insert into pg_temp.revoke_results values (
      3, '3 partial developer revocation', 'PASS',
      'The grant and matching developer_user_id were cleared. Membership and the task assignee stayed, and the employer stayed.'
    );
  else
    insert into pg_temp.revoke_results values (
      3, '3 partial developer revocation', 'FAIL',
      coalesce(err, 'Partial revocation changed membership or the task, or left the grant in place.')
    );
  end if;

  select tasks.assignee_user_id into task_assignee
  from public.tasks
  where tasks.id = ids.task_other;
  if exists (
      select 1 from public.project_assignments
      where project_id = ids.project_dev
        and user_id = ids.developer_other
    )
    and task_assignee = ids.developer_other
    and exists (
      select 1 from public.access_grants
      where user_id = ids.developer_other
        and resource = 'projects'
        and btrim(record_id) = ids.project_dev::text
    )
  then
    insert into pg_temp.revoke_results values (
      4, '4 unrelated developer preserved', 'PASS',
      'The other developer''s grant, assignment, and task on the revoked project stayed.'
    );
  else
    insert into pg_temp.revoke_results values (
      4, '4 unrelated developer preserved', 'FAIL',
      'Full revocation changed the unrelated developer''s grant, assignment, or task.'
    );
  end if;

  select projects.developer_user_id, projects.employer_user_id, projects.client_user_id
    into project_row
  from public.projects
  where projects.id = ids.project_other;
  select tasks.assignee_user_id into task_assignee
  from public.tasks
  where tasks.id = ids.task_other_project;
  select * into seen
  from pg_temp.visibility(ids.developer_full, ids.project_other, ids.task_other_project, null, null, null, null);
  perform pg_temp.restore_postgres();
  if project_row.developer_user_id = ids.developer_full
    and project_row.client_user_id = ids.client_id
    and project_row.employer_user_id = ids.employer_id
    and task_assignee = ids.developer_full
    and seen.err is null
    and seen.can_read
    and seen.project_rows = 1
    and seen.task_rows = 1
    and exists (
      select 1 from public.project_assignments
      where project_id = ids.project_other
        and user_id = ids.developer_full
    )
  then
    insert into pg_temp.revoke_results values (
      5, '5 unrelated project preserved', 'PASS',
      'The removed developer still has the other project, its task, and can_read_record access there.'
    );
  else
    insert into pg_temp.revoke_results values (
      5, '5 unrelated project preserved', 'FAIL',
      coalesce(seen.err, 'Revocation changed the developer''s other project or hid it from that developer.')
    );
  end if;

  if exists (
      select 1 from public.projects
      where id = ids.project_dev
        and employer_user_id = ids.employer_id
    )
    and exists (
      select 1 from public.projects
      where id = ids.project_client
        and employer_user_id = ids.employer_id
    )
  then
    insert into pg_temp.revoke_results values (
      6, '6 employer association preserved', 'PASS',
      'employer_user_id stayed on the developer and client revocation projects.'
    );
  else
    insert into pg_temp.revoke_results values (
      6, '6 employer association preserved', 'FAIL',
      'A client or developer revocation changed employer_user_id.'
    );
  end if;

  err := pg_temp.call_revoke(ids.admin_id, ids.project_employer, ids.employer_id, false);
  perform pg_temp.restore_postgres();
  select projects.employer_user_id, projects.developer_user_id, projects.client_user_id
    into project_row
  from public.projects
  where projects.id = ids.project_employer;
  if err is null
    and project_row.employer_user_id = ids.employer_id
    and project_row.client_user_id = ids.client_id
    and project_row.developer_user_id = ids.developer_other
    and not exists (
      select 1 from public.access_grants
      where user_id = ids.employer_id
        and resource = 'projects'
        and btrim(record_id) = ids.project_employer::text
    )
    and exists (
      select 1 from public.project_assignments
      where project_id = ids.project_employer
        and user_id = ids.developer_other
    )
  then
    insert into pg_temp.revoke_results values (
      7, '7 employer grant removal', 'PASS',
      'The employer grant was removed. employer_user_id and the unrelated developer stayed.'
    );
  else
    insert into pg_temp.revoke_results values (
      7, '7 employer grant removal', 'FAIL',
      coalesce(err, 'Employer grant removal changed the employer association or another developer.')
    );
  end if;

  err := pg_temp.call_revoke(ids.admin_id, ids.project_dev, ids.developer_full, true);
  perform pg_temp.restore_postgres();
  select tasks.assignee_user_id into task_assignee
  from public.tasks
  where tasks.id = ids.task_other;
  if err is null
    and task_assignee = ids.developer_other
    and exists (
      select 1 from public.project_assignments
      where project_id = ids.project_dev
        and user_id = ids.developer_other
    )
    and exists (
      select 1 from public.projects
      where id = ids.project_other
        and developer_user_id = ids.developer_full
        and employer_user_id = ids.employer_id
    )
  then
    insert into pg_temp.revoke_results values (
      8, '8 repeated revocation', 'PASS',
      'A second full revocation succeeded and left the unrelated developer and the other project in place.'
    );
  else
    insert into pg_temp.revoke_results values (
      8, '8 repeated revocation', 'FAIL',
      coalesce(err, 'Repeating revocation changed an unrelated developer or project.')
    );
  end if;

  err := pg_temp.call_revoke_unsigned(ids.project_reject, ids.developer_full, true);
  perform pg_temp.restore_postgres();
  select projects.client_user_id, projects.developer_user_id, projects.employer_user_id
    into project_row
  from public.projects
  where projects.id = ids.project_reject;
  if err is not null
    and position('Sign in before revoking' in err) > 0
    and project_row.client_user_id = ids.client_id
    and project_row.developer_user_id = ids.developer_full
    and project_row.employer_user_id = ids.employer_id
  then
    insert into pg_temp.revoke_results values (
      9, '9 unsigned request rejected', 'PASS',
      'Authenticated role without a user id was rejected and the project row stayed.'
    );
  else
    insert into pg_temp.revoke_results values (
      9, '9 unsigned request rejected', 'FAIL',
      coalesce(err, 'Unsigned request was accepted or changed the project.')
    );
  end if;

  err := pg_temp.call_revoke(ids.client_id, ids.project_reject, ids.developer_full, true);
  perform pg_temp.restore_postgres();
  grant_exists := exists (
    select 1 from public.access_grants
    where user_id = ids.developer_full
      and resource = 'projects'
      and btrim(record_id) = ids.project_reject::text
  );
  if err is not null
    and position('active admin is required' in err) > 0
    and grant_exists
  then
    insert into pg_temp.revoke_results values (
      10, '10 active client rejected', 'PASS',
      'An active client was rejected and the target grant stayed.'
    );
  else
    insert into pg_temp.revoke_results values (
      10, '10 active client rejected', 'FAIL',
      coalesce(err, 'Client call was accepted or removed the grant.')
    );
  end if;

  err := pg_temp.call_revoke(ids.developer_other, ids.project_reject, ids.developer_full, true);
  perform pg_temp.restore_postgres();
  assignment_exists := exists (
    select 1 from public.project_assignments
    where project_id = ids.project_reject
      and user_id = ids.developer_full
  );
  if err is not null
    and position('active admin is required' in err) > 0
    and assignment_exists
  then
    insert into pg_temp.revoke_results values (
      11, '11 active developer rejected', 'PASS',
      'An active developer was rejected and the target membership stayed.'
    );
  else
    insert into pg_temp.revoke_results values (
      11, '11 active developer rejected', 'FAIL',
      coalesce(err, 'Developer call was accepted or removed membership.')
    );
  end if;

  err := pg_temp.call_revoke(ids.inactive_admin_id, ids.project_reject, ids.developer_full, true);
  perform pg_temp.restore_postgres();
  select projects.developer_user_id, projects.employer_user_id
    into project_row
  from public.projects
  where projects.id = ids.project_reject;
  if err is not null
    and position('active admin is required' in err) > 0
    and project_row.developer_user_id = ids.developer_full
    and project_row.employer_user_id = ids.employer_id
  then
    insert into pg_temp.revoke_results values (
      12, '12 inactive administrator rejected', 'PASS',
      'An inactive administrator was rejected and the developer and employer columns stayed.'
    );
  else
    insert into pg_temp.revoke_results values (
      12, '12 inactive administrator rejected', 'FAIL',
      coalesce(err, 'Inactive administrator call was accepted or changed the project.')
    );
  end if;

  select * into seen
  from pg_temp.visibility(ids.developer_full, ids.project_dev, ids.task_full, null, null, null, null);
  perform pg_temp.restore_postgres();
  if before_seen.err is not null or before_seen.can_read is not true or before_seen.project_rows <> 1 then
    insert into pg_temp.revoke_results values (
      13, '13 revoked developer project read', 'FAIL',
      coalesce(before_seen.err, 'The developer could not read the project before revocation, so the after check is not meaningful.')
    );
  elsif seen.err is null and seen.can_read is false and seen.project_rows = 0 then
    insert into pg_temp.revoke_results values (
      13, '13 revoked developer project read', 'PASS',
      'After full revocation, can_read_record is false and the project SELECT returns no row.'
    );
  else
    insert into pg_temp.revoke_results values (
      13, '13 revoked developer project read', 'FAIL',
      coalesce(seen.err, 'The revoked developer can still read the project through can_read_record or RLS.')
    );
  end if;

  select * into seen
  from pg_temp.visibility(ids.developer_full, ids.project_dev, ids.task_full, null, null, null, null);
  perform pg_temp.restore_postgres();
  if before_seen.err is not null or before_seen.task_rows <> 1 then
    insert into pg_temp.revoke_results values (
      14, '14 revoked developer task read', 'FAIL',
      coalesce(before_seen.err, 'The assigned task was not visible before revocation, so the after check is not meaningful.')
    );
  elsif seen.err is null and seen.task_rows = 0 then
    insert into pg_temp.revoke_results values (
      14, '14 revoked developer task read', 'PASS',
      'The previously assigned task is not visible through tasks_select after revocation.'
    );
  else
    insert into pg_temp.revoke_results values (
      14, '14 revoked developer task read', 'FAIL',
      coalesce(seen.err, 'The revoked developer can still read the previously assigned task.')
    );
  end if;

  select * into seen
  from pg_temp.visibility(
    ids.developer_full,
    ids.project_dev,
    null,
    ids.message_id,
    ids.milestone_id,
    ids.update_id,
    nullif(ids.file_name, '')
  );
  perform pg_temp.restore_postgres();
  if ids.storage_error <> '' then
    insert into pg_temp.revoke_results values (
      15, '15 messages milestones updates files', 'FAIL',
      'File metadata could not be inserted, so file visibility was not passed: ' || ids.storage_error
    );
  elsif before_seen.err is not null
    or before_seen.file_err is not null
    or before_seen.message_rows <> 1
    or before_seen.milestone_rows <> 1
    or before_seen.update_rows <> 1
    or before_seen.file_rows <> 1
  then
    insert into pg_temp.revoke_results values (
      15, '15 messages milestones updates files', 'FAIL',
      coalesce(before_seen.file_err, before_seen.err, 'A message, milestone, update, or file row was not visible before revocation. Missing before-counts: message '
        || coalesce(before_seen.message_rows::text, 'null')
        || ', milestone ' || coalesce(before_seen.milestone_rows::text, 'null')
        || ', update ' || coalesce(before_seen.update_rows::text, 'null')
        || ', file ' || coalesce(before_seen.file_rows::text, 'null') || '.')
    );
  elsif seen.err is null
    and seen.file_err is null
    and seen.message_rows = 0
    and seen.milestone_rows = 0
    and seen.update_rows = 0
    and seen.file_rows = 0
  then
    insert into pg_temp.revoke_results values (
      15, '15 messages milestones updates files', 'PASS',
      'The revoked developer can no longer read the project message, milestone, update, or file metadata.'
    );
  else
    insert into pg_temp.revoke_results values (
      15, '15 messages milestones updates files', 'FAIL',
      coalesce(seen.file_err, seen.err, 'A related row is still visible. Counts: message '
        || coalesce(seen.message_rows::text, 'null')
        || ', milestone ' || coalesce(seen.milestone_rows::text, 'null')
        || ', update ' || coalesce(seen.update_rows::text, 'null')
        || ', file ' || coalesce(seen.file_rows::text, 'null') || '.')
    );
  end if;

  profile_exists := exists (
    select 1 from public.profiles
    where id = ids.developer_full
      and role = 'developer'
      and status = 'active'
  );
  account_exists := exists (
    select 1 from auth.users
    where id = ids.developer_full
      and email_confirmed_at is not null
  );
  employee_exists := exists (
    select 1 from public.employees
    where user_id = ids.developer_full
  );
  if profile_exists
    and account_exists
    and employee_exists
    and exists (
      select 1 from public.profiles
      where id = ids.client_id
        and role = 'client'
        and status = 'active'
    )
    and exists (
      select 1 from auth.users
      where id = ids.client_id
        and email_confirmed_at is not null
    )
    and exists (
      select 1 from public.clients
      where user_id = ids.client_id
    )
  then
    insert into pg_temp.revoke_results values (
      16, '16 profile and account preserved', 'PASS',
      'The revoked developer and client still have their Auth users, active profiles, and role records.'
    );
  else
    insert into pg_temp.revoke_results values (
      16, '16 profile and account preserved', 'FAIL',
      'Revocation removed or changed a developer or client profile, Auth user, employee row, or client row.'
    );
  end if;

  if exists (select 1 from pg_temp.revoke_results where result = 'FAIL') then
    raise notice 'ONE OR MORE TESTS FAILED. The next statement rolls every fixture back.';
  else
    raise notice 'ALL TESTS PASSED. The next statement rolls every fixture back.';
  end if;
end
$tests$;

select sort, result, test_id, detail
from pg_temp.revoke_results
order by sort;

rollback;
