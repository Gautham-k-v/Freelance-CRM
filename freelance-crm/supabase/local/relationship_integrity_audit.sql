-- Read-only relationship integrity classification.
-- Working-local postgres only. Does not repair records.
-- Intentional optional relationships are reported separately from confirmed defects.
-- A lead/project client difference without persisted administrator intent is
-- classified as requiring review, not as proven corruption.

begin;
set transaction read only;

do $guard$
begin
  if current_database() is distinct from 'postgres' then
    raise exception 'Run this audit only on working-local postgres.';
  end if;
  if current_user is distinct from 'postgres' then
    raise exception 'Run this audit as postgres.';
  end if;
end
$guard$;

select pg_catalog.json_build_object(
  'confirmed_invalid_relationships', pg_catalog.json_build_object(
    'projects_invalid_lead_reference', (
      select count(*)
      from public.projects
      left join public.leads on leads.id = projects.lead_id
      where leads.id is null
    ),
    'projects_invalid_client_reference', (
      select count(*)
      from public.projects
      left join public.profiles on profiles.id = projects.client_user_id
      where projects.client_user_id is not null
        and (profiles.id is null or profiles.role is distinct from 'client')
    ),
    'projects_invalid_developer_reference', (
      select count(*)
      from public.projects
      left join public.profiles on profiles.id = projects.developer_user_id
      where projects.developer_user_id is not null
        and (profiles.id is null or profiles.role is distinct from 'developer')
    ),
    'projects_invalid_employer_reference', (
      select count(*)
      from public.projects
      left join public.profiles on profiles.id = projects.employer_user_id
      where projects.employer_user_id is not null
        and (profiles.id is null or profiles.role is distinct from 'employer')
    ),
    'duplicate_project_assignments', (
      select count(*)
      from (
        select project_id, user_id
        from public.project_assignments
        group by project_id, user_id
        having count(*) > 1
      ) as duplicate_assignments
    ),
    'orphaned_or_stale_access_grants', (
      select count(*)
      from public.access_grants
      left join public.profiles on profiles.id = access_grants.user_id
      left join public.projects on projects.id::text = pg_catalog.btrim(access_grants.record_id)
      where access_grants.resource is distinct from 'projects'
        or profiles.id is null
        or projects.id is null
        or profiles.role not in ('client', 'developer')
    )
  ),
  'requires_review', pg_catalog.json_build_object(
    'converted_lead_unassigned_projects', (
      select count(*)
      from public.projects
      join public.leads on leads.id = projects.lead_id
      where leads.client_user_id is not null
        and projects.client_user_id is null
    ),
    'converted_lead_different_client_projects', (
      select count(*)
      from public.projects
      join public.leads on leads.id = projects.lead_id
      where leads.client_user_id is not null
        and projects.client_user_id is not null
        and projects.client_user_id is distinct from leads.client_user_id
    )
  ),
  'legitimate_optional_relationships', pg_catalog.json_build_object(
    'unconverted_lead_unassigned_projects', (
      select count(*)
      from public.projects
      join public.leads on leads.id = projects.lead_id
      where leads.client_user_id is null
        and projects.client_user_id is null
    ),
    'projects_without_developer_column', (
      select count(*)
      from public.projects
      where projects.developer_user_id is null
    ),
    'projects_without_employer', (
      select count(*)
      from public.projects
      where projects.employer_user_id is null
    ),
    'assignment_without_matching_developer_column', (
      select count(*)
      from public.project_assignments
      join public.projects on projects.id = project_assignments.project_id
      join public.profiles on profiles.id = project_assignments.user_id
      where profiles.role = 'developer'
        and projects.developer_user_id is distinct from project_assignments.user_id
    )
  )
) as relationship_integrity_audit;

rollback;
