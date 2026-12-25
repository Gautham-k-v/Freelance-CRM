-- Reject a new project client who is not an active client.
-- Run this by hand in the local SQL Editor after the 12 migrations in
-- SQL_EXECUTION_ORDER.md. It is not one of the 37 editor scripts and not one
-- of the 12 migrations.
--
-- The trigger is the database rule for every insert and every update that
-- sets projects.client_user_id. It does not replace reassign_project_client(),
-- reassign_project_client_expected(), clear_project_client(), or
-- revoke_project_access(). Those definitions stay as they are.
--
-- A null client and an unchanged client are allowed, including an inactive
-- client who is already assigned. A different non-null client must be a
-- visible profile with role client and status active. No clients satellite
-- row is required. Existing rows are not repaired or deleted.
--
-- A new non-null client is read with SELECT FOR SHARE. The lock is held until
-- the transaction ends. After a wait, READ COMMITTED returns the latest
-- committed role and status. A concurrent deactivation, rejection, or role
-- change cannot pass eligibility on a stale unlocked read.
--
-- The function runs as the caller (SECURITY INVOKER). An authenticated admin
-- can read and lock the target through profiles_select, profiles_update_admin,
-- and the existing SELECT and UPDATE grants on public.profiles. A hidden or
-- missing profile fails closed. If reassignment deletes a grant or membership
-- and this trigger then rejects the project update, that exception rolls the
-- whole calling transaction back.
-- Re-running this file after supabase/local/project_client_eligibility_concurrency.sql
-- keeps the locking definition. An older copy of this file restores the
-- unlocked read. Do not run it against the hosted project.

begin;

do $preflight$
declare
  existing_function text;
begin
  if to_regclass('public.projects') is null
    or to_regclass('public.profiles') is null
  then
    raise exception 'public.projects or public.profiles was not found. The client eligibility trigger was not created.';
  end if;

  if not exists (
    select 1
    from pg_attribute as attribute
    join pg_type as column_type on column_type.oid = attribute.atttypid
    where attribute.attrelid = 'public.projects'::regclass
      and attribute.attname = 'client_user_id'
      and not attribute.attisdropped
      and column_type.typname = 'uuid'
  ) then
    raise exception 'public.projects.client_user_id is not uuid. The client eligibility trigger was not created.';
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
    raise exception 'public.profiles does not have required uuid id, text role, and required text status. The client eligibility trigger was not created.';
  end if;

  if not exists (
    select 1
    from pg_class
    where oid = 'public.profiles'::regclass
      and relrowsecurity
  ) or not exists (
    select 1
    from pg_policies
    where schemaname = 'public'
      and tablename = 'profiles'
      and policyname = 'profiles_select'
      and cmd = 'SELECT'
      and 'authenticated' = any (roles)
      and coalesce(qual, '') ilike '%is_admin()%'
  ) then
    raise exception 'profiles_select does not let an authenticated caller read a profile through is_admin(). The client eligibility trigger was not created.';
  end if;

  select routine.proname
    into existing_function
  from pg_trigger as project_trigger
  join pg_proc as routine on routine.oid = project_trigger.tgfoid
  where project_trigger.tgrelid = 'public.projects'::regclass
    and project_trigger.tgname = 'projects_guard_client_eligibility'
    and not project_trigger.tgisinternal;

  if existing_function is not null
    and existing_function is distinct from 'projects_guard_client_eligibility'
  then
    raise exception 'projects_guard_client_eligibility already calls a different function. The client eligibility trigger was not created.';
  end if;
end
$preflight$;

create or replace function public.projects_guard_client_eligibility()
returns trigger
language plpgsql
security invoker
set search_path = public
as $function$
declare
  client_role text;
  client_status text;
begin
  if tg_op = 'UPDATE'
    and new.client_user_id is not distinct from old.client_user_id
  then
    return new;
  end if;

  if new.client_user_id is null then
    return new;
  end if;

  -- Lock the target profile until this transaction ends. After a wait,
  -- READ COMMITTED returns the latest committed role and status.
  select profiles.role, profiles.status
    into client_role, client_status
  from public.profiles
  where profiles.id = new.client_user_id
  for share;

  if client_role is distinct from 'client'
    or client_status is distinct from 'active'
  then
    raise exception 'Choose a client account. Only active clients can be newly assigned to projects.';
  end if;

  return new;
end;
$function$;

alter function public.projects_guard_client_eligibility() owner to postgres;

revoke all on function public.projects_guard_client_eligibility() from public;
revoke all on function public.projects_guard_client_eligibility() from anon;
revoke all on function public.projects_guard_client_eligibility() from service_role;
grant execute on function public.projects_guard_client_eligibility() to postgres, authenticated;

comment on function public.projects_guard_client_eligibility() is
  'Allows a null or unchanged project client. A new client must be a visible profile with role client and status active. The target profile is locked FOR SHARE until the transaction ends.';

drop trigger if exists projects_guard_client_eligibility on public.projects;
create trigger projects_guard_client_eligibility
  before insert or update of client_user_id on public.projects
  for each row execute function public.projects_guard_client_eligibility();

comment on trigger projects_guard_client_eligibility on public.projects is
  'Rejects a new client_user_id that is not an active client. An unchanged client, a null client, and every other column stay as written.';

do $postflight$
declare
  function_oid oid := to_regprocedure('public.projects_guard_client_eligibility()');
  function_owner name;
  function_definer boolean;
  function_config text[];
  client_column smallint;
  trigger_type smallint;
  trigger_enabled text;
  first_column smallint;
  second_column smallint;
begin
  if function_oid is null then
    raise exception 'projects_guard_client_eligibility() was not created.';
  end if;

  select owner_role.rolname, routine.prosecdef, routine.proconfig
    into function_owner, function_definer, function_config
  from pg_proc as routine
  join pg_roles as owner_role on owner_role.oid = routine.proowner
  where routine.oid = function_oid;

  if function_owner is distinct from 'postgres'
    or function_definer is distinct from false
    or function_config is distinct from array['search_path=public']::text[]
  then
    raise exception 'projects_guard_client_eligibility() is not an invoker function owned by postgres with search_path public.';
  end if;

  if position('for share' in lower(pg_get_functiondef(function_oid))) = 0 then
    raise exception 'projects_guard_client_eligibility() does not lock the target profile FOR SHARE.';
  end if;

  if not has_function_privilege('authenticated', function_oid, 'EXECUTE')
    or not has_function_privilege('postgres', function_oid, 'EXECUTE')
    or has_function_privilege('anon', function_oid, 'EXECUTE')
    or has_function_privilege('public', function_oid, 'EXECUTE')
    or has_function_privilege('service_role', function_oid, 'EXECUTE')
  then
    raise exception 'projects_guard_client_eligibility() execution privileges are not limited to postgres and authenticated.';
  end if;

  select attribute.attnum
    into client_column
  from pg_attribute as attribute
  where attribute.attrelid = 'public.projects'::regclass
    and attribute.attname = 'client_user_id'
    and not attribute.attisdropped;

  -- tgattr is an int2vector. Its first element is at subscript 0, unlike a
  -- normal smallint array. Comparing the vector with array[attnum] is distinct
  -- even when both contain the same column.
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
    and project_trigger.tgfoid = function_oid;

  -- tgtype: 1 row, 2 before, 4 insert, 8 delete, 16 update, 32 truncate, 64 instead.
  -- AFTER is the absence of the before and instead bits. Ordinary firing is tgenabled O.
  if trigger_type is null
    or trigger_enabled is distinct from 'O'
    or (trigger_type & 1) <> 1
    or (trigger_type & 2) <> 2
    or (trigger_type & 4) <> 4
    or (trigger_type & 16) <> 16
    or (trigger_type & 8) <> 0
    or (trigger_type & 32) <> 0
    or (trigger_type & 64) <> 0
    or (trigger_type & ~(1 | 2 | 4 | 8 | 16 | 32 | 64)) <> 0
    or client_column is null
    or first_column is distinct from client_column
    or second_column is not null
  then
    raise exception 'projects_guard_client_eligibility is not a before insert or update of client_user_id trigger.';
  end if;
end
$postflight$;

commit;
