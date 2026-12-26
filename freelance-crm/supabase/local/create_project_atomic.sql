-- Atomic administrator project creation.
-- Apply on working-local as postgres after reassign_project_client_expected().
-- Do not run this file on hosted Supabase.
--
-- create_project_atomic inserts the project with a null client, then assigns a
-- client through reassign_project_client_expected when a client is supplied.
-- The insert and the client grant share one transaction. A later failure rolls
-- both back.
--
-- Direct authenticated INSERT of projects.client_user_id is closed later by
-- supabase/local/project_create_client_insert_privilege.sql, after the editor
-- calls this function. save_project_atomic is unchanged.

begin;

do $preflight$
begin
  if current_user is distinct from 'postgres' then
    raise exception 'Install atomic project creation as postgres.';
  end if;

  if to_regclass('public.projects') is null
    or to_regclass('public.leads') is null
    or to_regclass('public.profiles') is null
    or to_regprocedure('public.is_admin()') is null
    or to_regprocedure('public.reassign_project_client_expected(text,uuid,uuid)') is null
  then
    raise exception 'projects, leads, profiles, is_admin(), or reassign_project_client_expected() is missing.';
  end if;
end
$preflight$;

create or replace function public.create_project_atomic(
  project_name text,
  project_lead_id integer,
  project_budget numeric,
  project_description text,
  project_status text,
  project_start_date date,
  project_deadline date,
  project_scope text,
  target_client_id uuid,
  target_employer_id uuid
)
returns integer
language plpgsql
volatile
security definer
set search_path = pg_catalog, public, pg_temp
as $function$
declare
  trimmed_name text;
  trimmed_description text;
  trimmed_scope text;
  trimmed_status text;
  created_id integer;
  employer_role text;
  employer_status text;
begin
  if auth.uid() is null or auth.role() is distinct from 'authenticated' then
    raise exception 'Sign in before creating a project.';
  end if;

  if not public.is_admin() then
    raise exception 'An active admin is required to create a project.';
  end if;

  trimmed_name := pg_catalog.btrim(coalesce(project_name, ''));
  if trimmed_name = '' then
    raise exception 'Project name is required.';
  end if;

  if project_lead_id is null or project_lead_id <= 0 then
    raise exception 'Project lead is required.';
  end if;

  if not exists (
    select 1
    from public.leads
    where leads.id = project_lead_id
  ) then
    raise exception 'Project lead is required.';
  end if;

  if project_budget is null or project_budget < 0 then
    raise exception 'Budget is required and must be a valid number that is zero or greater.';
  end if;

  if project_start_date is not null
    and project_deadline is not null
    and project_deadline < project_start_date
  then
    raise exception 'Deadline cannot be earlier than the start date.';
  end if;

  trimmed_status := pg_catalog.btrim(coalesce(project_status, ''));
  if trimmed_status = '' or trimmed_status not in ('pending', 'in_progress', 'completed', 'on_hold') then
    raise exception 'Choose a valid project status.';
  end if;

  trimmed_description := nullif(pg_catalog.btrim(coalesce(project_description, '')), '');
  trimmed_scope := nullif(pg_catalog.btrim(coalesce(project_scope, '')), '');

  if target_employer_id is not null then
    select profiles.role, profiles.status
      into employer_role, employer_status
    from public.profiles
    where profiles.id = target_employer_id
    for share;

    if employer_role is distinct from 'employer'
      or employer_status is distinct from 'active'
      or not exists (
        select 1
        from public.employers
        where employers.user_id = target_employer_id
      )
    then
      raise exception 'Choose an employer account. Only active employers can be newly assigned to projects.';
    end if;
  end if;

  insert into public.projects (
    name,
    lead_id,
    budget,
    description,
    status,
    start_date,
    deadline,
    scope,
    client_user_id,
    employer_user_id
  )
  values (
    trimmed_name,
    project_lead_id,
    project_budget,
    trimmed_description,
    trimmed_status,
    project_start_date,
    project_deadline,
    trimmed_scope,
    null,
    target_employer_id
  )
  returning id into created_id;

  if created_id is null then
    raise exception 'The project could not be saved.';
  end if;

  if target_client_id is not null then
    perform public.reassign_project_client_expected(
      created_id::text,
      null,
      target_client_id
    );
  end if;

  return created_id;
end;
$function$;

alter function public.create_project_atomic(text, integer, numeric, text, text, date, date, text, uuid, uuid) owner to postgres;

revoke all on function public.create_project_atomic(text, integer, numeric, text, text, date, date, text, uuid, uuid) from public, anon, service_role;
grant execute on function public.create_project_atomic(text, integer, numeric, text, text, date, date, text, uuid, uuid) to authenticated;

comment on function public.create_project_atomic(text, integer, numeric, text, text, date, date, text, uuid, uuid) is
  'Creates one project in a single transaction. A supplied client is assigned through reassign_project_client_expected so the client grant is created with the association.';

commit;
