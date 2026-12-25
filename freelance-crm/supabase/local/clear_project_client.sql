-- Atomic removal of one project's client association.
-- Run this by hand in the local SQL Editor after
-- supabase/local/reassign_project_client.sql. It is not one of the 37 editor
-- scripts and not one of the 12 migrations.
--
-- The function runs as the signed-in admin (SECURITY INVOKER). One call is one
-- transaction. A later error rolls back the grant delete, the assignment
-- delete, and the project update together.
-- The caller supplies the client id it last read. After the project row is
-- locked, a null client returns without writing. Any other locked client must
-- equal that expected id before a grant, assignment, or project row changes.
-- developer_user_id is set to null only when it is the current client.
-- employer_user_id, task assignees, and a former client's project assignment
-- are left in place. The function does not call reassign_project_client() or
-- revoke_project_access(). It does not change can_read_record or any policy.
-- Do not run it against the hosted project.

begin;

do $preflight$
declare
  id_type text;
  id_not_null boolean;
  client_type text;
  developer_type text;
  grant_columns text[];
  assignment_columns text[];
begin
  if to_regclass('public.projects') is null
    or to_regclass('public.profiles') is null
    or to_regclass('public.access_grants') is null
    or to_regclass('public.project_assignments') is null
    or to_regprocedure('public.is_admin()') is null
  then
    raise exception 'projects, profiles, access_grants, project_assignments, or is_admin() was not found. The client-clear function was not created.';
  end if;

  select pg_catalog.format_type(attribute.atttypid, attribute.atttypmod), attribute.attnotnull
    into id_type, id_not_null
  from pg_attribute as attribute
  where attribute.attrelid = 'public.projects'::regclass
    and attribute.attname = 'id'
    and not attribute.attisdropped;
  if id_type is distinct from 'integer' or id_not_null is not true then
    raise exception 'public.projects.id is not a required integer. The client-clear function was not created.';
  end if;

  select pg_catalog.format_type(attribute.atttypid, attribute.atttypmod)
    into client_type
  from pg_attribute as attribute
  where attribute.attrelid = 'public.projects'::regclass
    and attribute.attname = 'client_user_id'
    and not attribute.attisdropped;
  if client_type is distinct from 'uuid' then
    raise exception 'public.projects.client_user_id is not uuid. The client-clear function was not created.';
  end if;

  select pg_catalog.format_type(attribute.atttypid, attribute.atttypmod)
    into developer_type
  from pg_attribute as attribute
  where attribute.attrelid = 'public.projects'::regclass
    and attribute.attname = 'developer_user_id'
    and not attribute.attisdropped;
  if developer_type is distinct from 'uuid' then
    raise exception 'public.projects.developer_user_id is not uuid. The client-clear function was not created.';
  end if;

  if not exists (
    select 1
    from pg_attribute as attribute
    join pg_type as column_type on column_type.oid = attribute.atttypid
    where attribute.attrelid = 'public.profiles'::regclass
      and attribute.attname = 'id'
      and not attribute.attisdropped
      and column_type.typname = 'uuid'
      and attribute.attnotnull
  ) or not exists (
    select 1
    from pg_attribute as attribute
    join pg_type as column_type on column_type.oid = attribute.atttypid
    where attribute.attrelid = 'public.profiles'::regclass
      and attribute.attname = 'role'
      and not attribute.attisdropped
      and column_type.typname = 'text'
  ) or not exists (
    select 1
    from pg_attribute as attribute
    join pg_type as column_type on column_type.oid = attribute.atttypid
    where attribute.attrelid = 'public.profiles'::regclass
      and attribute.attname = 'status'
      and not attribute.attisdropped
      and column_type.typname = 'text'
      and attribute.attnotnull
  ) then
    raise exception 'public.profiles does not have required uuid id, text role, and required text status. The client-clear function was not created.';
  end if;

  select array_agg(attribute.attname::text order by attribute.attname)
    into grant_columns
  from pg_constraint as unique_constraint
  join lateral unnest(unique_constraint.conkey) as key(attnum) on true
  join pg_attribute as attribute
    on attribute.attrelid = unique_constraint.conrelid
   and attribute.attnum = key.attnum
  where unique_constraint.conrelid = 'public.access_grants'::regclass
    and unique_constraint.contype = 'u'
  group by unique_constraint.oid
  having array_agg(attribute.attname::text order by attribute.attname) = array['record_id', 'resource', 'user_id']::text[];
  if grant_columns is null then
    raise exception 'access_grants has no unique constraint on user_id, resource, and record_id. The client-clear function was not created.';
  end if;

  select array_agg(attribute.attname::text order by attribute.attname)
    into assignment_columns
  from pg_constraint as unique_constraint
  join lateral unnest(unique_constraint.conkey) as key(attnum) on true
  join pg_attribute as attribute
    on attribute.attrelid = unique_constraint.conrelid
   and attribute.attnum = key.attnum
  where unique_constraint.conrelid = 'public.project_assignments'::regclass
    and unique_constraint.contype = 'u'
  group by unique_constraint.oid
  having array_agg(attribute.attname::text order by attribute.attname) = array['project_id', 'user_id']::text[];
  if assignment_columns is null then
    raise exception 'project_assignments has no unique constraint on project_id and user_id. The client-clear function was not created.';
  end if;

  if not exists (
    select 1
    from pg_attribute as attribute
    join pg_type as column_type on column_type.oid = attribute.atttypid
    where attribute.attrelid = 'public.project_assignments'::regclass
      and attribute.attname = 'project_id'
      and not attribute.attisdropped
      and column_type.typname = 'int4'
      and attribute.attnotnull
  ) or not exists (
    select 1
    from pg_attribute as attribute
    join pg_type as column_type on column_type.oid = attribute.atttypid
    where attribute.attrelid = 'public.project_assignments'::regclass
      and attribute.attname = 'user_id'
      and not attribute.attisdropped
      and column_type.typname = 'uuid'
      and attribute.attnotnull
  ) then
    raise exception 'project_assignments.project_id and user_id are not a required integer and a required uuid. The client-clear function was not created.';
  end if;

  if not exists (
    select 1 from pg_policies
    where schemaname = 'public' and tablename = 'projects' and policyname = 'crm_admin_write'
  ) or not exists (
    select 1 from pg_policies
    where schemaname = 'public' and tablename = 'access_grants' and policyname = 'grants_admin_write'
  ) or not exists (
    select 1 from pg_policies
    where schemaname = 'public' and tablename = 'project_assignments' and policyname = 'project_assignments_admin_delete'
  ) or not exists (
    select 1 from pg_policies
    where schemaname = 'public' and tablename = 'profiles' and policyname = 'profiles_select'
  ) then
    raise exception 'An admin policy required to clear a project client is missing. The client-clear function was not created.';
  end if;
end
$preflight$;

drop function if exists public.clear_project_client(text);

create or replace function public.clear_project_client(
  target_project_id text,
  expected_client_id uuid
)
returns void
language plpgsql
volatile
security invoker
set search_path = public
as $function$
declare
  locked_id integer;
  previous_client uuid;
  previous_developer uuid;
  previous_role text;
  canonical_id text;
begin
  if auth.uid() is null or auth.role() is distinct from 'authenticated' then
    raise exception 'Sign in before clearing a project client.';
  end if;

  if not public.is_admin() then
    raise exception 'An active admin is required to clear a project client.';
  end if;

  if target_project_id is null
    or btrim(target_project_id) !~ '^[0-9]{1,10}$'
    or btrim(target_project_id)::numeric > 2147483647
    or btrim(target_project_id)::integer::text is distinct from btrim(target_project_id)
  then
    raise exception 'That project was not found.';
  end if;

  select projects.id, projects.client_user_id, projects.developer_user_id
    into locked_id, previous_client, previous_developer
  from public.projects
  where projects.id = btrim(target_project_id)::integer
  for update;

  if locked_id is null then
    raise exception 'That project was not found.';
  end if;

  if previous_client is null then
    return;
  end if;

  if expected_client_id is distinct from previous_client then
    raise exception 'The project''s client association has changed. Refresh the project and try again.';
  end if;

  canonical_id := locked_id::text;

  delete from public.access_grants
  where access_grants.user_id = previous_client
    and access_grants.resource = 'projects'
    and btrim(access_grants.record_id) = canonical_id;

  select profiles.role
    into previous_role
  from public.profiles
  where profiles.id = previous_client;

  if previous_role = 'client' then
    delete from public.project_assignments
    where project_assignments.user_id = previous_client
      and project_assignments.project_id = locked_id;
  end if;

  update public.projects
  set
    client_user_id = null,
    developer_user_id = case
      when previous_developer is not distinct from previous_client then null
      else previous_developer
    end
  where projects.id = locked_id;

  if not found then
    raise exception 'The project client could not be cleared.';
  end if;
end;
$function$;

alter function public.clear_project_client(text, uuid) owner to postgres;

revoke all on function public.clear_project_client(text, uuid) from public;
revoke all on function public.clear_project_client(text, uuid) from anon;
revoke all on function public.clear_project_client(text, uuid) from service_role;
grant execute on function public.clear_project_client(text, uuid) to authenticated;

comment on function public.clear_project_client(text, uuid) is
  'Clears one project client in a single transaction when the locked client matches the expected id. Deletes that user''s project grant, deletes the assignment only when their role is client, and clears developer_user_id only when it is that client.';

commit;
