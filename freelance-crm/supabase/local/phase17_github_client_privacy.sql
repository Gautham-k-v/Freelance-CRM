-- Phase 17 client publication privacy.
-- Clients read published activity only through a security-definer function that
-- returns the approved summary. They cannot select internal titles, URLs,
-- author names, or GitHub identifiers from the activity table.
-- Do not run this file on hosted Supabase.

begin;

do $$
begin
  if to_regclass('public.project_github_activity') is null then
    raise exception 'Phase 17 client privacy needs public.project_github_activity.';
  end if;
end $$;

drop policy if exists project_github_activity_client_select on public.project_github_activity;

create or replace function public.client_read_published_github_activity(p_project_id integer)
returns table (
  id uuid,
  project_id integer,
  activity_type text,
  activity_at timestamptz,
  client_summary text,
  pull_request_state text
)
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if auth.uid() is null then
    raise exception 'Sign in before reading published development activity.';
  end if;
  if public.app_role() is distinct from 'client' or public.profile_status() is distinct from 'active' then
    raise exception 'Only an active owning client can read published development activity.';
  end if;
  if not exists (
    select 1
    from public.projects
    where projects.id = p_project_id
      and projects.client_user_id = auth.uid()
  ) then
    raise exception 'Published development activity is limited to the owning client project.';
  end if;

  return query
  select
    activity.id,
    activity.project_id,
    activity.activity_type,
    activity.activity_at,
    activity.client_summary,
    activity.pull_request_state
  from public.project_github_activity activity
  where activity.project_id = p_project_id
    and activity.client_visible = true
  order by activity.activity_at desc;
end;
$$;

alter function public.client_read_published_github_activity(integer) owner to postgres;
revoke all on function public.client_read_published_github_activity(integer) from public, anon;
grant execute on function public.client_read_published_github_activity(integer) to authenticated, postgres, service_role;

commit;
