-- Authentication Phase 9: keep a chosen password on an unconfirmed account.
-- Apply on working-local and the disposable comparator database only.
-- Do not run this file on hosted Supabase.
--
-- GoTrue v2.198.0 POST /auth/v1/otp clears encrypted_password for an
-- unconfirmed user before it checks whether signup is disabled. Native signup
-- stays disabled, so that request returns 422 after the password is already
-- gone. Public registration stores the registrant password on the unconfirmed
-- user and confirms the email with a signup OTP, which does not clear the
-- password. This trigger restores a non-empty hash when an unconfirmed user
-- would otherwise lose it.

begin;

create or replace function public.preserve_unconfirmed_password()
returns trigger
language plpgsql
security definer
set search_path = public
as $function$
begin
  if old.email_confirmed_at is null
    and old.encrypted_password is not null
    and old.encrypted_password <> ''
    and (new.encrypted_password is null or new.encrypted_password = '')
  then
    new.encrypted_password := old.encrypted_password;
  end if;
  return new;
end;
$function$;

alter function public.preserve_unconfirmed_password() owner to postgres;
revoke all on function public.preserve_unconfirmed_password() from public, anon, authenticated, service_role;

drop trigger if exists preserve_unconfirmed_password on auth.users;
create trigger preserve_unconfirmed_password
before update of encrypted_password
on auth.users
for each row
execute function public.preserve_unconfirmed_password();

commit;
