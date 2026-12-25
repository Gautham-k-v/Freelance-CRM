-- Rollback for supabase/local/auth_phase1_profile_privileges.sql.
-- Restores the working-local grants observed before Authentication Phase 1.
-- Do not run this on hosted Supabase.

begin;

grant select, insert, update, delete, truncate, trigger, references, maintain
  on table public.profiles
  to authenticated;

commit;
