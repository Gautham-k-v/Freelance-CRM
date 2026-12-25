-- Rollback for the Phase 9 unconfirmed-password guard.
-- Do not run this file on hosted Supabase.

begin;

drop trigger if exists preserve_unconfirmed_password on auth.users;
drop function if exists public.preserve_unconfirmed_password();

commit;
