-- Guarded project-client reassignment for the project editor.
-- Run this by hand in the local SQL Editor after
-- supabase/local/reassign_project_client.sql. It is not one of the 37 editor
-- scripts and not one of the 12 migrations.
--
-- The function runs as the signed-in admin (SECURITY INVOKER). It locks the
-- project and compares the locked client with the client the caller expects.
-- A mismatch raises before any grant, assignment, or project change. A match
-- calls public.reassign_project_client in the same transaction. This file does
-- not replace that function, clear_project_client, or revoke_project_access.
-- Do not run it against the hosted project.

begin;

do $preflight$
declare
  function_oid regprocedure;
  security_definer boolean;
  search_path_setting text;
  id_type text;
  id_not_null boolean;
  client_type text;
begin
  function_oid := to_regprocedure('public.reassign_project_client(text,uuid)');
  if function_oid is null then
    raise exception 'public.reassign_project_client(text, uuid) is not installed. The guarded wrapper was not created.';
  end if;

  select
    proc.prosecdef,
    (
      select btrim(split_part(config_item, '=', 2))
      from unnest(proc.proconfig) as config_item
      where split_part(config_item, '=', 1) = 'search_path'
      limit 1
    )
    into security_definer, search_path_setting
  from pg_proc as proc
  where proc.oid = function_oid;

  if not found or security_definer is null then
    raise exception 'reassign_project_client catalog row could not be read. The guarded wrapper was not created.';
  end if;

  if security_definer then
    raise exception 'reassign_project_client must be security invoker. The guarded wrapper was not created.';
  end if;

  if btrim(search_path_setting) is distinct from 'public' then
    raise exception 'reassign_project_client search_path must be public. The guarded wrapper was not created.';
  end if;

  if to_regprocedure('public.is_admin()') is null
    or to_regprocedure('auth.uid()') is null
    or to_regprocedure('auth.role()') is null
    or to_regclass('public.projects') is null
  then
    raise exception 'projects, is_admin(), auth.uid(), or auth.role() was not found. The guarded wrapper was not created.';
  end if;

  select pg_catalog.format_type(attribute.atttypid, attribute.atttypmod), attribute.attnotnull
    into id_type, id_not_null
  from pg_attribute as attribute
  where attribute.attrelid = 'public.projects'::regclass
    and attribute.attname = 'id'
    and not attribute.attisdropped;
  if id_type is distinct from 'integer' or id_not_null is not true then
    raise exception 'public.projects.id is not a required integer. The guarded wrapper was not created.';
  end if;

  select pg_catalog.format_type(attribute.atttypid, attribute.atttypmod)
    into client_type
  from pg_attribute as attribute
  where attribute.attrelid = 'public.projects'::regclass
    and attribute.attname = 'client_user_id'
    and not attribute.attisdropped;
  if client_type is distinct from 'uuid' then
    raise exception 'public.projects.client_user_id is not uuid. The guarded wrapper was not created.';
  end if;
end
$preflight$;

create or replace function public.reassign_project_client_expected(
  target_project_id text,
  expected_client_id uuid,
  target_client_id uuid
)
returns void
language plpgsql
volatile
security invoker
set search_path = public
as $function$
declare
  locked_id integer;
  locked_client uuid;
begin
  if auth.uid() is null or auth.role() is distinct from 'authenticated' then
    raise exception 'Sign in before reassigning a project client.';
  end if;

  if not public.is_admin() then
    raise exception 'An active admin is required to reassign a project client.';
  end if;

  if target_client_id is null then
    raise exception 'A client is required to reassign a project. Use clear_project_client to remove the association.';
  end if;

  if target_project_id is null
    or btrim(target_project_id) !~ '^[0-9]{1,10}$'
    or btrim(target_project_id)::numeric > 2147483647
    or btrim(target_project_id)::integer::text is distinct from btrim(target_project_id)
  then
    raise exception 'That project was not found.';
  end if;

  select projects.id, projects.client_user_id
    into locked_id, locked_client
  from public.projects
  where projects.id = btrim(target_project_id)::integer
  for update;

  if locked_id is null then
    raise exception 'That project was not found.';
  end if;

  if locked_client is distinct from expected_client_id then
    raise exception 'The project''s client association has changed. Refresh the project and try again.';
  end if;

  perform public.reassign_project_client(locked_id::text, target_client_id);
end;
$function$;

alter function public.reassign_project_client_expected(text, uuid, uuid) owner to postgres;

revoke all on function public.reassign_project_client_expected(text, uuid, uuid) from public;
revoke all on function public.reassign_project_client_expected(text, uuid, uuid) from anon;
revoke all on function public.reassign_project_client_expected(text, uuid, uuid) from service_role;
grant execute on function public.reassign_project_client_expected(text, uuid, uuid) to authenticated;

comment on function public.reassign_project_client_expected(text, uuid, uuid) is
  'Reassigns one project client when the locked client matches the expected id. A mismatch raises before any change. A match calls reassign_project_client in the same transaction.';

commit;
