-- Rollback for supabase/local/lead_project_client_linking.sql.
-- Drops only the Phase 12 linking review functions.
-- Does not change leads, projects, grants, assignments, or existing relationship RPCs.

begin;

drop function if exists public.link_lead_unassigned_projects(integer, uuid, integer[]);
drop function if exists public.review_converted_lead_projects(integer);

commit;
