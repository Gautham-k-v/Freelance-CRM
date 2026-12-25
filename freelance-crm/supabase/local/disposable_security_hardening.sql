-- Disposable local privilege hardening.
--
-- Run this on the local database after auth_access.sql, and run it again after
-- the last migration in SQL_EXECUTION_ORDER.md. auth_access.sql grants table
-- SELECT, INSERT, UPDATE, and DELETE on public.users to authenticated. A later
-- pass of the editor sequence can grant those privileges again. This file
-- revokes them each time it runs.
--
-- public.users is the legacy integer table. The CRM reads and writes
-- public.profiles, not this table. A table INSERT or UPDATE grant includes
-- password_hash, so authenticated and service_role keep no direct DML here.
-- crm_member_select and crm_admin_write are not dropped or replaced.
--
-- Do not run it on the hosted project. It does not grant INSERT, UPDATE, or DELETE.

begin;

do $preflight$
declare
  required_column text;
begin
  if to_regclass('public.users') is null
    or to_regclass('public.leads') is null
    or to_regclass('public.projects') is null
    or to_regclass('public.payments') is null
  then
    raise exception 'Disposable security hardening needs public.users, public.leads, public.projects, and public.payments.';
  end if;

  foreach required_column in array array[
    'id',
    'name',
    'email',
    'password_hash',
    'role',
    'created_at',
    'updated_at'
  ]
  loop
    if not exists (
      select 1
      from information_schema.columns
      where table_schema = 'public'
        and table_name = 'users'
        and column_name = required_column
    ) then
      raise exception 'public.users.% was not found. Local privileges were not changed.', required_column;
    end if;
  end loop;
end
$preflight$;

revoke truncate, trigger, references, maintain
  on table public.users, public.leads, public.projects, public.payments
  from authenticated, service_role;

-- Legacy public.users has no application writer. Table DML would include
-- password_hash. anon and PUBLIC stay without access. Repeating this revoke
-- is safe when the privilege is already absent.
revoke insert, update, delete on table public.users
  from public, anon, authenticated, service_role;

-- A table SELECT grant covers password_hash. Remove that grant from every
-- application role, including roles that auth_access.sql does not grant, so a
-- broader grant cannot keep the column visible.
revoke select on table public.users from public;
revoke select on table public.users from anon;
revoke select on table public.users from authenticated;
revoke select on table public.users from service_role;

revoke select (password_hash) on table public.users from public;
revoke select (password_hash) on table public.users from anon;
revoke select (password_hash) on table public.users from authenticated;
revoke select (password_hash) on table public.users from service_role;

grant select (
  id,
  name,
  email,
  role,
  created_at,
  updated_at
) on table public.users to authenticated;

commit;
