-- Rollback Phase 15A notification corrections.
-- Does not drop Phase 15 objects, original notifications, or meeting-revocation triggers.

begin;

do $preflight$
begin
  if current_user is distinct from 'postgres' then
    raise exception 'Roll back Phase 15A notification corrections as postgres.';
  end if;
end
$preflight$;

drop trigger if exists projects_notify_assignment on public.projects;
drop trigger if exists project_assignments_notify on public.project_assignments;
drop function if exists public.projects_notify_assignment();
drop function if exists public.project_assignments_notify();
drop function if exists public.notify_project_recipient(uuid, text, integer, text, text, text, text, boolean, text);
drop function if exists public.notification_project_link(uuid, integer, boolean);
drop function if exists public.notification_project_label(integer);
drop function if exists public.try_notification_scheduler_lock();
drop function if exists public.release_notification_scheduler_lock();
drop table if exists public.notification_scheduler_lease;
drop function if exists public.prepare_notification_receipt_link(uuid, text, timestamptz);
drop function if exists public.prepare_receipt_email_attachment_sized(uuid, text, text, text, integer);

create or replace function public.prepare_receipt_email_attachment(
  p_notification_id uuid,
  p_storage_bucket text,
  p_storage_path text,
  p_filename text
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  outbox_id uuid;
  inserted_id uuid;
begin
  if auth.role() is distinct from 'service_role' and current_user is distinct from 'postgres' then
    raise exception 'Receipt attachments can be prepared only by a trusted worker.';
  end if;
  select email_outbox.id into outbox_id
  from public.email_outbox
  where email_outbox.notification_id = p_notification_id;
  if outbox_id is null then
    raise exception 'A queued notification email is required before a receipt attachment can be prepared.';
  end if;
  insert into public.email_outbox_attachments (outbox_id, storage_bucket, storage_path, filename, content_type)
  values (outbox_id, p_storage_bucket, p_storage_path, p_filename, 'application/pdf')
  on conflict (outbox_id, storage_bucket, storage_path) do update
    set filename = excluded.filename
  returning id into inserted_id;
  return inserted_id;
end;
$$;

alter function public.prepare_receipt_email_attachment(uuid, text, text, text) owner to postgres;
revoke all on function public.prepare_receipt_email_attachment(uuid, text, text, text) from public, anon, authenticated;
grant execute on function public.prepare_receipt_email_attachment(uuid, text, text, text) to postgres, service_role;

alter table public.email_outbox_attachments drop constraint if exists email_outbox_attachments_size_check;
alter table public.email_outbox_attachments drop column if exists byte_size;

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
      and (projects.deadline = today_utc + 1 or projects.deadline < today_utc)
  loop
    begin
      select projects.deadline, projects.client_user_id, projects.employer_user_id,
             nullif(btrim(regexp_replace(coalesce(projects.name, ''), '[[:cntrl:]]', ' ', 'g')), '')
        into current_deadline, client_id, employer_id, project_label
      from public.projects where projects.id = project_row.id;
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
$$;

alter function public.project_deadline_reminders() owner to postgres;
revoke all on function public.project_deadline_reminders() from public, anon, authenticated;
grant execute on function public.project_deadline_reminders() to postgres, service_role;

delete from public.notification_event_catalog
where event_type in (
  'project.created',
  'project.client_assigned',
  'project.client_removed',
  'project.developer_assigned',
  'project.developer_removed',
  'project.employer_assigned',
  'project.employer_removed',
  'project.reassigned'
);

commit;
