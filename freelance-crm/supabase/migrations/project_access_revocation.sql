-- SEC-09 project access revocation.
-- Run this after supabase/account_status.sql, supabase/developer_management.sql,
-- and supabase/employer_portal_security.sql.
-- access_grants.resource is restricted to leads, projects, payments, notes, and users.
-- A project grant stores the project id in record_id as text.
-- This function revokes one user's paths to one project.
-- It does not change can_read_record() or any project resource policy.
-- It does not grant storage delete.
-- Do not run it against production from this change.

begin;

do $preflight$
declare
  revoke_fn regprocedure;
begin
  revoke_fn := to_regprocedure('public.revoke_project_access(text,uuid,boolean)');
  if revoke_fn is not null then
    if position('assignee_user_id' in pg_get_functiondef(revoke_fn)) > 0 then
      raise exception 'revoke_project_access() already clears task assignees. This older migration was not applied.';
    end if;
  end if;

  if to_regclass('public.profiles') is null
    or to_regclass('public.projects') is null
    or to_regclass('public.access_grants') is null
    or to_regclass('public.project_assignments') is null
  then
    raise exception 'profiles, projects, access_grants, or project_assignments was not found.';
  end if;

  if to_regprocedure('auth.uid()') is null or to_regprocedure('auth.role()') is null then
    raise exception 'auth.uid() or auth.role() was not found.';
  end if;

  if exists (
    select 1
    from (
      values
        ('profiles', 'id'),
        ('profiles', 'role'),
        ('profiles', 'status'),
        ('projects', 'id'),
        ('projects', 'client_user_id'),
        ('projects', 'developer_user_id'),
        ('access_grants', 'user_id'),
        ('access_grants', 'resource'),
        ('access_grants', 'record_id'),
        ('project_assignments', 'project_id'),
        ('project_assignments', 'user_id')
    ) as needed(table_name, column_name)
    where not exists (
      select 1
      from information_schema.columns
      where columns.table_schema = 'public'
        and columns.table_name = needed.table_name
        and columns.column_name = needed.column_name
    )
  ) then
    raise exception 'A project-access column required for revocation was not found.';
  end if;
end
$preflight$;

-- Invoker rights keep the existing admin write policies in force.
-- One function call is one transaction, so a failed statement keeps the earlier rows.
create or replace function public.revoke_project_access(
  target_project_id text,
  target_user_id uuid,
  remove_assignment boolean
)
returns void
language plpgsql
volatile
security invoker
set search_path = public
as $function$
declare
  canonical_id text;
begin
  if auth.uid() is null or auth.role() is distinct from 'authenticated' then
    raise exception 'Sign in before revoking project access.';
  end if;

  if target_user_id is null or target_project_id is null or btrim(target_project_id) = '' then
    raise exception 'A project and a user are required to revoke project access.';
  end if;

  if not exists (
    select 1
    from public.profiles
    where profiles.id = auth.uid()
      and profiles.role = 'admin'
      and profiles.status = 'active'
  ) then
    raise exception 'An active admin is required to revoke project access.';
  end if;

  select projects.id::text
    into canonical_id
  from public.projects
  where projects.id::text = btrim(target_project_id)
  for update;

  if canonical_id is null then
    raise exception 'That project was not found.';
  end if;

  delete from public.access_grants
  where access_grants.user_id = target_user_id
    and access_grants.resource = 'projects'
    and btrim(access_grants.record_id) = canonical_id;

  update public.projects
  set
    client_user_id = case
      when projects.client_user_id = target_user_id then null
      else projects.client_user_id
    end,
    developer_user_id = case
      when projects.developer_user_id = target_user_id then null
      else projects.developer_user_id
    end
  where projects.id::text = canonical_id
    and (
      projects.client_user_id = target_user_id
      or projects.developer_user_id = target_user_id
    );

  if coalesce(remove_assignment, false) then
    delete from public.project_assignments
    where project_assignments.user_id = target_user_id
      and project_assignments.project_id::text = canonical_id;
  end if;
end;
$function$;

alter function public.revoke_project_access(text, uuid, boolean) owner to postgres;

revoke all on function public.revoke_project_access(text, uuid, boolean) from public;
revoke all on function public.revoke_project_access(text, uuid, boolean) from anon;
revoke all on function public.revoke_project_access(text, uuid, boolean) from service_role;
grant execute on function public.revoke_project_access(text, uuid, boolean) to authenticated;

commit;
