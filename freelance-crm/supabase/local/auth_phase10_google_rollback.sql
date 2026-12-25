-- Rollback for working-local Phase 10 Google authentication objects.
-- Do not run this file on hosted Supabase.

begin;

drop trigger if exists guard_auth_user_provisioning on auth.users;
drop function if exists public.guard_auth_user_provisioning();
drop function if exists public.record_google_registration_ready(uuid);
drop function if exists public.profile_credential_is_ready(uuid);
drop function if exists public.profile_google_credential_is_ready(uuid);
drop function if exists public.google_identity_is_verified(uuid);
drop table if exists public.google_registration_intents;

alter table public.registration_setup_state
  drop column if exists google_ready_at;

commit;
