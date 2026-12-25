-- Project deadline reminders for the assigned client and employer.
-- Run this file once in the Supabase SQL Editor after supabase/project_activity_email.sql
-- and supabase/email_outbox.sql.
-- It creates public.project_deadline_reminders() and one pg_cron job.
-- It does not change project policies, task reminders, invoice reminders,
-- the email outbox, the email worker, or the existing email schedules.
-- It does not grant execute on public.create_notification.
-- It does not insert sample rows.

begin;

do $$
declare
  notifier text;
begin
  if to_regclass('public.projects') is null
    or to_regclass('public.profiles') is null
    or to_regclass('public.employers') is null
    or to_regclass('public.notifications') is null
  then
    raise exception 'Project deadline reminders need projects, profiles, employers, and notifications.';
  end if;

  if to_regprocedure('public.create_notification(uuid,uuid,text,integer,text,text,text,text,text,text)') is null
    or to_regprocedure('public.enqueue_notification_email(uuid)') is null
  then
    raise exception 'create_notification or enqueue_notification_email was not found. Run supabase/email_outbox.sql first.';
  end if;

  notifier := pg_get_functiondef(
    to_regprocedure('public.create_notification(uuid,uuid,text,integer,text,text,text,text,text,text)')
  );
  if notifier is null or position('employer' in notifier) = 0 then
    raise exception 'create_notification does not accept an employer recipient. Run supabase/project_activity_email.sql first.';
  end if;

  if not exists (select 1 from pg_extension where extname = 'pg_cron')
    or to_regclass('cron.job') is null
  then
    raise exception 'pg_cron is not available. Project deadline reminders were not scheduled.';
  end if;

  if not exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'projects'
      and column_name = 'deadline'
      and udt_name = 'date'
  ) or not exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'projects'
      and column_name = 'name'
      and udt_name in ('text', 'varchar')
  ) or not exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'projects'
      and column_name = 'client_user_id'
      and udt_name = 'uuid'
  ) or not exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'projects'
      and column_name = 'employer_user_id'
      and udt_name = 'uuid'
  ) then
    raise exception 'A project deadline, name, client, or employer column was not found. Project deadline reminders were not created.';
  end if;
end $$;

-- A deadline is a calendar date with no clock time.
-- Today is the UTC date, matching the task and invoice reminder jobs.
-- The day before that date gets one upcoming reminder.
-- The project is overdue on the following UTC date.
-- Projects have no completion status, so a later deadline or a cleared deadline is what stops the reminder.
create or replace function public.project_deadline_reminders()
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  today_utc date := (timezone('utc', now()))::date;
  project_row record;
  current_deadline date;
  client_id uuid;
  employer_id uuid;
  project_label text;
  client_label text;
  reminder_kind text;
  event_name text;
  notice_title text;
  notice_body text;
  dedupe_key text;
  link_path text;
  sent_count integer := 0;
  created boolean;
  recipient_id uuid;
begin
  for project_row in
    select projects.id, projects.deadline
    from public.projects
    where projects.deadline is not null
      and (
        projects.deadline = today_utc + 1
        or projects.deadline < today_utc
      )
  loop
    begin
      select
        projects.deadline,
        projects.client_user_id,
        projects.employer_user_id,
        nullif(btrim(regexp_replace(coalesce(projects.name, ''), '[[:cntrl:]]', ' ', 'g')), '')
        into current_deadline, client_id, employer_id, project_label
      from public.projects
      where projects.id = project_row.id;

      if current_deadline is null
        or (current_deadline is distinct from today_utc + 1 and current_deadline >= today_utc)
      then
        continue;
      end if;

      project_label := left(coalesce(project_label, 'Not specified'), 160);

      if current_deadline = today_utc + 1 then
        reminder_kind := 'Upcoming';
        event_name := 'project.due_soon';
      else
        reminder_kind := 'Overdue';
        event_name := 'project.overdue';
      end if;

      notice_title := left(
        case when event_name = 'project.due_soon' then 'Project due soon: ' else 'Project overdue: ' end
          || project_label,
        160
      );

      if client_id is not null and exists (
        select 1
        from public.profiles
        where profiles.id = client_id
          and profiles.role = 'client'
          and profiles.status = 'active'
      ) then
        select nullif(btrim(regexp_replace(coalesce(profiles.full_name, ''), '[[:cntrl:]]', ' ', 'g')), '')
          into client_label
        from public.profiles
        where profiles.id = client_id;
        client_label := left(coalesce(client_label, 'Not available'), 160);
        recipient_id := client_id;
        link_path := '/portal/projects/' || project_row.id::text;
        if event_name = 'project.overdue' and exists (
          select 1
          from public.notifications
          where notifications.recipient_user_id = recipient_id
            and notifications.event_type = 'project.overdue'
            and notifications.source_table = 'projects'
            and notifications.source_id = project_row.id::text
            and notifications.created_at > timezone('utc', now()) - interval '24 hours'
        ) then
          recipient_id := null;
        end if;
        if recipient_id is not null then
          dedupe_key := case
            when event_name = 'project.due_soon' then
              'project_due_soon:' || project_row.id::text || ':' || recipient_id::text || ':' || to_char(current_deadline, 'YYYY-MM-DD')
            else
              'project_overdue:' || project_row.id::text || ':' || recipient_id::text || ':' || to_char(current_deadline, 'YYYY-MM-DD') || ':' || to_char(today_utc, 'YYYY-MM-DD')
          end;
          notice_body := left(
            case
              when event_name = 'project.due_soon' then 'This is a reminder that a project deadline is tomorrow.'
              else 'This is a reminder that a project deadline has passed.'
            end
              || E'\n\n'
              || 'Project: ' || project_label || E'\n'
              || 'Client: ' || client_label || E'\n'
              || 'Deadline: ' || to_char(current_deadline, 'YYYY-MM-DD') || E'\n'
              || 'Status: ' || reminder_kind
              || E'\n\nPlease review the project.'
              || E'\n\nOpen the project: ' || link_path,
            2000
          );
          begin
            created := public.create_notification(
              recipient_id,
              null,
              event_name,
              project_row.id,
              'projects',
              project_row.id::text,
              notice_title,
              notice_body,
              link_path,
              dedupe_key
            );
            if created then
              sent_count := sent_count + 1;
            end if;
          exception
            when others then
              raise warning 'A project deadline reminder was skipped. SQLSTATE %', sqlstate;
          end;
        end if;
      end if;

      if employer_id is not null
        and employer_id is distinct from client_id
        and exists (
          select 1
          from public.profiles
          where profiles.id = employer_id
            and profiles.role = 'employer'
            and profiles.status = 'active'
        )
        and exists (
          select 1
          from public.employers
          where employers.user_id = employer_id
        )
      then
        recipient_id := employer_id;
        link_path := '/company/projects/' || project_row.id::text;
        if event_name = 'project.overdue' and exists (
          select 1
          from public.notifications
          where notifications.recipient_user_id = recipient_id
            and notifications.event_type = 'project.overdue'
            and notifications.source_table = 'projects'
            and notifications.source_id = project_row.id::text
            and notifications.created_at > timezone('utc', now()) - interval '24 hours'
        ) then
          recipient_id := null;
        end if;
        if recipient_id is not null then
          dedupe_key := case
            when event_name = 'project.due_soon' then
              'project_due_soon:' || project_row.id::text || ':' || recipient_id::text || ':' || to_char(current_deadline, 'YYYY-MM-DD')
            else
              'project_overdue:' || project_row.id::text || ':' || recipient_id::text || ':' || to_char(current_deadline, 'YYYY-MM-DD') || ':' || to_char(today_utc, 'YYYY-MM-DD')
          end;
          notice_body := left(
            case
              when event_name = 'project.due_soon' then 'This is a reminder that a project deadline is tomorrow.'
              else 'This is a reminder that a project deadline has passed.'
            end
              || E'\n\n'
              || 'Project: ' || project_label || E'\n'
              || 'Deadline: ' || to_char(current_deadline, 'YYYY-MM-DD') || E'\n'
              || 'Status: ' || reminder_kind
              || E'\n\nPlease review the project.'
              || E'\n\nOpen the project: ' || link_path,
            2000
          );
          begin
            created := public.create_notification(
              recipient_id,
              null,
              event_name,
              project_row.id,
              'projects',
              project_row.id::text,
              notice_title,
              notice_body,
              link_path,
              dedupe_key
            );
            if created then
              sent_count := sent_count + 1;
            end if;
          exception
            when others then
              raise warning 'A project deadline reminder was skipped. SQLSTATE %', sqlstate;
          end;
        end if;
      end if;
    exception
      when others then
        raise warning 'A project deadline reminder was skipped. SQLSTATE %', sqlstate;
    end;
  end loop;

  return sent_count;
end;
$$;

revoke all on function public.project_deadline_reminders() from public, anon, authenticated, service_role;

do $$
begin
  if not exists (
    select 1
    from cron.job
    where jobname = 'project-deadline-reminders'
  ) then
    perform cron.schedule(
      'project-deadline-reminders',
      '30 * * * *',
      $reminder$select public.project_deadline_reminders();$reminder$
    );
  end if;
end $$;

commit;
