-- Close the task read policy to known roles.
-- Run this by hand in the local SQL Editor after supabase/local/access_grants_recipient_limit.sql.
-- It is not one of the 37 editor scripts and not one of the 12 migrations.
--
-- public.tasks_select currently ends with:
--   else public.can_read_record('projects', project_id::text)
-- app_role() returns null when the profile role is null. A null or unrecognized
-- role matches none of the named branches, so that ELSE lets the user read every
-- task on a project can_read_record allows.
--
-- This file replaces only tasks_select. The new expression allows an active admin,
-- or an active developer reading an assigned task on a project that developer can
-- read. Client, employer, null, and every other role are false. There is no
-- branch that grants access from project visibility alone.
--
-- It does not change insert, update, or delete policies.
-- It does not change tasks_guard_developer_update or tasks_touch_updated_at.
-- It does not change projects, employer portal functions, or can_read_record.
-- Do not run employer_portal_security.sql, tasks_management.sql, or
-- tasks_select_policy.sql after this file. Those files install the open ELSE again.
-- Running this file again installs the same tasks_select policy.
-- Do not run it against the hosted project.

begin;

do $preflight$
declare
  tasks_rel regclass;
  guard_trigger oid;
  other_select text;
  expected record;
  found_cmd text;
  found_roles text;
  found_permissive text;
begin
  tasks_rel := to_regclass('public.tasks');
  if tasks_rel is null then
    raise exception 'public.tasks was not found. tasks_select was not changed.';
  end if;

  if not exists (
    select 1
    from pg_catalog.pg_class relation
    where relation.oid = tasks_rel
      and relation.relrowsecurity
  ) then
    raise exception 'Row level security is not enabled on public.tasks. tasks_select was not changed.';
  end if;

  if to_regprocedure('public.app_role()') is null
    or to_regprocedure('public.is_admin()') is null
    or to_regprocedure('public.profile_status()') is null
    or to_regprocedure('public.can_read_record(text, text)') is null
  then
    raise exception 'app_role(), is_admin(), profile_status(), or can_read_record(text, text) was not found. tasks_select was not changed.';
  end if;

  if not exists (
    select 1
    from pg_catalog.pg_attribute as attribute
    where attribute.attrelid = tasks_rel
      and attribute.attname = 'project_id'
      and not attribute.attisdropped
      and pg_catalog.format_type(attribute.atttypid, attribute.atttypmod) = 'integer'
  ) or not exists (
    select 1
    from pg_catalog.pg_attribute as attribute
    where attribute.attrelid = tasks_rel
      and attribute.attname = 'assignee_user_id'
      and not attribute.attisdropped
      and pg_catalog.format_type(attribute.atttypid, attribute.atttypmod) = 'uuid'
  ) then
    raise exception 'public.tasks.project_id must be integer and assignee_user_id must be uuid. tasks_select was not changed.';
  end if;

  select trigger_row.oid
    into guard_trigger
  from pg_catalog.pg_trigger as trigger_row
  where trigger_row.tgrelid = tasks_rel
    and trigger_row.tgname = 'tasks_guard_developer_update'
    and not trigger_row.tgisinternal;

  if guard_trigger is null
    or pg_catalog.pg_get_triggerdef(guard_trigger) not ilike '%BEFORE UPDATE%'
    or pg_catalog.pg_get_triggerdef(guard_trigger) not ilike '%tasks_guard_developer_update%'
  then
    raise exception 'tasks_guard_developer_update is not a before-update trigger on public.tasks. tasks_select was not changed.';
  end if;

  for expected in
    select *
    from (
      values
        ('tasks_admin_insert', 'INSERT'),
        ('tasks_admin_update', 'UPDATE'),
        ('tasks_admin_delete', 'DELETE'),
        ('tasks_developer_status_update', 'UPDATE'),
        ('tasks_select', 'SELECT')
    ) as policies(policyname, cmd)
  loop
    select policies.cmd, policies.roles::text, policies.permissive
      into found_cmd, found_roles, found_permissive
    from pg_catalog.pg_policies as policies
    where policies.schemaname = 'public'
      and policies.tablename = 'tasks'
      and policies.policyname = expected.policyname;

    if found_cmd is null then
      raise exception 'Policy % on public.tasks was not found. tasks_select was not changed.', expected.policyname;
    end if;
    if found_cmd is distinct from expected.cmd
      or found_permissive is distinct from 'PERMISSIVE'
      or found_roles is distinct from '{authenticated}'
    then
      raise exception 'Policy % on public.tasks does not match the expected command and role. tasks_select was not changed.', expected.policyname;
    end if;
  end loop;

  select string_agg(policies.policyname, ', ' order by policies.policyname)
    into other_select
  from pg_catalog.pg_policies as policies
  where policies.schemaname = 'public'
    and policies.tablename = 'tasks'
    and policies.permissive = 'PERMISSIVE'
    and policies.cmd in ('SELECT', 'ALL')
    and policies.policyname is distinct from 'tasks_select';

  if other_select is not null then
    raise exception 'Another select policy on public.tasks would remain open: %. tasks_select was not changed.', other_select;
  end if;
end
$preflight$;

drop policy if exists tasks_select on public.tasks;
create policy tasks_select on public.tasks
  for select to authenticated
  using (
    case
      when public.is_admin() then true
      when public.app_role() = 'developer' and public.profile_status() = 'active' then
        assignee_user_id = auth.uid()
        and public.can_read_record('projects', project_id::text)
      when public.app_role() is null then false
      when public.app_role() = 'client' then false
      when public.app_role() = 'employer' then false
      else false
    end
  );

do $confirm$
declare
  tasks_rel regclass;
  select_qual text;
  guard_trigger oid;
  expected record;
begin
  tasks_rel := to_regclass('public.tasks');

  select pg_catalog.pg_get_expr(policy_row.polqual, policy_row.polrelid)
    into select_qual
  from pg_catalog.pg_policy as policy_row
  where policy_row.polrelid = tasks_rel
    and policy_row.polname = 'tasks_select';

  if select_qual is null
    or select_qual not ilike '%is_admin()%'
    or select_qual not ilike '%app_role() = ''developer''%'
    or select_qual not ilike '%profile_status() = ''active''%'
    or select_qual not ilike '%assignee_user_id = auth.uid()%'
    or select_qual not ilike '%can_read_record(''projects''%'
    or select_qual not ilike '%app_role() IS NULL%'
    or select_qual not ilike '%app_role() = ''client''%'
    or select_qual not ilike '%app_role() = ''employer''%'
    or select_qual not ilike '%ELSE false%'
    or select_qual ilike '%ELSE%can_read_record%'
  then
    raise exception 'tasks_select does not have the closed role expression. The change was rolled back.';
  end if;

  for expected in
    select *
    from (
      values
        ('tasks_admin_insert', 'INSERT'),
        ('tasks_admin_update', 'UPDATE'),
        ('tasks_admin_delete', 'DELETE'),
        ('tasks_developer_status_update', 'UPDATE')
    ) as policies(policyname, cmd)
  loop
    if not exists (
      select 1
      from pg_catalog.pg_policies as policies
      where policies.schemaname = 'public'
        and policies.tablename = 'tasks'
        and policies.policyname = expected.policyname
        and policies.cmd = expected.cmd
        and policies.permissive = 'PERMISSIVE'
        and policies.roles::text = '{authenticated}'
    ) then
      raise exception 'Policy % was not preserved. The change was rolled back.', expected.policyname;
    end if;
  end loop;

  select trigger_row.oid
    into guard_trigger
  from pg_catalog.pg_trigger as trigger_row
  where trigger_row.tgrelid = tasks_rel
    and trigger_row.tgname = 'tasks_guard_developer_update'
    and not trigger_row.tgisinternal;

  if guard_trigger is null then
    raise exception 'tasks_guard_developer_update is missing. The change was rolled back.';
  end if;
end
$confirm$;

commit;
