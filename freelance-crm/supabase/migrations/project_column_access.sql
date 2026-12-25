-- SEC-04 project column access.
-- Run this after supabase/account_status.sql and supabase/employer_portal_security.sql.
-- It revokes table-level SELECT on public.projects from authenticated and grants
-- the non-sensitive columns below. budget and lead_id stay unreadable through
-- the Data API. Active admins read those columns through admin_read_projects().
-- It does not change project RLS policies.
-- It does not change INSERT, UPDATE, or DELETE grants.
-- It does not change project updates, milestones, assignments, or employer functions.
-- Do not run it against production from this change.

begin;

do $preflight$
declare
  required text[] := array[
    'id',
    'name',
    'description',
    'status',
    'start_date',
    'deadline',
    'scope',
    'progress',
    'client_user_id',
    'employer_user_id',
    'developer_user_id',
    'created_at',
    'budget',
    'lead_id'
  ];
  v_column_name text;
begin
  if to_regclass('public.projects') is null then
    raise exception 'public.projects was not found.';
  end if;

  if to_regprocedure('public.is_admin()') is null then
    raise exception 'public.is_admin() was not found. Run supabase/account_status.sql first.';
  end if;

  foreach v_column_name in array required loop
    if not exists (
      select 1
      from information_schema.columns
      where information_schema.columns.table_schema = 'public'
        and information_schema.columns.table_name = 'projects'
        and information_schema.columns.column_name = v_column_name
    ) then
      raise exception 'public.projects.% was not found. Column access was not changed.', v_column_name;
    end if;
  end loop;
end
$preflight$;

-- A table-level SELECT remains effective for every column, including columns
-- that are later omitted from a column grant. Revoke it before the column grant.
revoke select on table public.projects from public;
revoke select on table public.projects from anon;
revoke select on table public.projects from authenticated;
revoke select (budget, lead_id) on table public.projects from public;
revoke select (budget, lead_id) on table public.projects from anon;
revoke select (budget, lead_id) on table public.projects from authenticated;

grant select (
  id,
  name,
  description,
  status,
  start_date,
  deadline,
  scope,
  progress,
  client_user_id,
  employer_user_id,
  developer_user_id,
  created_at
) on table public.projects to authenticated;

create or replace function public.admin_read_projects(target_id integer default null)
returns table (
  id integer,
  name text,
  description text,
  status text,
  start_date date,
  deadline date,
  scope text,
  progress integer,
  client_user_id uuid,
  employer_user_id uuid,
  developer_user_id uuid,
  created_at timestamptz,
  budget numeric,
  lead_id integer
)
language plpgsql
stable
security definer
set search_path = public
as $function$
begin
  if not public.is_admin() then
    raise exception 'Only an active admin can read project administration fields.';
  end if;

  return query
  select
    projects.id::integer,
    projects.name::text,
    projects.description::text,
    projects.status::text,
    projects.start_date::date,
    projects.deadline::date,
    projects.scope::text,
    projects.progress::integer,
    projects.client_user_id,
    projects.employer_user_id,
    projects.developer_user_id,
    projects.created_at at time zone 'UTC',
    projects.budget::numeric,
    projects.lead_id::integer
  from public.projects
  where target_id is null or projects.id = target_id
  order by projects.id;
end;
$function$;

alter function public.admin_read_projects(integer) owner to postgres;

revoke all on function public.admin_read_projects(integer) from public;
revoke all on function public.admin_read_projects(integer) from anon;
revoke all on function public.admin_read_projects(integer) from service_role;
grant execute on function public.admin_read_projects(integer) to authenticated;

commit;
