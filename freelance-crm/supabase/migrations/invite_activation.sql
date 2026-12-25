-- SEC-06 invitation activation.
-- Save this for review. Do not run it against production from this change.
--
-- It creates two functions and replaces public.profiles_guard_account_access().
-- It does not drop the trigger, change policies, rewrite profile rows,
-- or alter the status constraint or default.
-- It does not replace is_admin() or can_read_record().
-- It does not grant anyone access to auth.users or encrypted_password.
--
-- Rollback instructions are in the block comment at the bottom.
-- Do not remove that comment marker and run the file again.

begin;

do $preflight$
begin
  if to_regclass('public.profiles') is null then
    raise exception 'public.profiles was not found. This script does not create it.';
  end if;

  if not exists (
    select 1
    from pg_constraint
    where conrelid = 'public.profiles'::regclass
      and conname = 'profiles_status_check'
      and pg_get_constraintdef(oid) ilike '%pending_verification%'
      and pg_get_constraintdef(oid) ilike '%pending_approval%'
      and pg_get_constraintdef(oid) ilike '%active%'
      and pg_get_constraintdef(oid) ilike '%rejected%'
      and pg_get_constraintdef(oid) ilike '%inactive%'
  ) then
    raise exception 'profiles_status_check is not the five-status constraint. This script does not change it.';
  end if;

  if not exists (
    select 1
    from pg_trigger tg
    join pg_class c on c.oid = tg.tgrelid
    join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public'
      and c.relname = 'profiles'
      and tg.tgname = 'profiles_guard_account_access'
      and not tg.tgisinternal
      and pg_get_triggerdef(tg.oid) ilike
        'CREATE TRIGGER profiles_guard_account_access BEFORE UPDATE OF role, status ON public.profiles%'
  ) then
    raise exception 'profiles_guard_account_access is not the expected BEFORE UPDATE OF role, status trigger. This script does not recreate it.';
  end if;
end
$preflight$;

-- Internal readiness probe. Returns a boolean and no Auth row.
-- Caller authorization is intentionally absent: the trigger and the
-- activation function decide who may act. Execution stays with postgres.
create or replace function public.profile_password_is_ready(target uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $function$
  select exists (
    select 1
    from auth.users
    where users.id = target
      and users.email_confirmed_at is not null
      and users.encrypted_password is not null
      and users.encrypted_password <> ''
  );
$function$;

alter function public.profile_password_is_ready(uuid) owner to postgres;

revoke all on function public.profile_password_is_ready(uuid) from public;
revoke all on function public.profile_password_is_ready(uuid) from anon;
revoke all on function public.profile_password_is_ready(uuid) from authenticated;
revoke all on function public.profile_password_is_ready(uuid) from service_role;

comment on function public.profile_password_is_ready(uuid) is
  'Internal boolean: the Auth user has a confirmed email and a non-empty password hash. It does not return the hash or authorize the caller.';

-- The invited user activates only the caller row, and only after password setup.
-- crm.invite_activation is transaction-local. It tells the account trigger that
-- this one self-change is the reviewed invitation transition.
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

alter function public.activate_invited_account() owner to postgres;

revoke all on function public.activate_invited_account() from public;
revoke all on function public.activate_invited_account() from anon;
revoke all on function public.activate_invited_account() from service_role;
grant execute on function public.activate_invited_account() to postgres;
grant execute on function public.activate_invited_account() to authenticated;

comment on function public.activate_invited_account() is
  'Activates the signed-in invited client, developer, or employer after password setup. It has no target argument and updates only that caller status.';

-- Installed guard, plus the password gate and the single self-activation exception.
-- The trigger object is left in place: BEFORE UPDATE OF role, status on public.profiles.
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

  -- IS DISTINCT FROM is required. A missing custom setting returns NULL, and
  -- NULL = 'on' makes NOT (NULL AND ...) NULL. PL/pgSQL does not enter an IF
  -- whose condition is NULL, so the exception shape would have been allowed.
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

alter function public.profiles_guard_account_access() owner to postgres;

revoke all on function public.profiles_guard_account_access() from public;
revoke all on function public.profiles_guard_account_access() from anon;
revoke all on function public.profiles_guard_account_access() from service_role;
grant execute on function public.profiles_guard_account_access() to postgres;
grant execute on function public.profiles_guard_account_access() to authenticated;

comment on function public.profiles_guard_account_access() is
  'Blocks unsafe profile role and status changes. pending_approval becomes active only when a password exists. The caller can make that change only while crm.invite_activation is exactly on.';

commit;

/*
Rollback: run this block only to undo the migration. It restores the previous
invoker trigger function and drops the two new functions. It does not drop the
trigger or rewrite profile rows.

begin;

create or replace function public.profiles_guard_account_access()
returns trigger
language plpgsql
set search_path = public
as $function$
begin
  if auth.uid() is null then
    return new;
  end if;

  if new.id = auth.uid()
    and (
      new.role is distinct from old.role
      or new.status is distinct from old.status
    ) then
    raise exception 'You cannot change your own role or status.';
  end if;

  if new.status is distinct from old.status
    and not (
      (old.status = 'pending_verification' and new.status = 'rejected')
      or (old.status = 'pending_approval' and new.status in ('active', 'rejected'))
      or (old.status = 'active' and new.status = 'inactive')
      or (old.status = 'inactive' and new.status = 'active')
      or (old.status = 'rejected' and new.status = 'pending_approval')
    ) then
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
      where id <> old.id
        and role = 'admin'
        and status = 'active'
    ) then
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

drop function if exists public.activate_invited_account();
drop function if exists public.profile_password_is_ready(uuid);

commit;
*/
