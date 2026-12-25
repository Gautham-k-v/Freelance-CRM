-- Authentication Phase 9: remove the unsafe unconfirmed-password guard.
-- Apply on working-local and the disposable comparator database only.
-- Do not run this file on hosted Supabase.
--
-- preserve_unconfirmed_password restored any non-empty hash when an
-- unconfirmed auth.users row was cleared. GoTrue may intentionally remove
-- that hash during native OTP, identity linking, or other credential
-- lifecycle events. The trigger cannot tell those events apart, so this
-- forward correction drops it. Do not reinstall the guard.

begin;

drop trigger if exists preserve_unconfirmed_password on auth.users;
drop function if exists public.preserve_unconfirmed_password();

commit;
