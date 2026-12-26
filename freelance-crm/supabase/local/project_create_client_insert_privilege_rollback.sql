-- Rollback for supabase/local/project_create_client_insert_privilege.sql.
-- Restores the previous authenticated INSERT column list, including client_user_id.

begin;

revoke insert on table public.projects from public, anon, authenticated, service_role;
grant insert (
  assigned_to,
  budget,
  client_user_id,
  created_at,
  deadline,
  description,
  developer_user_id,
  employer_user_id,
  id,
  lead_id,
  name,
  progress,
  scope,
  start_date,
  status,
  updated_at
) on table public.projects to authenticated;

commit;
