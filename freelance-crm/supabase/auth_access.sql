-- Freelance CRM authentication and row-level access.
-- Run this entire file once in the Supabase SQL Editor.
-- It does not disable Row Level Security.
-- It does not grant anonymous visitors access to CRM tables.
-- It does not delete tables, rows, or existing policies.

begin;

-- A later script installs the active-admin check, the strict task-note policy,
-- or column-scoped project reads. Stop before this first-time script replaces them.
do $legacy_guard$
declare
  admin_fn regprocedure;
  task_updates_rel regclass;
begin
  admin_fn := to_regprocedure('public.is_admin()');
  if admin_fn is not null then
    if position('status = ''active''' in pg_get_functiondef(admin_fn)) > 0 then
      raise exception 'is_admin() already requires an active admin. supabase/auth_access.sql was not applied.';
    end if;
  end if;

  task_updates_rel := to_regclass('public.task_updates');
  if task_updates_rel is not null then
    if exists (
      select 1
      from pg_policy
      where polrelid = task_updates_rel
        and polname = 'task_updates_select'
        and pg_get_expr(polqual, polrelid) ilike '%profile_status()%'
        and pg_get_expr(polqual, polrelid) not ilike '%can_read_record%'
    ) then
      raise exception 'task_updates_select is already limited to the author. supabase/auth_access.sql was not applied.';
    end if;
  end if;

  if to_regprocedure('public.admin_read_projects(integer)') is not null then
    raise exception 'Project column access is already installed. supabase/auth_access.sql was not applied.';
  end if;
end
$legacy_guard$;

create table if not exists public.profiles (
  id uuid primary key references auth.users (id) on delete cascade,
  full_name text,
  email text,
  role text check (role in ('admin', 'developer', 'client')),
  avatar_url text,
  created_at timestamptz not null default timezone('utc', now())
);

create table if not exists public.access_grants (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  resource text not null check (resource in ('leads', 'projects', 'payments', 'notes', 'users')),
  record_id text not null,
  created_at timestamptz not null default timezone('utc', now()),
  unique (user_id, resource, record_id)
);

create table if not exists public.task_updates (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  project_ref text not null,
  status text not null check (status in ('not_started', 'in_progress', 'blocked', 'done')),
  note text,
  created_at timestamptz not null default timezone('utc', now())
);

create table if not exists public.project_messages (
  id uuid primary key default gen_random_uuid(),
  project_ref text not null,
  author_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  body text not null check (char_length(btrim(body)) between 1 and 2000),
  created_at timestamptz not null default timezone('utc', now())
);

alter table public.profiles enable row level security;
alter table public.access_grants enable row level security;
alter table public.task_updates enable row level security;
alter table public.project_messages enable row level security;

revoke all on public.profiles from anon;
revoke all on public.access_grants from anon;
revoke all on public.task_updates from anon;
revoke all on public.project_messages from anon;

grant select, update on public.profiles to authenticated;
grant select, insert, delete on public.access_grants to authenticated;
grant select, insert on public.task_updates to authenticated;
grant select, insert on public.project_messages to authenticated;

create or replace function public.app_role()
returns text
language sql
stable
security definer
set search_path = public
as $$
  select role from public.profiles where id = auth.uid()
$$;

create or replace function public.is_admin()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.app_role() = 'admin'
$$;

create or replace function public.can_read_record(resource text, record_id text)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.is_admin()
    or exists (
      select 1
      from public.access_grants
      where user_id = auth.uid()
        and access_grants.resource = can_read_record.resource
        and access_grants.record_id = can_read_record.record_id
    )
$$;

revoke all on function public.app_role() from public, anon;
revoke all on function public.is_admin() from public, anon;
revoke all on function public.can_read_record(text, text) from public, anon;
grant execute on function public.app_role() to authenticated;
grant execute on function public.is_admin() to authenticated;
grant execute on function public.can_read_record(text, text) to authenticated;

create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  insert into public.profiles (id, email, full_name)
  values (
    new.id,
    new.email,
    coalesce(new.raw_user_meta_data ->> 'full_name', split_part(new.email, '@', 1))
  )
  on conflict (id) do nothing;
  return new;
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

revoke all on function public.handle_new_user() from public, anon, authenticated;
grant execute on function public.handle_new_user() to postgres, service_role, supabase_auth_admin;

insert into public.profiles (id, email, full_name)
select id, email, coalesce(raw_user_meta_data ->> 'full_name', split_part(email, '@', 1))
from auth.users
on conflict (id) do nothing;

drop policy if exists profiles_select on public.profiles;
create policy profiles_select on public.profiles
  for select to authenticated
  using (id = auth.uid() or public.is_admin());

drop policy if exists profiles_update_self on public.profiles;
create policy profiles_update_self on public.profiles
  for update to authenticated
  using (id = auth.uid())
  with check (id = auth.uid() and role is not distinct from public.app_role());

drop policy if exists profiles_update_admin on public.profiles;
create policy profiles_update_admin on public.profiles
  for update to authenticated
  using (public.is_admin())
  with check (public.is_admin());

drop policy if exists grants_select on public.access_grants;
create policy grants_select on public.access_grants
  for select to authenticated
  using (user_id = auth.uid() or public.is_admin());

drop policy if exists grants_admin_write on public.access_grants;
create policy grants_admin_write on public.access_grants
  for all to authenticated
  using (public.is_admin())
  with check (public.is_admin());

drop policy if exists task_updates_select on public.task_updates;
create policy task_updates_select on public.task_updates
  for select to authenticated
  using (public.is_admin() or user_id = auth.uid() or public.can_read_record('projects', project_ref));

drop policy if exists task_updates_insert on public.task_updates;
create policy task_updates_insert on public.task_updates
  for insert to authenticated
  with check (
    user_id = auth.uid()
    and public.app_role() = 'developer'
    and public.can_read_record('projects', project_ref)
  );

drop policy if exists project_messages_select on public.project_messages;
create policy project_messages_select on public.project_messages
  for select to authenticated
  using (public.is_admin() or public.can_read_record('projects', project_ref));

drop policy if exists project_messages_insert on public.project_messages;
create policy project_messages_insert on public.project_messages
  for insert to authenticated
  with check (
    author_id = auth.uid()
    and public.app_role() is distinct from 'employer'
    and public.can_read_record('projects', project_ref)
  );

do $$
declare
  tbl text;
begin
  foreach tbl in array array['leads', 'projects', 'payments', 'notes', 'users']
  loop
    if to_regclass('public.' || tbl) is null then
      continue;
    end if;

    if not exists (
      select 1
      from information_schema.columns
      where table_schema = 'public'
        and table_name = tbl
        and column_name = 'id'
    ) then
      raise notice 'Skipped %. It has no id column, so a row policy cannot target it.', tbl;
      continue;
    end if;

    begin
      execute format('alter table public.%I enable row level security', tbl);
      execute format('revoke all on table public.%I from anon', tbl);
      -- projects SELECT is column-scoped by migrations/project_column_access.sql.
      -- A table-level SELECT here would expose budget and lead_id again.
      if tbl = 'projects' then
        execute format('grant insert, update, delete on table public.%I to authenticated', tbl);
      else
        execute format('grant select, insert, update, delete on table public.%I to authenticated', tbl);
      end if;

      if not exists (
        select 1 from pg_policies
        where schemaname = 'public' and tablename = tbl and policyname = 'crm_member_select'
      ) then
        execute format(
          'create policy crm_member_select on public.%I for select to authenticated using (public.can_read_record(%L, id::text))',
          tbl,
          tbl
        );
      end if;

      if not exists (
        select 1 from pg_policies
        where schemaname = 'public' and tablename = tbl and policyname = 'crm_admin_write'
      ) then
        execute format(
          'create policy crm_admin_write on public.%I for all to authenticated using (public.is_admin()) with check (public.is_admin())',
          tbl
        );
      end if;
    exception
      when others then
        raise notice 'Could not protect %: %', tbl, sqlerrm;
    end;
  end loop;
end $$;

do $$
begin
  insert into storage.buckets (id, name, public)
  values ('project-files', 'project-files', false)
  on conflict (id) do nothing;

  if not exists (
    select 1 from pg_policies
    where schemaname = 'storage' and tablename = 'objects' and policyname = 'project_files_select'
  ) then
    create policy project_files_select on storage.objects
      for select to authenticated
      using (
        bucket_id = 'project-files'
        and public.can_read_record('projects', split_part(name, '/', 1))
      );
  end if;

  if not exists (
    select 1 from pg_policies
    where schemaname = 'storage' and tablename = 'objects' and policyname = 'project_files_insert'
  ) then
    create policy project_files_insert on storage.objects
      for insert to authenticated
      with check (
        bucket_id = 'project-files'
        and public.can_read_record('projects', split_part(name, '/', 1))
        and split_part(name, '/', 2) = auth.uid()::text
      );
  end if;
exception
  when others then
    raise notice 'Storage policies were not created: %', sqlerrm;
end $$;

commit;
