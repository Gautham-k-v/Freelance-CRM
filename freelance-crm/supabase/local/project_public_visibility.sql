-- Phase 13B public project visibility contract.
-- Apply on working-local and the disposable comparator database as postgres.
-- Do not run this file on hosted Supabase.
--
-- Existing projects, milestones, and updates stay private. Sharing is disabled
-- by default. Public titles and bodies are stored separately and are never
-- copied from internal names, titles, or bodies.
--
-- Length limits:
--   public_title: 1-80 characters after trim
--   public_status: planning, in_progress, on_hold, completed, cancelled
--   milestone public_title: 1-80 characters after trim
--   update public_body: 1-500 characters after trim
--
-- Progress and deadline visibility default to false. Optional public fields
-- that are disabled are omitted from later public projections.

begin;

do $preflight$
begin
  if current_user is distinct from 'postgres' then
    raise exception 'Install public project visibility as postgres.';
  end if;

  if to_regclass('public.projects') is null
    or to_regclass('public.project_milestones') is null
    or to_regclass('public.project_updates') is null
    or to_regclass('public.profiles') is null
    or to_regprocedure('public.is_admin()') is null
  then
    raise exception 'projects, project_milestones, project_updates, profiles, or is_admin() is missing.';
  end if;
end
$preflight$;

create table if not exists public.project_public_profiles (
  project_id integer primary key references public.projects(id) on delete cascade,
  sharing_enabled boolean not null default false,
  public_title text,
  public_status text,
  show_progress boolean not null default false,
  show_deadline boolean not null default false,
  created_at timestamptz not null default timezone('utc', now()),
  updated_at timestamptz not null default timezone('utc', now()),
  updated_by uuid references public.profiles(id) on delete set null,
  constraint project_public_profiles_title_check check (
    public_title is null
    or (
      public_title = btrim(public_title)
      and char_length(public_title) between 1 and 80
    )
  ),
  constraint project_public_profiles_status_check check (
    public_status is null
    or public_status in ('planning', 'in_progress', 'on_hold', 'completed', 'cancelled')
  ),
  constraint project_public_profiles_sharing_title_check check (
    sharing_enabled = false
    or (
      public_title is not null
      and char_length(public_title) between 1 and 80
    )
  )
);

create index if not exists project_public_profiles_sharing_idx
  on public.project_public_profiles (sharing_enabled)
  where sharing_enabled = true;

alter table public.project_milestones
  add column if not exists is_public boolean not null default false;

alter table public.project_milestones
  add column if not exists public_title text;

alter table public.project_updates
  add column if not exists is_public boolean not null default false;

alter table public.project_updates
  add column if not exists public_body text;

alter table public.project_milestones
  drop constraint if exists project_milestones_public_title_check;

alter table public.project_milestones
  add constraint project_milestones_public_title_check check (
    public_title is null
    or (
      public_title = btrim(public_title)
      and char_length(public_title) between 1 and 80
    )
  );

alter table public.project_milestones
  drop constraint if exists project_milestones_public_publish_check;

alter table public.project_milestones
  add constraint project_milestones_public_publish_check check (
    is_public = false
    or public_title is not null
  );

alter table public.project_updates
  drop constraint if exists project_updates_public_body_check;

alter table public.project_updates
  add constraint project_updates_public_body_check check (
    public_body is null
    or (
      public_body = btrim(public_body)
      and char_length(public_body) between 1 and 500
    )
  );

alter table public.project_updates
  drop constraint if exists project_updates_public_publish_check;

alter table public.project_updates
  add constraint project_updates_public_publish_check check (
    is_public = false
    or public_body is not null
  );

create or replace function public.project_public_content_guard()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $function$
begin
  if current_user is not distinct from 'postgres' then
    return new;
  end if;

  if tg_op = 'INSERT' then
    if coalesce(new.is_public, false) or new.public_title is not null then
      raise exception 'Public milestone visibility can be changed only through the administrator contract.';
    end if;
    return new;
  end if;

  if new.is_public is distinct from old.is_public
    or new.public_title is distinct from old.public_title
  then
    raise exception 'Public milestone visibility can be changed only through the administrator contract.';
  end if;

  return new;
end;
$function$;

create or replace function public.project_public_update_guard()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $function$
begin
  if current_user is not distinct from 'postgres' then
    return new;
  end if;

  if tg_op = 'INSERT' then
    if coalesce(new.is_public, false) or new.public_body is not null then
      raise exception 'Public update visibility can be changed only through the administrator contract.';
    end if;
    return new;
  end if;

  if new.is_public is distinct from old.is_public
    or new.public_body is distinct from old.public_body
  then
    raise exception 'Public update visibility can be changed only through the administrator contract.';
  end if;

  return new;
end;
$function$;

drop trigger if exists project_milestones_public_guard on public.project_milestones;
create trigger project_milestones_public_guard
before insert or update on public.project_milestones
for each row
execute function public.project_public_content_guard();

drop trigger if exists project_updates_public_guard on public.project_updates;
create trigger project_updates_public_guard
before insert or update on public.project_updates
for each row
execute function public.project_public_update_guard();

alter table public.project_public_profiles enable row level security;

revoke all on table public.project_public_profiles from public, anon, authenticated, service_role;
grant select, insert, update, delete on table public.project_public_profiles to postgres;

revoke all on table public.project_milestones from public, anon;
revoke all on table public.project_updates from public, anon;

revoke select, insert, update on table public.project_milestones from authenticated;
revoke select, insert, update on table public.project_updates from authenticated;

grant select (
  id, project_ref, title, detail, status, position, completed_at, created_at, project_id
) on table public.project_milestones to authenticated;
grant insert (
  id, project_ref, title, detail, status, position, completed_at, created_at, project_id
) on table public.project_milestones to authenticated;
grant update (
  id, project_ref, title, detail, status, position, completed_at, created_at, project_id
) on table public.project_milestones to authenticated;

grant select (
  id, project_ref, author_id, body, created_at, project_id
) on table public.project_updates to authenticated;
grant insert (
  id, project_ref, author_id, body, created_at, project_id
) on table public.project_updates to authenticated;
grant update (
  id, project_ref, author_id, body, created_at, project_id
) on table public.project_updates to authenticated;

create or replace function public.admin_require_active_administrator()
returns uuid
language plpgsql
stable
security definer
set search_path = pg_catalog, public, pg_temp
as $function$
declare
  actor uuid;
begin
  actor := auth.uid();
  if actor is null or public.is_admin() is not true then
    raise exception 'Only an active administrator can manage public project tracking.';
  end if;
  return actor;
end;
$function$;

create or replace function public.admin_read_project_public_profile(target_project_id integer)
returns table (
  project_id integer,
  sharing_enabled boolean,
  public_title text,
  public_status text,
  show_progress boolean,
  show_deadline boolean,
  updated_at timestamptz
)
language plpgsql
stable
security definer
set search_path = pg_catalog, public, pg_temp
as $function$
begin
  perform public.admin_require_active_administrator();

  if target_project_id is null or not exists (
    select 1 from public.projects where id = target_project_id
  ) then
    raise exception 'The project is not available.';
  end if;

  return query
  select
    profiles.project_id,
    profiles.sharing_enabled,
    profiles.public_title,
    profiles.public_status,
    profiles.show_progress,
    profiles.show_deadline,
    profiles.updated_at
  from public.project_public_profiles as profiles
  where profiles.project_id = target_project_id;

  if not found then
    return query
    select
      target_project_id,
      false,
      null::text,
      null::text,
      false,
      false,
      null::timestamptz;
  end if;
end;
$function$;

create or replace function public.admin_save_project_public_profile(
  target_project_id integer,
  next_public_title text,
  next_public_status text,
  next_show_progress boolean,
  next_show_deadline boolean
)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $function$
declare
  actor uuid;
  cleaned_title text;
  cleaned_status text;
  currently_sharing boolean;
begin
  actor := public.admin_require_active_administrator();

  if target_project_id is null then
    raise exception 'The project is not available.';
  end if;

  perform 1 from public.projects where id = target_project_id for update;
  if not found then
    raise exception 'The project is not available.';
  end if;

  cleaned_title := nullif(btrim(coalesce(next_public_title, '')), '');
  cleaned_status := nullif(btrim(coalesce(next_public_status, '')), '');

  if cleaned_title is not null and char_length(cleaned_title) > 80 then
    raise exception 'The public title is not valid.';
  end if;

  if cleaned_status is not null
    and cleaned_status not in ('planning', 'in_progress', 'on_hold', 'completed', 'cancelled')
  then
    raise exception 'The public status is not valid.';
  end if;

  select sharing_enabled
    into currently_sharing
  from public.project_public_profiles
  where project_id = target_project_id
  for update;

  if currently_sharing is true and cleaned_title is null then
    raise exception 'A public title is required while sharing is enabled.';
  end if;

  insert into public.project_public_profiles (
    project_id,
    sharing_enabled,
    public_title,
    public_status,
    show_progress,
    show_deadline,
    updated_at,
    updated_by
  )
  values (
    target_project_id,
    coalesce(currently_sharing, false),
    cleaned_title,
    cleaned_status,
    coalesce(next_show_progress, false),
    coalesce(next_show_deadline, false),
    timezone('utc', now()),
    actor
  )
  on conflict (project_id) do update
  set public_title = excluded.public_title,
      public_status = excluded.public_status,
      show_progress = excluded.show_progress,
      show_deadline = excluded.show_deadline,
      updated_at = excluded.updated_at,
      updated_by = excluded.updated_by;
end;
$function$;

create or replace function public.admin_set_project_public_sharing(
  target_project_id integer,
  next_sharing_enabled boolean
)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $function$
declare
  actor uuid;
  current_title text;
begin
  actor := public.admin_require_active_administrator();

  if target_project_id is null or next_sharing_enabled is null then
    raise exception 'The project is not available.';
  end if;

  perform 1 from public.projects where id = target_project_id for update;
  if not found then
    raise exception 'The project is not available.';
  end if;

  select public_title
    into current_title
  from public.project_public_profiles
  where project_id = target_project_id
  for update;

  if next_sharing_enabled and (current_title is null or char_length(current_title) < 1) then
    raise exception 'A public title is required before sharing can be enabled.';
  end if;

  insert into public.project_public_profiles (
    project_id,
    sharing_enabled,
    public_title,
    show_progress,
    show_deadline,
    updated_at,
    updated_by
  )
  values (
    target_project_id,
    next_sharing_enabled,
    current_title,
    false,
    false,
    timezone('utc', now()),
    actor
  )
  on conflict (project_id) do update
  set sharing_enabled = excluded.sharing_enabled,
      updated_at = excluded.updated_at,
      updated_by = excluded.updated_by;
end;
$function$;

create or replace function public.admin_publish_project_milestone(
  target_project_id integer,
  target_milestone_id uuid,
  next_public_title text
)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $function$
declare
  cleaned_title text;
  internal_title text;
  internal_detail text;
  internal_status text;
begin
  perform public.admin_require_active_administrator();
  cleaned_title := nullif(btrim(coalesce(next_public_title, '')), '');

  if cleaned_title is null or char_length(cleaned_title) > 80 then
    raise exception 'The public milestone title is not valid.';
  end if;

  select title, detail, status
    into internal_title, internal_detail, internal_status
  from public.project_milestones
  where id = target_milestone_id
    and project_id = target_project_id
  for update;

  if not found then
    raise exception 'The milestone is not available for this project.';
  end if;

  update public.project_milestones
  set is_public = true,
      public_title = cleaned_title
  where id = target_milestone_id
    and project_id = target_project_id;

  if exists (
    select 1
    from public.project_milestones
    where id = target_milestone_id
      and (
        title is distinct from internal_title
        or detail is distinct from internal_detail
        or status is distinct from internal_status
      )
  ) then
    raise exception 'Publishing must not change internal milestone content.';
  end if;
end;
$function$;

create or replace function public.admin_unpublish_project_milestone(
  target_project_id integer,
  target_milestone_id uuid
)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $function$
begin
  perform public.admin_require_active_administrator();

  update public.project_milestones
  set is_public = false
  where id = target_milestone_id
    and project_id = target_project_id;

  if not found then
    raise exception 'The milestone is not available for this project.';
  end if;
end;
$function$;

create or replace function public.admin_publish_project_update(
  target_project_id integer,
  target_update_id uuid,
  next_public_body text
)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $function$
declare
  cleaned_body text;
  internal_body text;
  internal_author uuid;
begin
  perform public.admin_require_active_administrator();
  cleaned_body := nullif(btrim(coalesce(next_public_body, '')), '');

  if cleaned_body is null or char_length(cleaned_body) > 500 then
    raise exception 'The public update text is not valid.';
  end if;

  select body, author_id
    into internal_body, internal_author
  from public.project_updates
  where id = target_update_id
    and project_id = target_project_id
  for update;

  if not found then
    raise exception 'The update is not available for this project.';
  end if;

  update public.project_updates
  set is_public = true,
      public_body = cleaned_body
  where id = target_update_id
    and project_id = target_project_id;

  if exists (
    select 1
    from public.project_updates
    where id = target_update_id
      and (
        body is distinct from internal_body
        or author_id is distinct from internal_author
      )
  ) then
    raise exception 'Publishing must not change internal update content.';
  end if;
end;
$function$;

create or replace function public.admin_unpublish_project_update(
  target_project_id integer,
  target_update_id uuid
)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $function$
begin
  perform public.admin_require_active_administrator();

  update public.project_updates
  set is_public = false
  where id = target_update_id
    and project_id = target_project_id;

  if not found then
    raise exception 'The update is not available for this project.';
  end if;
end;
$function$;

alter function public.project_public_content_guard() owner to postgres;
alter function public.project_public_update_guard() owner to postgres;
alter function public.admin_require_active_administrator() owner to postgres;
alter function public.admin_read_project_public_profile(integer) owner to postgres;
alter function public.admin_save_project_public_profile(integer, text, text, boolean, boolean) owner to postgres;
alter function public.admin_set_project_public_sharing(integer, boolean) owner to postgres;
alter function public.admin_publish_project_milestone(integer, uuid, text) owner to postgres;
alter function public.admin_unpublish_project_milestone(integer, uuid) owner to postgres;
alter function public.admin_publish_project_update(integer, uuid, text) owner to postgres;
alter function public.admin_unpublish_project_update(integer, uuid) owner to postgres;

revoke all on function public.project_public_content_guard() from public, anon, authenticated, service_role;
revoke all on function public.project_public_update_guard() from public, anon, authenticated, service_role;
revoke all on function public.admin_require_active_administrator() from public, anon, authenticated, service_role;
revoke all on function public.admin_read_project_public_profile(integer) from public, anon, service_role;
revoke all on function public.admin_save_project_public_profile(integer, text, text, boolean, boolean) from public, anon, service_role;
revoke all on function public.admin_set_project_public_sharing(integer, boolean) from public, anon, service_role;
revoke all on function public.admin_publish_project_milestone(integer, uuid, text) from public, anon, service_role;
revoke all on function public.admin_unpublish_project_milestone(integer, uuid) from public, anon, service_role;
revoke all on function public.admin_publish_project_update(integer, uuid, text) from public, anon, service_role;
revoke all on function public.admin_unpublish_project_update(integer, uuid) from public, anon, service_role;

grant execute on function public.admin_read_project_public_profile(integer) to authenticated;
grant execute on function public.admin_save_project_public_profile(integer, text, text, boolean, boolean) to authenticated;
grant execute on function public.admin_set_project_public_sharing(integer, boolean) to authenticated;
grant execute on function public.admin_publish_project_milestone(integer, uuid, text) to authenticated;
grant execute on function public.admin_unpublish_project_milestone(integer, uuid) to authenticated;
grant execute on function public.admin_publish_project_update(integer, uuid, text) to authenticated;
grant execute on function public.admin_unpublish_project_update(integer, uuid) to authenticated;

comment on table public.project_public_profiles is
  'Administrator-managed public project configuration. Sharing is disabled by default. Internal project names stay private.';

commit;
