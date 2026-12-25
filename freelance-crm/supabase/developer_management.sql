-- Developer / employee management for the Admin Dashboard.
-- Run this entire file once in the Supabase SQL Editor after supabase/auth_access.sql.
-- It is safe to run after supabase/client_management.sql and supabase/employer_management.sql.
-- It does not delete profiles, employees, clients, employers, projects, or payments.
-- It does not disable Row Level Security.
-- It does not grant anonymous access.
-- It does not insert sample employees.
-- The service role is not granted permission to write these tables.
-- Admin saves go through the signed-in admin session, which already has those grants.

begin;

do $legacy_guard$
declare
  reader_fn regprocedure;
  assignments_rel regclass;
begin
  reader_fn := to_regprocedure('public.can_read_record(text,text)');
  if reader_fn is not null then
    if position(
      'profile_status() is distinct from ''active'''
      in pg_get_functiondef(reader_fn)
    ) > 0 then
      raise exception 'can_read_record() already has the active-status gate. supabase/developer_management.sql was not applied.';
    end if;
  end if;

  assignments_rel := to_regclass('public.project_assignments');
  if assignments_rel is not null then
    if exists (
      select 1
      from pg_policy
      where polrelid = assignments_rel
        and polname = 'project_assignments_select'
        and pg_get_expr(polqual, polrelid) ilike '%''client''%'
    ) then
      raise exception 'project_assignments_select already includes the client team view. supabase/developer_management.sql was not applied.';
    end if;
  end if;
end
$legacy_guard$;

alter table public.profiles add column if not exists phone text;
alter table public.profiles add column if not exists status text;
alter table public.profiles add column if not exists updated_at timestamptz;

update public.profiles set status = 'active' where status is null;
update public.profiles set updated_at = timezone('utc', now()) where updated_at is null;

alter table public.profiles alter column status set default 'active';
alter table public.profiles alter column status set not null;
alter table public.profiles alter column updated_at set default timezone('utc', now());
alter table public.profiles alter column updated_at set not null;

do $$
begin
  alter table public.profiles
    add constraint profiles_status_check check (status in ('active', 'inactive'));
exception
  when duplicate_object then null;
end $$;

create table if not exists public.employees (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null unique,
  employee_code text not null unique,
  designation text,
  department text,
  employment_type text,
  skills text,
  experience text,
  date_joined date,
  pay_rate numeric(12, 2),
  pay_type text,
  notes text,
  created_at timestamptz not null default timezone('utc', now()),
  updated_at timestamptz not null default timezone('utc', now()),
  constraint employees_user_id_fkey foreign key (user_id) references public.profiles (id) on delete cascade,
  constraint employees_pay_rate_check check (pay_rate is null or pay_rate >= 0),
  constraint employees_employment_type_check check (
    employment_type is null
    or employment_type in ('full_time', 'part_time', 'contract', 'intern', 'freelancer')
  ),
  constraint employees_pay_type_check check (
    pay_type is null or pay_type in ('monthly', 'hourly', 'per_project')
  )
);

create index if not exists employees_designation_idx on public.employees (designation);

create or replace function public.touch_updated_at()
returns trigger
language plpgsql
as $$
begin
  new.updated_at = timezone('utc', now());
  return new;
end;
$$;

drop trigger if exists employees_touch_updated_at on public.employees;
create trigger employees_touch_updated_at
  before update on public.employees
  for each row execute function public.touch_updated_at();

alter table public.employees enable row level security;
revoke all on public.employees from anon;
grant select, insert, update on public.employees to authenticated;

-- Admins manage every employee. An employee can read only their own row, including their own pay.
drop policy if exists employees_select on public.employees;
create policy employees_select on public.employees
  for select to authenticated
  using (public.is_admin() or user_id = auth.uid());

drop policy if exists employees_admin_insert on public.employees;
create policy employees_admin_insert on public.employees
  for insert to authenticated
  with check (public.is_admin());

drop policy if exists employees_admin_update on public.employees;
create policy employees_admin_update on public.employees
  for update to authenticated
  using (public.is_admin())
  with check (public.is_admin());

-- One project can have several employees. This does not replace projects.developer_user_id.
do $$
declare
  project_id_type text;
begin
  if to_regclass('public.projects') is null then
    raise notice 'The projects table was not found, so project assignments were not created.';
    return;
  end if;

  select format_type(a.atttypid, a.atttypmod)
    into project_id_type
  from pg_attribute a
  where a.attrelid = 'public.projects'::regclass
    and a.attname = 'id'
    and a.attnum > 0
    and not a.attisdropped;

  execute format($sql$
    create table if not exists public.project_assignments (
      id uuid primary key default gen_random_uuid(),
      project_id %s not null,
      user_id uuid not null references public.profiles (id) on delete cascade,
      project_role text,
      responsibility text,
      assigned_at timestamptz not null default timezone('utc', now()),
      unique (project_id, user_id)
    )
  $sql$, project_id_type);

  if not exists (
    select 1 from pg_constraint where conname = 'project_assignments_project_fkey'
  ) then
    alter table public.project_assignments
      add constraint project_assignments_project_fkey
      foreign key (project_id) references public.projects (id) on delete cascade;
  end if;

  create index if not exists project_assignments_user_idx on public.project_assignments (user_id);
  alter table public.project_assignments enable row level security;
  revoke all on public.project_assignments from anon;
  grant select, insert, update, delete on public.project_assignments to authenticated;
end $$;

do $$
begin
  if to_regclass('public.project_assignments') is null then
    return;
  end if;

  -- Own rows only, so this policy does not query the same table and recurse.
  execute $sql$
    drop policy if exists project_assignments_select on public.project_assignments;
    create policy project_assignments_select on public.project_assignments
      for select to authenticated
      using (public.is_admin() or user_id = auth.uid());

    drop policy if exists project_assignments_admin_insert on public.project_assignments;
    create policy project_assignments_admin_insert on public.project_assignments
      for insert to authenticated
      with check (public.is_admin());

    drop policy if exists project_assignments_admin_update on public.project_assignments;
    create policy project_assignments_admin_update on public.project_assignments
      for update to authenticated
      using (public.is_admin())
      with check (public.is_admin());

    drop policy if exists project_assignments_admin_delete on public.project_assignments;
    create policy project_assignments_admin_delete on public.project_assignments
      for delete to authenticated
      using (public.is_admin());
  $sql$;
end $$;

create or replace function public.profile_status()
returns text
language sql
stable
security definer
set search_path = public
as $$
  select status from public.profiles where id = auth.uid()
$$;

revoke all on function public.profile_status() from public, anon;
grant execute on function public.profile_status() to authenticated;

create or replace function public.is_project_member(record_id text)
returns boolean
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if to_regclass('public.project_assignments') is null then
    return false;
  end if;
  return exists (
    select 1
    from public.project_assignments
    where project_id::text = record_id
      and user_id = auth.uid()
  );
exception
  when undefined_table then
    return false;
end;
$$;

revoke all on function public.is_project_member(text) from public, anon;
grant execute on function public.is_project_member(text) to authenticated;

drop policy if exists profiles_update_self on public.profiles;
create policy profiles_update_self on public.profiles
  for update to authenticated
  using (id = auth.uid())
  with check (
    id = auth.uid()
    and role is not distinct from public.app_role()
    and status is not distinct from public.profile_status()
  );

-- Inactive clients, employers, and developers keep their rows, but they cannot open CRM records.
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
  if public.app_role() in ('client', 'employer', 'developer') and public.profile_status() = 'inactive' then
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

commit;
