-- Profile role and satellite-table consistency.
-- Run this after supabase/migrations/invite_activation.sql and the client,
-- developer, and employer management scripts.
--
-- Roles stored in profiles.role are admin, developer, client, employer, or null.
-- The matching satellite tables are employees, clients, and employers.
-- A developer profile uses public.employees. There is no developers table.
--
-- This file does not change profiles.email, rewrite profile rows, or delete
-- satellite rows. Invitation activation stays on profiles_guard_account_access.
-- This file does not replace that function.
--
-- Account creation is not one database transaction. The Edge Function updates
-- the profile role, then inserts the satellite row in a later request. The
-- insert trigger locks the profile row before checking the other tables, so
-- two concurrent satellite inserts cannot both pass.

begin;

do $preflight$
declare
  satellite_table text;
  mismatch_count bigint;
  multiple_count bigint;
begin
  if to_regclass('public.profiles') is null
    or to_regclass('public.clients') is null
    or to_regclass('public.employees') is null
    or to_regclass('public.employers') is null
  then
    raise exception 'profiles, clients, employees, or employers was not found. No role rule was installed.';
  end if;

  if not exists (
    select 1
    from pg_constraint
    where conrelid = 'public.profiles'::regclass
      and conname = 'profiles_role_check'
      and pg_get_constraintdef(oid) ilike '%admin%'
      and pg_get_constraintdef(oid) ilike '%developer%'
      and pg_get_constraintdef(oid) ilike '%client%'
      and pg_get_constraintdef(oid) ilike '%employer%'
  ) then
    raise exception 'profiles_role_check is not the admin, developer, client, and employer constraint. It was not replaced.';
  end if;

  if not exists (
    select 1
    from pg_trigger
    where tgrelid = 'public.profiles'::regclass
      and tgname = 'profiles_guard_account_access'
      and not tgisinternal
  ) then
    raise exception 'profiles_guard_account_access is missing. Invitation protection was not recreated.';
  end if;

  foreach satellite_table in array array['clients', 'employees', 'employers']
  loop
    if not exists (
      select 1
      from pg_constraint constraint_row
      join pg_attribute attribute
        on attribute.attrelid = constraint_row.conrelid
       and attribute.attnum = any (constraint_row.conkey)
      where constraint_row.conrelid = format('public.%I', satellite_table)::regclass
        and constraint_row.contype = 'u'
        and cardinality(constraint_row.conkey) = 1
        and attribute.attname = 'user_id'
    ) then
      raise exception 'public.%.user_id is not unique. No role rule was installed.', satellite_table;
    end if;

    if not exists (
      select 1
      from pg_constraint constraint_row
      join pg_attribute attribute
        on attribute.attrelid = constraint_row.conrelid
       and attribute.attnum = any (constraint_row.conkey)
      where constraint_row.conrelid = format('public.%I', satellite_table)::regclass
        and constraint_row.contype = 'f'
        and cardinality(constraint_row.conkey) = 1
        and constraint_row.confrelid = 'public.profiles'::regclass
        and attribute.attname = 'user_id'
    ) then
      raise exception 'public.%.user_id does not reference profiles. No role rule was installed.', satellite_table;
    end if;
  end loop;

  with presence as (
    select
      profiles.id,
      profiles.role,
      exists (select 1 from public.clients where clients.user_id = profiles.id) as has_client,
      exists (select 1 from public.employees where employees.user_id = profiles.id) as has_employee,
      exists (select 1 from public.employers where employers.user_id = profiles.id) as has_employer
    from public.profiles
  )
  select
    count(*) filter (
      where (has_client and role is distinct from 'client')
        or (has_employee and role is distinct from 'developer')
        or (has_employer and role is distinct from 'employer')
    ),
    count(*) filter (
      where has_client::integer + has_employee::integer + has_employer::integer > 1
    )
    into mismatch_count, multiple_count
  from presence;

  if mismatch_count > 0 or multiple_count > 0 then
    raise exception
      'Profile role conflicts were found and left unchanged: role_satellite_mismatch=% multiple_satellite_tables=%',
      mismatch_count,
      multiple_count;
  end if;
end
$preflight$;

create or replace function public.satellite_guard_profile_role()
returns trigger
language plpgsql
security definer
set search_path = public
as $function$
declare
  profile_role text;
  expected_role text;
  record_label text;
begin
  if tg_op is null or tg_op not in ('INSERT', 'UPDATE') then
    raise exception 'satellite_guard_profile_role can only run as a trigger.';
  end if;

  expected_role := case tg_table_name
    when 'clients' then 'client'
    when 'employees' then 'developer'
    when 'employers' then 'employer'
    else null
  end;
  record_label := case tg_table_name
    when 'clients' then 'client'
    when 'employees' then 'employee'
    when 'employers' then 'employer'
    else null
  end;
  if expected_role is null then
    raise exception 'satellite_guard_profile_role was attached to an unexpected table.';
  end if;

  select profiles.role
    into profile_role
  from public.profiles
  where profiles.id = new.user_id
  for update;

  if not found then
    raise exception 'The profile for this record was not found.';
  end if;

  if profile_role is distinct from expected_role then
    raise exception 'This profile role does not allow a % record.', record_label;
  end if;

  if tg_table_name is distinct from 'clients'
    and exists (select 1 from public.clients where clients.user_id = new.user_id)
  then
    raise exception 'This profile already has another role record. Remove that record before adding this one.';
  end if;

  if tg_table_name is distinct from 'employees'
    and exists (select 1 from public.employees where employees.user_id = new.user_id)
  then
    raise exception 'This profile already has another role record. Remove that record before adding this one.';
  end if;

  if tg_table_name is distinct from 'employers'
    and exists (select 1 from public.employers where employers.user_id = new.user_id)
  then
    raise exception 'This profile already has another role record. Remove that record before adding this one.';
  end if;

  return new;
end;
$function$;

create or replace function public.profiles_guard_role_satellites()
returns trigger
language plpgsql
security definer
set search_path = public
as $function$
declare
  conflict_label text := '';
begin
  if tg_op is distinct from 'UPDATE' then
    raise exception 'profiles_guard_role_satellites can only run as a trigger.';
  end if;

  if new.role is not distinct from old.role then
    return new;
  end if;

  if new.role is distinct from 'client'
    and exists (select 1 from public.clients where clients.user_id = new.id)
  then
    conflict_label := conflict_label || 'client ';
  end if;

  if new.role is distinct from 'developer'
    and exists (select 1 from public.employees where employees.user_id = new.id)
  then
    conflict_label := conflict_label || 'employee ';
  end if;

  if new.role is distinct from 'employer'
    and exists (select 1 from public.employers where employers.user_id = new.id)
  then
    conflict_label := conflict_label || 'employer ';
  end if;

  if conflict_label <> '' then
    raise exception
      'The role cannot change while this profile still has a % record. Remove that record before changing the role.',
      btrim(conflict_label);
  end if;

  return new;
end;
$function$;

alter function public.satellite_guard_profile_role() owner to postgres;
alter function public.profiles_guard_role_satellites() owner to postgres;

revoke all on function public.satellite_guard_profile_role() from public, anon, service_role;
revoke all on function public.profiles_guard_role_satellites() from public, anon, service_role;
grant execute on function public.satellite_guard_profile_role() to postgres, authenticated;
grant execute on function public.profiles_guard_role_satellites() to postgres, authenticated;

comment on function public.satellite_guard_profile_role() is
  'Locks the profile row, then allows a client, employee, or employer record only for the matching role and only when no other satellite row exists.';

comment on function public.profiles_guard_role_satellites() is
  'Rejects a profile role change that would leave a client, employee, or employer record behind. It does not delete those records.';

drop trigger if exists clients_guard_profile_role on public.clients;
create trigger clients_guard_profile_role
  before insert or update on public.clients
  for each row execute function public.satellite_guard_profile_role();

drop trigger if exists employees_guard_profile_role on public.employees;
create trigger employees_guard_profile_role
  before insert or update on public.employees
  for each row execute function public.satellite_guard_profile_role();

drop trigger if exists employers_guard_profile_role on public.employers;
create trigger employers_guard_profile_role
  before insert or update on public.employers
  for each row execute function public.satellite_guard_profile_role();

drop trigger if exists profiles_guard_role_satellites on public.profiles;
create trigger profiles_guard_role_satellites
  before update of role on public.profiles
  for each row execute function public.profiles_guard_role_satellites();

commit;
