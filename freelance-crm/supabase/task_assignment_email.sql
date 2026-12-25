-- Assignment details for the existing task notification email.
-- Run this file once in the Supabase SQL Editor after supabase/task_notifications.sql
-- and supabase/email_outbox.sql.
-- It replaces only public.tasks_notify_activity.
-- It does not change task policies, other triggers, create_notification, or the email worker.
-- It does not grant execute on public.create_notification.
-- It does not insert sample rows.

begin;

do $legacy_guard$
begin
  if to_regprocedure('public.tasks_notify_activity()') is not null
    and position('Open your tasks: /tasks' in pg_get_functiondef('public.tasks_notify_activity()'::regprocedure)) > 0
  then
    raise exception 'tasks_notify_activity() already includes the admin task link. supabase/task_assignment_email.sql was not applied.';
  end if;
end
$legacy_guard$;

do $$
begin
  if to_regclass('public.tasks') is null
    or to_regclass('public.notifications') is null
    or to_regclass('public.profiles') is null
    or to_regclass('public.projects') is null
    or to_regclass('public.project_assignments') is null
  then
    raise exception 'Task assignment email needs tasks, notifications, profiles, projects, and project_assignments.';
  end if;

  if to_regprocedure('public.tasks_notify_activity()') is null then
    raise exception 'public.tasks_notify_activity() was not found. Run supabase/task_notifications.sql first.';
  end if;

  if to_regprocedure('public.create_notification(uuid,uuid,text,integer,text,text,text,text,text,text)') is null
    or to_regprocedure('public.enqueue_notification_email(uuid)') is null
  then
    raise exception 'create_notification or enqueue_notification_email was not found. Run supabase/email_outbox.sql first.';
  end if;

  if not exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'tasks'
      and column_name = 'description'
      and udt_name = 'text'
  ) then
    raise exception 'public.tasks.description was not found as text. Assignment email was not changed.';
  end if;
end $$;

-- Same trigger behavior as task_notifications.sql.
-- An assignment message includes the task details the developer can already see.
create or replace function public.tasks_notify_activity()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  actor uuid := auth.uid();
  actor_role text;
  task_row_id uuid;
  project_ref integer;
  assignee uuid;
  task_title text;
  task_status text;
  task_description text;
  task_priority text;
  task_due date;
  row_updated timestamptz;
  project_label text;
  stamp text;
  event_name text;
  title_prefix text;
  detail text;
  audience text := 'none';
  recipient_id uuid;
  notification_title text;
  notification_body text;
  dedupe_key text;
  link_path text;
  room integer;
  label text;
  priority_label text;
  status_label text;
  parts text[];
  message_prefix text;
  message_suffix text;
  description_text text;
  description_room integer;
begin
  if tg_op is null or tg_op not in ('INSERT', 'UPDATE', 'DELETE') then
    raise exception 'tasks_notify_activity can only run as a trigger.';
  end if;

  if actor is null or pg_trigger_depth() > 1 then
    return null;
  end if;

  select role into actor_role from public.profiles where id = actor;

  if tg_op = 'DELETE' then
    task_row_id := old.id;
    project_ref := old.project_id;
    assignee := old.assignee_user_id;
    task_title := old.title;
    task_status := old.status;
    row_updated := old.updated_at;
    if assignee is not null then
      audience := 'developer';
      event_name := 'task.deleted';
      title_prefix := 'Deleted: ';
      detail := 'This task was deleted.';
    end if;
  elsif tg_op = 'INSERT' then
    task_row_id := new.id;
    project_ref := new.project_id;
    assignee := new.assignee_user_id;
    task_title := new.title;
    task_status := new.status;
    task_description := new.description;
    task_priority := new.priority;
    task_due := new.due_date;
    row_updated := new.updated_at;
    if assignee is not null then
      audience := 'developer';
      event_name := 'task.assigned';
      title_prefix := 'Assigned: ';
      detail := 'This task was assigned to you.';
    end if;
  else
    task_row_id := new.id;
    project_ref := new.project_id;
    assignee := new.assignee_user_id;
    task_title := new.title;
    task_status := new.status;
    task_description := new.description;
    task_priority := new.priority;
    task_due := new.due_date;
    row_updated := new.updated_at;

    if old.assignee_user_id is distinct from new.assignee_user_id and new.assignee_user_id is not null then
      audience := 'developer';
      event_name := 'task.assigned';
      title_prefix := 'Assigned: ';
      detail := 'This task was assigned to you.';
    elsif old.status is distinct from new.status then
      event_name := 'task.status';
      status_label := case new.status
        when 'todo' then 'To do'
        when 'in_progress' then 'In progress'
        when 'review' then 'Review'
        when 'completed' then 'Completed'
        when 'blocked' then 'Blocked'
        else 'Updated'
      end;
      if new.status = 'completed' then
        title_prefix := 'Completed: ';
        detail := 'This task was marked completed.';
      else
        title_prefix := 'Status: ';
        detail := 'The status is now ' || status_label || '.';
      end if;
      if actor_role = 'developer' then
        audience := 'admins';
      elsif actor_role = 'admin' then
        audience := 'developer';
      end if;
    elsif actor_role = 'admin'
      and old.assignee_user_id is not distinct from new.assignee_user_id
      and old.status is not distinct from new.status
      and (
        old.title is distinct from new.title
        or old.priority is distinct from new.priority
        or old.due_date is distinct from new.due_date
      )
    then
      audience := 'developer';
      event_name := 'task.updated';
      title_prefix := 'Updated: ';
      priority_label := case new.priority
        when 'low' then 'Low'
        when 'medium' then 'Medium'
        when 'high' then 'High'
        when 'urgent' then 'Urgent'
        else 'Updated'
      end;
      parts := array[]::text[];
      if old.title is distinct from new.title then
        parts := parts || 'The title was changed.';
      end if;
      if old.priority is distinct from new.priority then
        parts := parts || ('Priority is now ' || priority_label || '.');
      end if;
      if old.due_date is distinct from new.due_date then
        if new.due_date is null then
          parts := parts || 'The due date was removed.';
        else
          parts := parts || ('The due date is now ' || to_char(new.due_date, 'YYYY-MM-DD') || '.');
        end if;
      end if;
      detail := array_to_string(parts, ' ');
    end if;
  end if;

  if audience = 'none' or event_name is null or detail is null then
    return null;
  end if;

  select nullif(btrim(name), '') into project_label
  from public.projects
  where id = project_ref;

  if event_name = 'task.assigned' then
    priority_label := case coalesce(task_priority, '')
      when 'low' then 'Low'
      when 'medium' then 'Medium'
      when 'high' then 'High'
      when 'urgent' then 'Urgent'
      else 'Medium'
    end;
    message_suffix := E'\n\nOpen your tasks: /work/tasks';
    message_prefix := 'This task was assigned to you.' || E'\n\n'
      || 'Title: ' || left(coalesce(nullif(btrim(task_title), ''), 'Task'), 160) || E'\n'
      || 'Project: ' || left(coalesce(project_label, 'Not specified'), 160) || E'\n'
      || 'Priority: ' || priority_label || E'\n'
      || 'Due date: ' || coalesce(to_char(task_due, 'YYYY-MM-DD'), 'Not set') || E'\n\n';
    description_text := nullif(btrim(coalesce(task_description, '')), '');
    if description_text is null then
      detail := message_prefix || 'No description was added.' || message_suffix;
    else
      message_prefix := message_prefix || 'Description:' || E'\n';
      description_room := 2000 - char_length(message_prefix) - char_length(message_suffix);
      if description_room < 1 then
        detail := left(message_prefix || message_suffix, 2000);
      else
        if char_length(description_text) > description_room then
          if description_room = 1 then
            description_text := '…';
          else
            description_text := left(description_text, description_room - 1) || '…';
          end if;
        end if;
        detail := message_prefix || description_text || message_suffix;
      end if;
    end if;
  elsif project_label is not null then
    detail := detail || ' Project: ' || left(project_label, 160) || '.';
  end if;

  if char_length(detail) > 2000 then
    detail := left(detail, 1999) || '…';
  end if;

  label := nullif(btrim(coalesce(task_title, '')), '');
  if label is null then
    label := 'Task';
  end if;
  room := 160 - char_length(title_prefix);
  if room < 1 then
    notification_title := left(title_prefix, 160);
  else
    if char_length(label) > room then
      if room = 1 then
        label := '…';
      else
        label := left(label, room - 1) || '…';
      end if;
    end if;
    notification_title := title_prefix || label;
  end if;

  stamp := coalesce(
    (extract(epoch from row_updated) * 1000000)::bigint,
    (extract(epoch from timezone('utc', now())) * 1000000)::bigint
  )::text;

  if audience = 'admins' then
    for recipient_id in
      select id
      from public.profiles
      where role = 'admin'
        and status = 'active'
        and id is distinct from actor
    loop
      dedupe_key := 'task_status:' || task_row_id::text || ':' || recipient_id::text || ':' || task_status || ':' || stamp;
      perform public.create_notification(
        recipient_id,
        actor,
        event_name,
        project_ref,
        'tasks',
        task_row_id::text,
        notification_title,
        detail,
        '/tasks',
        dedupe_key
      );
    end loop;
    return null;
  end if;

  if assignee is null or assignee = actor then
    return null;
  end if;

  if not exists (
    select 1
    from public.profiles
    where id = assignee
      and role = 'developer'
      and status = 'active'
      and id is distinct from actor
      and (
        exists (
          select 1
          from public.project_assignments
          where user_id = assignee
            and project_id = project_ref
        )
        or exists (
          select 1
          from public.projects
          where id = project_ref
            and developer_user_id = assignee
        )
      )
  ) then
    return null;
  end if;

  if event_name = 'task.assigned' then
    dedupe_key := 'task_assign:' || task_row_id::text || ':' || assignee::text || ':' || stamp;
  elsif event_name = 'task.updated' then
    dedupe_key := 'task_update:' || task_row_id::text || ':' || assignee::text || ':' || stamp;
  elsif event_name = 'task.deleted' then
    dedupe_key := 'task_delete:' || task_row_id::text || ':' || assignee::text || ':' || stamp;
  else
    dedupe_key := 'task_status:' || task_row_id::text || ':' || assignee::text || ':' || task_status || ':' || stamp;
  end if;

  link_path := '/work/tasks';
  notification_body := detail;
  perform public.create_notification(
    assignee,
    actor,
    event_name,
    project_ref,
    'tasks',
    task_row_id::text,
    notification_title,
    notification_body,
    link_path,
    dedupe_key
  );
  return null;
end;
$$;

commit;
