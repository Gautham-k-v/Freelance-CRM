-- Limit who a project grant can authorize.
-- Run this by hand in the local SQL Editor after supabase/local/reassign_project_client.sql.
-- It is not one of the 37 editor scripts and not one of the 12 migrations.
--
-- The trigger rejects a new or updated access_grants row unless its resource is
-- projects and the recipient profile role is client or developer. The recipient
-- is public.profiles.id = NEW.user_id.
-- can_read_record(text, text) keeps the client and developer project paths.
-- A grant is consulted only when the requested resource is projects.
-- Leads, payments, notes, and users grants are not read.
-- After the active-status and active-admin checks, any other role returns false
-- before a project grant, project assignment, client_user_id, or developer_user_id
-- is considered. A later role change therefore cannot keep using an old grant.
-- An active admin still reads through is_admin(), which is checked first.
-- This file does not delete access_grants rows and does not change policies,
-- reassign_project_client, or revoke_project_access.
-- Review existing non-project rows with
-- supabase/local/access_grants_non_project_audit.sql. That query is separate
-- and does not belong in this transaction.
-- Running this file again installs the same functions and trigger.
-- Do not run it against the hosted project.

begin;

do $preflight$
declare
  user_id_type text;
  resource_type text;
  profile_id_type text;
  role_type text;
  reader regprocedure;
begin
  if to_regclass('public.access_grants') is null
    or to_regclass('public.profiles') is null
  then
    raise exception 'access_grants or profiles was not found. The grant restriction was not created.';
  end if;

  if to_regprocedure('public.app_role()') is null
    or to_regprocedure('public.profile_status()') is null
    or to_regprocedure('public.is_admin()') is null
    or to_regprocedure('public.is_project_member(text)') is null
  then
    raise exception 'app_role(), profile_status(), is_admin(), or is_project_member(text) was not found. The grant restriction was not created.';
  end if;

  reader := to_regprocedure('public.can_read_record(text, text)');
  if reader is null then
    raise exception 'public.can_read_record(text, text) was not found. The grant restriction was not created.';
  end if;
  if not exists (
    select 1
    from pg_proc
    where oid = reader
      and prosecdef
  ) then
    raise exception 'public.can_read_record(text, text) is not security definer. The grant restriction was not created.';
  end if;

  select pg_catalog.format_type(attribute.atttypid, attribute.atttypmod)
    into user_id_type
  from pg_catalog.pg_attribute as attribute
  where attribute.attrelid = 'public.access_grants'::regclass
    and attribute.attname = 'user_id'
    and not attribute.attisdropped;
  if user_id_type is distinct from 'uuid' then
    raise exception 'public.access_grants.user_id is not uuid. The grant restriction was not created.';
  end if;

  select pg_catalog.format_type(attribute.atttypid, attribute.atttypmod)
    into resource_type
  from pg_catalog.pg_attribute as attribute
  where attribute.attrelid = 'public.access_grants'::regclass
    and attribute.attname = 'resource'
    and not attribute.attisdropped;
  if resource_type is distinct from 'text' then
    raise exception 'public.access_grants.resource is not text. The grant restriction was not created.';
  end if;

  select pg_catalog.format_type(attribute.atttypid, attribute.atttypmod)
    into profile_id_type
  from pg_catalog.pg_attribute as attribute
  where attribute.attrelid = 'public.profiles'::regclass
    and attribute.attname = 'id'
    and not attribute.attisdropped;
  if profile_id_type is distinct from 'uuid' then
    raise exception 'public.profiles.id is not uuid. The grant restriction was not created.';
  end if;

  select pg_catalog.format_type(attribute.atttypid, attribute.atttypmod)
    into role_type
  from pg_catalog.pg_attribute as attribute
  where attribute.attrelid = 'public.profiles'::regclass
    and attribute.attname = 'role'
    and not attribute.attisdropped;
  if role_type is distinct from 'text' then
    raise exception 'public.profiles.role is not text. The grant restriction was not created.';
  end if;
end
$preflight$;

create or replace function public.access_grants_limit_recipient()
returns trigger
language plpgsql
security invoker
set search_path = pg_catalog
as $function$
declare
  recipient_role text;
begin
  if tg_op is null or tg_op not in ('INSERT', 'UPDATE') then
    raise exception 'access_grants_limit_recipient can only run as an insert or update trigger.';
  end if;

  if new.resource is distinct from 'projects' then
    raise exception 'Access grants are limited to projects for clients and developers.';
  end if;

  select profiles.role
    into recipient_role
  from public.profiles
  where profiles.id = new.user_id;

  if recipient_role is distinct from 'client'
    and recipient_role is distinct from 'developer'
  then
    raise exception 'Access grants are limited to projects for clients and developers.';
  end if;

  return new;
end;
$function$;

alter function public.access_grants_limit_recipient() owner to postgres;

revoke all on function public.access_grants_limit_recipient() from public;
revoke all on function public.access_grants_limit_recipient() from anon;
revoke all on function public.access_grants_limit_recipient() from service_role;
grant execute on function public.access_grants_limit_recipient() to postgres, authenticated;

comment on function public.access_grants_limit_recipient() is
  'Rejects an access grant unless it is a project grant for a client or developer profile.';

drop trigger if exists access_grants_limit_recipient on public.access_grants;
create trigger access_grants_limit_recipient
  before insert or update on public.access_grants
  for each row execute function public.access_grants_limit_recipient();

-- The account_status.sql body, with two gates:
-- only an active client or developer continues past is_admin(), and
-- access_grants is read only for resource = 'projects'.
-- Assignment, client_user_id, and developer_user_id stay as they were.
-- A hidden profile role fails closed because a missing role is not client or developer.
create or replace function public.can_read_record(resource text, record_id text)
returns boolean
language plpgsql
stable
security definer
set search_path = pg_catalog
as $function$
declare
  allowed boolean;
  caller_role text;
begin
  if public.profile_status() is distinct from 'active' then
    return false;
  end if;

  if public.is_admin() then
    return true;
  end if;

  caller_role := public.app_role();
  if caller_role is distinct from 'client'
    and caller_role is distinct from 'developer'
  then
    return false;
  end if;

  if resource = 'projects' then
    select exists (
      select 1
      from public.access_grants
      where access_grants.user_id = auth.uid()
        and access_grants.resource = 'projects'
        and access_grants.record_id = can_read_record.record_id
    ) into allowed;

    if allowed then
      return true;
    end if;
  end if;

  if resource = 'projects' and public.is_project_member(record_id) then
    return true;
  end if;

  if resource is distinct from 'projects' or to_regclass('public.projects') is null then
    return false;
  end if;

  begin
    execute $sql$
      select exists (
        select 1
        from public.projects
        where id::text = $1
          and (client_user_id = auth.uid() or developer_user_id = auth.uid())
      )
    $sql$
    into allowed
    using record_id;
  exception
    when undefined_column or undefined_table then
      return false;
  end;

  return coalesce(allowed, false);
end;
$function$;

alter function public.can_read_record(text, text) owner to postgres;

revoke all on function public.can_read_record(text, text) from public;
revoke all on function public.can_read_record(text, text) from anon;
revoke all on function public.can_read_record(text, text) from service_role;
grant execute on function public.can_read_record(text, text) to authenticated;

comment on function public.can_read_record(text, text) is
  'Active admin, or an active client or developer through a project grant, project membership, client_user_id, or developer_user_id.';

commit;
