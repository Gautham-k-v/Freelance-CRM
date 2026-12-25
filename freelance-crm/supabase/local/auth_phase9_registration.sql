-- Authentication Phase 9: public developer/employer registration lifecycle.
-- Apply on working-local and the disposable comparator database only.
-- Do not run this file on hosted Supabase.
--
-- Native Auth signup stays disabled. This file adds trusted origin state,
-- registration rate-limit storage, and the pending_verification lifecycle.
-- Email confirmation does not open approval. Password setup after verification
-- moves the account to pending_approval. This file does not activate public
-- registrations.

begin;

alter table public.profiles
  add column if not exists account_origin text;

alter table public.profiles
  drop constraint if exists profiles_account_origin_check;

alter table public.profiles
  add constraint profiles_account_origin_check
  check (account_origin is null or account_origin in ('invite', 'public'));

create table if not exists public.registration_otp_state (
  email text primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  role text not null,
  last_sent_at timestamptz,
  send_count integer not null default 0,
  verify_attempts integer not null default 0,
  window_started_at timestamptz not null default now(),
  constraint registration_otp_state_role_check check (role in ('developer', 'employer')),
  constraint registration_otp_state_email_check check (email = lower(email)),
  constraint registration_otp_state_send_count_check check (send_count >= 0),
  constraint registration_otp_state_verify_attempts_check check (verify_attempts >= 0)
);

alter table public.registration_otp_state enable row level security;
revoke all on table public.registration_otp_state from public, anon, authenticated;
grant select, insert, update, delete on table public.registration_otp_state to postgres, service_role;

create table if not exists public.registration_rate_limits (
  bucket text not null,
  actor_key text not null,
  window_started_at timestamptz not null,
  request_count integer not null,
  primary key (bucket, actor_key),
  constraint registration_rate_limits_bucket_check check (bucket ~ '^[a-z_]{1,40}$'),
  constraint registration_rate_limits_count_check check (request_count > 0)
);

alter table public.registration_rate_limits enable row level security;
revoke all on table public.registration_rate_limits from public, anon, authenticated;
grant select, insert, update, delete on table public.registration_rate_limits to postgres, service_role;

create or replace function public.consume_registration_limit(
  p_bucket text,
  p_actor_key text,
  p_limit integer,
  p_window_seconds integer
)
returns boolean
language plpgsql
security definer
set search_path = public
as $function$
declare
  started_at timestamptz;
  seen_count integer;
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'Registration limits can be checked only by the server.';
  end if;

  if p_bucket is null
    or p_bucket !~ '^[a-z_]{1,40}$'
    or p_actor_key is null
    or length(p_actor_key) < 8
    or length(p_actor_key) > 128
    or p_limit is null
    or p_limit < 1
    or p_limit > 100
    or p_window_seconds is null
    or p_window_seconds < 30
    or p_window_seconds > 86400
  then
    raise exception 'The registration limit request is not valid.';
  end if;

  perform pg_advisory_xact_lock(hashtext(p_bucket), hashtext(p_actor_key));

  select limits.window_started_at, limits.request_count
    into started_at, seen_count
  from public.registration_rate_limits as limits
  where limits.bucket = p_bucket
    and limits.actor_key = p_actor_key
  for update;

  if started_at is null then
    insert into public.registration_rate_limits (bucket, actor_key, window_started_at, request_count)
    values (p_bucket, p_actor_key, now(), 1);
    return true;
  end if;

  if started_at <= now() - make_interval(secs => p_window_seconds) then
    update public.registration_rate_limits
    set window_started_at = now(),
        request_count = 1
    where bucket = p_bucket
      and actor_key = p_actor_key;
    return true;
  end if;

  if seen_count >= p_limit then
    return false;
  end if;

  update public.registration_rate_limits
  set request_count = request_count + 1
  where bucket = p_bucket
    and actor_key = p_actor_key;
  return true;
end;
$function$;

alter function public.consume_registration_limit(text, text, integer, integer) owner to postgres;
revoke all on function public.consume_registration_limit(text, text, integer, integer) from public, anon, authenticated;
grant execute on function public.consume_registration_limit(text, text, integer, integer) to postgres, service_role;

create or replace function public.claim_registration_otp_send(p_email text)
returns integer
language plpgsql
security definer
set search_path = public
as $function$
declare
  state public.registration_otp_state%rowtype;
  remaining integer;
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'Registration mail can be claimed only by the server.';
  end if;
  if p_email is null or p_email <> lower(p_email) or length(p_email) < 3 then
    raise exception 'The registration mail claim is not valid.';
  end if;

  select *
    into state
  from public.registration_otp_state
  where email = p_email
  for update;

  if not found then
    return -1;
  end if;

  if state.last_sent_at is not null then
    remaining := ceil(extract(epoch from (state.last_sent_at + interval '30 seconds' - now())));
    if remaining > 0 then
      return remaining;
    end if;
  end if;

  update public.registration_otp_state
  set last_sent_at = now(),
      send_count = send_count + 1,
      verify_attempts = 0
  where email = p_email;

  return 0;
end;
$function$;

alter function public.claim_registration_otp_send(text) owner to postgres;
revoke all on function public.claim_registration_otp_send(text) from public, anon, authenticated;
grant execute on function public.claim_registration_otp_send(text) to postgres, service_role;

create table if not exists public.registration_setup_state (
  user_id uuid primary key references auth.users(id) on delete cascade,
  email_verified_at timestamptz,
  password_ready_at timestamptz
);

alter table public.registration_setup_state enable row level security;
revoke all on table public.registration_setup_state from public, anon, authenticated, service_role;
grant select, insert, update, delete on table public.registration_setup_state to postgres;

create or replace function public.mark_public_email_verified(target uuid)
returns void
language plpgsql
security definer
set search_path = public
as $function$
begin
  if target is null then
    raise exception 'Verify the email on this account before continuing.';
  end if;

  if not exists (
    select 1
    from public.profiles
    join auth.users on users.id = profiles.id
    where profiles.id = target
      and profiles.account_origin = 'public'
      and profiles.role in ('developer', 'employer')
      and users.email_confirmed_at is not null
  ) then
    raise exception 'This account is not waiting for email verification.';
  end if;

  insert into public.registration_setup_state (user_id, email_verified_at)
  values (target, now())
  on conflict (user_id) do update
    set email_verified_at = coalesce(public.registration_setup_state.email_verified_at, excluded.email_verified_at);
end;
$function$;

alter function public.mark_public_email_verified(uuid) owner to postgres;
revoke all on function public.mark_public_email_verified(uuid) from public, anon, authenticated, service_role;

create or replace function public.complete_public_email_verification()
returns void
language plpgsql
security definer
set search_path = public
as $function$
declare
  account public.profiles%rowtype;
begin
  if auth.uid() is null or auth.role() is distinct from 'authenticated' then
    raise exception 'Verify the email on this account before continuing.';
  end if;

  select *
  into account
  from public.profiles
  where profiles.id = auth.uid()
  for update;

  if not found
    or account.account_origin is distinct from 'public'
    or account.role not in ('developer', 'employer')
    or account.status not in ('pending_verification', 'pending_approval')
  then
    raise exception 'This account is not waiting for email verification.';
  end if;

  if not exists (
    select 1
    from auth.users
    where users.id = auth.uid()
      and users.email_confirmed_at is not null
  ) then
    raise exception 'Verify the email on this account before continuing.';
  end if;

  perform public.mark_public_email_verified(auth.uid());
end;
$function$;

alter function public.complete_public_email_verification() owner to postgres;
revoke all on function public.complete_public_email_verification() from public, anon, service_role;
grant execute on function public.complete_public_email_verification() to postgres, authenticated;

create or replace function public.complete_public_password_setup()
returns void
language plpgsql
security definer
set search_path = public
as $function$
declare
  account public.profiles%rowtype;
  updated_count integer;
begin
  if auth.uid() is null or auth.role() is distinct from 'authenticated' then
    raise exception 'Sign in on the verified account before choosing a password.';
  end if;

  select *
  into account
  from public.profiles
  where profiles.id = auth.uid()
  for update;

  if not found
    or account.account_origin is distinct from 'public'
    or account.role not in ('developer', 'employer')
  then
    raise exception 'This account is not waiting for password setup.';
  end if;

  if account.status = 'pending_approval'
    and public.profile_password_is_ready(auth.uid())
  then
    insert into public.registration_setup_state (user_id, email_verified_at, password_ready_at)
    values (auth.uid(), now(), now())
    on conflict (user_id) do update
      set password_ready_at = coalesce(public.registration_setup_state.password_ready_at, excluded.password_ready_at);
    return;
  end if;

  if account.status is distinct from 'pending_verification' then
    raise exception 'This account is not waiting for password setup.';
  end if;

  if not exists (
    select 1
    from public.registration_setup_state
    where user_id = auth.uid()
      and email_verified_at is not null
  ) then
    raise exception 'Verify the email on this account before choosing a password.';
  end if;

  if not public.profile_password_is_ready(auth.uid()) then
    raise exception 'Choose a password before this account can wait for approval.';
  end if;

  insert into public.registration_setup_state (user_id, email_verified_at, password_ready_at)
  values (auth.uid(), now(), now())
  on conflict (user_id) do update
    set password_ready_at = coalesce(public.registration_setup_state.password_ready_at, now());

  perform set_config('crm.public_password_setup', 'on', true);

  update public.profiles
  set status = 'pending_approval'
  where profiles.id = auth.uid()
    and profiles.account_origin = 'public'
    and profiles.status = 'pending_verification'
    and profiles.role = account.role;

  get diagnostics updated_count = row_count;
  if updated_count <> 1 then
    raise exception 'This account is not waiting for password setup.';
  end if;
end;
$function$;

alter function public.complete_public_password_setup() owner to postgres;
revoke all on function public.complete_public_password_setup() from public, anon, service_role;
grant execute on function public.complete_public_password_setup() to postgres, authenticated;

create or replace function public.promote_confirmed_public_registration()
returns trigger
language plpgsql
security definer
set search_path = public
as $function$
begin
  if new.email_confirmed_at is null then
    return new;
  end if;
  if tg_op = 'UPDATE' and old.email_confirmed_at is not null then
    return new;
  end if;

  if exists (
    select 1
    from public.profiles
    where profiles.id = new.id
      and profiles.account_origin = 'public'
      and profiles.role in ('developer', 'employer')
  ) then
    perform public.mark_public_email_verified(new.id);
  end if;

  return new;
end;
$function$;

alter function public.promote_confirmed_public_registration() owner to postgres;
revoke all on function public.promote_confirmed_public_registration() from public, anon, authenticated, service_role;

drop trigger if exists promote_confirmed_public_registration on auth.users;
create trigger promote_confirmed_public_registration
after insert or update of email_confirmed_at
on auth.users
for each row
execute function public.promote_confirmed_public_registration();

create or replace function public.promote_public_password_setup()
returns trigger
language plpgsql
security definer
set search_path = public
as $function$
declare
  account public.profiles%rowtype;
begin
  if new.encrypted_password is null or new.encrypted_password = '' then
    return new;
  end if;
  if new.email_confirmed_at is null then
    return new;
  end if;
  if tg_op = 'UPDATE'
    and old.encrypted_password is not distinct from new.encrypted_password
    and old.email_confirmed_at is not distinct from new.email_confirmed_at
  then
    return new;
  end if;

  select *
  into account
  from public.profiles
  where profiles.id = new.id;

  if not found
    or account.account_origin is distinct from 'public'
    or account.status is distinct from 'pending_verification'
    or account.role not in ('developer', 'employer')
  then
    return new;
  end if;

  if not exists (
    select 1
    from public.registration_setup_state
    where user_id = new.id
      and email_verified_at is not null
  ) then
    return new;
  end if;

  if not public.profile_password_is_ready(new.id) then
    return new;
  end if;

  insert into public.registration_setup_state (user_id, email_verified_at, password_ready_at)
  values (new.id, now(), now())
  on conflict (user_id) do update
    set password_ready_at = coalesce(public.registration_setup_state.password_ready_at, now());

  perform set_config('crm.public_password_setup', 'on', true);

  update public.profiles
  set status = 'pending_approval'
  where profiles.id = new.id
    and profiles.account_origin = 'public'
    and profiles.status = 'pending_verification'
    and profiles.role = account.role;

  return new;
end;
$function$;

alter function public.promote_public_password_setup() owner to postgres;
revoke all on function public.promote_public_password_setup() from public, anon, authenticated, service_role;

drop trigger if exists promote_public_password_setup on auth.users;
create trigger promote_public_password_setup
after update of encrypted_password, email_confirmed_at
on auth.users
for each row
execute function public.promote_public_password_setup();

create or replace function public.activate_invited_account()
returns void
language plpgsql
security definer
set search_path = public
as $function$
declare
  account public.profiles%rowtype;
  updated_count integer;
begin
  if auth.uid() is null or auth.role() is distinct from 'authenticated' then
    raise exception 'Sign in from the invitation link before choosing a password.';
  end if;

  select *
  into account
  from public.profiles
  where profiles.id = auth.uid()
  for update;

  if not found
    or account.account_origin = 'public'
    or account.status is distinct from 'pending_approval'
    or (
      account.role is distinct from 'client'
      and account.role is distinct from 'developer'
      and account.role is distinct from 'employer'
    )
  then
    raise exception 'This invitation is no longer waiting for setup.';
  end if;

  if not public.profile_password_is_ready(auth.uid()) then
    raise exception 'Set a password before opening the workspace.';
  end if;

  perform set_config('crm.invite_activation', 'on', true);

  update public.profiles
  set status = 'active'
  where profiles.id = auth.uid()
    and profiles.status = 'pending_approval'
    and profiles.role = account.role
    and profiles.role in ('client', 'developer', 'employer')
    and profiles.account_origin is distinct from 'public';

  get diagnostics updated_count = row_count;
  if updated_count <> 1 then
    raise exception 'This invitation is no longer waiting for setup.';
  end if;
end;
$function$;

alter function public.activate_invited_account() owner to postgres;
revoke all on function public.activate_invited_account() from public;
revoke all on function public.activate_invited_account() from anon;
revoke all on function public.activate_invited_account() from service_role;
grant execute on function public.activate_invited_account() to postgres;
grant execute on function public.activate_invited_account() to authenticated;

create or replace function public.profiles_guard_account_access()
returns trigger
language plpgsql
security definer
set search_path = public
as $function$
begin
  if old.status = 'pending_approval'
    and new.status = 'active'
    and not public.profile_password_is_ready(new.id)
  then
    raise exception 'A password must be saved before this account can become active.';
  end if;

  if old.status = 'pending_approval'
    and new.status = 'active'
    and old.account_origin = 'public'
    and not exists (
      select 1
      from public.registration_setup_state
      where user_id = new.id
        and email_verified_at is not null
        and password_ready_at is not null
    )
  then
    raise exception 'Public registration must finish email verification and password setup before approval.';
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

drop trigger if exists profiles_guard_account_access on public.profiles;
create trigger profiles_guard_account_access
before update of role, status, account_origin
on public.profiles
for each row
execute function public.profiles_guard_account_access();

commit;
