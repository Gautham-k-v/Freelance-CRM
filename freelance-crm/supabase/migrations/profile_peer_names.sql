-- SEC-05 peer profile names.
-- Run this after supabase/client_portal.sql and supabase/employer_portal_security.sql.
-- It drops only profiles_select_peers.
-- profiles_select remains: a caller can read their own profile, and an active
-- admin can read profile rows. Insert and update policies are not changed.
-- It does not change clients_select, employees_select, or employers_select.
-- Do not run it against production from this change.
-- Do not re-run supabase/employer_management.sql after supabase/employer_portal_security.sql.
-- That older file restores an employer self-read of employers.notes.

begin;

do $preflight$
begin
  if to_regclass('public.profiles') is null then
    raise exception 'public.profiles was not found.';
  end if;

  if to_regprocedure('public.shares_project(uuid)') is null
    or to_regprocedure('public.profile_status()') is null
    or to_regprocedure('auth.uid()') is null
    or to_regprocedure('auth.role()') is null
  then
    raise exception 'shares_project(uuid), profile_status(), auth.uid(), or auth.role() was not found.';
  end if;
end
$preflight$;

drop policy if exists profiles_select_peers on public.profiles;

-- shares_project() allows an admin, a shared project grant, or the client and
-- lead developer on the same project. It does not check that the caller is
-- active, so this function rejects an inactive caller before that lookup.
create or replace function public.profile_peer_names(target_ids uuid[])
returns table (
  id uuid,
  full_name text
)
language plpgsql
stable
security definer
set search_path = public
as $function$
begin
  if auth.uid() is null or auth.role() is distinct from 'authenticated' then
    raise exception 'Sign in before reading project member names.';
  end if;

  if public.profile_status() is distinct from 'active' then
    raise exception 'An active account is required to read project member names.';
  end if;

  if target_ids is null then
    return;
  end if;

  return query
  select profiles.id, profiles.full_name
  from public.profiles
  where profiles.id = any(target_ids)
    and public.shares_project(profiles.id);
end;
$function$;

alter function public.profile_peer_names(uuid[]) owner to postgres;

revoke all on function public.profile_peer_names(uuid[]) from public;
revoke all on function public.profile_peer_names(uuid[]) from anon;
revoke all on function public.profile_peer_names(uuid[]) from service_role;
grant execute on function public.profile_peer_names(uuid[]) to authenticated;

commit;
