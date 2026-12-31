-- GitHub repository connections and sanitized activity for CRM projects.
-- Run this entire file once in the Supabase SQL Editor after public.projects exists.
--
-- This file creates public.project_github_connections and public.project_github_activity only.
-- It does not alter projects, project_updates, tasks, profiles, invoices, or existing policies.
-- It does not create or replace is_admin(), app_role(), profile_status(), can_read_record(),
-- or touch_updated_at().
-- It does not call can_read_record() or read access_grants.
-- It does not store tokens, secrets, raw API payloads, email addresses, diffs, file lists,
-- branch names, or review text.
-- It does not insert sample rows.
-- It does not disable Row Level Security.
-- It does not grant anonymous access.
--
-- Run this file once. If either GitHub table already exists, the opening check raises
-- an exception and the transaction rolls back. The create statements are not idempotent.

begin;

do $$
begin
  if to_regclass('public.project_github_connections') is not null
    or to_regclass('public.project_github_activity') is not null then
    raise exception 'A GitHub integration table already exists. This file is meant to run once and did not change anything.';
  end if;

  if to_regclass('public.projects') is null then
    raise exception 'public.projects was not found. This file does not create projects.';
  end if;

  if to_regclass('auth.users') is null then
    raise exception 'auth.users was not found. This file does not create it.';
  end if;

  if to_regprocedure('gen_random_uuid()') is null then
    raise exception 'gen_random_uuid() was not found. This file does not create that function.';
  end if;

  if not exists (
    select 1
    from pg_attribute
    where attrelid = 'public.projects'::regclass
      and attname = 'id'
      and attnum > 0
      and not attisdropped
      and attnotnull
      and atttypid = 'int4'::regtype
  ) then
    raise exception 'public.projects.id is not a required integer. This file does not change projects.';
  end if;

  if not exists (
    select 1
    from pg_attribute
    where attrelid = 'public.projects'::regclass
      and attname = 'client_user_id'
      and attnum > 0
      and not attisdropped
      and atttypid = 'uuid'::regtype
  ) then
    raise exception 'public.projects.client_user_id is not a uuid. This file does not change projects.';
  end if;

  if not exists (
    select 1
    from pg_constraint
    where conrelid = 'public.projects'::regclass
      and contype in ('p', 'u')
      and conkey = array[
        (
          select attnum
          from pg_attribute
          where attrelid = 'public.projects'::regclass
            and attname = 'id'
            and attnum > 0
            and not attisdropped
        )
      ]::smallint[]
  ) then
    raise exception 'public.projects.id is not a primary or unique key. This file does not change projects.';
  end if;

  if not exists (
    select 1
    from pg_proc
    where proname = 'touch_updated_at'
      and pronamespace = 'public'::regnamespace
      and pg_get_function_identity_arguments(oid) = ''
      and prorettype = 'trigger'::regtype
      and prosecdef = false
  ) then
    raise exception 'public.touch_updated_at() is not the existing non-definer trigger function. This file does not replace it.';
  end if;

  if not exists (
    select 1
    from pg_proc
    where proname = 'is_admin'
      and pronamespace = 'public'::regnamespace
      and pg_get_function_identity_arguments(oid) = ''
      and prorettype = 'bool'::regtype
      and prosecdef
  ) or not exists (
    select 1
    from pg_proc
    where proname = 'app_role'
      and pronamespace = 'public'::regnamespace
      and pg_get_function_identity_arguments(oid) = ''
      and prorettype = 'text'::regtype
      and prosecdef
  ) or not exists (
    select 1
    from pg_proc
    where proname = 'profile_status'
      and pronamespace = 'public'::regnamespace
      and pg_get_function_identity_arguments(oid) = ''
      and prorettype = 'text'::regtype
      and prosecdef
  ) then
    raise exception 'public.is_admin(), public.app_role(), or public.profile_status() does not match the existing helper. This file does not replace those functions.';
  end if;

  if to_regprocedure('public.can_read_record(text, text)') is null then
    raise exception 'public.can_read_record(text, text) was not found. This file does not change it, and the new policies do not call it.';
  end if;

  if to_regprocedure('auth.uid()') is null then
    raise exception 'auth.uid() was not found. The client activity policy needs it, and this file does not create it.';
  end if;

  if not exists (select 1 from pg_roles where rolname = 'authenticated')
    or not exists (select 1 from pg_roles where rolname = 'anon')
    or not exists (select 1 from pg_roles where rolname = 'service_role') then
    raise exception 'The authenticated, anon, or service_role role was not found. This file does not create roles.';
  end if;
end $$;

create table public.project_github_connections (
  id uuid primary key default gen_random_uuid(),
  project_id integer not null unique,
  owner text not null,
  repo_name text not null,
  github_repo_id bigint,
  html_url text not null,
  status text not null default 'active',
  connected_at timestamptz not null default timezone('utc', now()),
  connected_by uuid,
  created_at timestamptz not null default timezone('utc', now()),
  updated_at timestamptz not null default timezone('utc', now()),
  constraint project_github_connections_project_id_fkey
    foreign key (project_id) references public.projects (id) on delete cascade,
  constraint project_github_connections_connected_by_fkey
    foreign key (connected_by) references auth.users (id) on delete set null,
  constraint project_github_connections_owner_check check (
    char_length(owner) between 1 and 39
    and owner ~ '^[A-Za-z0-9]([A-Za-z0-9-]{0,37}[A-Za-z0-9])?$'
    and owner !~ '--'
  ),
  constraint project_github_connections_repo_name_check check (
    char_length(repo_name) between 1 and 100
    and repo_name ~ '^[A-Za-z0-9._-]{1,100}$'
    and repo_name <> '.'
    and repo_name <> '..'
  ),
  constraint project_github_connections_github_repo_id_check check (
    github_repo_id is null or github_repo_id > 0
  ),
  constraint project_github_connections_html_url_check check (
    html_url = 'https://github.com/' || owner || '/' || repo_name
  ),
  constraint project_github_connections_status_check check (
    status in ('active', 'disconnected')
  )
);

comment on table public.project_github_connections is
  'One GitHub repository connection for a CRM project. Repository metadata only. No token, secret, or API payload.';

comment on column public.project_github_connections.github_repo_id is
  'GitHub numeric repository id. Empty until a later server-side read confirms the repository.';

comment on column public.project_github_connections.status is
  'active or disconnected. Disconnecting leaves activity rows in place.';

create unique index project_github_connections_github_repo_id_key
  on public.project_github_connections (github_repo_id)
  where github_repo_id is not null;

create unique index project_github_connections_owner_repo_key
  on public.project_github_connections (lower(owner), lower(repo_name));

create table public.project_github_activity (
  id uuid primary key default gen_random_uuid(),
  project_id integer not null,
  activity_type text not null,
  github_id text not null,
  title text not null,
  author_name text not null default '',
  activity_at timestamptz not null,
  html_url text not null,
  pull_request_state text,
  client_visible boolean not null default false,
  created_at timestamptz not null default timezone('utc', now()),
  updated_at timestamptz not null default timezone('utc', now()),
  constraint project_github_activity_project_id_fkey
    foreign key (project_id) references public.projects (id) on delete cascade,
  constraint project_github_activity_type_check check (
    activity_type in ('commit', 'pull_request')
  ),
  constraint project_github_activity_github_id_check check (
    char_length(github_id) between 1 and 100
    and github_id ~ '^[A-Za-z0-9_-]+$'
  ),
  constraint project_github_activity_title_check check (
    char_length(btrim(title)) >= 1
    and char_length(title) <= 500
  ),
  constraint project_github_activity_author_name_check check (
    char_length(author_name) <= 120
    and position('@' in author_name) = 0
  ),
  constraint project_github_activity_html_url_check check (
    char_length(html_url) between 20 and 500
    and html_url ~ '^https://github.com/[A-Za-z0-9._-]+/[A-Za-z0-9._-]+/(commit/[0-9A-Fa-f]{7,64}|pull/[0-9]{1,10})$'
  ),
  constraint project_github_activity_pull_request_state_check check (
    (
      activity_type = 'commit'
      and pull_request_state is null
    )
    or (
      activity_type = 'pull_request'
      and pull_request_state in ('open', 'closed', 'merged')
    )
  ),
  constraint project_github_activity_identity_key
    unique (project_id, activity_type, github_id)
);

comment on table public.project_github_activity is
  'Sanitized commit and pull request rows for a CRM project. Hidden from clients until an admin sets client_visible.';

comment on column public.project_github_activity.github_id is
  'Stable GitHub identifier for one project and activity type. Use the commit SHA for a commit. Use one pull request identifier consistently, either the pull request number or the GitHub pull request id.';

comment on column public.project_github_activity.author_name is
  'Display name only. An at-sign is rejected so an email address cannot be stored here.';

comment on column public.project_github_activity.client_visible is
  'False until an admin publishes the row. A later refresh must not change this column.';

create index project_github_activity_project_activity_at_idx
  on public.project_github_activity (project_id, activity_at desc);

create index project_github_activity_project_client_visible_idx
  on public.project_github_activity (project_id, client_visible);

drop trigger if exists project_github_connections_touch_updated_at on public.project_github_connections;
create trigger project_github_connections_touch_updated_at
  before update on public.project_github_connections
  for each row execute function public.touch_updated_at();

drop trigger if exists project_github_activity_touch_updated_at on public.project_github_activity;
create trigger project_github_activity_touch_updated_at
  before update on public.project_github_activity
  for each row execute function public.touch_updated_at();

alter table public.project_github_connections enable row level security;
alter table public.project_github_activity enable row level security;

revoke all on public.project_github_connections from anon, public, authenticated, service_role;
revoke all on public.project_github_activity from anon, public, authenticated, service_role;
grant select, insert, update, delete on public.project_github_connections to authenticated;
grant select, insert, update, delete on public.project_github_activity to authenticated;

drop policy if exists project_github_connections_admin_select on public.project_github_connections;
create policy project_github_connections_admin_select on public.project_github_connections
  for select to authenticated
  using (public.is_admin());

drop policy if exists project_github_connections_admin_insert on public.project_github_connections;
create policy project_github_connections_admin_insert on public.project_github_connections
  for insert to authenticated
  with check (public.is_admin());

drop policy if exists project_github_connections_admin_update on public.project_github_connections;
create policy project_github_connections_admin_update on public.project_github_connections
  for update to authenticated
  using (public.is_admin())
  with check (public.is_admin());

drop policy if exists project_github_connections_admin_delete on public.project_github_connections;
create policy project_github_connections_admin_delete on public.project_github_connections
  for delete to authenticated
  using (public.is_admin());

drop policy if exists project_github_activity_admin_select on public.project_github_activity;
create policy project_github_activity_admin_select on public.project_github_activity
  for select to authenticated
  using (public.is_admin());

drop policy if exists project_github_activity_client_select on public.project_github_activity;
create policy project_github_activity_client_select on public.project_github_activity
  for select to authenticated
  using (
    public.app_role() = 'client'
    and public.profile_status() = 'active'
    and client_visible = true
    and exists (
      select 1
      from public.projects
      where projects.id = project_github_activity.project_id
        and projects.client_user_id = auth.uid()
    )
  );

drop policy if exists project_github_activity_admin_insert on public.project_github_activity;
create policy project_github_activity_admin_insert on public.project_github_activity
  for insert to authenticated
  with check (public.is_admin());

drop policy if exists project_github_activity_admin_update on public.project_github_activity;
create policy project_github_activity_admin_update on public.project_github_activity
  for update to authenticated
  using (public.is_admin())
  with check (public.is_admin());

drop policy if exists project_github_activity_admin_delete on public.project_github_activity;
create policy project_github_activity_admin_delete on public.project_github_activity
  for delete to authenticated
  using (public.is_admin());

comment on policy project_github_connections_admin_select on public.project_github_connections is
  'Only an admin can read a repository connection. Clients, developers, and employers have no select policy.';

comment on policy project_github_connections_admin_insert on public.project_github_connections is
  'Only an admin can connect a repository.';

comment on policy project_github_connections_admin_update on public.project_github_connections is
  'Only an admin can change a repository connection, including setting status to disconnected.';

comment on policy project_github_connections_admin_delete on public.project_github_connections is
  'Only an admin can delete a repository connection. Deleting the project cascades. Deleting the connection does not delete activity.';

comment on policy project_github_activity_admin_select on public.project_github_activity is
  'An admin can read every activity row, including rows hidden from clients.';

comment on policy project_github_activity_client_select on public.project_github_activity is
  'An active client can read published activity only for a project whose client_user_id is their user id. This policy does not use can_read_record or access_grants.';

comment on policy project_github_activity_admin_insert on public.project_github_activity is
  'Only an admin can insert activity. New rows default to client_visible false.';

comment on policy project_github_activity_admin_update on public.project_github_activity is
  'Only an admin can update activity, including client_visible. Clients have no update policy.';

comment on policy project_github_activity_admin_delete on public.project_github_activity is
  'Only an admin can delete activity.';

do $$
declare
  connections_policies text[];
  activity_policies text[];
  client_select text;
  policy_body text;
begin
  if not (
    select relrowsecurity
    from pg_class
    where oid = 'public.project_github_connections'::regclass
  ) or not (
    select relrowsecurity
    from pg_class
    where oid = 'public.project_github_activity'::regclass
  ) then
    raise exception 'Row Level Security is not enabled on both GitHub tables.';
  end if;

  if exists (
    select 1
    from pg_class
    cross join lateral aclexplode(pg_class.relacl) as acl
    where pg_class.oid in (
      'public.project_github_connections'::regclass,
      'public.project_github_activity'::regclass
    )
    and (
      acl.grantee = 0
      or acl.grantee in (
        select oid
        from pg_roles
        where rolname in ('anon', 'service_role')
      )
      or (
        acl.grantee = (select oid from pg_roles where rolname = 'authenticated')
        and acl.privilege_type not in ('SELECT', 'INSERT', 'UPDATE', 'DELETE')
      )
    )
  ) then
    raise exception 'A GitHub table still grants access to anon, PUBLIC, or service_role, or grants authenticated more than select, insert, update, and delete.';
  end if;

  if (
    select count(*)
    from pg_class
    cross join lateral aclexplode(pg_class.relacl) as acl
    where pg_class.oid in (
      'public.project_github_connections'::regclass,
      'public.project_github_activity'::regclass
    )
      and acl.grantee = (select oid from pg_roles where rolname = 'authenticated')
      and acl.privilege_type in ('SELECT', 'INSERT', 'UPDATE', 'DELETE')
  ) <> 8 then
    raise exception 'Authenticated is missing select, insert, update, or delete on a GitHub table.';
  end if;

  select coalesce(array_agg(policyname::text order by policyname::text), '{}'::text[])
  into connections_policies
  from pg_policies
  where schemaname = 'public'
    and tablename = 'project_github_connections';

  if connections_policies <> array[
    'project_github_connections_admin_delete',
    'project_github_connections_admin_insert',
    'project_github_connections_admin_select',
    'project_github_connections_admin_update'
  ]::text[] then
    raise exception 'project_github_connections does not have exactly the four admin policies.';
  end if;

  select coalesce(array_agg(policyname::text order by policyname::text), '{}'::text[])
  into activity_policies
  from pg_policies
  where schemaname = 'public'
    and tablename = 'project_github_activity';

  if activity_policies <> array[
    'project_github_activity_admin_delete',
    'project_github_activity_admin_insert',
    'project_github_activity_admin_select',
    'project_github_activity_admin_update',
    'project_github_activity_client_select'
  ]::text[] then
    raise exception 'project_github_activity does not have exactly the four admin policies and one client select policy.';
  end if;

  if exists (
    select 1
    from pg_policies
    where schemaname = 'public'
      and tablename in ('project_github_connections', 'project_github_activity')
      and (
        not (
          array_length(roles, 1) = 1
          and 'authenticated' = any (roles::text[])
        )
        or coalesce(qual, '') ilike '%can_read_record%'
        or coalesce(qual, '') ilike '%access_grants%'
        or coalesce(with_check, '') ilike '%can_read_record%'
        or coalesce(with_check, '') ilike '%access_grants%'
      )
  ) then
    raise exception 'A GitHub policy is not limited to authenticated, or it uses can_read_record or access_grants.';
  end if;

  if exists (
    select 1
    from pg_policies
    where schemaname = 'public'
      and tablename = 'project_github_connections'
      and (
        (cmd in ('SELECT', 'DELETE') and coalesce(qual, '') not ilike '%is_admin%')
        or (cmd = 'INSERT' and coalesce(with_check, '') not ilike '%is_admin%')
        or (
          cmd = 'UPDATE'
          and (
            coalesce(qual, '') not ilike '%is_admin%'
            or coalesce(with_check, '') not ilike '%is_admin%'
          )
        )
      )
  ) then
    raise exception 'A connection policy does not use is_admin().';
  end if;

  select coalesce(qual, '')
  into client_select
  from pg_policies
  where schemaname = 'public'
    and tablename = 'project_github_activity'
    and policyname = 'project_github_activity_client_select'
    and cmd = 'SELECT'
    and with_check is null;

  if client_select is null
    or client_select not ilike '%app_role%'
    or client_select not ilike '%profile_status%'
    or client_select not ilike '%client_visible%'
    or client_select not ilike '%client_user_id%'
    or client_select ilike '%is_admin%' then
    raise exception 'The client activity select policy does not require an active client, visibility, and project ownership.';
  end if;

  if exists (
    select 1
    from pg_policies
    where schemaname = 'public'
      and tablename = 'project_github_activity'
      and policyname <> 'project_github_activity_client_select'
      and (
        (cmd in ('SELECT', 'DELETE') and coalesce(qual, '') not ilike '%is_admin%')
        or (cmd = 'INSERT' and coalesce(with_check, '') not ilike '%is_admin%')
        or (
          cmd = 'UPDATE'
          and (
            coalesce(qual, '') not ilike '%is_admin%'
            or coalesce(with_check, '') not ilike '%is_admin%'
          )
        )
      )
  ) then
    raise exception 'An admin activity policy does not use is_admin().';
  end if;

  select string_agg(coalesce(qual, '') || ' ' || coalesce(with_check, ''), ' ')
  into policy_body
  from pg_policies
  where schemaname = 'public'
    and tablename in ('project_github_connections', 'project_github_activity');

  if policy_body ilike '%developer%' or policy_body ilike '%employer%' then
    raise exception 'A GitHub policy names a developer or employer role.';
  end if;

  if not exists (
    select 1
    from pg_indexes
    where schemaname = 'public'
      and indexname = 'project_github_connections_project_id_key'
      and indexdef ilike 'CREATE UNIQUE INDEX%'
  ) or not exists (
    select 1
    from pg_indexes
    where schemaname = 'public'
      and indexname = 'project_github_connections_github_repo_id_key'
      and indexdef ilike '%(github_repo_id)%'
      and indexdef ilike '%github_repo_id IS NOT NULL%'
  ) or not exists (
    select 1
    from pg_indexes
    where schemaname = 'public'
      and indexname = 'project_github_connections_owner_repo_key'
      and indexdef ilike '%lower(owner)%'
      and indexdef ilike '%lower(repo_name)%'
  ) or not exists (
    select 1
    from pg_indexes
    where schemaname = 'public'
      and indexname = 'project_github_activity_identity_key'
      and indexdef ilike '%(project_id, activity_type, github_id)%'
  ) or not exists (
    select 1
    from pg_indexes
    where schemaname = 'public'
      and indexname = 'project_github_activity_project_activity_at_idx'
      and indexdef ilike '%(project_id, activity_at DESC)%'
  ) or not exists (
    select 1
    from pg_indexes
    where schemaname = 'public'
      and indexname = 'project_github_activity_project_client_visible_idx'
      and indexdef ilike '%(project_id, client_visible)%'
  ) then
    raise exception 'A required GitHub unique key or index was not created.';
  end if;

  if not exists (
    select 1
    from pg_constraint
    where conname = 'project_github_connections_project_id_fkey'
      and conrelid = 'public.project_github_connections'::regclass
      and confrelid = 'public.projects'::regclass
      and confdeltype = 'c'
  ) or not exists (
    select 1
    from pg_constraint
    where conname = 'project_github_activity_project_id_fkey'
      and conrelid = 'public.project_github_activity'::regclass
      and confrelid = 'public.projects'::regclass
      and confdeltype = 'c'
  ) or not exists (
    select 1
    from pg_constraint
    where conname = 'project_github_connections_connected_by_fkey'
      and conrelid = 'public.project_github_connections'::regclass
      and confrelid = 'auth.users'::regclass
      and confdeltype = 'n'
  ) then
    raise exception 'A GitHub foreign key does not reference projects with cascade, or connected_by does not clear on user delete.';
  end if;

  -- pg_get_triggerdef() omits the schema when public is on the search path, so the
  -- function is identified from pg_trigger.tgfoid. tgtype 19 is ROW + BEFORE + UPDATE.
  if not exists (
    select 1
    from pg_trigger
    join pg_proc on pg_proc.oid = pg_trigger.tgfoid
    where pg_trigger.tgname = 'project_github_connections_touch_updated_at'
      and pg_trigger.tgrelid = 'public.project_github_connections'::regclass
      and not pg_trigger.tgisinternal
      and pg_trigger.tgenabled = 'O'
      and pg_trigger.tgtype = 19
      and pg_proc.oid = 'public.touch_updated_at()'::regprocedure
      and pg_proc.pronamespace = 'public'::regnamespace
      and pg_get_function_identity_arguments(pg_proc.oid) = ''
      and pg_proc.prorettype = 'trigger'::regtype
      and pg_proc.prosecdef = false
  ) or not exists (
    select 1
    from pg_trigger
    join pg_proc on pg_proc.oid = pg_trigger.tgfoid
    where pg_trigger.tgname = 'project_github_activity_touch_updated_at'
      and pg_trigger.tgrelid = 'public.project_github_activity'::regclass
      and not pg_trigger.tgisinternal
      and pg_trigger.tgenabled = 'O'
      and pg_trigger.tgtype = 19
      and pg_proc.oid = 'public.touch_updated_at()'::regprocedure
      and pg_proc.pronamespace = 'public'::regnamespace
      and pg_get_function_identity_arguments(pg_proc.oid) = ''
      and pg_proc.prorettype = 'trigger'::regtype
      and pg_proc.prosecdef = false
  ) then
    raise exception 'An updated_at trigger does not call the existing public.touch_updated_at().';
  end if;

  if exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name in ('project_github_connections', 'project_github_activity')
      and column_name in (
        'token',
        'access_token',
        'secret',
        'payload',
        'email',
        'diff',
        'branch',
        'files',
        'raw'
      )
  ) then
    raise exception 'A GitHub table contains a forbidden token, secret, payload, email, or raw column.';
  end if;
end $$;

commit;
