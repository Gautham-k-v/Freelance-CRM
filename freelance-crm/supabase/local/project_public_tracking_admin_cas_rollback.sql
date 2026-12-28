-- Rollback for Phase 13C administrator expected-state corrections.
-- Apply only on a disposable database. Restores the Phase 13B signatures.

begin;

drop function if exists public.admin_read_project_public_content(integer);
drop function if exists public.admin_rotate_project_tracking_link(integer, uuid, integer, text);
drop function if exists public.admin_revoke_project_tracking_link(integer, uuid);
drop function if exists public.admin_save_project_public_profile(integer, text, text, boolean, boolean, timestamptz);
drop function if exists public.admin_set_project_public_sharing(integer, boolean, boolean);

commit;
