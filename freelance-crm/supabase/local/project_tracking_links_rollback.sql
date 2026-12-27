-- Rollback for Phase 13B tracking link lifecycle.
-- Apply only on a disposable database after the reader rollback.
-- Restores the B1 sharing function, which does not revoke tracking links.
-- Existing internal project records are preserved. Tracking hashes are removed.

begin;

do $preflight$
begin
  if current_user is distinct from 'postgres' then
    raise exception 'Roll back project tracking links as postgres.';
  end if;
end
$preflight$;

drop function if exists public.admin_revoke_project_tracking_link(integer, uuid);
drop function if exists public.admin_revoke_project_tracking_link(integer);
drop function if exists public.admin_rotate_project_tracking_link(integer, uuid, integer, text);
drop function if exists public.admin_rotate_project_tracking_link(integer, integer, text);
drop function if exists public.admin_read_project_tracking_link_status(integer);
drop function if exists public.admin_generate_project_tracking_link(integer, integer, text);
drop function if exists public.project_tracking_retire_unusable(integer);
drop function if exists public.project_tracking_lock_project(integer);
drop function if exists public.project_tracking_expiry(integer);
drop function if exists public.project_tracking_new_token();
drop function if exists public.project_tracking_token_hash(text);
drop function if exists public.project_tracking_canonical_token_ok(text);

drop table if exists public.project_tracking_links;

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

alter function public.admin_set_project_public_sharing(integer, boolean) owner to postgres;
revoke all on function public.admin_set_project_public_sharing(integer, boolean) from public, anon, service_role;
grant execute on function public.admin_set_project_public_sharing(integer, boolean) to authenticated;

commit;
