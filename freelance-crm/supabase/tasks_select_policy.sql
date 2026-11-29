-- Tighten who can read a task.
-- Run this entire file once in the Supabase SQL Editor after supabase/tasks_management.sql.
-- It is safe to run again.
-- It replaces only the tasks_select policy.
-- It does not change insert, update, or delete policies.
-- It does not change tasks_guard_developer_update or tasks_touch_updated_at.
-- It does not change can_read_record, projects, project_assignments, or task_updates.
-- It does not insert, update, or delete any rows.
--
-- supabase/tasks_management.sql installs this same tasks_select rule.
-- Running either file keeps clients from reading tasks.

begin;

do $$
begin
  if to_regclass('public.tasks') is null then
    raise exception 'public.tasks was not found. Run supabase/tasks_management.sql first.';
  end if;
end $$;

alter table public.tasks enable row level security;

drop policy if exists tasks_select on public.tasks;

create policy tasks_select on public.tasks
  for select to authenticated
  using (
    case
      when public.is_admin() then true
      when public.app_role() = 'developer' then
        assignee_user_id = auth.uid()
        and public.can_read_record('projects', project_id::text)
      when public.app_role() = 'client' then false
      else
        public.can_read_record('projects', project_id::text)
    end
  );

commit;
