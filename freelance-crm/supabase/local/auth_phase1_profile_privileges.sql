-- Authentication Phase 1: narrow public.profiles privileges.
-- Run this by hand on the working-local database only.
-- It is not one of the 37 editor scripts and not one of the 12 migrations.
--
-- Inspection before this file:
-- auth_access.sql grants authenticated SELECT and UPDATE on public.profiles.
-- Default local grants later left authenticated with INSERT, DELETE, TRUNCATE,
-- TRIGGER, REFERENCES, and MAINTAIN. RLS has SELECT and UPDATE policies only.
-- TRUNCATE is outside RLS. The application never inserts or deletes profiles
-- from the browser. handle_new_user() inserts as the function owner.
-- Invite functions update profiles through the signed-in admin session.
-- Auth user deletion cascades to profiles.
--
-- This file revokes TRUNCATE, INSERT, DELETE, TRIGGER, REFERENCES, and MAINTAIN
-- from PUBLIC, anon, and authenticated. It keeps SELECT and UPDATE for
-- authenticated. It does not change RLS, functions, triggers, or rows.
-- service_role keeps its existing grants for Auth administration.
--
-- Rollback is supabase/local/auth_phase1_profile_privileges_rollback.sql.
-- Do not run this file on hosted Supabase.

begin;

do $preflight$
begin
  if to_regclass('public.profiles') is null then
    raise exception 'public.profiles was not found. Profile privileges were not changed.';
  end if;

  if not exists (
    select 1
    from pg_policies
    where schemaname = 'public'
      and tablename = 'profiles'
      and policyname = 'profiles_select'
  ) or not exists (
    select 1
    from pg_policies
    where schemaname = 'public'
      and tablename = 'profiles'
      and policyname = 'profiles_update_self'
  ) or not exists (
    select 1
    from pg_policies
    where schemaname = 'public'
      and tablename = 'profiles'
      and policyname = 'profiles_update_admin'
  ) then
    raise exception 'profiles SELECT/UPDATE policies are not the expected set. Profile privileges were not changed.';
  end if;

  if to_regprocedure('public.activate_invited_account()') is null
    or to_regprocedure('public.is_admin()') is null
    or to_regprocedure('public.handle_new_user()') is null
  then
    raise exception 'Required authentication functions are missing. Profile privileges were not changed.';
  end if;
end
$preflight$;

revoke truncate, insert, delete, trigger, references, maintain
  on table public.profiles
  from public, anon, authenticated;

grant select, update on table public.profiles to authenticated;

revoke all on table public.profiles from anon, public;

commit;
