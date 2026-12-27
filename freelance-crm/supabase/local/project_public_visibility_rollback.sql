-- Rollback for Phase 13B public project visibility.
-- Apply only on a disposable database. Do not roll back working-local merely
-- to demonstrate rollback. Existing internal project, milestone, and update
-- rows are preserved. Public configuration and public text are removed.

begin;

do $preflight$
begin
  if current_user is distinct from 'postgres' then
    raise exception 'Roll back public project visibility as postgres.';
  end if;
end
$preflight$;

drop function if exists public.admin_unpublish_project_update(integer, uuid);
drop function if exists public.admin_publish_project_update(integer, uuid, text);
drop function if exists public.admin_unpublish_project_milestone(integer, uuid);
drop function if exists public.admin_publish_project_milestone(integer, uuid, text);
drop function if exists public.admin_read_project_public_content(integer);
drop function if exists public.admin_set_project_public_sharing(integer, boolean, boolean);
drop function if exists public.admin_set_project_public_sharing(integer, boolean);
drop function if exists public.admin_save_project_public_profile(integer, text, text, boolean, boolean, timestamptz);
drop function if exists public.admin_save_project_public_profile(integer, text, text, boolean, boolean);
drop function if exists public.admin_read_project_public_profile(integer);
drop function if exists public.admin_require_active_administrator();

drop trigger if exists project_updates_public_guard on public.project_updates;
drop trigger if exists project_milestones_public_guard on public.project_milestones;
drop function if exists public.project_public_update_guard();
drop function if exists public.project_public_content_guard();

drop table if exists public.project_public_profiles;

alter table public.project_updates drop constraint if exists project_updates_public_publish_check;
alter table public.project_updates drop constraint if exists project_updates_public_body_check;
alter table public.project_milestones drop constraint if exists project_milestones_public_publish_check;
alter table public.project_milestones drop constraint if exists project_milestones_public_title_check;

alter table public.project_updates drop column if exists public_body;
alter table public.project_updates drop column if exists is_public;
alter table public.project_milestones drop column if exists public_title;
alter table public.project_milestones drop column if exists is_public;

grant select, insert, update on table public.project_milestones to authenticated;
grant select, insert, update on table public.project_updates to authenticated;

commit;
