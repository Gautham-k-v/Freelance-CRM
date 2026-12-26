-- Rollback for working-local Phase 10 Google authentication objects.
-- Do not run this file on hosted Supabase.
--
-- Fail-closed rollback contract:
-- 1. Set [auth] enable_signup = false and disable the before-user-created hook.
-- 2. Restart local Auth.
-- 3. Then run this file.
-- This file leaves a native-signup guard in place so email registration stays
-- closed even if Auth signup is still enabled.

begin;

drop trigger if exists guard_auth_user_provisioning on auth.users;

create or replace function public.guard_auth_user_provisioning()
returns trigger
language plpgsql
security definer
set search_path = public
as $function$
declare
  current_user_row auth.users%rowtype;
begin
  if session_user in ('postgres', 'supabase_admin') then
    return new;
  end if;

  select *
  into current_user_row
  from auth.users
  where id = new.id;

  if not found then
    return new;
  end if;

  if current_user_row.invited_at is not null then
    return new;
  end if;

  if coalesce(current_user_row.raw_app_meta_data ->> 'crm_provisioned', '') <> '' then
    return new;
  end if;

  if coalesce(current_user_row.raw_app_meta_data ->> 'provider', '') = 'google' then
    raise exception 'Google account creation requires a trusted registration request.';
  end if;

  raise exception 'Native email registration is closed.';
end;
$function$;

alter function public.guard_auth_user_provisioning() owner to postgres;
revoke all on function public.guard_auth_user_provisioning() from public, anon, authenticated, service_role;
grant execute on function public.guard_auth_user_provisioning() to postgres, supabase_auth_admin;

create constraint trigger guard_auth_user_provisioning
after insert on auth.users
deferrable initially deferred
for each row
execute function public.guard_auth_user_provisioning();

drop function if exists public.hook_guard_auth_user_created(jsonb);
drop function if exists public.consume_google_registration_intent(uuid, text, text, uuid);
drop function if exists public.google_registration_intent_is_open();
drop function if exists public.record_google_registration_ready(uuid);
drop function if exists public.profile_credential_is_ready(uuid);
drop function if exists public.profile_google_credential_is_ready(uuid);
drop function if exists public.google_identity_is_verified(uuid);
drop table if exists public.google_registration_intents;

alter table public.registration_setup_state
  drop column if exists google_ready_at;

commit;
