-- Authentication Phase 9: verified-email-first public registration.
-- Apply on working-local and the disposable comparator database only.
-- Do not run this file on hosted Supabase.
--
-- Public registration no longer stores a user-chosen password before email
-- verification. Email confirmation keeps the account in pending_verification
-- until GoTrue records a password chosen after confirmation. Administrative
-- approval stays a later, separate step.

begin;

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

-- Existing public accounts that already finished the previous password-at-signup
-- flow keep their current status. Record trusted setup only when Auth already
-- shows a confirmed email and a password chosen after confirmation.
insert into public.registration_setup_state (user_id, email_verified_at, password_ready_at)
select profiles.id,
       users.email_confirmed_at,
       case
         when public.profile_password_is_ready(profiles.id) then now()
         else null
       end
from public.profiles
join auth.users as users on users.id = profiles.id
where profiles.account_origin = 'public'
  and users.email_confirmed_at is not null
on conflict (user_id) do nothing;

commit;
