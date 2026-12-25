-- Task deadline reminders for the assigned developer.
-- Run this file once in the Supabase SQL Editor after supabase/task_notifications.sql
-- and supabase/email_outbox.sql.
-- It creates public.task_deadline_reminders() and one pg_cron job.
-- It does not change task policies, task notification triggers, the email outbox,
-- the email worker, or the existing email schedule.
-- It does not grant execute on public.create_notification.
-- It does not insert sample rows.

begin;

do $$
begin
  if to_regclass('public.tasks') is null
    or to_regclass('public.projects') is null
    or to_regclass('public.profiles') is null
    or to_regclass('public.project_assignments') is null
    or to_regclass('public.access_grants') is null
    or to_regclass('public.notifications') is null
  then
    raise exception 'Task deadline reminders need tasks, projects, profiles, project assignments, access grants, and notifications.';
  end if;

  if to_regprocedure('public.create_notification(uuid,uuid,text,integer,text,text,text,text,text,text)') is null
    or to_regprocedure('public.enqueue_notification_email(uuid)') is null
  then
    raise exception 'create_notification or enqueue_notification_email was not found. Run supabase/email_outbox.sql first.';
  end if;

  if not exists (select 1 from pg_extension where extname = 'pg_cron')
    or to_regclass('cron.job') is null
  then
    raise exception 'pg_cron is not available. Task deadline reminders were not scheduled.';
  end if;

  if not exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'tasks'
      and column_name = 'due_date'
      and udt_name = 'date'
  ) or not exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'projects'
      and column_name = 'name'
      and udt_name in ('text', 'varchar')
  ) then
    raise exception 'public.tasks.due_date or public.projects.name was not found. Task deadline reminders were not created.';
  end if;
end $$;

-- A due date is a calendar date with no clock time.
-- "Today" is the UTC date, matching the UTC timestamps used by the CRM.
-- The day before that date gets one upcoming reminder.
-- A task is overdue on the following UTC date, matching the app's date < today check.
-- Completed tasks are excluded. Tasks have no cancelled status.
create or replace function public.task_deadline_reminders()
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  today_utc date := (timezone('utc', now()))::date;
  task_row record;
  project_label text;
  priority_label text;
  status_label text;
  reminder_kind text;
  event_name text;
  notice_title text;
  notice_body text;
  dedupe_key text;
  sent_count integer := 0;
  created boolean;
begin
  for task_row in
    select
      tasks.id,
      tasks.title,
      tasks.project_id,
      tasks.assignee_user_id,
      tasks.status,
      tasks.priority,
      tasks.due_date
    from public.tasks
    join public.profiles
      on profiles.id = tasks.assignee_user_id
    where tasks.due_date is not null
      and tasks.assignee_user_id is not null
      and tasks.status in ('todo', 'in_progress', 'review', 'blocked')
      and profiles.role = 'developer'
      and profiles.status = 'active'
      and (
        tasks.due_date = today_utc + 1
        or tasks.due_date < today_utc
      )
      and (
        exists (
          select 1
          from public.project_assignments
          where project_assignments.user_id = tasks.assignee_user_id
            and project_assignments.project_id = tasks.project_id
        )
        or exists (
          select 1
          from public.projects
          where projects.id = tasks.project_id
            and (
              projects.developer_user_id = tasks.assignee_user_id
              or projects.client_user_id = tasks.assignee_user_id
            )
        )
        or exists (
          select 1
          from public.access_grants
          where access_grants.user_id = tasks.assignee_user_id
            and access_grants.resource = 'projects'
            and access_grants.record_id = tasks.project_id::text
        )
      )
  loop
    begin
      if task_row.due_date = today_utc + 1 then
        reminder_kind := 'Upcoming deadline';
        event_name := 'task.due_soon';
        dedupe_key := 'task_due_soon:' || task_row.id::text || ':' || task_row.assignee_user_id::text || ':' || to_char(task_row.due_date, 'YYYY-MM-DD');
      elsif task_row.due_date < today_utc then
        if exists (
          select 1
          from public.notifications
          where notifications.recipient_user_id = task_row.assignee_user_id
            and notifications.event_type = 'task.overdue'
            and notifications.source_table = 'tasks'
            and notifications.source_id = task_row.id::text
            and notifications.created_at > timezone('utc', now()) - interval '24 hours'
        ) then
          continue;
        end if;
        reminder_kind := 'Overdue';
        event_name := 'task.overdue';
        dedupe_key := 'task_overdue:' || task_row.id::text || ':' || task_row.assignee_user_id::text || ':' || to_char(task_row.due_date, 'YYYY-MM-DD') || ':' || to_char(today_utc, 'YYYY-MM-DD');
      else
        continue;
      end if;

      select nullif(btrim(regexp_replace(coalesce(projects.name, ''), '[[:cntrl:]]', ' ', 'g')), '')
        into project_label
      from public.projects
      where projects.id = task_row.project_id;

      priority_label := case coalesce(task_row.priority, '')
        when 'low' then 'Low'
        when 'medium' then 'Medium'
        when 'high' then 'High'
        when 'urgent' then 'Urgent'
        else 'Medium'
      end;
      status_label := case task_row.status
        when 'todo' then 'To do'
        when 'in_progress' then 'In progress'
        when 'review' then 'Review'
        when 'blocked' then 'Blocked'
        else 'Updated'
      end;

      notice_title := left(
        case when event_name = 'task.due_soon' then 'Due soon: ' else 'Overdue: ' end
          || left(coalesce(nullif(btrim(regexp_replace(coalesce(task_row.title, ''), '[[:cntrl:]]', ' ', 'g')), ''), 'Task'), 140),
        160
      );
      notice_body := left(
        case
          when event_name = 'task.due_soon' then 'This task is due tomorrow.'
          else 'This task is overdue.'
        end
          || E'\n\n'
          || 'Title: ' || left(coalesce(nullif(btrim(regexp_replace(coalesce(task_row.title, ''), '[[:cntrl:]]', ' ', 'g')), ''), 'Task'), 160) || E'\n'
          || 'Project: ' || left(coalesce(project_label, 'Not specified'), 160) || E'\n'
          || 'Due date: ' || to_char(task_row.due_date, 'YYYY-MM-DD') || E'\n'
          || 'Time: Not stored' || E'\n'
          || 'Priority: ' || priority_label || E'\n'
          || 'Status: ' || status_label || E'\n'
          || 'Reminder: ' || reminder_kind
          || E'\n\nOpen your tasks: /work/tasks',
        2000
      );

      created := public.create_notification(
        task_row.assignee_user_id,
        null,
        event_name,
        task_row.project_id,
        'tasks',
        task_row.id::text,
        notice_title,
        notice_body,
        '/work/tasks',
        dedupe_key
      );
      if created then
        sent_count := sent_count + 1;
      end if;
    exception
      when others then
        raise warning 'A task deadline reminder was skipped. SQLSTATE %', sqlstate;
    end;
  end loop;

  return sent_count;
end;
$$;

revoke all on function public.task_deadline_reminders() from public, anon, authenticated, service_role;

do $$
begin
  if not exists (
    select 1
    from cron.job
    where jobname = 'task-deadline-reminders'
  ) then
    perform cron.schedule(
      'task-deadline-reminders',
      '15 * * * *',
      $reminder$select public.task_deadline_reminders();$reminder$
    );
  end if;
end $$;

commit;
