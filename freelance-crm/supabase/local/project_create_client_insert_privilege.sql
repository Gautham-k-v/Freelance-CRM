-- Close direct project-client inserts after create_project_atomic is installed.
-- Apply on working-local as postgres. Do not run this file on hosted Supabase.
--
-- Authenticated INSERT remains available for ordinary project columns.
-- client_user_id, progress, id, created_at, and updated_at stay outside that
-- allowlist. Client association on create goes through create_project_atomic.

begin;

do $preflight$
begin
  if current_user is distinct from 'postgres' then
    raise exception 'Install project create client privilege as postgres.';
  end if;

  if to_regprocedure('public.create_project_atomic(text,integer,numeric,text,text,date,date,text,uuid,uuid)') is null then
    raise exception 'public.create_project_atomic is missing. Client insert privilege was not changed.';
  end if;
end
$preflight$;

revoke insert on table public.projects from public, anon, authenticated, service_role;
grant insert (
  lead_id,
  name,
  description,
  budget,
  status,
  start_date,
  deadline,
  assigned_to,
  employer_user_id,
  developer_user_id,
  scope
) on table public.projects to authenticated;

commit;
