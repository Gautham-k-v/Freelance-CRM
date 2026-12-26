-- Administrator-confirmed lead-to-project client linking.
-- Apply on working-local as postgres after the existing relationship RPCs.
-- Do not run this file on hosted Supabase.
--
-- review_converted_lead_projects(integer) returns associated projects for a
-- converted lead. It does not write projects, grants, or assignments.
--
-- link_lead_unassigned_projects(integer, uuid, integer[]) links only selected
-- unassigned projects that still belong to the converted lead. The lead row
-- and every selected project are locked. A stale lead client, an unrelated
-- project, or a project that already has a client raises before any grant is
-- written. Each selected project is linked through
-- reassign_project_client_expected(text, uuid, uuid) in the same transaction.
-- One failure rolls back the whole selection.
--
-- Lead conversion and lead unlinking stay unchanged. This file does not
-- overwrite an existing project client and does not add a global match
-- constraint between leads and projects.

begin;

do $preflight$
begin
  if current_user is distinct from 'postgres' then
    raise exception 'Install lead-project linking as postgres.';
  end if;

  if to_regclass('public.leads') is null
    or to_regclass('public.projects') is null
    or to_regclass('public.profiles') is null
    or to_regprocedure('public.is_admin()') is null
    or to_regprocedure('public.reassign_project_client_expected(text,uuid,uuid)') is null
  then
    raise exception 'leads, projects, profiles, is_admin(), or reassign_project_client_expected() is missing.';
  end if;
end
$preflight$;

create or replace function public.review_converted_lead_projects(target_lead_id integer)
returns table (
  lead_id integer,
  lead_name text,
  lead_client_user_id uuid,
  client_full_name text,
  client_status text,
  client_eligible boolean,
  project_id integer,
  project_name text,
  project_status text,
  project_client_user_id uuid,
  link_state text,
  eligible_for_linking boolean
)
language plpgsql
stable
security definer
set search_path = pg_catalog, public, pg_temp
as $function$
declare
  locked_lead public.leads%rowtype;
  client_role text;
  client_account_status text;
  client_name text;
  client_is_eligible boolean := false;
begin
  if auth.uid() is null or auth.role() is distinct from 'authenticated' then
    raise exception 'Sign in before reviewing lead projects.';
  end if;

  if not public.is_admin() then
    raise exception 'An active admin is required to review lead projects.';
  end if;

  if target_lead_id is null or target_lead_id <= 0 then
    raise exception 'That lead could not be found.';
  end if;

  select *
    into locked_lead
  from public.leads
  where leads.id = target_lead_id;

  if locked_lead.id is null then
    raise exception 'That lead could not be found.';
  end if;

  if locked_lead.client_user_id is null or locked_lead.converted_at is null then
    raise exception 'Convert this lead before reviewing associated projects.';
  end if;

  select profiles.role, profiles.status, profiles.full_name
    into client_role, client_account_status, client_name
  from public.profiles
  where profiles.id = locked_lead.client_user_id;

  client_is_eligible := client_role is not distinct from 'client'
    and client_account_status is not distinct from 'active';

  return query
  select
    locked_lead.id,
    locked_lead.name,
    locked_lead.client_user_id,
    client_name,
    client_account_status,
    client_is_eligible,
    projects.id,
    projects.name,
    projects.status,
    projects.client_user_id,
    case
      when projects.client_user_id is null then 'unassigned'
      when projects.client_user_id is not distinct from locked_lead.client_user_id then 'same_client'
      else 'different_client'
    end,
    client_is_eligible and projects.client_user_id is null
  from public.projects
  where projects.lead_id = locked_lead.id
  order by projects.id;
end;
$function$;

create or replace function public.link_lead_unassigned_projects(
  target_lead_id integer,
  expected_client_id uuid,
  target_project_ids integer[]
)
returns integer
language plpgsql
volatile
security definer
set search_path = pg_catalog, public, pg_temp
as $function$
declare
  locked_lead public.leads%rowtype;
  client_role text;
  client_account_status text;
  selected_id integer;
  locked_project_id integer;
  locked_lead_id integer;
  locked_client uuid;
  unique_ids integer[];
  linked_count integer := 0;
begin
  if auth.uid() is null or auth.role() is distinct from 'authenticated' then
    raise exception 'Sign in before linking lead projects.';
  end if;

  if not public.is_admin() then
    raise exception 'An active admin is required to link lead projects.';
  end if;

  if target_lead_id is null or target_lead_id <= 0 then
    raise exception 'That lead could not be found.';
  end if;

  if expected_client_id is null then
    raise exception 'The converted client is required to link projects.';
  end if;

  if target_project_ids is null or pg_catalog.cardinality(target_project_ids) = 0 then
    raise exception 'Select at least one unassigned project to link.';
  end if;

  if pg_catalog.cardinality(target_project_ids) > 50 then
    raise exception 'Select 50 or fewer projects to link.';
  end if;

  if exists (
    select 1
    from unnest(target_project_ids) as selected(project_id)
    where selected.project_id is null or selected.project_id <= 0
  ) then
    raise exception 'That project was not found.';
  end if;

  select array_agg(distinct selected.project_id order by selected.project_id)
    into unique_ids
  from unnest(target_project_ids) as selected(project_id);

  if unique_ids is null
    or pg_catalog.cardinality(unique_ids) is distinct from pg_catalog.cardinality(target_project_ids)
  then
    raise exception 'Each selected project can be linked only once.';
  end if;

  select *
    into locked_lead
  from public.leads
  where leads.id = target_lead_id
  for update;

  if locked_lead.id is null then
    raise exception 'That lead could not be found.';
  end if;

  if locked_lead.client_user_id is distinct from expected_client_id
    or locked_lead.converted_at is null
  then
    raise exception 'The lead client association has changed. Refresh the lead and try again.';
  end if;

  select profiles.role, profiles.status
    into client_role, client_account_status
  from public.profiles
  where profiles.id = expected_client_id
  for share;

  if client_role is distinct from 'client'
    or client_account_status is distinct from 'active'
  then
    raise exception 'Only an active client can receive project access.';
  end if;

  foreach selected_id in array unique_ids
  loop
    select projects.id, projects.lead_id, projects.client_user_id
      into locked_project_id, locked_lead_id, locked_client
    from public.projects
    where projects.id = selected_id
    for update;

    if locked_project_id is null then
      raise exception 'That project was not found.';
    end if;

    if locked_lead_id is distinct from locked_lead.id then
      raise exception 'A selected project does not belong to this lead.';
    end if;

    if locked_client is not null then
      raise exception 'A selected project already has a client. Refresh the review and try again.';
    end if;
  end loop;

  foreach selected_id in array unique_ids
  loop
    perform public.reassign_project_client_expected(
      selected_id::text,
      null,
      expected_client_id
    );
    linked_count := linked_count + 1;
  end loop;

  return linked_count;
end;
$function$;

alter function public.review_converted_lead_projects(integer) owner to postgres;
alter function public.link_lead_unassigned_projects(integer, uuid, integer[]) owner to postgres;

revoke all on function public.review_converted_lead_projects(integer) from public, anon, service_role;
revoke all on function public.link_lead_unassigned_projects(integer, uuid, integer[]) from public, anon, service_role;
grant execute on function public.review_converted_lead_projects(integer) to authenticated;
grant execute on function public.link_lead_unassigned_projects(integer, uuid, integer[]) to authenticated;

comment on function public.review_converted_lead_projects(integer) is
  'Returns associated projects for a converted lead so an administrator can review linking. Does not grant project access.';

comment on function public.link_lead_unassigned_projects(integer, uuid, integer[]) is
  'Links selected unassigned projects for a converted lead in one transaction. Calls reassign_project_client_expected for each project. A conflict rolls back the whole selection.';

commit;
