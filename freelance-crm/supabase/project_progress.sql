-- Calculate projects.progress from completed tasks.
-- Run this entire file once in the Supabase SQL Editor after supabase/tasks_management.sql.
-- It is safe to run again.
-- It does not change task policies or who can read a task.
-- It does not change project access policies.
-- It does not change any column except projects.progress.
-- A direct insert or update cannot choose the progress value.
-- Only this calculation writes it, and only from the tasks stored for that project.
-- The one-time update at the end replaces progress values that were typed in by hand.

begin;

do $$
begin
  if to_regclass('public.projects') is null then
    raise exception 'public.projects was not found.';
  end if;
  if to_regclass('public.tasks') is null then
    raise exception 'public.tasks was not found. Run supabase/tasks_management.sql first.';
  end if;
  if not exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'projects'
      and column_name = 'progress'
  ) then
    raise exception 'public.projects.progress was not found. Run supabase/project_management.sql first.';
  end if;
end $$;

create or replace function public.apply_project_progress(target_project_id integer)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  completed_count integer;
  total_count integer;
  next_progress integer;
begin
  if target_project_id is null then
    return;
  end if;
  if not exists (select 1 from public.projects where id = target_project_id) then
    return;
  end if;

  select
    count(*) filter (where status = 'completed'),
    count(*)
  into completed_count, total_count
  from public.tasks
  where project_id = target_project_id;

  if total_count = 0 then
    next_progress := null;
  else
    next_progress := round((completed_count::numeric / total_count) * 100)::integer;
  end if;

  perform set_config('crm.allow_progress', 'on', true);
  begin
    update public.projects
    set progress = next_progress
    where id = target_project_id
      and progress is distinct from next_progress;
  exception
    when sqlstate '55000' then
      null;
  end;
  perform set_config('crm.allow_progress', 'off', true);
end;
$$;

create or replace function public.tasks_sync_project_progress()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if tg_op = 'UPDATE' and old.project_id is distinct from new.project_id then
    perform public.apply_project_progress(old.project_id);
    perform public.apply_project_progress(new.project_id);
  elsif tg_op = 'DELETE' then
    perform public.apply_project_progress(old.project_id);
  else
    perform public.apply_project_progress(new.project_id);
  end if;
  return null;
end;
$$;

create or replace function public.projects_guard_progress()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if current_setting('crm.allow_progress', true) is distinct from 'on' then
    if tg_op = 'INSERT' then
      new.progress := null;
    else
      new.progress := old.progress;
    end if;
  end if;
  return new;
end;
$$;

revoke all on function public.apply_project_progress(integer) from public, anon, authenticated;
revoke all on function public.tasks_sync_project_progress() from public, anon;
revoke all on function public.projects_guard_progress() from public, anon;
grant execute on function public.tasks_sync_project_progress() to authenticated;
grant execute on function public.projects_guard_progress() to authenticated;

drop trigger if exists tasks_sync_project_progress on public.tasks;
create trigger tasks_sync_project_progress
  after insert or update or delete on public.tasks
  for each row execute function public.tasks_sync_project_progress();

drop trigger if exists projects_guard_progress on public.projects;
create trigger projects_guard_progress
  before insert or update on public.projects
  for each row execute function public.projects_guard_progress();

do $$
declare
  project_row record;
begin
  for project_row in select id from public.projects loop
    perform public.apply_project_progress(project_row.id);
  end loop;
end $$;

commit;
