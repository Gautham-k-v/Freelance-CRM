-- Rollback for verified-email-first public registration.
-- Restores email confirmation as the pending_approval transition.
-- Does not restore preserve_unconfirmed_password.
-- Do not run on hosted Supabase.

begin;

drop trigger if exists promote_public_password_setup on auth.users;
drop function if exists public.promote_public_password_setup();
drop function if exists public.complete_public_password_setup();
drop function if exists public.mark_public_email_verified(uuid);
drop table if exists public.registration_setup_state;

create or replace function public.complete_public_email_verification()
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
    raise exception 'Verify the email on this account before continuing.';
  end if;

  select *
  into account
  from public.profiles
  where profiles.id = auth.uid()
  for update;

  if not found
    or account.account_origin is distinct from 'public'
    or account.status is distinct from 'pending_verification'
    or account.role not in ('developer', 'employer')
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

  perform set_config('crm.public_verification', 'on', true);

  update public.profiles
  set status = 'pending_approval'
  where profiles.id = auth.uid()
    and profiles.account_origin = 'public'
    and profiles.status = 'pending_verification'
    and profiles.role = account.role;

  get diagnostics updated_count = row_count;
  if updated_count <> 1 then
    raise exception 'This account is not waiting for email verification.';
  end if;
end;
$function$;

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

  perform set_config('crm.public_verification', 'on', true);

  update public.profiles
  set status = 'pending_approval'
  where profiles.id = new.id
    and profiles.account_origin = 'public'
    and profiles.status = 'pending_verification'
    and profiles.role in ('developer', 'employer');

  return new;
end;
$function$;

commit;
