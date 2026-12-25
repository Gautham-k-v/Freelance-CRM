-- Rollback for Authentication Phase 9 registration lifecycle.
-- Restores the Phase 4 invitation activation guard.
-- Does not delete Auth users. Do not run on hosted Supabase.

begin;

drop trigger if exists promote_public_password_setup on auth.users;
drop trigger if exists promote_confirmed_public_registration on auth.users;
drop function if exists public.promote_public_password_setup();
drop function if exists public.promote_confirmed_public_registration();
drop function if exists public.complete_public_password_setup();
drop function if exists public.complete_public_email_verification();
drop function if exists public.mark_public_email_verified(uuid);
drop table if exists public.registration_setup_state;
drop function if exists public.claim_registration_otp_send(text);
drop function if exists public.consume_registration_limit(text, text, integer, integer);
drop table if exists public.registration_otp_state;
drop table if exists public.registration_rate_limits;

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
    and profiles.role in ('client', 'developer', 'employer');

  get diagnostics updated_count = row_count;
  if updated_count <> 1 then
    raise exception 'This invitation is no longer waiting for setup.';
  end if;
end;
$function$;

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

  if auth.uid() is null then
    return new;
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
  then
    raise exception 'You cannot change your own role or status.';
  end if;

  if new.status is distinct from old.status
    and not (
      (old.status = 'pending_verification' and new.status = 'rejected')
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

drop trigger if exists profiles_guard_account_access on public.profiles;
create trigger profiles_guard_account_access
before update of role, status
on public.profiles
for each row
execute function public.profiles_guard_account_access();

alter table public.profiles drop constraint if exists profiles_account_origin_check;
alter table public.profiles drop column if exists account_origin;

commit;
