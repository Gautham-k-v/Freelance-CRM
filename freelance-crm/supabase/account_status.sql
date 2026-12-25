-- Account states for profile approval.
-- Run this entire file once in the Supabase SQL Editor after supabase/developer_management.sql
-- and supabase/notifications_system.sql.
--
-- It widens public.profiles.status and changes the default for future rows.
-- It does not update, delete, or rewrite existing profile rows.
-- It does not change roles.
-- It replaces public.is_admin() and public.can_read_record(text, text) only.
-- The can_read_record body is the developer_management.sql body with one active-status gate.
-- It does not replace is_project_member().
-- It does not replace app_role(), profile_status(), or handle_new_user().
-- It does not change projects, tasks, invoices, storage, or email functions.
-- It does not disable Row Level Security.

begin;

do $$
declare
  status_definition text;
  guard_fn regprocedure;
begin
  guard_fn := to_regprocedure('public.profiles_guard_account_access()');
  if guard_fn is not null then
    if position('profile_password_is_ready' in pg_get_functiondef(guard_fn)) > 0 then
      raise exception 'Invite activation already protects profiles_guard_account_access(). supabase/account_status.sql was not applied.';
    end if;
  end if;

  if to_regclass('public.profiles') is null then
    raise exception 'public.profiles was not found. This file does not create it.';
  end if;

  if to_regclass('public.notifications') is null then
    raise exception 'public.notifications was not found. Run supabase/notifications_system.sql first.';
  end if;

  if to_regprocedure('public.app_role()') is null
    or to_regprocedure('public.profile_status()') is null
    or to_regprocedure('public.is_admin()') is null
    or to_regprocedure('public.can_read_record(text, text)') is null then
    raise exception 'The existing role helpers were not found. This file does not create app_role() or profile_status().';
  end if;

  if not exists (
    select 1
    from pg_proc
    where proname = 'is_admin'
      and pronamespace = 'public'::regnamespace
      and pg_get_function_identity_arguments(oid) = ''
      and prorettype = 'bool'::regtype
      and prosecdef
  ) then
    raise exception 'public.is_admin() is not the existing security-definer boolean function. This file does not change its signature.';
  end if;

  if not exists (
    select 1
    from pg_proc
    where proname = 'can_read_record'
      and pronamespace = 'public'::regnamespace
      and pronargs = 2
      and proargtypes[0] = 'text'::regtype::oid
      and proargtypes[1] = 'text'::regtype::oid
      and prorettype = 'bool'::regtype
      and prosecdef
  ) then
    raise exception 'public.can_read_record(text, text) is not the existing security-definer function. This file does not change its signature.';
  end if;

  if to_regprocedure('public.is_project_member(text)') is null then
    raise exception 'public.is_project_member(text) was not found. This file does not create it. Run supabase/developer_management.sql first.';
  end if;

  if not exists (
    select 1
    from pg_attribute
    where attrelid = 'public.profiles'::regclass
      and attname = 'status'
      and attnum > 0
      and not attisdropped
      and attnotnull
      and atttypid = 'text'::regtype
  ) then
    raise exception 'public.profiles.status is not a required text column. This file does not add it.';
  end if;

  select pg_get_constraintdef(oid)
    into status_definition
  from pg_constraint
  where conrelid = 'public.profiles'::regclass
    and conname = 'profiles_status_check';

  if status_definition is null then
    raise exception 'profiles_status_check was not found. This file does not create a second status constraint.';
  end if;

  if status_definition ilike '%pending_approval%' then
    raise exception 'Account status migration already includes pending_approval. This file did not change anything.';
  end if;

  if exists (
    select 1
    from public.profiles
    where status is null
      or status not in ('active', 'inactive')
  ) then
    raise exception 'A profile status is outside active and inactive. This file does not rewrite existing rows.';
  end if;

  if not exists (
    select 1
    from pg_policies
    where schemaname = 'public'
      and tablename = 'notifications'
      and policyname = 'notifications_select'
      and cmd = 'SELECT'
  ) or not exists (
    select 1
    from pg_policies
    where schemaname = 'public'
      and tablename = 'notifications'
      and policyname = 'notifications_mark_read'
      and cmd = 'UPDATE'
  ) then
    raise exception 'The notification select or mark-read policy was not found. This file does not create a new notification table.';
  end if;
end $$;

alter table public.profiles drop constraint profiles_status_check;

alter table public.profiles
  add constraint profiles_status_check
  check (status in (
    'pending_verification',
    'pending_approval',
    'active',
    'rejected',
    'inactive'
  ));

alter table public.profiles alter column status set default 'pending_approval';

create or replace function public.is_admin()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.profiles
    where id = auth.uid()
      and role = 'admin'
      and status = 'active'
  )
$$;

-- developer_management.sql access paths, after the active-status gate.
create or replace function public.can_read_record(resource text, record_id text)
returns boolean
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  allowed boolean;
begin
  if public.profile_status() is distinct from 'active' then
    return false;
  end if;

  if public.is_admin() then
    return true;
  end if;

  select exists (
    select 1
    from public.access_grants
    where user_id = auth.uid()
      and access_grants.resource = can_read_record.resource
      and access_grants.record_id = can_read_record.record_id
  ) into allowed;

  if allowed then
    return true;
  end if;

  if resource = 'projects' and public.is_project_member(record_id) then
    return true;
  end if;

  if resource is distinct from 'projects' or to_regclass('public.projects') is null then
    return false;
  end if;

  begin
    execute $sql$
      select exists (
        select 1
        from public.projects
        where id::text = $1
          and (client_user_id = auth.uid() or developer_user_id = auth.uid())
      )
    $sql$
    into allowed
    using record_id;
  exception
    when undefined_column or undefined_table then
      return false;
  end;

  return coalesce(allowed, false);
end;
$$;

create or replace function public.profiles_guard_account_access()
returns trigger
language plpgsql
set search_path = public
as $$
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
$$;

revoke all on function public.profiles_guard_account_access() from public, anon;
grant execute on function public.profiles_guard_account_access() to authenticated;

drop trigger if exists profiles_guard_account_access on public.profiles;
create trigger profiles_guard_account_access
  before update of role, status on public.profiles
  for each row execute function public.profiles_guard_account_access();

drop policy if exists notifications_select on public.notifications;
create policy notifications_select on public.notifications
  for select to authenticated
  using (
    recipient_user_id = auth.uid()
    and public.app_role() in ('admin', 'client', 'developer')
    and public.profile_status() = 'active'
  );

drop policy if exists notifications_mark_read on public.notifications;
create policy notifications_mark_read on public.notifications
  for update to authenticated
  using (
    recipient_user_id = auth.uid()
    and read_at is null
    and public.app_role() in ('admin', 'client', 'developer')
    and public.profile_status() = 'active'
  )
  with check (
    recipient_user_id = auth.uid()
    and read_at is not null
    and public.app_role() in ('admin', 'client', 'developer')
    and public.profile_status() = 'active'
  );

do $$
declare
  status_definition text;
  status_default text;
  admin_body text;
  read_body text;
  select_qual text;
  update_qual text;
  update_check text;
begin
  select pg_get_constraintdef(oid)
    into status_definition
  from pg_constraint
  where conrelid = 'public.profiles'::regclass
    and conname = 'profiles_status_check';

  if status_definition is null
    or status_definition not ilike '%pending_verification%'
    or status_definition not ilike '%pending_approval%'
    or status_definition not ilike '%rejected%'
    or status_definition not ilike '%inactive%'
    or status_definition not ilike '%active%' then
    raise exception 'profiles_status_check does not allow the five account states.';
  end if;

  select column_default
    into status_default
  from information_schema.columns
  where table_schema = 'public'
    and table_name = 'profiles'
    and column_name = 'status';

  if status_default is null or status_default not ilike '%pending_approval%' then
    raise exception 'public.profiles.status default is not pending_approval.';
  end if;

  if exists (
    select 1
    from public.profiles
    where status is null
      or status not in (
        'pending_verification',
        'pending_approval',
        'active',
        'rejected',
        'inactive'
      )
  ) then
    raise exception 'A profile status is outside the five account states.';
  end if;

  select pg_get_functiondef(oid)
    into admin_body
  from pg_proc
  where proname = 'is_admin'
    and pronamespace = 'public'::regnamespace
    and pg_get_function_identity_arguments(oid) = ''
    and prorettype = 'bool'::regtype
    and prosecdef;

  if admin_body is null
    or admin_body not ilike '%status%'
    or admin_body not ilike '%admin%' then
    raise exception 'public.is_admin() does not require an active admin.';
  end if;

  select pg_get_functiondef(oid)
    into read_body
  from pg_proc
  where proname = 'can_read_record'
    and pronamespace = 'public'::regnamespace
    and pronargs = 2
    and proargtypes[0] = 'text'::regtype::oid
    and proargtypes[1] = 'text'::regtype::oid
    and prorettype = 'bool'::regtype
    and prosecdef;

  if read_body is null
    or read_body not ilike '%profile_status() is distinct from ''active''%'
    or read_body not ilike '%is_admin()%'
    or read_body not ilike '%access_grants%'
    or read_body not ilike '%resource = ''projects'' and public.is_project_member(record_id)%'
    or read_body not ilike '%client_user_id%'
    or read_body not ilike '%developer_user_id%' then
    raise exception 'public.can_read_record(text, text) lost an existing access path.';
  end if;

  if not exists (
    select 1
    from pg_trigger
    where tgname = 'profiles_guard_account_access'
      and tgrelid = 'public.profiles'::regclass
      and not tgisinternal
      and pg_get_triggerdef(oid) ilike '%BEFORE UPDATE%'
      and pg_get_triggerdef(oid) ilike '%profiles_guard_account_access%'
  ) then
    raise exception 'The profile account guard trigger was not created.';
  end if;

  select qual, with_check
    into select_qual, update_check
  from pg_policies
  where schemaname = 'public'
    and tablename = 'notifications'
    and policyname = 'notifications_select';

  if select_qual is null
    or select_qual not ilike '%profile_status%'
    or select_qual ilike '%app_role() = ''admin''%'
    or select_qual not ilike '%recipient_user_id%' then
    raise exception 'notifications_select still grants inactive admins a bypass.';
  end if;

  select qual, with_check
    into update_qual, update_check
  from pg_policies
  where schemaname = 'public'
    and tablename = 'notifications'
    and policyname = 'notifications_mark_read';

  if update_qual is null
    or update_check is null
    or update_qual not ilike '%profile_status%'
    or update_check not ilike '%profile_status%'
    or update_qual ilike '%app_role() = ''admin''%'
    or update_check ilike '%app_role() = ''admin''%' then
    raise exception 'notifications_mark_read still grants inactive admins a bypass.';
  end if;
end $$;

commit;
