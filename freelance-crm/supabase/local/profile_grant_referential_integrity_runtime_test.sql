-- Runtime tests for public.access_grants profile referential integrity.
-- Run this whole script once, as postgres, on freelance_crm_concurrency_test.
-- It has no COMMIT. The last statement is ROLLBACK.
-- Fixture writes run as postgres with cleared JWT claims.
-- Disposable fixture audit rows are removed before privileged profile deletion
-- so Phase 11 lifecycle recording does not block the referential-integrity checks.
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

  if to_regclass('public.access_grants') is null
    or to_regclass('public.profiles') is null
    or to_regclass('auth.users') is null
    or to_regclass('public.projects') is null
    or to_regclass('public.notifications') is null
    or to_regclass('public.account_lifecycle_audit') is null
  then
    raise exception 'A required table is missing.';
  end if;

  if to_regprocedure('public.can_read_record(text,text)') is null
    or to_regprocedure('public.reassign_project_client_expected(text,uuid,uuid)') is null
  then
    raise exception 'A required function is missing.';
  end if;

  if not exists (
    select 1
    from pg_catalog.pg_constraint as con
    where con.conname = 'access_grants_profile_user_id_fkey'
      and con.conrelid = 'public.access_grants'::regclass
  ) then
    raise exception 'access_grants_profile_user_id_fkey is not installed.';
  end if;
end
$precheck$;

create temp table pg_temp.profile_grant_ids (
  admin_id uuid,
  client_self uuid,
  client_delete uuid,
  client_other uuid,
  developer_other uuid,
  developer_delete uuid,
  employer_delete uuid,
  employer_other uuid,
  legacy_id uuid,
  restricted_id uuid,
  auth_new_id uuid,
  missing_profile_id uuid,
  nonexistent_id uuid,
  lead_id integer,
  project_main integer,
  project_second integer,
  project_unrelated integer,
  project_auth integer,
  project_restricted integer,
  task_main uuid,
  task_unrelated uuid
);

create temp table pg_temp.profile_grant_results (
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
  insert into pg_temp.profile_grant_results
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

create or replace function pg_temp.try_dml(statement text)
returns table (err text, write_state text, affected integer)
language plpgsql
as $function$
begin
  begin
    execute statement;
    get diagnostics affected = row_count;
    err := null;
    write_state := null;
  exception
    when others then
      err := sqlerrm;
      write_state := SQLSTATE;
      affected := 0;
  end;
  return next;
end;
$function$;

create or replace function pg_temp.trigger_enabled(trigger_name text)
returns boolean
language sql
as $function$
  select exists (
    select 1
    from pg_catalog.pg_trigger as trigger_row
    where trigger_row.tgrelid = 'public.access_grants'::regclass
      and trigger_row.tgname = trigger_name
      and not trigger_row.tgisinternal
      and trigger_row.tgenabled <> 'D'
  );
$function$;

do $fixtures$
declare
  ids pg_temp.profile_grant_ids%rowtype;
  marker text := 'profile-grant-' || left(gen_random_uuid()::text, 8);
begin
  perform pg_temp.restore_postgres();
  if current_user is distinct from 'postgres' or auth.uid() is not null then
    raise exception 'Fixture setup must run as postgres with no user id. current_user=%, auth.uid()=%', current_user, auth.uid();
  end if;
  perform set_config('search_path', 'pg_temp, public', true);

  ids.admin_id := gen_random_uuid();
  ids.client_self := gen_random_uuid();
  ids.client_delete := gen_random_uuid();
  ids.client_other := gen_random_uuid();
  ids.developer_other := gen_random_uuid();
  ids.developer_delete := gen_random_uuid();
  ids.employer_delete := gen_random_uuid();
  ids.employer_other := gen_random_uuid();
  ids.legacy_id := gen_random_uuid();
  ids.restricted_id := gen_random_uuid();
  ids.auth_new_id := gen_random_uuid();
  ids.missing_profile_id := gen_random_uuid();
  ids.nonexistent_id := gen_random_uuid();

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
    'synthetic-profile-grant-not-a-credential',
    timezone('utc', now()),
    '{"provider":"email","providers":["email"]}'::jsonb,
    '{}'::jsonb,
    timezone('utc', now()),
    timezone('utc', now()),
    '', '', '', ''
  from (
    values
      (ids.admin_id, 'admin'),
      (ids.client_self, 'client-self'),
      (ids.client_delete, 'client-delete'),
      (ids.client_other, 'client-other'),
      (ids.developer_other, 'developer-other'),
      (ids.developer_delete, 'developer-delete'),
      (ids.employer_delete, 'employer-delete'),
      (ids.employer_other, 'employer-other'),
      (ids.legacy_id, 'legacy'),
      (ids.restricted_id, 'restricted')
  ) as person(id, label);

  insert into public.profiles (id, email, full_name, role, status)
  select
    users.id,
    users.email,
    'Profile grant ' || users.email,
    case users.id
      when ids.admin_id then 'admin'
      when ids.developer_other then 'developer'
      when ids.developer_delete then 'developer'
      when ids.employer_delete then 'employer'
      when ids.employer_other then 'employer'
      else 'client'
    end,
    'active'
  from auth.users as users
  where users.email like marker || '-%@example.invalid'
  on conflict (id) do update
  set email = excluded.email, full_name = excluded.full_name, role = excluded.role, status = excluded.status;

  insert into public.clients (user_id, company_name)
  values
    (ids.client_self, marker || ' self'),
    (ids.client_delete, marker || ' delete'),
    (ids.client_other, marker || ' other'),
    (ids.legacy_id, marker || ' legacy'),
    (ids.restricted_id, marker || ' restricted');

  insert into public.employees (user_id, employee_code)
  values
    (ids.developer_other, 'PGD-' || left(replace(ids.developer_other::text, '-', ''), 8)),
    (ids.developer_delete, 'PGX-' || left(replace(ids.developer_delete::text, '-', ''), 8));

  insert into public.employers (user_id, company_name)
  values
    (ids.employer_delete, marker || ' employer-delete'),
    (ids.employer_other, marker || ' employer-other');

  insert into public.leads (name, status, client_user_id, converted_at)
  values (marker || ' lead', 'won', ids.client_delete, timezone('utc', now()))
  returning leads.id into ids.lead_id;

  insert into public.projects (lead_id, name, budget, status, client_user_id, employer_user_id, developer_user_id)
  values
    (ids.lead_id, marker || ' main', 1, 'pending', ids.client_delete, ids.employer_delete, ids.developer_delete),
    (ids.lead_id, marker || ' second', 1, 'pending', ids.client_delete, ids.employer_delete, ids.developer_delete),
    (ids.lead_id, marker || ' unrelated', 1, 'pending', ids.client_other, ids.employer_other, ids.developer_other),
    (ids.lead_id, marker || ' auth', 1, 'pending', ids.client_other, ids.employer_other, ids.developer_other),
    (ids.lead_id, marker || ' restricted', 1, 'pending', ids.restricted_id, ids.employer_other, ids.developer_other);

  select id into ids.project_main from public.projects where name = marker || ' main';
  select id into ids.project_second from public.projects where name = marker || ' second';
  select id into ids.project_unrelated from public.projects where name = marker || ' unrelated';
  select id into ids.project_auth from public.projects where name = marker || ' auth';
  select id into ids.project_restricted from public.projects where name = marker || ' restricted';

  insert into public.access_grants (user_id, resource, record_id)
  values
    (ids.client_delete, 'projects', ids.project_main::text),
    (ids.client_delete, 'projects', ids.project_second::text),
    (ids.developer_delete, 'projects', ids.project_main::text),
    (ids.developer_delete, 'projects', ids.project_second::text),
    (ids.client_other, 'projects', ids.project_unrelated::text),
    (ids.developer_other, 'projects', ids.project_unrelated::text),
    (ids.client_other, 'projects', ids.project_auth::text),
    (ids.developer_other, 'projects', ids.project_auth::text),
    (ids.restricted_id, 'projects', ids.project_restricted::text),
    (ids.developer_other, 'projects', ids.project_restricted::text),
    (ids.client_self, 'projects', ids.project_unrelated::text);

  insert into public.project_assignments (project_id, user_id)
  values
    (ids.project_main, ids.client_delete),
    (ids.project_main, ids.developer_delete),
    (ids.project_second, ids.client_delete),
    (ids.project_second, ids.developer_delete),
    (ids.project_unrelated, ids.client_other),
    (ids.project_unrelated, ids.developer_other),
    (ids.project_unrelated, ids.client_self),
    (ids.project_auth, ids.client_other),
    (ids.project_auth, ids.developer_other),
    (ids.project_restricted, ids.restricted_id),
    (ids.project_restricted, ids.developer_other);

  insert into public.tasks (title, project_id, assignee_user_id, status)
  values (marker || ' main task', ids.project_main, ids.developer_delete, 'todo')
  returning tasks.id into ids.task_main;

  insert into public.tasks (title, project_id, assignee_user_id, status)
  values (marker || ' unrelated task', ids.project_unrelated, ids.developer_other, 'todo')
  returning tasks.id into ids.task_unrelated;

  insert into pg_temp.profile_grant_ids
  select (ids).*;
end
$fixtures$;

do $tests$
declare
  ids pg_temp.profile_grant_ids%rowtype;
  marker text;
  fk record;
  auth_fk record;
  unique_ok boolean;
  try_row record;
  grant_count integer;
  other_grant_count integer;
  unrelated_grant_count integer;
  assignment_count integer;
  can_read boolean;
  project_rows integer;
  profile_count integer;
  auth_count integer;
  trigger_message constant text := 'Access grants are limited to projects for clients and developers.';
  recipient_enabled_before boolean;
  require_enabled_before boolean;
begin
  perform pg_temp.restore_postgres();
  perform set_config('search_path', 'pg_temp, public', true);

  select * into ids from pg_temp.profile_grant_ids;
  if not found then
    raise exception 'The fixture row was not written to pg_temp.profile_grant_ids.';
  end if;

  select name into marker from public.projects where id = ids.project_main;
  marker := split_part(marker, ' main', 1);

  select
    con.conname,
    con.convalidated,
    con.confdeltype,
    con.confupdtype,
    con.condeferrable,
    con.condeferred,
    (
      select att.attname
      from pg_catalog.pg_attribute as att
      where att.attrelid = con.conrelid
        and att.attnum = con.conkey[1]
    ) as referencing_column,
    (
      select att.attname
      from pg_catalog.pg_attribute as att
      where att.attrelid = con.confrelid
        and att.attnum = con.confkey[1]
    ) as referenced_column,
    con.confrelid,
    pg_catalog.cardinality(con.conkey) as referencing_count,
    pg_catalog.cardinality(con.confkey) as referenced_count
  into fk
  from pg_catalog.pg_constraint as con
  where con.conname = 'access_grants_profile_user_id_fkey'
    and con.conrelid = 'public.access_grants'::regclass
    and con.contype = 'f';

  perform pg_temp.record_result(
    1, '1 new profile foreign key exists',
    fk.conname is not distinct from 'access_grants_profile_user_id_fkey'
      and fk.confrelid = 'public.profiles'::regclass,
    'access_grants_profile_user_id_fkey exists and references public.profiles.',
    'The profile foreign key is missing or references the wrong table.'
  );

  perform pg_temp.record_result(
    2, '2 exact referencing and referenced columns',
    fk.referencing_count = 1
      and fk.referenced_count = 1
      and fk.referencing_column = 'user_id'
      and fk.referenced_column = 'id',
    'The profile foreign key uses access_grants.user_id and profiles.id.',
    'The profile foreign key columns are not user_id and id.'
  );

  perform pg_temp.record_result(
    3, '3 validated constraint',
    fk.convalidated is true,
    'The profile foreign key is validated.',
    'The profile foreign key is not validated.'
  );

  perform pg_temp.record_result(
    4, '4 ON DELETE CASCADE',
    fk.confdeltype = 'c',
    'The profile foreign key uses ON DELETE CASCADE.',
    'The profile foreign key delete action is not CASCADE.'
  );

  perform pg_temp.record_result(
    5, '5 ON UPDATE NO ACTION',
    fk.confupdtype = 'a',
    'The profile foreign key uses ON UPDATE NO ACTION.',
    'The profile foreign key update action is not NO ACTION.'
  );

  perform pg_temp.record_result(
    6, '6 non-deferrable behavior',
    fk.condeferrable is false and fk.condeferred is false,
    'The profile foreign key is not deferrable.',
    'The profile foreign key is deferrable or initially deferred.'
  );

  select
    con.convalidated,
    con.confdeltype,
    con.confupdtype,
    con.condeferrable,
    (
      select att.attname
      from pg_catalog.pg_attribute as att
      where att.attrelid = con.conrelid
        and att.attnum = con.conkey[1]
    ) as referencing_column,
    (
      select att.attname
      from pg_catalog.pg_attribute as att
      where att.attrelid = con.confrelid
        and att.attnum = con.confkey[1]
    ) as referenced_column
  into auth_fk
  from pg_catalog.pg_constraint as con
  where con.conrelid = 'public.access_grants'::regclass
    and con.contype = 'f'
    and con.confrelid = 'auth.users'::regclass
    and pg_catalog.cardinality(con.conkey) = 1;

  perform pg_temp.record_result(
    7, '7 original Auth-user foreign key remains',
    auth_fk.convalidated is true
      and auth_fk.confdeltype = 'c'
      and auth_fk.confupdtype = 'a'
      and auth_fk.condeferrable is false
      and auth_fk.referencing_column = 'user_id'
      and auth_fk.referenced_column = 'id',
    'The Auth-user foreign key remains validated with ON DELETE CASCADE.',
    'The Auth-user foreign key is missing or changed.'
  );

  select exists (
    select 1
    from pg_catalog.pg_constraint as con
    join pg_catalog.pg_index as index_row
      on index_row.indexrelid = con.conindid
    where con.conrelid = 'public.access_grants'::regclass
      and con.contype = 'u'
      and index_row.indisunique
      and index_row.indisvalid
      and index_row.indisready
      and index_row.indislive
      and index_row.indkey[0] = (
        select att.attnum
        from pg_catalog.pg_attribute as att
        where att.attrelid = 'public.access_grants'::regclass
          and att.attname = 'user_id'
          and not att.attisdropped
      )
  ) into unique_ok;

  perform pg_temp.record_result(
    8, '8 supporting unique index remains',
    unique_ok,
    'The unique index beginning with user_id remains valid.',
    'The supporting unique index is missing or invalid.'
  );

  perform pg_temp.record_result(
    9, '9 authenticated keeps SELECT and UPDATE, without table-level DELETE',
    has_table_privilege('authenticated', 'public.profiles', 'SELECT')
      and has_table_privilege('authenticated', 'public.profiles', 'UPDATE')
      and not has_table_privilege('authenticated', 'public.profiles', 'DELETE'),
    'authenticated retains SELECT and UPDATE on public.profiles and does not have DELETE.',
    'authenticated profile privileges are not the hardened SELECT and UPDATE set.'
  );

  perform pg_temp.record_result(
    10, '10 no DELETE or ALL RLS policy permits profile deletion',
    not exists (
      select 1
      from pg_policies
      where schemaname = 'public'
        and tablename = 'profiles'
        and cmd in ('DELETE', 'ALL')
    ),
    'public.profiles has no DELETE or ALL RLS policy.',
    'A DELETE or ALL RLS policy exists on public.profiles.'
  );

  perform pg_temp.as_role('authenticated', ids.client_self, 'authenticated');
  select * into try_row from pg_temp.try_dml(
    format('delete from public.profiles where id = %L', ids.client_self)
  );
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    11, '11 authenticated client cannot delete their own profile',
    exists (select 1 from public.profiles where id = ids.client_self)
      and (try_row.err is not null or try_row.affected = 0),
    'The client profile deletion affected zero rows or was rejected.',
    'The client deleted their own profile.'
  );

  perform pg_temp.as_role('authenticated', ids.developer_other, 'authenticated');
  select * into try_row from pg_temp.try_dml(
    format('delete from public.profiles where id = %L', ids.client_other)
  );
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    12, '12 authenticated developer cannot delete another profile',
    exists (select 1 from public.profiles where id = ids.client_other)
      and (try_row.err is not null or try_row.affected = 0),
    'The developer profile deletion affected zero rows or was rejected.',
    'The developer deleted another profile.'
  );

  perform pg_temp.as_role('authenticated', ids.admin_id, 'authenticated');
  select * into try_row from pg_temp.try_dml(
    format('delete from public.profiles where id = %L', ids.client_delete)
  );
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    13, '13 authenticated admin cannot directly delete a profile',
    exists (select 1 from public.profiles where id = ids.client_delete)
      and (try_row.err is not null or try_row.affected = 0),
    'The admin profile deletion affected zero rows or was rejected.',
    'The admin deleted a profile through current RLS.'
  );

  perform pg_temp.record_result(
    14, '14 unauthorized deletion affects zero rows or is rejected',
    (
      select count(*) from public.profiles
      where id in (ids.client_self, ids.client_other, ids.client_delete)
    ) = 3,
    'Unauthorized profile deletion left the target profiles in place.',
    'An unauthorized profile deletion removed a target profile.'
  );

  perform pg_temp.record_result(
    15, '15 target profiles and relationships remain intact',
    exists (select 1 from public.profiles where id = ids.client_self)
      and exists (select 1 from public.profiles where id = ids.client_other)
      and exists (select 1 from public.profiles where id = ids.client_delete)
      and exists (
        select 1 from public.access_grants
        where user_id = ids.client_delete
          and resource = 'projects'
          and record_id = ids.project_main::text
      )
      and exists (
        select 1 from public.projects
        where id = ids.project_main
          and client_user_id = ids.client_delete
          and developer_user_id = ids.developer_delete
          and employer_user_id = ids.employer_delete
      )
      and exists (
        select 1 from public.project_assignments
        where project_id = ids.project_main and user_id = ids.client_delete
      ),
    'Target profiles, grants, assignments, and project relationships remained intact.',
    'An unauthorized deletion changed a target profile or relationship.'
  );

  perform pg_temp.restore_postgres();
  if current_user is distinct from 'postgres' or auth.uid() is not null then
    raise exception 'Privileged profile deletion must run as postgres with no user id.';
  end if;

  delete from public.account_lifecycle_audit
  where target_user_id in (ids.client_delete, ids.developer_delete, ids.employer_delete)
     or actor_user_id in (ids.client_delete, ids.developer_delete, ids.employer_delete);
  delete from public.profiles where id = ids.client_delete;
  delete from public.profiles where id = ids.developer_delete;
  delete from public.profiles where id = ids.employer_delete;

  select count(*) into grant_count
  from public.access_grants
  where user_id = ids.client_delete;

  perform pg_temp.record_result(
    16, '16 profile-only deletion removes associated project grants',
    grant_count = 0
      and not exists (
        select 1 from public.access_grants
        where user_id = ids.developer_delete
      ),
    'Profile-only deletion removed the associated project grants.',
    'A project grant remained after profile-only deletion.'
  );

  perform pg_temp.record_result(
    17, '17 Auth user remains after profile-only deletion',
    exists (select 1 from auth.users where id = ids.client_delete)
      and exists (select 1 from auth.users where id = ids.developer_delete)
      and exists (select 1 from auth.users where id = ids.employer_delete)
      and not exists (select 1 from public.profiles where id = ids.client_delete)
      and not exists (select 1 from public.profiles where id = ids.developer_delete)
      and not exists (select 1 from public.profiles where id = ids.employer_delete),
    'The Auth users remained after profile-only deletion.',
    'An Auth user was removed or a deleted profile remained.'
  );

  perform pg_temp.record_result(
    18, '18 multiple grants belonging to the deleted profile are removed',
    not exists (
      select 1 from public.access_grants
      where user_id in (ids.client_delete, ids.developer_delete)
    ),
    'Every grant belonging to the deleted profiles was removed.',
    'A grant belonging to a deleted profile remained.'
  );

  select count(*) into other_grant_count
  from public.access_grants
  where user_id in (ids.client_other, ids.developer_other, ids.client_self, ids.restricted_id);

  perform pg_temp.record_result(
    19, '19 other users grants remain unchanged',
    other_grant_count = 7
      and exists (
        select 1 from public.access_grants
        where user_id = ids.client_other and record_id = ids.project_unrelated::text
      )
      and exists (
        select 1 from public.access_grants
        where user_id = ids.restricted_id and record_id = ids.project_restricted::text
      ),
    'Other users grants remained unchanged.',
    'Another user grant changed after profile-only deletion.'
  );

  select count(*) into unrelated_grant_count
  from public.access_grants
  where record_id = ids.project_unrelated::text;

  perform pg_temp.record_result(
    20, '20 grants on unrelated projects remain unchanged',
    unrelated_grant_count = 3
      and exists (
        select 1 from public.access_grants
        where user_id = ids.developer_other and record_id = ids.project_unrelated::text
      ),
    'Grants on the unrelated project remained unchanged.',
    'A grant on the unrelated project changed.'
  );

  perform pg_temp.record_result(
    21, '21 project client association becomes null',
    (
      select client_user_id from public.projects where id = ids.project_main
    ) is null
      and (
        select client_user_id from public.projects where id = ids.project_second
      ) is null,
    'The deleted client association became null.',
    'A deleted client association remained on a project.'
  );

  perform pg_temp.record_result(
    22, '22 project developer association becomes null',
    (
      select developer_user_id from public.projects where id = ids.project_main
    ) is null
      and (
        select developer_user_id from public.projects where id = ids.project_second
      ) is null,
    'The deleted developer association became null.',
    'A deleted developer association remained on a project.'
  );

  perform pg_temp.record_result(
    23, '23 project employer association becomes null',
    (
      select employer_user_id from public.projects where id = ids.project_main
    ) is null
      and (
        select employer_user_id from public.projects where id = ids.project_second
      ) is null,
    'The deleted employer association became null.',
    'A deleted employer association remained on a project.'
  );

  select count(*) into assignment_count
  from public.project_assignments
  where user_id in (ids.client_delete, ids.developer_delete);

  perform pg_temp.record_result(
    24, '24 project assignments cascade correctly',
    assignment_count = 0
      and exists (
        select 1 from public.project_assignments
        where project_id = ids.project_unrelated and user_id = ids.client_other
      ),
    'Assignments for the deleted profiles cascaded and unrelated assignments remained.',
    'A deleted profile assignment remained or an unrelated assignment changed.'
  );

  perform pg_temp.record_result(
    25, '25 task assignees become null',
    (
      select assignee_user_id from public.tasks where id = ids.task_main
    ) is null
      and (
        select assignee_user_id from public.tasks where id = ids.task_unrelated
      ) = ids.developer_other,
    'The deleted developer task assignee became null and the unrelated assignee remained.',
    'A task assignee was not cleared or an unrelated assignee changed.'
  );

  perform pg_temp.record_result(
    26, '26 client satellite rows cascade correctly',
    not exists (select 1 from public.clients where user_id = ids.client_delete)
      and exists (select 1 from public.clients where user_id = ids.client_other),
    'The deleted client satellite row cascaded and the unrelated client remained.',
    'The client satellite cascade was incorrect.'
  );

  perform pg_temp.record_result(
    27, '27 employee satellite rows cascade correctly',
    not exists (select 1 from public.employees where user_id = ids.developer_delete)
      and exists (select 1 from public.employees where user_id = ids.developer_other),
    'The deleted employee satellite row cascaded and the unrelated employee remained.',
    'The employee satellite cascade was incorrect.'
  );

  perform pg_temp.record_result(
    28, '28 employer satellite rows cascade correctly',
    not exists (select 1 from public.employers where user_id = ids.employer_delete)
      and exists (select 1 from public.employers where user_id = ids.employer_other),
    'The deleted employer satellite row cascaded and the unrelated employer remained.',
    'The employer satellite cascade was incorrect.'
  );

  perform pg_temp.record_result(
    29, '29 lead conversion links are cleared through the client relationship',
    (
      select client_user_id is null and converted_at is null
      from public.leads
      where id = ids.lead_id
    ),
    'The lead conversion link was cleared after the client satellite cascaded.',
    'The lead conversion link remained after client profile deletion.'
  );

  perform pg_temp.record_result(
    30, '30 unrelated projects tasks profiles and Auth users remain unchanged',
    exists (
      select 1 from public.projects
      where id = ids.project_unrelated
        and client_user_id = ids.client_other
        and developer_user_id = ids.developer_other
        and employer_user_id = ids.employer_other
    )
      and exists (
        select 1 from public.tasks
        where id = ids.task_unrelated
          and assignee_user_id = ids.developer_other
      )
      and exists (select 1 from public.profiles where id = ids.client_other)
      and exists (select 1 from public.profiles where id = ids.developer_other)
      and exists (select 1 from public.profiles where id = ids.admin_id)
      and exists (select 1 from auth.users where id = ids.client_other)
      and exists (select 1 from auth.users where id = ids.admin_id),
    'Unrelated projects, tasks, profiles, and Auth users remained unchanged.',
    'An unrelated project, task, profile, or Auth user changed.'
  );

  perform pg_temp.as_role('authenticated', ids.client_delete, 'authenticated');
  can_read := public.can_read_record('projects', ids.project_main::text);
  select count(*)::integer into project_rows
  from public.projects
  where id = ids.project_main;
  perform pg_temp.restore_postgres();

  perform pg_temp.record_result(
    31, '31 missing profile cannot read a project',
    can_read is false and project_rows = 0,
    'The missing profile could not read the previously granted project.',
    'The missing profile could still read the project.'
  );

  insert into public.profiles (id, email, full_name, role, status)
  values (
    ids.client_delete,
    marker || '-client-delete@example.invalid',
    'Profile grant recreated client',
    'client',
    'active'
  );

  perform pg_temp.record_result(
    32, '32 recreating the profile with the same Auth UUID does not restore historical grants',
    not exists (
      select 1 from public.access_grants where user_id = ids.client_delete
    ),
    'Recreating the profile did not restore historical grants.',
    'Historical grants reappeared after profile recreation.'
  );

  perform pg_temp.as_role('authenticated', ids.client_delete, 'authenticated');
  can_read := public.can_read_record('projects', ids.project_main::text);
  select count(*)::integer into project_rows
  from public.projects
  where id = ids.project_main;
  perform pg_temp.restore_postgres();

  perform pg_temp.record_result(
    33, '33 recreated active profile cannot read a previously granted project',
    can_read is false and project_rows = 0,
    'The recreated profile could not read the previously granted project.',
    'The recreated profile regained project access without a new relationship.'
  );

  insert into public.clients (user_id, company_name)
  values (ids.client_delete, marker || ' recreated');

  insert into public.access_grants (user_id, resource, record_id)
  values (ids.client_delete, 'projects', ids.project_main::text);

  perform pg_temp.as_role('authenticated', ids.client_delete, 'authenticated');
  can_read := public.can_read_record('projects', ids.project_main::text);
  select count(*)::integer into project_rows
  from public.projects
  where id = ids.project_main;
  perform pg_temp.restore_postgres();

  perform pg_temp.record_result(
    34, '34 newly authorized grant after recreation restores legitimate access',
    can_read is true and project_rows = 1,
    'A new legitimate grant restored project access after recreation.',
    'The new grant did not restore legitimate project access.'
  );

  insert into auth.users (
    instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
    raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
    confirmation_token, email_change, email_change_token_new, recovery_token
  )
  values (
    '00000000-0000-0000-0000-000000000000'::uuid,
    ids.auth_new_id,
    'authenticated',
    'authenticated',
    marker || '-auth-new@example.invalid',
    'synthetic-profile-grant-not-a-credential',
    timezone('utc', now()),
    '{"provider":"email","providers":["email"]}'::jsonb,
    '{}'::jsonb,
    timezone('utc', now()),
    timezone('utc', now()),
    '', '', '', ''
  );

  perform pg_temp.record_result(
    35, '35 Auth-user creation automatically creates its profile',
    exists (select 1 from public.profiles where id = ids.auth_new_id),
    'Auth-user creation created the matching profile.',
    'Auth-user creation did not create a profile.'
  );

  update public.profiles
  set role = 'client', status = 'active', full_name = 'Profile grant auth new'
  where id = ids.auth_new_id;

  insert into public.clients (user_id, company_name)
  values (ids.auth_new_id, marker || ' auth-new');

  insert into public.access_grants (user_id, resource, record_id)
  values (ids.auth_new_id, 'projects', ids.project_auth::text);

  perform pg_temp.record_result(
    36, '36 legitimate grant creation succeeds after profile creation',
    exists (
      select 1 from public.access_grants
      where user_id = ids.auth_new_id
        and resource = 'projects'
        and record_id = ids.project_auth::text
    ),
    'A legitimate grant was created after the profile existed.',
    'The legitimate grant was not created after profile creation.'
  );

  delete from public.account_lifecycle_audit
  where target_user_id = ids.auth_new_id
     or actor_user_id = ids.auth_new_id;
  delete from auth.users where id = ids.auth_new_id;

  perform pg_temp.record_result(
    37, '37 Auth-user deletion removes the profile and grants',
    not exists (select 1 from auth.users where id = ids.auth_new_id)
      and not exists (select 1 from public.profiles where id = ids.auth_new_id)
      and not exists (select 1 from public.access_grants where user_id = ids.auth_new_id),
    'Auth-user deletion removed the profile and grants.',
    'Auth-user deletion left a profile or grant behind.'
  );

  perform pg_temp.record_result(
    38, '38 duplicate cascade paths do not produce integrity errors',
    not exists (select 1 from public.access_grants where user_id = ids.auth_new_id)
      and not exists (
        select 1
        from public.access_grants as grants
        left join public.profiles on profiles.id = grants.user_id
        where profiles.id is null
      )
      and not exists (
        select 1
        from public.access_grants as grants
        left join auth.users on users.id = grants.user_id
        where users.id is null
      ),
    'The overlapping Auth and profile cascade paths completed without orphan grants.',
    'An integrity error or orphan grant remained after Auth-user deletion.'
  );

  perform pg_temp.record_result(
    39, '39 unrelated Auth users and grants remain unchanged',
    exists (select 1 from auth.users where id = ids.client_other)
      and exists (select 1 from auth.users where id = ids.restricted_id)
      and exists (
        select 1 from public.access_grants
        where user_id = ids.client_other and record_id = ids.project_auth::text
      )
      and exists (
        select 1 from public.access_grants
        where user_id = ids.restricted_id and record_id = ids.project_restricted::text
      ),
    'Unrelated Auth users and grants remained unchanged.',
    'An unrelated Auth user or grant changed after Auth-user deletion.'
  );

  insert into public.notifications (
    recipient_user_id, event_type, title, dedupe_key
  )
  values (
    ids.restricted_id,
    'profile.grant.test',
    'Restricted deletion fixture',
    'profile-grant-restricted-' || left(replace(ids.restricted_id::text, '-', ''), 12)
  );

  select * into try_row from pg_temp.try_dml(
    format('delete from auth.users where id = %L', ids.restricted_id)
  );

  perform pg_temp.record_result(
    40, '40 restricted Auth deletion fails atomically and preserves relationships',
    try_row.err is not null
      and exists (select 1 from auth.users where id = ids.restricted_id)
      and exists (select 1 from public.profiles where id = ids.restricted_id)
      and exists (
        select 1 from public.access_grants
        where user_id = ids.restricted_id and record_id = ids.project_restricted::text
      )
      and exists (
        select 1 from public.projects
        where id = ids.project_restricted and client_user_id = ids.restricted_id
      )
      and exists (
        select 1 from public.notifications where recipient_user_id = ids.restricted_id
      ),
    'Restricted Auth deletion failed and preserved the existing relationships.',
    'Restricted Auth deletion succeeded or changed existing relationships.'
  );

  insert into auth.users (
    instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
    raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
    confirmation_token, email_change, email_change_token_new, recovery_token
  )
  values (
    '00000000-0000-0000-0000-000000000000'::uuid,
    ids.missing_profile_id,
    'authenticated',
    'authenticated',
    marker || '-missing-profile@example.invalid',
    'synthetic-profile-grant-not-a-credential',
    timezone('utc', now()),
    '{"provider":"email","providers":["email"]}'::jsonb,
    '{}'::jsonb,
    timezone('utc', now()),
    timezone('utc', now()),
    '', '', '', ''
  );

  delete from public.account_lifecycle_audit
  where target_user_id = ids.missing_profile_id
     or actor_user_id = ids.missing_profile_id;
  delete from public.profiles where id = ids.missing_profile_id;

  select * into try_row from pg_temp.try_dml(
    format(
      'insert into public.access_grants (user_id, resource, record_id) values (%L, %L, %L)',
      ids.missing_profile_id,
      'projects',
      ids.project_auth::text
    )
  );

  perform pg_temp.record_result(
    41, '41 grant for Auth user without profile is rejected by the recipient trigger',
    try_row.err is not null
      and position(trigger_message in try_row.err) > 0
      and try_row.write_state is distinct from '23503'
      and not exists (
        select 1 from public.access_grants where user_id = ids.missing_profile_id
      ),
    'The recipient trigger rejected the grant for an Auth user without a profile. This does not independently prove foreign-key enforcement.',
    'The missing-profile grant was not rejected by the recipient trigger.'
  );

  recipient_enabled_before := pg_temp.trigger_enabled('access_grants_limit_recipient');
  require_enabled_before := pg_temp.trigger_enabled('access_grants_require_project');

  alter table public.access_grants disable trigger access_grants_limit_recipient;

  select * into try_row from pg_temp.try_dml(
    format(
      'insert into public.access_grants (user_id, resource, record_id) values (%L, %L, %L)',
      ids.missing_profile_id,
      'projects',
      ids.project_auth::text
    )
  );

  alter table public.access_grants enable trigger access_grants_limit_recipient;

  perform pg_temp.record_result(
    42, '42 grant for Auth user without profile is rejected by the profile foreign key',
    recipient_enabled_before
      and require_enabled_before
      and try_row.write_state = '23503'
      and try_row.err is not null
      and position('access_grants_profile_user_id_fkey' in try_row.err) > 0
      and not exists (
        select 1 from public.access_grants where user_id = ids.missing_profile_id
      ),
    'With the recipient trigger disabled, the profile foreign key rejected the grant.',
    'The profile foreign key did not reject the missing-profile grant.'
  );

  select * into try_row from pg_temp.try_dml(
    format(
      'insert into public.access_grants (user_id, resource, record_id) values (%L, %L, %L)',
      ids.nonexistent_id,
      'projects',
      ids.project_auth::text
    )
  );

  perform pg_temp.record_result(
    43, '43 grant for a nonexistent Auth user is rejected by the recipient trigger',
    try_row.err is not null
      and position(trigger_message in try_row.err) > 0
      and try_row.write_state is distinct from '23503'
      and not exists (
        select 1 from public.access_grants where user_id = ids.nonexistent_id
      ),
    'The recipient trigger rejected the grant for a nonexistent Auth user. This does not independently prove foreign-key enforcement.',
    'The nonexistent-user grant was not rejected by the recipient trigger.'
  );

  alter table public.access_grants disable trigger access_grants_limit_recipient;

  select * into try_row from pg_temp.try_dml(
    format(
      'insert into public.access_grants (user_id, resource, record_id) values (%L, %L, %L)',
      ids.nonexistent_id,
      'projects',
      ids.project_auth::text
    )
  );

  alter table public.access_grants enable trigger access_grants_limit_recipient;

  perform pg_temp.record_result(
    44, '44 grant for a nonexistent Auth user is rejected by a foreign key',
    try_row.write_state = '23503'
      and try_row.err is not null
      and not exists (
        select 1 from public.access_grants where user_id = ids.nonexistent_id
      ),
    'With the recipient trigger disabled, a foreign key rejected the nonexistent-user grant.',
    'The nonexistent-user grant was not rejected by a foreign key.'
  );

  perform pg_temp.record_result(
    45, '45 rejected grant operations leave no orphan rows',
    not exists (
      select 1 from public.access_grants
      where user_id in (ids.missing_profile_id, ids.nonexistent_id)
    )
      and not exists (
        select 1
        from public.access_grants as grants
        left join public.profiles on profiles.id = grants.user_id
        where profiles.id is null
      )
      and not exists (
        select 1
        from public.access_grants as grants
        left join auth.users on users.id = grants.user_id
        where users.id is null
      ),
    'Rejected grant operations left no orphan rows.',
    'A rejected grant operation left an orphan row.'
  );

  perform pg_temp.record_result(
    46, '46 recipient trigger state is restored after foreign-key isolation',
    pg_temp.trigger_enabled('access_grants_limit_recipient')
      and pg_temp.trigger_enabled('access_grants_require_project'),
    'The recipient and require-project triggers are enabled.',
    'A grant trigger remained disabled after foreign-key isolation.'
  );

  alter table public.access_grants disable trigger access_grants_limit_recipient;

  insert into public.access_grants (user_id, resource, record_id)
  values (ids.legacy_id, 'leads', ids.lead_id::text);

  alter table public.access_grants enable trigger access_grants_limit_recipient;

  if not pg_temp.trigger_enabled('access_grants_limit_recipient') then
    raise exception 'The recipient trigger was not restored before the legacy behavioral assertion.';
  end if;

  delete from public.account_lifecycle_audit
  where target_user_id = ids.legacy_id
     or actor_user_id = ids.legacy_id;
  delete from public.profiles where id = ids.legacy_id;

  perform pg_temp.record_result(
    47, '47 historical non-project grants cascade when the recipient profile is deleted',
    not exists (
      select 1 from public.access_grants
      where user_id = ids.legacy_id and resource = 'leads'
    )
      and exists (select 1 from auth.users where id = ids.legacy_id)
      and not exists (select 1 from public.profiles where id = ids.legacy_id),
    'The historical non-project grant cascaded when the recipient profile was deleted.',
    'The historical non-project grant remained after profile deletion.'
  );

  select count(*) into profile_count from public.profiles;
  select count(*) into auth_count from auth.users;

  perform pg_temp.record_result(
    48, '48 no orphan grants remain',
    not exists (
      select 1
      from public.access_grants as grants
      left join public.profiles on profiles.id = grants.user_id
      where profiles.id is null
    )
      and not exists (
        select 1
        from public.access_grants as grants
        left join auth.users on users.id = grants.user_id
        where users.id is null
      )
      and profile_count > 0
      and auth_count > 0,
    'No orphan grants remain.',
    'An orphan grant remained at the end of the suite.'
  );

  perform pg_temp.record_result(
    49, '49 grant triggers remain enabled',
    pg_temp.trigger_enabled('access_grants_limit_recipient')
      and pg_temp.trigger_enabled('access_grants_require_project'),
    'The grant triggers remained enabled.',
    'A grant trigger was left disabled.'
  );

  if (select count(*) from pg_temp.profile_grant_results) <> 49 then
    raise exception 'The test recorded % rows instead of 49. A case was skipped.', (select count(*) from pg_temp.profile_grant_results);
  end if;

  if exists (select 1 from pg_temp.profile_grant_results where result = 'FAIL') then
    raise notice 'ONE OR MORE TESTS FAILED. The next statement rolls every fixture back.';
  else
    raise notice 'ALL TESTS PASSED. The next statement rolls every fixture back.';
  end if;
end
$tests$;

select sort, result, test_id, detail
from pg_temp.profile_grant_results
order by sort;

rollback;
