-- Phase 13B shared public projection and restricted tracking reader.
-- Apply after supabase/local/project_tracking_links.sql as postgres.
-- Do not run this file on hosted Supabase.
--
-- Public JSON contract:
--   public_title: required approved title
--   public_status: approved controlled status or null
--   progress: integer or null when enabled; null when disabled
--   deadline: date text or null when enabled; null when disabled
--   milestones: at most 50 approved rows, ordered by position, created_at, public_title
--   updates: at most 20 approved rows, newest first
--   last_public_update_at: latest approved public update or completed public milestone
-- Disabled optional fields are returned as null. Internal names, bodies,
-- account IDs, hashes, and tokens are never included.
--
-- read_public_project_tracking(bytea) returns null for every unavailable case.

begin;

do $preflight$
begin
  if current_user is distinct from 'postgres' then
    raise exception 'Install the public tracking reader as postgres.';
  end if;
  if to_regclass('public.project_tracking_links') is null
    or to_regclass('public.project_public_profiles') is null
  then
    raise exception 'Tracking links or public profiles are missing.';
  end if;
end
$preflight$;

create or replace function public.project_public_tracking_projection(target_project_id integer)
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public, pg_temp
as $function$
declare
  profile public.project_public_profiles%rowtype;
  project_progress integer;
  project_deadline date;
  milestones jsonb;
  updates jsonb;
  last_update timestamptz;
  last_milestone timestamptz;
begin
  select *
    into profile
  from public.project_public_profiles
  where project_id = target_project_id;

  if not found
    or profile.sharing_enabled is not true
    or profile.public_title is null
  then
    return null;
  end if;

  select progress, deadline
    into project_progress, project_deadline
  from public.projects
  where id = target_project_id;

  if not found then
    return null;
  end if;

  select coalesce(jsonb_agg(item order by item_position, item_created, item_title), '[]'::jsonb)
    into milestones
  from (
    select
      jsonb_build_object(
        'public_title', rows.public_title,
        'status', rows.status
      ) as item,
      rows.position as item_position,
      rows.created_at as item_created,
      rows.public_title as item_title
    from public.project_milestones as rows
    where rows.project_id = target_project_id
      and rows.is_public = true
      and rows.public_title is not null
    order by rows.position, rows.created_at, rows.public_title
    limit 50
  ) as approved_milestones;

  select coalesce(jsonb_agg(item order by item_created desc, item_body), '[]'::jsonb)
    into updates
  from (
    select
      jsonb_build_object(
        'public_body', rows.public_body,
        'created_at', rows.created_at
      ) as item,
      rows.created_at as item_created,
      rows.public_body as item_body
    from public.project_updates as rows
    where rows.project_id = target_project_id
      and rows.is_public = true
      and rows.public_body is not null
    order by rows.created_at desc, rows.public_body
    limit 20
  ) as approved_updates;

  select max(rows.created_at)
    into last_update
  from public.project_updates as rows
  where rows.project_id = target_project_id
    and rows.is_public = true
    and rows.public_body is not null;

  select max(rows.completed_at)
    into last_milestone
  from public.project_milestones as rows
  where rows.project_id = target_project_id
    and rows.is_public = true
    and rows.public_title is not null
    and rows.completed_at is not null;

  return jsonb_build_object(
    'public_title', profile.public_title,
    'public_status', profile.public_status,
    'progress', case when profile.show_progress then project_progress else null end,
    'deadline', case when profile.show_deadline then project_deadline else null end,
    'milestones', milestones,
    'updates', updates,
    'last_public_update_at', (
      select max(stamp)
      from (values (last_update), (last_milestone)) as stamps(stamp)
    )
  );
end;
$function$;

create or replace function public.read_public_project_tracking(p_token_hash bytea)
returns jsonb
language plpgsql
volatile
security definer
set search_path = pg_catalog, public, pg_temp
as $function$
declare
  found_project integer;
  link_revoked timestamptz;
  link_expires timestamptz;
  projection jsonb;
begin
  if p_token_hash is null or octet_length(p_token_hash) <> 32 then
    return null;
  end if;

  select links.project_id
    into found_project
  from public.project_tracking_links as links
  where links.token_hash = p_token_hash;

  if found_project is null then
    return null;
  end if;

  perform 1 from public.projects where id = found_project for share;
  if not found then
    return null;
  end if;

  perform 1
  from public.project_public_profiles
  where project_id = found_project
  for share;

  select links.revoked_at, links.expires_at
    into link_revoked, link_expires
  from public.project_tracking_links as links
  where links.token_hash = p_token_hash
    and links.project_id = found_project
  for share;

  if not found
    or link_revoked is not null
    or link_expires <= timezone('utc', now())
  then
    return null;
  end if;

  projection := public.project_public_tracking_projection(found_project);
  return projection;
end;
$function$;

create or replace function public.preview_project_public_tracking(target_project_id integer)
returns jsonb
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

  return public.project_public_tracking_projection(target_project_id);
end;
$function$;

alter function public.project_public_tracking_projection(integer) owner to postgres;
alter function public.read_public_project_tracking(bytea) owner to postgres;
alter function public.preview_project_public_tracking(integer) owner to postgres;

revoke all on function public.project_public_tracking_projection(integer) from public, anon, authenticated, service_role;
revoke all on function public.read_public_project_tracking(bytea) from public, anon, authenticated;
revoke all on function public.preview_project_public_tracking(integer) from public, anon, service_role;

grant execute on function public.read_public_project_tracking(bytea) to postgres, service_role;
grant execute on function public.preview_project_public_tracking(integer) to authenticated;

comment on function public.read_public_project_tracking(bytea) is
  'Trusted backend reader. Returns the public projection or null. Not executable by anon or authenticated.';

commit;
