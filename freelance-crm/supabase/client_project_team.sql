-- Let a client see who is assigned to a project they can already read.
-- Run this entire file once in the Supabase SQL Editor after supabase/developer_management.sql.
-- It is safe to run again.
-- It replaces only project_assignments_select.
-- It adds public.project_assignee_names, which returns user id and full name.
-- It does not read or grant public.employees.
-- It does not return email, phone, pay, or notes.
-- It does not change projects.developer_user_id.
-- It does not change who can read a project.
-- It does not insert, update, or delete any rows.
-- Developers still cannot read another developer's assignment row or profile through this function.
-- Do not re-run supabase/developer_management.sql after this file. That file replaces project_assignments_select.

begin;

do $$
begin
  if to_regclass('public.project_assignments') is null then
    raise exception 'public.project_assignments was not found. Run supabase/developer_management.sql first.';
  end if;
  if to_regclass('public.profiles') is null then
    raise exception 'public.profiles was not found.';
  end if;
end $$;

drop policy if exists project_assignments_select on public.project_assignments;
create policy project_assignments_select on public.project_assignments
  for select to authenticated
  using (
    public.is_admin()
    or user_id = auth.uid()
    or (
      public.app_role() = 'client'
      and public.profile_status() = 'active'
      and public.can_read_record('projects', project_id::text)
    )
  );

create or replace function public.project_assignee_names(target_project_id text)
returns table (user_id uuid, full_name text)
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if target_project_id is null or btrim(target_project_id) = '' then
    return;
  end if;
  if public.app_role() is distinct from 'client' and not public.is_admin() then
    return;
  end if;
  if public.app_role() = 'client' and public.profile_status() is distinct from 'active' then
    return;
  end if;
  if not public.can_read_record('projects', target_project_id) then
    return;
  end if;

  return query
    select profiles.id, profiles.full_name
    from public.project_assignments
    join public.profiles on profiles.id = project_assignments.user_id
    where project_assignments.project_id::text = target_project_id
    order by profiles.full_name nulls last, profiles.id;
end;
$$;

revoke all on function public.project_assignee_names(text) from public, anon;
grant execute on function public.project_assignee_names(text) to authenticated;

commit;
