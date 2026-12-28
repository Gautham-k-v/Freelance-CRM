-- Rollback for the Phase 13B public tracking reader.
-- Apply only on a disposable database before rolling back tracking links.

begin;

drop function if exists public.preview_project_public_tracking(integer);
drop function if exists public.read_public_project_tracking(bytea);
drop function if exists public.project_public_tracking_projection(integer);

commit;
