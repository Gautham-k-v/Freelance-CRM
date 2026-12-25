-- Authentication Phase 10: Google OAuth, One-Tap, and Google-only credential readiness.
-- Apply on working-local and the disposable comparator database only.
-- Do not run this file on hosted Supabase.
--
-- Native email signup stays closed by a deferred Auth insert guard.
-- Google may create an Auth user. CRM role assignment stays on the trusted
-- registration function. Google-only accounts do not receive a fabricated password.

begin;

alter table public.registration_setup_state
  add column if not exists google_ready_at timestamptz;

create table if not exists public.google_registration_intents (
  id uuid primary key default gen_random_uuid(),
  role text not null,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null,
  consumed_at timestamptz,
  consumed_by uuid references auth.users(id) on delete set null,
  constraint google_registration_intents_role_check check (role in ('developer', 'employer'))
);

alter table public.google_registration_intents enable row level security;
revoke all on table public.google_registration_intents from public, anon, authenticated, service_role;
grant select, insert, update, delete on table public.google_registration_intents to postgres, service_role;

create or replace function public.google_identity_is_verified(target uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $function$
  select exists (
    select 1
    from auth.users
    join auth.identities
      on identities.user_id = users.id
    where users.id = target
      and users.email_confirmed_at is not null
      and identities.provider = 'google'
      and (
        lower(coalesce(identities.identity_data ->> 'email_verified', '')) in ('true', 't', '1')
        or lower(coalesce(identities.identity_data ->> 'verified_email', '')) in ('true', 't', '1')
        or users.email_confirmed_at is not null
      )
  );
$function$;

alter function public.google_identity_is_verified(uuid) owner to postgres;
revoke all on function public.google_identity_is_verified(uuid) from public, anon, authenticated, service_role;

create or replace function public.profile_google_credential_is_ready(target uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $function$
  select public.google_identity_is_verified(target)
    and exists (
      select 1
      from public.profiles
      where profiles.id = target
        and profiles.account_origin = 'public'
        and profiles.role in ('developer', 'employer')
    )
    and exists (
      select 1
      from public.registration_setup_state
      where user_id = target
        and email_verified_at is not null
        and google_ready_at is not null
    );
$function$;

alter function public.profile_google_credential_is_ready(uuid) owner to postgres;
revoke all on function public.profile_google_credential_is_ready(uuid) from public, anon, authenticated, service_role;

create or replace function public.profile_credential_is_ready(target uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $function$
  select public.profile_password_is_ready(target)
      or public.profile_google_credential_is_ready(target);
$function$;

alter function public.profile_credential_is_ready(uuid) owner to postgres;
revoke all on function public.profile_credential_is_ready(uuid) from public, anon, authenticated, service_role;

create or replace function public.record_google_registration_ready(target uuid)
returns void
language plpgsql
security definer
set search_path = public
as $function$
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'Google registration readiness can be recorded only by the server.';
  end if;
  if target is null or not public.google_identity_is_verified(target) then
    raise exception 'Google registration needs a verified Google email.';
  end if;
  insert into public.registration_setup_state (user_id, email_verified_at, google_ready_at)
  values (target, now(), now())
  on conflict (user_id) do update
    set email_verified_at = coalesce(public.registration_setup_state.email_verified_at, excluded.email_verified_at),
        google_ready_at = coalesce(public.registration_setup_state.google_ready_at, excluded.google_ready_at);
end;
$function$;

alter function public.record_google_registration_ready(uuid) owner to postgres;
revoke all on function public.record_google_registration_ready(uuid) from public, anon, authenticated;
grant execute on function public.record_google_registration_ready(uuid) to postgres, service_role;

create or replace function public.guard_auth_user_provisioning()
returns trigger
language plpgsql
security definer
set search_path = public
as $function$
declare
  current_user_row auth.users%rowtype;
  provider_name text;
begin
  -- SECURITY DEFINER makes current_user the function owner. session_user is
  -- the login role, so GoTrue stays subject to this guard.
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

  provider_name := coalesce(current_user_row.raw_app_meta_data ->> 'provider', '');

  if provider_name = 'google' then
    return new;
  end if;

  if current_user_row.invited_at is not null then
    return new;
  end if;

  if coalesce(current_user_row.raw_app_meta_data ->> 'crm_provisioned', '') <> '' then
    return new;
  end if;

  raise exception 'Native email registration is closed.';
end;
$function$;

alter function public.guard_auth_user_provisioning() owner to postgres;
revoke all on function public.guard_auth_user_provisioning() from public, anon, authenticated, service_role;
grant execute on function public.guard_auth_user_provisioning() to postgres, supabase_auth_admin;

drop trigger if exists guard_auth_user_provisioning on auth.users;
create constraint trigger guard_auth_user_provisioning
after insert on auth.users
deferrable initially deferred
for each row
execute function public.guard_auth_user_provisioning();

create or replace function public.profiles_guard_account_access()
returns trigger
language plpgsql
security definer
set search_path = public
as $function$
begin
  if old.status = 'pending_approval'
    and new.status = 'active'
    and not public.profile_credential_is_ready(new.id)
  then
    raise exception 'A password or verified Google credential must be ready before this account can become active.';
  end if;

  if old.status = 'pending_approval'
    and new.status = 'active'
    and old.account_origin = 'public'
    and not exists (
      select 1
      from public.registration_setup_state
      where user_id = new.id
        and email_verified_at is not null
        and (
          password_ready_at is not null
          or google_ready_at is not null
        )
    )
  then
    raise exception 'Public registration must finish email verification and credential setup before approval.';
  end if;

  if old.status = 'pending_verification'
    and new.status = 'active'
  then
    raise exception 'That account status change is not allowed.';
  end if;

  if auth.uid() is null then
    return new;
  end if;

  if new.account_origin is distinct from old.account_origin then
    raise exception 'You cannot change your own role or status.';
  end if;

  if new.id = auth.uid()
    and (
      new.role is distinct from old.role
      or new.status is distinct from old.status
    )
    and (
      current_setting('crm.invite_activation', true) is distinct from 'on'
      or old.role is distinct from new.role
      or (
        old.role is distinct from 'client'
        and old.role is distinct from 'developer'
        and old.role is distinct from 'employer'
      )
      or old.status is distinct from 'pending_approval'
      or new.status is distinct from 'active'
    )
    and (
      current_setting('crm.public_password_setup', true) is distinct from 'on'
      or old.account_origin is distinct from 'public'
      or old.role is distinct from new.role
      or old.status is distinct from 'pending_verification'
      or new.status is distinct from 'pending_approval'
    )
  then
    raise exception 'You cannot change your own role or status.';
  end if;

  if new.status is distinct from old.status
    and not (
      (old.status = 'pending_verification' and new.status = 'rejected')
      or (
        old.status = 'pending_verification'
        and new.status = 'pending_approval'
        and old.account_origin = 'public'
        and current_setting('crm.public_password_setup', true) = 'on'
      )
      or (old.status = 'pending_approval' and new.status in ('active', 'rejected'))
      or (old.status = 'active' and new.status = 'inactive')
      or (old.status = 'inactive' and new.status = 'active')
      or (old.status = 'rejected' and new.status = 'pending_approval')
    )
  then
    raise exception 'That account status change is not allowed.';
  end if;

  if old.role = 'admin'
    and old.status = 'active'
    and (
      new.role is distinct from 'admin'
      or new.status is distinct from 'active'
    )
    and not exists (
      select 1
      from public.profiles
      where profiles.id <> old.id
        and profiles.role = 'admin'
        and profiles.status = 'active'
    )
  then
    raise exception 'The last active administrator cannot be changed.';
  end if;

  return new;
end;
$function$;

alter function public.profiles_guard_account_access() owner to postgres;
revoke all on function public.profiles_guard_account_access() from public;
revoke all on function public.profiles_guard_account_access() from anon;
revoke all on function public.profiles_guard_account_access() from service_role;
grant execute on function public.profiles_guard_account_access() to postgres;
grant execute on function public.profiles_guard_account_access() to authenticated;

commit;
