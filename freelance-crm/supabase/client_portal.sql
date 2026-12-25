-- Client portal, project chat receipts, updates, and milestones.
-- Run this entire file once in the Supabase SQL Editor after supabase/auth_access.sql.
-- It does not disable Row Level Security.
-- It does not grant anonymous access.
-- It does not delete tables, rows, or existing messages.

begin;

do $legacy_guard$
begin
  if to_regprocedure('public.can_read_record(text,text)') is not null
    and position('profile_status() is distinct from ''active''' in pg_get_functiondef('public.can_read_record(text,text)'::regprocedure)) > 0
  then
    raise exception 'can_read_record() already has the active-status gate. supabase/client_portal.sql was not applied.';
  end if;

  if to_regclass('public.project_updates') is not null
    and exists (
      select 1
      from pg_policy
      where polrelid = 'public.project_updates'::regclass
        and polname = 'project_updates_select'
        and pg_get_expr(polqual, polrelid) ilike '%employer%'
    )
  then
    raise exception 'project_updates_select already excludes employers. supabase/client_portal.sql was not applied.';
  end if;
end
$legacy_guard$;

create table if not exists public.project_messages (
  id uuid primary key default gen_random_uuid(),
  project_ref text not null,
  author_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  body text not null check (char_length(btrim(body)) between 1 and 2000),
  created_at timestamptz not null default timezone('utc', now())
);

create index if not exists project_messages_project_idx
  on public.project_messages (project_ref, created_at);

create table if not exists public.project_message_reads (
  message_id uuid not null references public.project_messages (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  read_at timestamptz not null default timezone('utc', now()),
  primary key (message_id, user_id)
);

create index if not exists project_message_reads_user_idx
  on public.project_message_reads (user_id);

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

do $$
begin
  if to_regclass('public.projects') is null then
    raise notice 'The projects table was not found, so client_user_id and developer_user_id were not added.';
    return;
  end if;

  if not exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'projects' and column_name = 'client_user_id'
  ) then
    alter table public.projects
      add column client_user_id uuid references auth.users (id) on delete set null;
  end if;

  if not exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'projects' and column_name = 'developer_user_id'
  ) then
    alter table public.projects
      add column developer_user_id uuid references auth.users (id) on delete set null;
  end if;

  create index if not exists projects_client_user_idx on public.projects (client_user_id);
  create index if not exists projects_developer_user_idx on public.projects (developer_user_id);
end $$;

alter table public.project_messages enable row level security;
alter table public.project_message_reads enable row level security;
alter table public.project_updates enable row level security;
alter table public.project_milestones enable row level security;

revoke all on public.project_messages from anon;
revoke all on public.project_message_reads from anon;
revoke all on public.project_updates from anon;
revoke all on public.project_milestones from anon;

grant select, insert on public.project_messages to authenticated;
grant select, insert on public.project_message_reads to authenticated;
grant select, insert on public.project_updates to authenticated;
grant select, insert, update on public.project_milestones to authenticated;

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

create or replace function public.shares_project(other_user uuid)
returns boolean
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  allowed boolean;
begin
  if other_user is null then
    return false;
  end if;
  if other_user = auth.uid() or public.is_admin() then
    return true;
  end if;

  select exists (
    select 1
    from public.access_grants mine
    join public.access_grants theirs
      on theirs.resource = mine.resource
     and theirs.record_id = mine.record_id
    where mine.user_id = auth.uid()
      and theirs.user_id = other_user
      and mine.resource = 'projects'
  ) into allowed;

  if allowed then
    return true;
  end if;

  if to_regclass('public.projects') is null then
    return false;
  end if;

  begin
    execute $sql$
      select exists (
        select 1
        from public.projects
        where (client_user_id = auth.uid() or developer_user_id = auth.uid())
          and (client_user_id = $1 or developer_user_id = $1)
      )
    $sql$
    into allowed
    using other_user;
  exception
    when undefined_column or undefined_table then
      return false;
  end;

  return coalesce(allowed, false);
end;
$$;

revoke all on function public.can_read_record(text, text) from public, anon;
revoke all on function public.shares_project(uuid) from public, anon;
grant execute on function public.can_read_record(text, text) to authenticated;
grant execute on function public.shares_project(uuid) to authenticated;

-- Peer profile rows are not readable. Names are returned by profile_peer_names().
drop policy if exists profiles_select_peers on public.profiles;

drop policy if exists project_messages_select on public.project_messages;
create policy project_messages_select on public.project_messages
  for select to authenticated
  using (public.can_read_record('projects', project_ref));

drop policy if exists project_messages_insert on public.project_messages;
create policy project_messages_insert on public.project_messages
  for insert to authenticated
  with check (
    author_id = auth.uid()
    and public.app_role() is distinct from 'employer'
    and public.can_read_record('projects', project_ref)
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

do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    if not exists (
      select 1 from pg_publication_tables
      where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'project_messages'
    ) then
      alter publication supabase_realtime add table public.project_messages;
    end if;
    if not exists (
      select 1 from pg_publication_tables
      where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'project_message_reads'
    ) then
      alter publication supabase_realtime add table public.project_message_reads;
    end if;
    if not exists (
      select 1 from pg_publication_tables
      where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'project_updates'
    ) then
      alter publication supabase_realtime add table public.project_updates;
    end if;
  end if;
exception
  when others then
    raise notice 'Realtime publication was not changed: %', sqlerrm;
end $$;

commit;
