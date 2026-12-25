-- Employer management for the Admin Dashboard.
-- Run this entire file once in the Supabase SQL Editor after supabase/auth_access.sql.
-- It is safe to run after supabase/client_management.sql.
-- It does not delete profiles, employers, clients, projects, or payments.
-- It does not disable Row Level Security.
-- It does not grant anonymous access.
-- It does not insert sample employers.

begin;

do $legacy_guard$
declare
  reader_fn regprocedure;
  employers_rel regclass;
begin
  reader_fn := to_regprocedure('public.can_read_record(text,text)');
  if reader_fn is not null then
    if position(
      'profile_status() is distinct from ''active'''
      in pg_get_functiondef(reader_fn)
    ) > 0 then
      raise exception 'can_read_record() already has the active-status gate. supabase/employer_management.sql was not applied.';
    end if;
  end if;

  employers_rel := to_regclass('public.employers');
  if employers_rel is not null then
    if exists (
      select 1
      from pg_policy
      where polrelid = employers_rel
        and polname = 'employers_select'
        and pg_get_expr(polqual, polrelid) not ilike '%user_id%'
    ) then
      raise exception 'employers_select is already limited to admins. supabase/employer_management.sql was not applied.';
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

do $$
declare
  cons record;
begin
  for cons in
    select conname
    from pg_constraint
    where conrelid = 'public.profiles'::regclass
      and contype = 'c'
      and pg_get_constraintdef(oid) ilike '%role%'
  loop
    execute format('alter table public.profiles drop constraint %I', cons.conname);
  end loop;
end $$;

alter table public.profiles
  add constraint profiles_role_check
  check (role is null or role in ('admin', 'developer', 'client', 'employer'));

create table if not exists public.employers (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null unique,
  company_name text,
  website text,
  address text,
  company_description text,
  notes text,
  created_at timestamptz not null default timezone('utc', now()),
  updated_at timestamptz not null default timezone('utc', now()),
  constraint employers_user_id_fkey foreign key (user_id) references public.profiles (id) on delete cascade
);

create index if not exists employers_company_idx on public.employers (company_name);

create or replace function public.touch_updated_at()
returns trigger
language plpgsql
as $$
begin
  new.updated_at = timezone('utc', now());
  return new;
end;
$$;

drop trigger if exists profiles_touch_updated_at on public.profiles;
create trigger profiles_touch_updated_at
  before update on public.profiles
  for each row execute function public.touch_updated_at();

drop trigger if exists employers_touch_updated_at on public.employers;
create trigger employers_touch_updated_at
  before update on public.employers
  for each row execute function public.touch_updated_at();

alter table public.employers enable row level security;
revoke all on public.employers from anon;
grant select, insert, update on public.employers to authenticated;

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

drop policy if exists profiles_update_self on public.profiles;
create policy profiles_update_self on public.profiles
  for update to authenticated
  using (id = auth.uid())
  with check (
    id = auth.uid()
    and role is not distinct from public.app_role()
    and status is not distinct from public.profile_status()
  );

-- Admins can read every employer. An employer can read only their own row.
drop policy if exists employers_select on public.employers;
create policy employers_select on public.employers
  for select to authenticated
  using (public.is_admin() or user_id = auth.uid());

-- Only an admin can create or edit an employer row. There is no delete policy.
drop policy if exists employers_admin_insert on public.employers;
create policy employers_admin_insert on public.employers
  for insert to authenticated
  with check (public.is_admin());

drop policy if exists employers_admin_update on public.employers;
create policy employers_admin_update on public.employers
  for update to authenticated
  using (public.is_admin())
  with check (public.is_admin());

-- Inactive clients and employers keep their rows, but they cannot open CRM records.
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
  if public.app_role() in ('client', 'employer') and public.profile_status() = 'inactive' then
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
