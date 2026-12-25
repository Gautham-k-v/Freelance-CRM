-- Project Management links and portal history.
-- Run this entire file once in the Supabase SQL Editor.
-- It is safe to run again: new columns and tables are created only when missing.
-- It adds columns to the existing public.projects table.
-- It does not create another projects table.
-- It does not change project ids, lead_id, budget, or assigned_to.
-- It does not change project_assignments.
-- It does not replace can_read_record or remove the inactive-user check.
-- It does not disable Row Level Security.
-- It does not grant anonymous access.
-- It does not delete or update existing project rows.
-- It does not insert sample data.

begin;

do $legacy_guard$
declare
  updates_rel regclass;
begin
  updates_rel := to_regclass('public.project_updates');
  if updates_rel is not null then
    if exists (
      select 1
      from pg_policy
      where polrelid = updates_rel
        and polname = 'project_updates_select'
        and pg_get_expr(polqual, polrelid) ilike '%employer%'
    ) then
      raise exception 'project_updates_select already excludes employers. supabase/project_management.sql was not applied.';
    end if;
  end if;
end
$legacy_guard$;

do $$
begin
  if to_regclass('public.projects') is null then
    raise exception 'public.projects was not found. This file only adds columns to that table.';
  end if;
  if to_regclass('public.profiles') is null then
    raise exception 'public.profiles was not found. Client, employer, and developer links need that table.';
  end if;
  if to_regclass('public.project_messages') is null then
    raise exception 'public.project_messages was not found. Read receipts need the existing message table.';
  end if;
end $$;

alter table public.projects add column if not exists client_user_id uuid;
alter table public.projects add column if not exists employer_user_id uuid;
alter table public.projects add column if not exists developer_user_id uuid;
alter table public.projects add column if not exists scope text;
alter table public.projects add column if not exists progress integer;

do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'projects_client_user_id_fkey') then
    alter table public.projects
      add constraint projects_client_user_id_fkey
      foreign key (client_user_id) references public.profiles (id) on delete set null;
  end if;

  if not exists (select 1 from pg_constraint where conname = 'projects_employer_user_id_fkey') then
    alter table public.projects
      add constraint projects_employer_user_id_fkey
      foreign key (employer_user_id) references public.profiles (id) on delete set null;
  end if;

  if not exists (select 1 from pg_constraint where conname = 'projects_developer_user_id_fkey') then
    alter table public.projects
      add constraint projects_developer_user_id_fkey
      foreign key (developer_user_id) references public.profiles (id) on delete set null;
  end if;

  if not exists (select 1 from pg_constraint where conname = 'projects_progress_range') then
    alter table public.projects
      add constraint projects_progress_range
      check (progress between 0 and 100);
  end if;
end $$;

create index if not exists projects_client_user_idx on public.projects (client_user_id);
create index if not exists projects_employer_user_idx on public.projects (employer_user_id);
create index if not exists projects_developer_user_idx on public.projects (developer_user_id);

create table if not exists public.project_updates (
  id uuid primary key default gen_random_uuid(),
  project_ref text not null,
  author_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  body text not null check (char_length(btrim(body)) between 1 and 2000),
  created_at timestamptz not null default timezone('utc', now())
);

create index if not exists project_updates_project_idx
  on public.project_updates (project_ref, created_at);

create table if not exists public.project_milestones (
  id uuid primary key default gen_random_uuid(),
  project_ref text not null,
  title text not null check (char_length(btrim(title)) between 1 and 160),
  detail text,
  status text not null default 'pending' check (status in ('pending', 'in_progress', 'done')),
  position integer not null default 0,
  completed_at timestamptz,
  created_at timestamptz not null default timezone('utc', now())
);

create index if not exists project_milestones_project_idx
  on public.project_milestones (project_ref, position, created_at);

create table if not exists public.project_message_reads (
  message_id uuid not null references public.project_messages (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  read_at timestamptz not null default timezone('utc', now()),
  primary key (message_id, user_id)
);

create index if not exists project_message_reads_user_idx
  on public.project_message_reads (user_id);

alter table public.project_updates enable row level security;
alter table public.project_milestones enable row level security;
alter table public.project_message_reads enable row level security;

revoke all on public.project_updates from anon;
revoke all on public.project_milestones from anon;
revoke all on public.project_message_reads from anon;

grant select, insert on public.project_updates to authenticated;
grant select, insert, update on public.project_milestones to authenticated;
grant select, insert on public.project_message_reads to authenticated;

drop policy if exists project_updates_select on public.project_updates;
create policy project_updates_select on public.project_updates
  for select to authenticated
  using (public.can_read_record('projects', project_ref));

drop policy if exists project_updates_insert on public.project_updates;
create policy project_updates_insert on public.project_updates
  for insert to authenticated
  with check (
    author_id = auth.uid()
    and (
      public.is_admin()
      or (public.app_role() = 'developer' and public.can_read_record('projects', project_ref))
    )
  );

drop policy if exists project_milestones_select on public.project_milestones;
create policy project_milestones_select on public.project_milestones
  for select to authenticated
  using (public.can_read_record('projects', project_ref));

drop policy if exists project_milestones_write on public.project_milestones;
create policy project_milestones_write on public.project_milestones
  for all to authenticated
  using (
    public.is_admin()
    or (public.app_role() = 'developer' and public.can_read_record('projects', project_ref))
  )
  with check (
    public.is_admin()
    or (public.app_role() = 'developer' and public.can_read_record('projects', project_ref))
  );

drop policy if exists project_message_reads_select on public.project_message_reads;
create policy project_message_reads_select on public.project_message_reads
  for select to authenticated
  using (
    exists (
      select 1
      from public.project_messages
      where project_messages.id = project_message_reads.message_id
        and public.can_read_record('projects', project_messages.project_ref)
    )
  );

drop policy if exists project_message_reads_insert on public.project_message_reads;
create policy project_message_reads_insert on public.project_message_reads
  for insert to authenticated
  with check (
    user_id = auth.uid()
    and exists (
      select 1
      from public.project_messages
      where project_messages.id = project_message_reads.message_id
        and project_messages.author_id <> auth.uid()
        and public.can_read_record('projects', project_messages.project_ref)
    )
  );

commit;
