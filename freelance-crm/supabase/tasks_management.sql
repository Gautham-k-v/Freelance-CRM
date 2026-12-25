-- Tasks for the Freelance CRM.
-- Run this entire file once in the Supabase SQL Editor after the project and profile tables exist.
-- The opening check refuses this file after tasks_select excludes employers.
-- The developer read rule below stays limited to that developer's own assigned tasks.
-- A client cannot read tasks. Running this file again keeps that rule.
-- It creates public.tasks only.
-- It does not change projects, profiles, task_updates, project_assignments, or can_read_record.
-- It does not change existing policies on other tables.
-- It does not disable Row Level Security.
-- It does not grant anonymous access.
-- It does not insert, update, or delete any rows.

begin;

do $legacy_guard$
declare
  tasks_rel regclass;
begin
  tasks_rel := to_regclass('public.tasks');
  if tasks_rel is not null then
    if exists (
      select 1
      from pg_policy
      where polrelid = tasks_rel
        and polname = 'tasks_select'
        and pg_get_expr(polqual, polrelid) ilike '%employer%'
    ) then
      raise exception 'tasks_select already excludes employers. supabase/tasks_management.sql was not applied.';
    end if;
  end if;
end
$legacy_guard$;

do $$
begin
  if to_regclass('public.projects') is null then
    raise exception 'public.projects was not found. A task must belong to an existing project.';
  end if;
  if to_regclass('public.profiles') is null then
    raise exception 'public.profiles was not found. A task assignee must point at an existing profile.';
  end if;

  if not exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'projects'
      and column_name = 'id'
      and udt_name = 'int4'
  ) then
    raise exception 'public.projects.id is not an integer. This file expects the existing integer project id.';
  end if;

  if not exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'profiles'
      and column_name = 'id'
      and udt_name = 'uuid'
  ) then
    raise exception 'public.profiles.id is not a uuid. This file expects the existing profile id.';
  end if;

  if to_regclass('public.tasks') is not null then
    if exists (
      select 1
      from (
        values
          ('id'),
          ('title'),
          ('description'),
          ('project_id'),
          ('assignee_user_id'),
          ('status'),
          ('priority'),
          ('due_date'),
          ('created_at'),
          ('updated_at')
      ) as needed(column_name)
      where not exists (
        select 1
        from information_schema.columns
        where table_schema = 'public'
          and table_name = 'tasks'
          and column_name = needed.column_name
      )
    ) then
      raise exception 'public.tasks already exists but is missing a required column. This file does not alter an existing tasks table.';
    end if;
  end if;
end $$;

create table if not exists public.tasks (
  id uuid primary key default gen_random_uuid(),
  title text not null,
  description text,
  project_id integer not null,
  assignee_user_id uuid,
  status text not null default 'todo',
  priority text not null default 'medium',
  due_date date,
  created_at timestamptz not null default timezone('utc', now()),
  updated_at timestamptz not null default timezone('utc', now()),
  constraint tasks_title_check check (char_length(btrim(title)) between 1 and 160),
  constraint tasks_description_check check (description is null or char_length(description) <= 2000),
  constraint tasks_status_check check (status in ('todo', 'in_progress', 'review', 'completed', 'blocked')),
  constraint tasks_priority_check check (priority in ('low', 'medium', 'high', 'urgent'))
);

do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'tasks_project_id_fkey') then
    alter table public.tasks
      add constraint tasks_project_id_fkey
      foreign key (project_id) references public.projects (id) on delete cascade;
  end if;

  if not exists (select 1 from pg_constraint where conname = 'tasks_assignee_user_id_fkey') then
    alter table public.tasks
      add constraint tasks_assignee_user_id_fkey
      foreign key (assignee_user_id) references public.profiles (id) on delete set null;
  end if;

  if not exists (select 1 from pg_constraint where conname = 'tasks_title_check') then
    alter table public.tasks
      add constraint tasks_title_check
      check (char_length(btrim(title)) between 1 and 160);
  end if;

  if not exists (select 1 from pg_constraint where conname = 'tasks_description_check') then
    alter table public.tasks
      add constraint tasks_description_check
      check (description is null or char_length(description) <= 2000);
  end if;

  if not exists (select 1 from pg_constraint where conname = 'tasks_status_check') then
    alter table public.tasks
      add constraint tasks_status_check
      check (status in ('todo', 'in_progress', 'review', 'completed', 'blocked'));
  end if;

  if not exists (select 1 from pg_constraint where conname = 'tasks_priority_check') then
    alter table public.tasks
      add constraint tasks_priority_check
      check (priority in ('low', 'medium', 'high', 'urgent'));
  end if;
end $$;

create index if not exists tasks_project_id_idx on public.tasks (project_id);
create index if not exists tasks_assignee_user_id_idx on public.tasks (assignee_user_id);

-- Admins and developers share the authenticated database role.
-- A column grant cannot tell them apart, so this trigger rejects every change
-- except status unless the signed-in profile is an admin.
create or replace function public.tasks_guard_developer_update()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if public.is_admin() then
    return new;
  end if;

  -- The SQL editor runs as the table owner and has no signed-in user.
  -- App requests use the authenticated role and always have auth.uid() set.
  if auth.uid() is null and current_user = 'postgres' then
    return new;
  end if;

  if new.id is distinct from old.id
    or new.title is distinct from old.title
    or new.description is distinct from old.description
    or new.project_id is distinct from old.project_id
    or new.assignee_user_id is distinct from old.assignee_user_id
    or new.priority is distinct from old.priority
    or new.due_date is distinct from old.due_date
    or new.created_at is distinct from old.created_at
  then
    raise exception 'Assigned developers can change only the task status.';
  end if;

  return new;
end;
$$;

create or replace function public.tasks_touch_updated_at()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  new.updated_at = timezone('utc', now());
  return new;
end;
$$;

revoke all on function public.tasks_guard_developer_update() from public, anon;
revoke all on function public.tasks_touch_updated_at() from public, anon;
grant execute on function public.tasks_guard_developer_update() to authenticated;
grant execute on function public.tasks_touch_updated_at() to authenticated;

drop trigger if exists tasks_guard_developer_update on public.tasks;
create trigger tasks_guard_developer_update
  before update on public.tasks
  for each row execute function public.tasks_guard_developer_update();

drop trigger if exists tasks_touch_updated_at on public.tasks;
create trigger tasks_touch_updated_at
  before update on public.tasks
  for each row execute function public.tasks_touch_updated_at();

alter table public.tasks enable row level security;

revoke all on public.tasks from anon;
revoke all on public.tasks from public;
revoke all on public.tasks from authenticated;
revoke all on public.tasks from service_role;
grant select, insert, update, delete on public.tasks to authenticated;

-- Admins read every task.
-- Developers read only tasks assigned to themselves, and only when they can read the project.
-- Clients cannot read tasks. Other roles still read tasks on a project that role can read.
drop policy if exists tasks_select on public.tasks;
create policy tasks_select on public.tasks
  for select to authenticated
  using (
    case
      when public.is_admin() then true
      when public.app_role() = 'developer' then
        assignee_user_id = auth.uid()
        and public.can_read_record('projects', project_id::text)
      when public.app_role() = 'client' then false
      else
        public.can_read_record('projects', project_id::text)
    end
  );

drop policy if exists tasks_admin_insert on public.tasks;
create policy tasks_admin_insert on public.tasks
  for insert to authenticated
  with check (public.is_admin());

drop policy if exists tasks_admin_delete on public.tasks;
create policy tasks_admin_delete on public.tasks
  for delete to authenticated
  using (public.is_admin());

drop policy if exists tasks_admin_update on public.tasks;
create policy tasks_admin_update on public.tasks
  for update to authenticated
  using (public.is_admin())
  with check (public.is_admin());

drop policy if exists tasks_developer_status_update on public.tasks;
create policy tasks_developer_status_update on public.tasks
  for update to authenticated
  using (
    public.app_role() = 'developer'
    and assignee_user_id = auth.uid()
    and public.can_read_record('projects', project_id::text)
  )
  with check (
    public.app_role() = 'developer'
    and assignee_user_id = auth.uid()
    and public.can_read_record('projects', project_id::text)
  );

commit;
