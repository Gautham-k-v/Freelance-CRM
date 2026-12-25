-- Apply the approved Authentication Phase 1 profile privilege hardening
-- to the disposable concurrency database only.
--
-- This file refuses the working database and any other database.
-- It does not restore privileges, change RLS, rewrite rows, or touch rehearsal
-- containers. Future disposable catalogs that are copied from working-local
-- after Phase 1 already contain this hardening. Run this file when a disposable
-- catalog was cloned before that change.
--
-- Rollback for this database only is
-- supabase/local/auth_phase1_profile_privileges_disposable_rollback.sql.

begin;

do $preflight$
begin
  if current_database() is distinct from 'freelance_crm_concurrency_test' then
    raise exception 'Refusing profile privilege sync. Current database is %.', current_database();
  end if;
  if current_user is distinct from 'postgres' then
    raise exception 'Refusing profile privilege sync. Current user is %.', current_user;
  end if;
  if to_regclass('public.profiles') is null then
    raise exception 'public.profiles was not found. Profile privileges were not changed.';
  end if;
  if not exists (
    select 1 from pg_policies
    where schemaname = 'public' and tablename = 'profiles' and policyname = 'profiles_select'
  ) or not exists (
    select 1 from pg_policies
    where schemaname = 'public' and tablename = 'profiles' and policyname = 'profiles_update_self'
  ) or not exists (
    select 1 from pg_policies
    where schemaname = 'public' and tablename = 'profiles' and policyname = 'profiles_update_admin'
  ) then
    raise exception 'profiles SELECT/UPDATE policies are not the expected set. Profile privileges were not changed.';
  end if;
end
$preflight$;

revoke truncate, insert, delete, trigger, references, maintain
  on table public.profiles
  from public, anon, authenticated;

grant select, update on table public.profiles to authenticated;

revoke all on table public.profiles from anon, public;

commit;
