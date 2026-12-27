-- Phase 13C administrator expected-state corrections.
-- Apply after the Phase 13B public tracking files as postgres.
-- Do not run this file on hosted Supabase.
--
-- Rotate and revoke now require the link identity that the administrator
-- confirmed. Configuration save and sharing changes reject a stale
-- updated_at or sharing flag. Administrators can read public milestone and
-- update fields through a dedicated RPC because those columns are not
-- granted to authenticated table reads.

begin;

do $preflight$
begin
  if current_user is distinct from 'postgres' then
    raise exception 'Install administrator tracking expected-state corrections as postgres.';
  end if;
  if to_regprocedure('public.admin_rotate_project_tracking_link(integer,integer,text)') is null
    and to_regprocedure('public.admin_rotate_project_tracking_link(integer,uuid,integer,text)') is null
  then
    raise exception 'Phase 13B tracking link functions are missing.';
  end if;
end
$preflight$;

drop function if exists public.admin_rotate_project_tracking_link(integer, integer, text);
drop function if exists public.admin_revoke_project_tracking_link(integer);
drop function if exists public.admin_save_project_public_profile(integer, text, text, boolean, boolean);
drop function if exists public.admin_set_project_public_sharing(integer, boolean);

create or replace function public.admin_save_project_public_profile(
  target_project_id integer,
  next_public_title text,
  next_public_status text,
  next_show_progress boolean,
  next_show_deadline boolean,
  expected_updated_at timestamptz default null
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
  current_updated_at timestamptz;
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

  select sharing_enabled, updated_at
    into currently_sharing, current_updated_at
  from public.project_public_profiles
  where project_id = target_project_id
  for update;

  if current_updated_at is distinct from expected_updated_at then
    raise exception 'The public configuration has changed. Reload and try again.';
  end if;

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
    timezone('utc', clock_timestamp()),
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
  next_sharing_enabled boolean,
  expected_sharing_enabled boolean default null
)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $function$
declare
  actor uuid;
  current_title text;
  currently_sharing boolean;
begin
  actor := public.admin_require_active_administrator();

  if target_project_id is null or next_sharing_enabled is null then
    raise exception 'The project is not available.';
  end if;

  perform public.project_tracking_lock_project(target_project_id);

  select public_title, sharing_enabled
    into current_title, currently_sharing
  from public.project_public_profiles
  where project_id = target_project_id
  for update;

  if expected_sharing_enabled is not null
    and coalesce(currently_sharing, false) is distinct from expected_sharing_enabled
  then
    raise exception 'The sharing state has changed. Reload and try again.';
  end if;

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
    timezone('utc', clock_timestamp()),
    actor
  )
  on conflict (project_id) do update
  set sharing_enabled = excluded.sharing_enabled,
      updated_at = excluded.updated_at,
      updated_by = excluded.updated_by;

  if next_sharing_enabled is not true then
    update public.project_tracking_links
    set revoked_at = timezone('utc', now())
    where project_id = target_project_id
      and revoked_at is null;
  end if;
end;
$function$;

create or replace function public.admin_rotate_project_tracking_link(
  target_project_id integer,
  expected_link_id uuid,
  expires_in_days integer default 90,
  next_label text default null
)
returns table (
  link_id uuid,
  tracking_token text,
  expires_at timestamptz
)
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $function$
declare
  actor uuid;
  sharing boolean;
  title text;
  cleaned_label text;
  token text;
  token_hash bytea;
  new_id uuid;
  expiry timestamptz;
  current_id uuid;
begin
  actor := public.admin_require_active_administrator();
  perform public.project_tracking_lock_project(target_project_id);

  if expected_link_id is null then
    raise exception 'The tracking link has changed. Reload and try again.';
  end if;

  select sharing_enabled, public_title
    into sharing, title
  from public.project_public_profiles
  where project_id = target_project_id;

  if sharing is not true or title is null then
    raise exception 'Sharing must be enabled with a public title before a link can be rotated.';
  end if;

  select links.id
    into current_id
  from public.project_tracking_links as links
  where links.project_id = target_project_id
    and links.revoked_at is null
  for update;

  if current_id is null or current_id is distinct from expected_link_id then
    raise exception 'The tracking link has changed. Reload and try again.';
  end if;

  cleaned_label := nullif(btrim(coalesce(next_label, '')), '');
  if cleaned_label is not null and char_length(cleaned_label) > 40 then
    raise exception 'The tracking link label is not valid.';
  end if;

  expiry := public.project_tracking_expiry(expires_in_days);
  token := public.project_tracking_new_token();
  token_hash := public.project_tracking_token_hash(token);

  update public.project_tracking_links as links
  set revoked_at = timezone('utc', now())
  where links.id = current_id
    and links.revoked_at is null;

  if not found then
    raise exception 'The tracking link could not be rotated.';
  end if;

  insert into public.project_tracking_links (
    project_id, token_hash, created_by, expires_at, label
  )
  values (
    target_project_id, token_hash, actor, expiry, cleaned_label
  )
  returning id into new_id;

  return query select new_id, token, expiry;
end;
$function$;

create or replace function public.admin_revoke_project_tracking_link(
  target_project_id integer,
  expected_link_id uuid
)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $function$
declare
  current_id uuid;
begin
  perform public.admin_require_active_administrator();
  perform public.project_tracking_lock_project(target_project_id);

  if expected_link_id is null then
    raise exception 'The tracking link has changed. Reload and try again.';
  end if;

  select links.id
    into current_id
  from public.project_tracking_links as links
  where links.project_id = target_project_id
    and links.revoked_at is null
  for update;

  if current_id is null or current_id is distinct from expected_link_id then
    raise exception 'The tracking link has changed. Reload and try again.';
  end if;

  update public.project_tracking_links
  set revoked_at = timezone('utc', now())
  where id = current_id
    and revoked_at is null;

  if not found then
    raise exception 'There is no tracking link to revoke.';
  end if;
end;
$function$;

create or replace function public.admin_read_project_public_content(target_project_id integer)
returns table (
  item_kind text,
  item_id uuid,
  is_public boolean,
  public_text text,
  internal_label text,
  item_status text,
  item_position integer,
  created_at timestamptz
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
    'milestone'::text,
    rows.id,
    rows.is_public,
    rows.public_title,
    rows.title,
    rows.status,
    rows.position,
    rows.created_at
  from public.project_milestones as rows
  where rows.project_id = target_project_id
  union all
  select
    'update'::text,
    rows.id,
    rows.is_public,
    rows.public_body,
    rows.body,
    null::text,
    null::integer,
    rows.created_at
  from public.project_updates as rows
  where rows.project_id = target_project_id
  order by 1, 7 nulls last, 8, 2;
end;
$function$;

alter function public.admin_save_project_public_profile(integer, text, text, boolean, boolean, timestamptz) owner to postgres;
alter function public.admin_set_project_public_sharing(integer, boolean, boolean) owner to postgres;
alter function public.admin_rotate_project_tracking_link(integer, uuid, integer, text) owner to postgres;
alter function public.admin_revoke_project_tracking_link(integer, uuid) owner to postgres;
alter function public.admin_read_project_public_content(integer) owner to postgres;

revoke all on function public.admin_save_project_public_profile(integer, text, text, boolean, boolean, timestamptz) from public, anon, service_role;
revoke all on function public.admin_set_project_public_sharing(integer, boolean, boolean) from public, anon, service_role;
revoke all on function public.admin_rotate_project_tracking_link(integer, uuid, integer, text) from public, anon, service_role;
revoke all on function public.admin_revoke_project_tracking_link(integer, uuid) from public, anon, service_role;
revoke all on function public.admin_read_project_public_content(integer) from public, anon, service_role;

grant execute on function public.admin_save_project_public_profile(integer, text, text, boolean, boolean, timestamptz) to authenticated;
grant execute on function public.admin_set_project_public_sharing(integer, boolean, boolean) to authenticated;
grant execute on function public.admin_rotate_project_tracking_link(integer, uuid, integer, text) to authenticated;
grant execute on function public.admin_revoke_project_tracking_link(integer, uuid) to authenticated;
grant execute on function public.admin_read_project_public_content(integer) to authenticated;

commit;
