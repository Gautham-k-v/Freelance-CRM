-- Disposable Auth-guard installation for Phase 10A safety tests.
-- This file installs only the Auth signup controls. It is not a working-local
-- CRM schema install. Do not run this file on hosted Supabase.

begin;

create table if not exists public.invitation_email_claims (
  email text primary key,
  claimed_at timestamptz not null default now(),
  actor_id uuid not null
);

create table if not exists public.google_registration_intents (
  id uuid primary key default gen_random_uuid(),
  role text not null,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null,
  consumed_at timestamptz,
  consumed_by uuid,
  secret_hash text,
  constraint google_registration_intents_role_check check (role in ('developer', 'employer'))
);

create or replace function public.google_registration_intent_is_open()
returns boolean
language sql
stable
security definer
set search_path = public
as $function$
  select exists (
    select 1
    from public.google_registration_intents
    where consumed_at is null
      and expires_at > now()
      and secret_hash is not null
  );
$function$;

alter function public.google_registration_intent_is_open() owner to postgres;
revoke all on function public.google_registration_intent_is_open() from public, anon, authenticated, service_role;
grant execute on function public.google_registration_intent_is_open() to postgres, supabase_auth_admin;

create or replace function public.hook_guard_auth_user_created(event jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $function$
declare
  provider_name text;
  provisioned text;
  signup_email text;
begin
  provider_name := coalesce(event -> 'user' -> 'app_metadata' ->> 'provider', '');
  provisioned := coalesce(event -> 'user' -> 'app_metadata' ->> 'crm_provisioned', '');
  signup_email := lower(btrim(coalesce(event -> 'user' ->> 'email', '')));

  if provider_name = 'google' then
    if provisioned <> '' then
      return '{}'::jsonb;
    end if;
    return jsonb_build_object(
      'error', jsonb_build_object(
        'message', 'Google account creation requires a trusted registration request.',
        'http_code', 403
      )
    );
  end if;

  if provisioned <> '' then
    return '{}'::jsonb;
  end if;

  if signup_email <> ''
    and to_regclass('public.invitation_email_claims') is not null
    and exists (
      select 1
      from public.invitation_email_claims
      where invitation_email_claims.email = signup_email
        and invitation_email_claims.claimed_at > now() - interval '15 minutes'
    )
  then
    return '{}'::jsonb;
  end if;

  return jsonb_build_object(
    'error', jsonb_build_object(
      'message', 'Native email registration is closed.',
      'http_code', 403
    )
  );
end;
$function$;

alter function public.hook_guard_auth_user_created(jsonb) owner to postgres;
revoke all on function public.hook_guard_auth_user_created(jsonb) from public, anon, authenticated;
grant execute on function public.hook_guard_auth_user_created(jsonb) to postgres, supabase_auth_admin;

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
    if coalesce(current_user_row.raw_app_meta_data ->> 'crm_provisioned', '') <> '' then
      return new;
    end if;
    raise exception 'Google account creation requires a trusted registration request.';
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

commit;
