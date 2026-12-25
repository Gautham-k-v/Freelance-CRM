-- Employer portal read access.
-- Run this file once in the Supabase SQL Editor after the project, employer, task, and portal scripts.
-- Running it again installs the same employer policies when the metadata checks still pass.
-- It does not change can_read_record(), access_grants, or project_assignments policies.
-- It does not change admin, client, or developer project access.
-- It does not grant anonymous access and it does not disable row level security.
-- If a check fails, the transaction stops and nothing in this file is kept.
--
-- Column grants cannot hide employers.notes from employers while leaving them visible to admins.
-- Both roles use the authenticated database role. employers_select is therefore limited to admins.
-- Employers read company fields through employer_company_profile(), which does not return notes.
--
-- Preflight checks policy names, commands, roles, permissive status, row level security,
-- required columns, and that each required USING or WITH CHECK expression is present.
-- It rejects any other permissive SELECT, INSERT, UPDATE, DELETE, or ALL policy on the
-- tables below. Known admin, client, and developer policies are the only exceptions.
-- It does not parse, execute, or compare policy expressions. PostgreSQL cannot prove two
-- predicates are the same without a probe policy or a parser, and this file uses neither.
-- A present expression is not proof that it matches an earlier migration.
-- profiles_select_peers may be absent. This file drops it and does not recreate it.
-- Peer names are read through profile_peer_names() after migrations/profile_peer_names.sql.
-- shares_project(uuid) must already exist, or the transaction stops.
-- After these checks, this file replaces the employer-facing policies with the
-- expressions written below.
--
-- The checks do not prove how a signed-in session behaves. After this file succeeds,
-- review supabase/employer_portal_security_verify.sql.
-- That file is commented so running it does not execute the checks.
-- Re-running client_portal.sql, project_management.sql, tasks_management.sql, or tasks_select_policy.sql
-- later restores the previous employer select paths.

begin;

-- Presence only. This function reads pg_policies text and does not interpret it.
create or replace function pg_temp.assert_policy_expr_present(
  target_schema text,
  target_table text,
  target_policy text,
  target_part text
)
returns void
language plpgsql
set search_path = pg_catalog
as $$
declare
  found_qual text;
  found_check text;
begin
  if target_part is null or target_part not in ('qual', 'check', 'both') then
    raise exception 'Policy check target % is not qual, check, or both. Nothing was changed.',
      coalesce(target_part, '<null>');
  end if;

  select qual, with_check
    into found_qual, found_check
  from pg_catalog.pg_policies
  where schemaname = target_schema
    and tablename = target_table
    and policyname = target_policy;

  if not found then
    raise exception 'Policy % on %.% was not found during expression check. Nothing was changed.',
      target_policy, target_schema, target_table;
  end if;

  if target_part in ('qual', 'both') and (found_qual is null or btrim(found_qual) = '') then
    raise exception 'Policy %.%.% has no USING expression. Nothing was changed.',
      target_schema, target_table, target_policy;
  end if;

  if target_part in ('check', 'both') and (found_check is null or btrim(found_check) = '') then
    raise exception 'Policy %.%.% has no WITH CHECK expression. Nothing was changed.',
      target_schema, target_table, target_policy;
  end if;
end;
$$;

do $$
declare
  expected record;
  found_cmd text;
  found_roles text;
  found_permissive text;
  column_problem text;
begin
  if to_regprocedure('public.can_read_record(text,text)') is null
    or to_regprocedure('public.app_role()') is null
    or to_regprocedure('public.is_admin()') is null
    or to_regprocedure('auth.uid()') is null
    or to_regprocedure('public.shares_project(uuid)') is null
  then
    raise exception 'Employer portal security needs can_read_record(text, text), app_role(), is_admin(), auth.uid(), and shares_project(uuid). Nothing was changed.';
  end if;

  for expected in
    select *
    from (
      values
        ('public', 'projects', 'crm_member_select', 'SELECT'),
        ('public', 'projects', 'crm_admin_write', 'ALL'),
        ('public', 'project_milestones', 'project_milestones_select', 'SELECT'),
        ('public', 'project_milestones', 'project_milestones_write', 'ALL'),
        ('public', 'project_updates', 'project_updates_select', 'SELECT'),
        ('public', 'project_updates', 'project_updates_insert', 'INSERT'),
        ('public', 'tasks', 'tasks_select', 'SELECT'),
        ('public', 'tasks', 'tasks_admin_insert', 'INSERT'),
        ('public', 'tasks', 'tasks_admin_update', 'UPDATE'),
        ('public', 'tasks', 'tasks_admin_delete', 'DELETE'),
        ('public', 'tasks', 'tasks_developer_status_update', 'UPDATE'),
        ('public', 'task_updates', 'task_updates_select', 'SELECT'),
        ('public', 'task_updates', 'task_updates_insert', 'INSERT'),
        ('public', 'project_messages', 'project_messages_select', 'SELECT'),
        ('public', 'project_messages', 'project_messages_insert', 'INSERT'),
        ('public', 'project_message_reads', 'project_message_reads_select', 'SELECT'),
        ('public', 'project_message_reads', 'project_message_reads_insert', 'INSERT'),
        ('public', 'employers', 'employers_select', 'SELECT'),
        ('public', 'employers', 'employers_admin_insert', 'INSERT'),
        ('public', 'employers', 'employers_admin_update', 'UPDATE'),
        ('public', 'profiles', 'profiles_select', 'SELECT'),
        ('public', 'profiles', 'profiles_select_peers', 'SELECT'),
        ('public', 'profiles', 'profiles_update_self', 'UPDATE'),
        ('public', 'profiles', 'profiles_update_admin', 'UPDATE'),
        ('storage', 'objects', 'project_files_select', 'SELECT'),
        ('storage', 'objects', 'project_files_insert', 'INSERT')
    ) as policies(schemaname, tablename, policyname, cmd)
  loop
    if to_regclass(expected.schemaname || '.' || expected.tablename) is null then
      raise exception '%.% was not found. Employer portal security was not changed.', expected.schemaname, expected.tablename;
    end if;

    if not exists (
      select 1
      from pg_class relation
      join pg_namespace namespace on namespace.oid = relation.relnamespace
      where namespace.nspname = expected.schemaname
        and relation.relname = expected.tablename
        and relation.relrowsecurity
    ) then
      raise exception 'Row level security is not enabled on %.%. Employer portal security was not changed.', expected.schemaname, expected.tablename;
    end if;

    select policies.cmd, policies.roles::text, policies.permissive
      into found_cmd, found_roles, found_permissive
    from pg_policies policies
    where policies.schemaname = expected.schemaname
      and policies.tablename = expected.tablename
      and policies.policyname = expected.policyname;

    if found_cmd is null then
      if expected.schemaname = 'public'
        and expected.tablename = 'profiles'
        and expected.policyname = 'profiles_select_peers'
      then
        continue;
      end if;
      raise exception 'Policy % on %.% was not found. Employer portal security was not changed.', expected.policyname, expected.schemaname, expected.tablename;
    end if;
    if found_cmd is distinct from expected.cmd or found_permissive is distinct from 'PERMISSIVE' or found_roles is distinct from '{authenticated}' then
      raise exception 'Policy % on %.% has command %, permissive %, roles %. Expected % for authenticated. Nothing was changed.',
        expected.policyname, expected.schemaname, expected.tablename, found_cmd, found_permissive, found_roles, expected.cmd;
    end if;

    if expected.cmd in ('SELECT', 'DELETE') then
      perform pg_temp.assert_policy_expr_present(expected.schemaname, expected.tablename, expected.policyname, 'qual');
    elsif expected.cmd = 'INSERT' then
      perform pg_temp.assert_policy_expr_present(expected.schemaname, expected.tablename, expected.policyname, 'check');
    elsif expected.cmd in ('UPDATE', 'ALL') then
      perform pg_temp.assert_policy_expr_present(expected.schemaname, expected.tablename, expected.policyname, 'both');
    else
      raise exception 'Policy % on %.% has command % with no expression check. Nothing was changed.',
        expected.policyname, expected.schemaname, expected.tablename, expected.cmd;
    end if;
  end loop;

  for expected in
    select policies.schemaname, policies.tablename, string_agg(policies.policyname || ' (' || policies.cmd || ')', ', ' order by policies.policyname) as names
    from pg_policies policies
    where policies.permissive = 'PERMISSIVE'
      and policies.cmd in ('SELECT', 'INSERT', 'UPDATE', 'DELETE', 'ALL')
      and (
        (policies.schemaname = 'public' and policies.tablename in (
          'projects', 'project_milestones', 'project_updates', 'tasks', 'task_updates',
          'project_messages', 'project_message_reads', 'employers', 'profiles'
        ))
        or (policies.schemaname = 'storage' and policies.tablename = 'objects')
      )
      and not exists (
        select 1
        from (
          values
            ('public', 'projects', 'crm_member_select', 'SELECT'),
            ('public', 'projects', 'crm_admin_write', 'ALL'),
            ('public', 'project_milestones', 'project_milestones_select', 'SELECT'),
            ('public', 'project_milestones', 'project_milestones_write', 'ALL'),
            ('public', 'project_updates', 'project_updates_select', 'SELECT'),
            ('public', 'project_updates', 'project_updates_insert', 'INSERT'),
            ('public', 'tasks', 'tasks_select', 'SELECT'),
            ('public', 'tasks', 'tasks_admin_insert', 'INSERT'),
            ('public', 'tasks', 'tasks_admin_update', 'UPDATE'),
            ('public', 'tasks', 'tasks_admin_delete', 'DELETE'),
            ('public', 'tasks', 'tasks_developer_status_update', 'UPDATE'),
            ('public', 'task_updates', 'task_updates_select', 'SELECT'),
            ('public', 'task_updates', 'task_updates_insert', 'INSERT'),
            ('public', 'project_messages', 'project_messages_select', 'SELECT'),
            ('public', 'project_messages', 'project_messages_insert', 'INSERT'),
            ('public', 'project_message_reads', 'project_message_reads_select', 'SELECT'),
            ('public', 'project_message_reads', 'project_message_reads_insert', 'INSERT'),
            ('public', 'employers', 'employers_select', 'SELECT'),
            ('public', 'employers', 'employers_admin_insert', 'INSERT'),
            ('public', 'employers', 'employers_admin_update', 'UPDATE'),
            ('public', 'profiles', 'profiles_select', 'SELECT'),
            ('public', 'profiles', 'profiles_select_peers', 'SELECT'),
            ('public', 'profiles', 'profiles_update_self', 'UPDATE'),
            ('public', 'profiles', 'profiles_update_admin', 'UPDATE'),
            ('storage', 'objects', 'project_files_select', 'SELECT'),
            ('storage', 'objects', 'project_files_insert', 'INSERT')
        ) as allowed(schemaname, tablename, policyname, cmd)
        where allowed.schemaname = policies.schemaname
          and allowed.tablename = policies.tablename
          and allowed.policyname = policies.policyname
          and allowed.cmd = policies.cmd
      )
    group by policies.schemaname, policies.tablename
  loop
    raise exception 'Unexpected permissive policy on %.%: %. Employer portal security was not changed.', expected.schemaname, expected.tablename, expected.names;
  end loop;

  select string_agg(format('%s.%s %s', needed.table_name, needed.column_name, needed.udt_name), ', ')
    into column_problem
  from (
    values
      ('projects', 'id', 'int4'),
      ('projects', 'name', 'text'),
      ('projects', 'status', 'text'),
      ('projects', 'progress', 'int4'),
      ('projects', 'start_date', 'date'),
      ('projects', 'deadline', 'date'),
      ('projects', 'scope', 'text'),
      ('projects', 'employer_user_id', 'uuid'),
      ('projects', 'developer_user_id', 'uuid'),
      ('project_milestones', 'id', 'uuid'),
      ('project_milestones', 'project_ref', 'text'),
      ('project_milestones', 'title', 'text'),
      ('project_milestones', 'status', 'text'),
      ('project_milestones', 'position', 'int4'),
      ('project_milestones', 'completed_at', 'timestamptz'),
      ('tasks', 'id', 'uuid'),
      ('tasks', 'project_id', 'int4'),
      ('tasks', 'title', 'text'),
      ('tasks', 'status', 'text'),
      ('tasks', 'priority', 'text'),
      ('tasks', 'due_date', 'date'),
      ('project_assignments', 'project_id', 'int4'),
      ('project_assignments', 'user_id', 'uuid'),
      ('profiles', 'id', 'uuid'),
      ('profiles', 'full_name', 'text'),
      ('profiles', 'role', 'text'),
      ('profiles', 'status', 'text'),
      ('employers', 'user_id', 'uuid'),
      ('employers', 'company_name', 'text'),
      ('employers', 'website', 'text'),
      ('employers', 'address', 'text'),
      ('employers', 'company_description', 'text'),
      ('employers', 'notes', 'text')
  ) as needed(table_name, column_name, udt_name)
  where not exists (
    select 1
    from information_schema.columns columns
    where columns.table_schema = 'public'
      and columns.table_name = needed.table_name
      and columns.column_name = needed.column_name
      and (
        columns.udt_name = needed.udt_name
        or (needed.udt_name = 'text' and columns.udt_name = 'varchar' and needed.column_name in ('name', 'status'))
      )
  );

  if column_problem is not null then
    raise exception 'Employer portal columns do not match the required types: %. Nothing was changed.', column_problem;
  end if;
end $$;

create or replace function public.employer_can_read_project(target_project_id integer)
returns boolean
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if target_project_id is null or auth.uid() is null then
    return false;
  end if;

  if not exists (
    select 1
    from public.profiles
    where profiles.id = auth.uid()
      and profiles.role = 'employer'
      and profiles.status = 'active'
  ) then
    return false;
  end if;

  if not exists (
    select 1
    from public.employers
    where employers.user_id = auth.uid()
  ) then
    return false;
  end if;

  return exists (
    select 1
    from public.projects
    where projects.id = target_project_id
      and projects.employer_user_id = auth.uid()
  );
end;
$$;

create or replace function public.employer_company_profile()
returns table (
  full_name text,
  company_name text,
  website text,
  address text,
  company_description text
)
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if auth.uid() is null then
    return;
  end if;

  return query
  select
    profiles.full_name,
    employers.company_name,
    employers.website,
    employers.address,
    employers.company_description
  from public.employers
  join public.profiles on profiles.id = employers.user_id
  where employers.user_id = auth.uid()
    and profiles.role = 'employer'
    and profiles.status = 'active';
end;
$$;

create or replace function public.employer_project_list()
returns table (
  id integer,
  name text,
  status text,
  progress integer,
  start_date date,
  deadline date,
  scope text
)
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if auth.uid() is null then
    return;
  end if;
  if not exists (
    select 1
    from public.profiles
    where profiles.id = auth.uid()
      and profiles.role = 'employer'
      and profiles.status = 'active'
  ) or not exists (
    select 1
    from public.employers
    where employers.user_id = auth.uid()
  ) then
    return;
  end if;

  return query
  select
    projects.id,
    projects.name::text,
    projects.status::text,
    projects.progress,
    projects.start_date,
    projects.deadline,
    projects.scope
  from public.projects
  where projects.employer_user_id = auth.uid()
  order by projects.id;
end;
$$;

create or replace function public.employer_project_detail(target_project_id integer)
returns table (
  id integer,
  name text,
  status text,
  progress integer,
  start_date date,
  deadline date,
  scope text
)
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if not public.employer_can_read_project(target_project_id) then
    return;
  end if;

  return query
  select
    projects.id,
    projects.name::text,
    projects.status::text,
    projects.progress,
    projects.start_date,
    projects.deadline,
    projects.scope
  from public.projects
  where projects.id = target_project_id
    and projects.employer_user_id = auth.uid();
end;
$$;

create or replace function public.employer_project_milestones(target_project_id integer)
returns table (
  id uuid,
  title text,
  status text,
  "position" integer,
  completed_at timestamptz
)
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if not public.employer_can_read_project(target_project_id) then
    return;
  end if;

  return query
  select
    project_milestones.id,
    project_milestones.title,
    project_milestones.status,
    project_milestones."position",
    project_milestones.completed_at
  from public.project_milestones
  where project_milestones.project_ref = target_project_id::text
  order by project_milestones."position", project_milestones.completed_at nulls last, project_milestones.id;
end;
$$;

create or replace function public.employer_project_tasks(target_project_id integer)
returns table (
  id uuid,
  title text,
  status text,
  priority text,
  due_date date
)
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if not public.employer_can_read_project(target_project_id) then
    return;
  end if;

  return query
  select
    tasks.id,
    tasks.title,
    tasks.status,
    tasks.priority,
    tasks.due_date
  from public.tasks
  where tasks.project_id = target_project_id
  order by tasks.due_date nulls last, tasks.title, tasks.id;
end;
$$;

create or replace function public.employer_project_developer_names(target_project_id integer)
returns table (
  full_name text
)
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if not public.employer_can_read_project(target_project_id) then
    return;
  end if;

  return query
  select names.full_name
  from (
    select distinct btrim(profiles.full_name) as full_name
    from public.project_assignments
    join public.profiles on profiles.id = project_assignments.user_id
    where project_assignments.project_id = target_project_id
      and profiles.role = 'developer'
      and profiles.status = 'active'
      and nullif(btrim(profiles.full_name), '') is not null
    union
    select btrim(profiles.full_name) as full_name
    from public.projects
    join public.profiles on profiles.id = projects.developer_user_id
    where projects.id = target_project_id
      and projects.employer_user_id = auth.uid()
      and profiles.role = 'developer'
      and profiles.status = 'active'
      and nullif(btrim(profiles.full_name), '') is not null
  ) names
  order by names.full_name;
end;
$$;

revoke all on function public.employer_can_read_project(integer) from public, anon, authenticated, service_role;

revoke all on function public.employer_company_profile() from public, anon, service_role;
revoke all on function public.employer_project_list() from public, anon, service_role;
revoke all on function public.employer_project_detail(integer) from public, anon, service_role;
revoke all on function public.employer_project_milestones(integer) from public, anon, service_role;
revoke all on function public.employer_project_tasks(integer) from public, anon, service_role;
revoke all on function public.employer_project_developer_names(integer) from public, anon, service_role;

grant execute on function public.employer_company_profile() to authenticated;
grant execute on function public.employer_project_list() to authenticated;
grant execute on function public.employer_project_detail(integer) to authenticated;
grant execute on function public.employer_project_milestones(integer) to authenticated;
grant execute on function public.employer_project_tasks(integer) to authenticated;
grant execute on function public.employer_project_developer_names(integer) to authenticated;

drop policy if exists crm_member_select on public.projects;
create policy crm_member_select on public.projects
  for select to authenticated
  using (
    public.can_read_record('projects', id::text)
    and public.app_role() is distinct from 'employer'
  );

drop policy if exists project_milestones_select on public.project_milestones;
create policy project_milestones_select on public.project_milestones
  for select to authenticated
  using (
    public.can_read_record('projects', project_ref)
    and public.app_role() is distinct from 'employer'
  );

drop policy if exists project_updates_select on public.project_updates;
create policy project_updates_select on public.project_updates
  for select to authenticated
  using (
    public.can_read_record('projects', project_ref)
    and public.app_role() is distinct from 'employer'
  );

drop policy if exists tasks_select on public.tasks;
create policy tasks_select on public.tasks
  for select to authenticated
  using (
    case
      when public.is_admin() then true
      when public.app_role() = 'developer' then
        assignee_user_id = auth.uid()
        and public.can_read_record('projects', project_id::text)
      when public.app_role() = 'client' then false
      when public.app_role() = 'employer' then false
      else
        public.can_read_record('projects', project_id::text)
    end
  );

drop policy if exists task_updates_select on public.task_updates;
create policy task_updates_select on public.task_updates
  for select to authenticated
  using (
    public.is_admin()
    or (
      public.app_role() = 'developer'
      and public.profile_status() = 'active'
      and user_id = auth.uid()
    )
  );

drop policy if exists project_messages_select on public.project_messages;
create policy project_messages_select on public.project_messages
  for select to authenticated
  using (
    (public.is_admin() or public.can_read_record('projects', project_ref))
    and public.app_role() is distinct from 'employer'
  );

drop policy if exists project_message_reads_select on public.project_message_reads;
create policy project_message_reads_select on public.project_message_reads
  for select to authenticated
  using (
    public.app_role() is distinct from 'employer'
    and exists (
      select 1
      from public.project_messages
      where project_messages.id = project_message_reads.message_id
        and public.can_read_record('projects', project_messages.project_ref)
    )
  );

drop policy if exists project_files_select on storage.objects;
create policy project_files_select on storage.objects
  for select to authenticated
  using (
    bucket_id = 'project-files'
    and public.app_role() is distinct from 'employer'
    and public.can_read_record('projects', split_part(name, '/', 1))
  );

drop policy if exists profiles_select_peers on public.profiles;

drop policy if exists project_messages_insert on public.project_messages;
create policy project_messages_insert on public.project_messages
  for insert to authenticated
  with check (
    author_id = auth.uid()
    and public.app_role() is distinct from 'employer'
    and public.can_read_record('projects', project_ref)
  );

-- Size and MIME checks match migrations/project_file_storage.sql.
-- A later run of this file must not restore an insert policy that omits them.
drop policy if exists project_files_insert on storage.objects;
create policy project_files_insert on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'project-files'
    and public.app_role() is distinct from 'employer'
    and public.can_read_record('projects', split_part(name, '/', 1))
    and split_part(name, '/', 2) = auth.uid()::text
    and coalesce(
      nullif(btrim(metadata->>'size'), ''),
      nullif(btrim(metadata->>'contentLength'), ''),
      ''
    ) ~ '^[0-9]{1,8}$'
    and (
      coalesce(
        nullif(btrim(metadata->>'size'), ''),
        nullif(btrim(metadata->>'contentLength'), '')
      )
    )::bigint <= 26214400
    and lower(btrim(coalesce(metadata->>'mimetype', ''))) in (
      'application/pdf',
      'image/jpeg',
      'image/png',
      'image/webp',
      'image/gif',
      'application/msword',
      'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
      'application/vnd.ms-excel',
      'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      'application/vnd.ms-powerpoint',
      'application/vnd.openxmlformats-officedocument.presentationml.presentation',
      'application/zip',
      'application/x-zip-compressed'
    )
  );

drop policy if exists employers_select on public.employers;
create policy employers_select on public.employers
  for select to authenticated
  using (public.is_admin());

drop function pg_temp.assert_policy_expr_present(text, text, text, text);

commit;
