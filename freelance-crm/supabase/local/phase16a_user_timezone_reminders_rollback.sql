-- Rollback for Phase 16A user-timezone reminders.
-- Restores the Phase 15 UTC calendar reminder functions and drops timezone helpers.
-- Demonstrate rollback only on freelance_crm_concurrency_test.

begin;

drop trigger if exists profiles_guard_timezone on public.profiles;
drop function if exists public.profiles_guard_timezone();

CREATE OR REPLACE FUNCTION public.task_deadline_reminders()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
    select tasks.id, tasks.title, tasks.project_id, tasks.assignee_user_id, tasks.status, tasks.priority, tasks.due_date
    from public.tasks
    join public.profiles on profiles.id = tasks.assignee_user_id
    where tasks.due_date is not null
      and tasks.assignee_user_id is not null
      and tasks.status in ('todo', 'in_progress', 'review', 'blocked')
      and profiles.role = 'developer'
      and profiles.status = 'active'
      and (tasks.due_date = today_utc + 1 or tasks.due_date < today_utc)
      and (
        exists (
          select 1 from public.project_assignments
          where project_assignments.user_id = tasks.assignee_user_id
            and project_assignments.project_id = tasks.project_id
        )
        or exists (
          select 1 from public.projects
          where projects.id = tasks.project_id
            and (projects.developer_user_id = tasks.assignee_user_id or projects.client_user_id = tasks.assignee_user_id)
        )
        or exists (
          select 1 from public.access_grants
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
          select 1 from public.notifications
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
        when 'low' then 'Low' when 'medium' then 'Medium' when 'high' then 'High' when 'urgent' then 'Urgent' else 'Medium' end;
      status_label := case task_row.status
        when 'todo' then 'To do' when 'in_progress' then 'In progress' when 'review' then 'Review' when 'blocked' then 'Blocked' else 'Updated' end;

      notice_title := left(
        case when event_name = 'task.due_soon' then 'Due soon: ' else 'Overdue: ' end
          || left(coalesce(nullif(btrim(regexp_replace(coalesce(task_row.title, ''), '[[:cntrl:]]', ' ', 'g')), ''), 'Task'), 140),
        160
      );
      notice_body := left(
        case when event_name = 'task.due_soon' then 'This task is due tomorrow.' else 'This task is overdue.' end
          || E'\n\nTitle: ' || left(coalesce(nullif(btrim(regexp_replace(coalesce(task_row.title, ''), '[[:cntrl:]]', ' ', 'g')), ''), 'Task'), 160)
          || E'\nProject: ' || left(coalesce(project_label, 'Not specified'), 160)
          || E'\nDue date: ' || to_char(task_row.due_date, 'YYYY-MM-DD')
          || E'\nTime: Not stored\nPriority: ' || priority_label
          || E'\nStatus: ' || status_label
          || E'\nReminder: ' || reminder_kind
          || E'\n\nOpen your tasks: /work/tasks',
        2000
      );

      created := public.create_notification(
        task_row.assignee_user_id, null, event_name, task_row.project_id, 'tasks', task_row.id::text,
        notice_title, notice_body, '/work/tasks', dedupe_key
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
$function$

;

CREATE OR REPLACE FUNCTION public.invoice_due_reminders()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  today_utc date := (timezone('utc', now()))::date;
  invoice_row record;
  current_status text;
  current_total numeric(12,2);
  amount_paid numeric(12,2);
  amount_due numeric(12,2);
  project_label text;
  invoice_label text;
  reminder_kind text;
  event_name text;
  notice_title text;
  notice_body text;
  dedupe_key text;
  sent_count integer := 0;
  created boolean;
begin
  for invoice_row in
    select invoices.id, invoices.invoice_number, invoices.client_user_id, invoices.project_id, invoices.due_date, invoices.total_amount
    from public.invoices
    join public.profiles on profiles.id = invoices.client_user_id
    where invoices.status = 'sent'
      and invoices.due_date is not null
      and profiles.role = 'client'
      and profiles.status = 'active'
      and (invoices.due_date = today_utc + 1 or invoices.due_date < today_utc)
  loop
    begin
      select invoices.status, invoices.total_amount into current_status, current_total
      from public.invoices where invoices.id = invoice_row.id;
      if current_status is distinct from 'sent' or current_total is null then
        continue;
      end if;
      select coalesce(sum(amount), 0)::numeric(12,2) into amount_paid
      from public.invoice_payments
      where invoice_id = invoice_row.id and status = 'recorded';
      amount_due := current_total - amount_paid;
      if amount_due <= 0 then
        continue;
      end if;
      if invoice_row.due_date = today_utc + 1 then
        reminder_kind := 'Upcoming';
        event_name := 'invoice.due_soon';
        dedupe_key := 'invoice_due_soon:' || invoice_row.id::text || ':' || invoice_row.client_user_id::text || ':' || to_char(invoice_row.due_date, 'YYYY-MM-DD');
      elsif invoice_row.due_date < today_utc then
        if exists (
          select 1 from public.notifications
          where notifications.recipient_user_id = invoice_row.client_user_id
            and notifications.event_type = 'invoice.overdue'
            and notifications.source_table = 'invoices'
            and notifications.source_id = invoice_row.id::text
            and notifications.created_at > timezone('utc', now()) - interval '24 hours'
        ) then
          continue;
        end if;
        reminder_kind := 'Overdue';
        event_name := 'invoice.overdue';
        dedupe_key := 'invoice_overdue:' || invoice_row.id::text || ':' || invoice_row.client_user_id::text || ':' || to_char(invoice_row.due_date, 'YYYY-MM-DD') || ':' || to_char(today_utc, 'YYYY-MM-DD');
      else
        continue;
      end if;

      select nullif(btrim(regexp_replace(coalesce(projects.name, ''), '[[:cntrl:]]', ' ', 'g')), '')
        into project_label from public.projects where projects.id = invoice_row.project_id;
      invoice_label := left(coalesce(nullif(btrim(regexp_replace(coalesce(invoice_row.invoice_number, ''), '[[:cntrl:]]', ' ', 'g')), ''), 'Not available'), 140);
      notice_title := left(case when event_name = 'invoice.due_soon' then 'Invoice due soon: ' else 'Invoice overdue: ' end || invoice_label, 160);
      notice_body := left(
        case when event_name = 'invoice.due_soon' then 'This is a reminder that an invoice is due tomorrow.' else 'This is a reminder that an invoice is overdue.' end
          || E'\n\nInvoice number: ' || invoice_label
          || E'\nProject: ' || left(coalesce(project_label, 'Not specified'), 160)
          || E'\nInvoice total: INR ' || to_char(current_total, 'FM9999999990.00')
          || E'\nAmount paid: INR ' || to_char(amount_paid, 'FM9999999990.00')
          || E'\nRemaining balance: INR ' || to_char(amount_due, 'FM9999999990.00')
          || E'\nDue date: ' || to_char(invoice_row.due_date, 'YYYY-MM-DD')
          || E'\nStatus: ' || reminder_kind
          || E'\n\nPlease review the invoice and arrange the remaining payment.'
          || E'\n\nOpen your invoices: /portal/invoices',
        2000
      );
      created := public.create_notification(
        invoice_row.client_user_id, null, event_name, invoice_row.project_id, 'invoices', invoice_row.id::text,
        notice_title, notice_body, '/portal/invoices', dedupe_key
      );
      if created then sent_count := sent_count + 1; end if;
    exception
      when others then
        raise warning 'An invoice reminder was skipped. SQLSTATE %', sqlstate;
    end;
  end loop;
  return sent_count;
end;
$function$

;

CREATE OR REPLACE FUNCTION public.project_deadline_reminders()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
      and projects.status is distinct from 'completed'
      and (projects.deadline = today_utc + 1 or projects.deadline < today_utc)
  loop
    begin
      select projects.deadline, projects.client_user_id, projects.employer_user_id,
             nullif(btrim(regexp_replace(coalesce(projects.name, ''), '[[:cntrl:]]', ' ', 'g')), '')
        into current_deadline, client_id, employer_id, project_label
      from public.projects
      where projects.id = project_row.id
        and projects.status is distinct from 'completed';
      if current_deadline is null or (current_deadline is distinct from today_utc + 1 and current_deadline >= today_utc) then
        continue;
      end if;
      project_label := left(coalesce(project_label, 'Not specified'), 160);
      if current_deadline = today_utc + 1 then
        reminder_kind := 'Upcoming'; event_name := 'project.due_soon';
      else
        reminder_kind := 'Overdue'; event_name := 'project.overdue';
      end if;
      notice_title := left(case when event_name = 'project.due_soon' then 'Project due soon: ' else 'Project overdue: ' end || project_label, 160);

      if client_id is not null and exists (select 1 from public.profiles where profiles.id = client_id and profiles.role = 'client' and profiles.status = 'active') then
        select nullif(btrim(regexp_replace(coalesce(profiles.full_name, ''), '[[:cntrl:]]', ' ', 'g')), '') into client_label from public.profiles where profiles.id = client_id;
        client_label := left(coalesce(client_label, 'Not available'), 160);
        recipient_id := client_id;
        link_path := '/portal/projects/' || project_row.id::text;
        if event_name = 'project.overdue' and exists (
          select 1 from public.notifications
          where notifications.recipient_user_id = recipient_id and notifications.event_type = 'project.overdue'
            and notifications.source_table = 'projects' and notifications.source_id = project_row.id::text
            and notifications.created_at > timezone('utc', now()) - interval '24 hours'
        ) then
          recipient_id := null;
        end if;
        if recipient_id is not null then
          dedupe_key := case when event_name = 'project.due_soon'
            then 'project_due_soon:' || project_row.id::text || ':' || recipient_id::text || ':' || to_char(current_deadline, 'YYYY-MM-DD')
            else 'project_overdue:' || project_row.id::text || ':' || recipient_id::text || ':' || to_char(current_deadline, 'YYYY-MM-DD') || ':' || to_char(today_utc, 'YYYY-MM-DD') end;
          notice_body := left(
            case when event_name = 'project.due_soon' then 'This is a reminder that a project deadline is tomorrow.' else 'This is a reminder that a project deadline has passed.' end
              || E'\n\nProject: ' || project_label || E'\nClient: ' || client_label
              || E'\nDeadline: ' || to_char(current_deadline, 'YYYY-MM-DD') || E'\nStatus: ' || reminder_kind
              || E'\n\nPlease review the project.\n\nOpen the project: ' || link_path, 2000);
          created := public.create_notification(recipient_id, null, event_name, project_row.id, 'projects', project_row.id::text, notice_title, notice_body, link_path, dedupe_key);
          if created then sent_count := sent_count + 1; end if;
        end if;
      end if;

      if employer_id is not null and employer_id is distinct from client_id
        and exists (select 1 from public.profiles where profiles.id = employer_id and profiles.role = 'employer' and profiles.status = 'active')
        and exists (select 1 from public.employers where employers.user_id = employer_id)
      then
        recipient_id := employer_id;
        link_path := '/company/projects/' || project_row.id::text;
        if event_name = 'project.overdue' and exists (
          select 1 from public.notifications
          where notifications.recipient_user_id = recipient_id and notifications.event_type = 'project.overdue'
            and notifications.source_table = 'projects' and notifications.source_id = project_row.id::text
            and notifications.created_at > timezone('utc', now()) - interval '24 hours'
        ) then
          recipient_id := null;
        end if;
        if recipient_id is not null then
          dedupe_key := case when event_name = 'project.due_soon'
            then 'project_due_soon:' || project_row.id::text || ':' || recipient_id::text || ':' || to_char(current_deadline, 'YYYY-MM-DD')
            else 'project_overdue:' || project_row.id::text || ':' || recipient_id::text || ':' || to_char(current_deadline, 'YYYY-MM-DD') || ':' || to_char(today_utc, 'YYYY-MM-DD') end;
          notice_body := left(
            case when event_name = 'project.due_soon' then 'This is a reminder that a project deadline is tomorrow.' else 'This is a reminder that a project deadline has passed.' end
              || E'\n\nProject: ' || project_label
              || E'\nDeadline: ' || to_char(current_deadline, 'YYYY-MM-DD') || E'\nStatus: ' || reminder_kind
              || E'\n\nPlease review the project.\n\nOpen the project: ' || link_path, 2000);
          created := public.create_notification(recipient_id, null, event_name, project_row.id, 'projects', project_row.id::text, notice_title, notice_body, link_path, dedupe_key);
          if created then sent_count := sent_count + 1; end if;
        end if;
      end if;
    exception
      when others then
        raise warning 'A project deadline reminder was skipped. SQLSTATE %', sqlstate;
    end;
  end loop;
  return sent_count;
end;
$function$

;

alter function public.task_deadline_reminders() owner to postgres;
alter function public.invoice_due_reminders() owner to postgres;
alter function public.project_deadline_reminders() owner to postgres;
revoke all on function public.task_deadline_reminders() from public, anon, authenticated;
grant execute on function public.task_deadline_reminders() to postgres, service_role;
revoke all on function public.invoice_due_reminders() from public, anon, authenticated;
grant execute on function public.invoice_due_reminders() to postgres, service_role;
revoke all on function public.project_deadline_reminders() from public, anon, authenticated;
grant execute on function public.project_deadline_reminders() to postgres, service_role;

drop function if exists public.date_only_reminder_kind(date, text, timestamptz);
drop function if exists public.profile_reminder_timezone(uuid);
drop function if exists public.local_calendar_date(text, timestamptz);
drop function if exists public.is_iana_timezone(text);

alter table public.profiles drop column if exists timezone;

commit;
