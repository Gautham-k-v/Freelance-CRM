-- Phase 15A: project assignment notifications, scheduler lock, and receipt-prep hardening.
-- Apply as postgres after phase15_notification_delivery.sql.
-- Does not send email. Does not change meeting-media authorization.
-- Notification failures do not roll back project writes.

begin;

do $preflight$
begin
  if current_user is distinct from 'postgres' then
    raise exception 'Install Phase 15A notification corrections as postgres.';
  end if;
  if to_regprocedure('public.create_notification(uuid,uuid,text,integer,text,text,text,text,text,text)') is null
    or to_regclass('public.notification_event_catalog') is null
    or to_regclass('public.projects') is null
    or to_regclass('public.project_assignments') is null
  then
    raise exception 'Phase 15 notification objects or project assignment tables are missing.';
  end if;
end
$preflight$;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('payment-receipts', 'payment-receipts', false, 5242880, array['application/pdf'])
on conflict (id) do update
set public = false,
    file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;

insert into public.notification_event_catalog (event_type, category, mandatory, description) values
  ('project.created', 'activity', false, 'Project created with an assigned client.'),
  ('project.client_assigned', 'activity', false, 'Client assigned to a project.'),
  ('project.client_removed', 'activity', false, 'Client access removed from a project.'),
  ('project.developer_assigned', 'activity', false, 'Developer assigned to a project.'),
  ('project.developer_removed', 'activity', false, 'Developer assignment removed from a project.'),
  ('project.employer_assigned', 'activity', false, 'Employer assigned to a project.'),
  ('project.employer_removed', 'activity', false, 'Employer ownership removed from a project.'),
  ('project.reassigned', 'activity', false, 'Project client or ownership reassigned.')
on conflict (event_type) do update
set category = excluded.category,
    mandatory = excluded.mandatory,
    description = excluded.description;

create or replace function public.notification_project_label(p_project_id integer)
returns text
language sql
stable
security definer
set search_path = public
as $$
  select left(coalesce(nullif(btrim(regexp_replace(coalesce(projects.name, ''), '[[:cntrl:]]', ' ', 'g')), ''), 'Project'), 80)
  from public.projects
  where projects.id = p_project_id;
$$;

create or replace function public.notification_project_link(p_recipient uuid, p_project_id integer, p_removed boolean)
returns text
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  recipient_role text;
begin
  select role into recipient_role from public.profiles where id = p_recipient;
  if p_removed then
    if recipient_role = 'client' then return '/portal/notifications'; end if;
    if recipient_role = 'developer' then return '/work/notifications'; end if;
    if recipient_role = 'employer' then return '/company/notifications'; end if;
    return '/notifications';
  end if;
  if recipient_role = 'client' then return '/portal/projects/' || p_project_id::text; end if;
  if recipient_role = 'developer' then return '/work/notifications'; end if;
  if recipient_role = 'employer' then return '/company/projects/' || p_project_id::text; end if;
  return '/projects/' || p_project_id::text;
end;
$$;

create or replace function public.notify_project_recipient(
  p_recipient uuid,
  p_event_type text,
  p_project_id integer,
  p_source_table text,
  p_source_id text,
  p_title text,
  p_body text,
  p_removed boolean,
  p_dedupe_key text
)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if p_recipient is null then
    return;
  end if;
  if not exists (
    select 1 from public.profiles
    where profiles.id = p_recipient
      and profiles.status = 'active'
      and profiles.role in ('admin', 'client', 'developer', 'employer')
  ) then
    return;
  end if;
  perform public.create_notification(
    p_recipient,
    auth.uid(),
    p_event_type,
    case when p_removed then null else p_project_id end,
    p_source_table,
    p_source_id,
    p_title,
    p_body,
    public.notification_project_link(p_recipient, p_project_id, p_removed),
    p_dedupe_key
  );
exception
  when others then
    raise warning 'A project notification was skipped. SQLSTATE %', sqlstate;
end;
$$;

create or replace function public.projects_notify_assignment()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  project_label text;
  created_recently boolean;
begin
  project_label := coalesce(public.notification_project_label(new.id), 'Project');
  created_recently := new.created_at >= timezone('utc', now()) - interval '2 minutes';

  if tg_op = 'INSERT' then
    if new.client_user_id is not null then
      perform public.notify_project_recipient(
        new.client_user_id, 'project.created', new.id, 'projects', new.id::text,
        left('Project created: ' || project_label, 160),
        'A project was created and assigned to this client account.',
        false, 'project_created:' || new.id::text || ':' || new.client_user_id::text
      );
    end if;
    if new.employer_user_id is not null then
      perform public.notify_project_recipient(
        new.employer_user_id, 'project.employer_assigned', new.id, 'projects', new.id::text,
        left('Project assigned: ' || project_label, 160),
        'This employer account was assigned to a project.',
        false, 'project_employer_assigned:' || new.id::text || ':' || new.employer_user_id::text
      );
    end if;
    if new.developer_user_id is not null
      and not exists (
        select 1 from public.project_assignments
        where project_assignments.project_id = new.id
          and project_assignments.user_id = new.developer_user_id
      )
    then
      perform public.notify_project_recipient(
        new.developer_user_id, 'project.developer_assigned', new.id, 'projects', new.id::text,
        left('Project assigned: ' || project_label, 160),
        'This developer account was assigned to a project.',
        false, 'project_developer_assigned:' || new.id::text || ':' || new.developer_user_id::text
      );
    end if;
    return new;
  end if;

  if new.client_user_id is distinct from old.client_user_id then
    if old.client_user_id is not null then
      perform public.notify_project_recipient(
        old.client_user_id, 'project.client_removed', new.id, 'projects', new.id::text,
        'Project access removed',
        'Access to a previously assigned project was removed from this account.',
        true, 'project_client_removed:' || new.id::text || ':' || old.client_user_id::text || ':' || coalesce(new.client_user_id::text, 'none')
      );
    end if;
    if new.client_user_id is not null then
      if old.client_user_id is null and created_recently then
        perform public.notify_project_recipient(
          new.client_user_id, 'project.created', new.id, 'projects', new.id::text,
          left('Project created: ' || project_label, 160),
          'A project was created and assigned to this client account.',
          false, 'project_created:' || new.id::text || ':' || new.client_user_id::text
        );
      elsif old.client_user_id is null then
        perform public.notify_project_recipient(
          new.client_user_id, 'project.client_assigned', new.id, 'projects', new.id::text,
          left('Project assigned: ' || project_label, 160),
          'This client account was assigned to a project.',
          false, 'project_client_assigned:' || new.id::text || ':' || new.client_user_id::text
        );
      else
        perform public.notify_project_recipient(
          new.client_user_id, 'project.reassigned', new.id, 'projects', new.id::text,
          left('Project reassigned: ' || project_label, 160),
          'This client account was assigned to a reassigned project.',
          false, 'project_reassigned:' || new.id::text || ':' || new.client_user_id::text || ':' || old.client_user_id::text
        );
      end if;
    end if;
  end if;

  if new.employer_user_id is distinct from old.employer_user_id then
    if old.employer_user_id is not null then
      perform public.notify_project_recipient(
        old.employer_user_id, 'project.employer_removed', new.id, 'projects', new.id::text,
        'Project access removed',
        'Access to a previously assigned project was removed from this account.',
        true, 'project_employer_removed:' || new.id::text || ':' || old.employer_user_id::text || ':' || coalesce(new.employer_user_id::text, 'none')
      );
    end if;
    if new.employer_user_id is not null then
      perform public.notify_project_recipient(
        new.employer_user_id,
        case when old.employer_user_id is null then 'project.employer_assigned' else 'project.reassigned' end,
        new.id, 'projects', new.id::text,
        left('Project assigned: ' || project_label, 160),
        'This employer account was assigned to a project.',
        false,
        'project_employer_assigned:' || new.id::text || ':' || new.employer_user_id::text || ':' || coalesce(old.employer_user_id::text, 'none')
      );
    end if;
  end if;

  if new.developer_user_id is distinct from old.developer_user_id then
    if old.developer_user_id is not null
      and not exists (
        select 1 from public.project_assignments
        where project_assignments.project_id = new.id
          and project_assignments.user_id = old.developer_user_id
      )
    then
      perform public.notify_project_recipient(
        old.developer_user_id, 'project.developer_removed', new.id, 'projects', new.id::text,
        'Project access removed',
        'Access to a previously assigned project was removed from this account.',
        true, 'project_developer_removed:' || new.id::text || ':' || old.developer_user_id::text || ':' || coalesce(new.developer_user_id::text, 'none')
      );
    end if;
    if new.developer_user_id is not null
      and not exists (
        select 1 from public.project_assignments
        where project_assignments.project_id = new.id
          and project_assignments.user_id = new.developer_user_id
      )
    then
      perform public.notify_project_recipient(
        new.developer_user_id, 'project.developer_assigned', new.id, 'projects', new.id::text,
        left('Project assigned: ' || project_label, 160),
        'This developer account was assigned to a project.',
        false, 'project_developer_assigned:' || new.id::text || ':' || new.developer_user_id::text || ':' || coalesce(old.developer_user_id::text, 'none')
      );
    end if;
  end if;

  return new;
end;
$$;

create or replace function public.project_assignments_notify()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  project_label text;
  assignment_id text;
  recipient uuid;
  assigned_project_id integer;
begin
  if tg_op = 'DELETE' then
    recipient := old.user_id;
    assigned_project_id := old.project_id;
    assignment_id := old.id::text;
    perform public.notify_project_recipient(
      recipient, 'project.developer_removed', assigned_project_id, 'project_assignments', assignment_id,
      'Project access removed',
      'Access to a previously assigned project was removed from this account.',
      true, 'project_assignment_removed:' || assignment_id
    );
    return old;
  end if;

  recipient := new.user_id;
  assigned_project_id := new.project_id;
  assignment_id := new.id::text;
  if exists (
    select 1 from public.notifications
    where notifications.recipient_user_id = recipient
      and notifications.event_type = 'project.developer_assigned'
      and notifications.project_id = assigned_project_id
      and notifications.created_at >= timezone('utc', now()) - interval '2 minutes'
  ) then
    return new;
  end if;
  project_label := coalesce(public.notification_project_label(assigned_project_id), 'Project');
  perform public.notify_project_recipient(
    recipient, 'project.developer_assigned', assigned_project_id, 'project_assignments', assignment_id,
    left('Project assigned: ' || project_label, 160),
    'This developer account was assigned to a project.',
    false, 'project_assignment:' || assignment_id
  );
  return new;
end;
$$;

drop trigger if exists projects_notify_assignment on public.projects;
create trigger projects_notify_assignment
after insert or update of client_user_id, developer_user_id, employer_user_id on public.projects
for each row
execute function public.projects_notify_assignment();

drop trigger if exists project_assignments_notify on public.project_assignments;
create trigger project_assignments_notify
after insert or delete on public.project_assignments
for each row
execute function public.project_assignments_notify();

create table if not exists public.notification_scheduler_lease (
  id integer primary key default 1 check (id = 1),
  locked_until timestamptz,
  owner text
);

insert into public.notification_scheduler_lease (id, locked_until, owner)
values (1, null, null)
on conflict (id) do nothing;

alter table public.notification_scheduler_lease enable row level security;
revoke all on table public.notification_scheduler_lease from public, anon, authenticated, service_role;

create or replace function public.try_notification_scheduler_lock()
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  updated_id integer;
begin
  if auth.role() is distinct from 'service_role' and current_user is distinct from 'postgres' then
    raise exception 'The notification scheduler lock is limited to a trusted worker.';
  end if;
  update public.notification_scheduler_lease
    set locked_until = timezone('utc', now()) + interval '90 seconds',
        owner = 'notification-scheduler'
  where notification_scheduler_lease.id = 1
    and (
      notification_scheduler_lease.locked_until is null
      or notification_scheduler_lease.locked_until < timezone('utc', now())
    )
  returning notification_scheduler_lease.id into updated_id;
  return updated_id is not null;
end;
$$;

create or replace function public.release_notification_scheduler_lock()
returns boolean
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.role() is distinct from 'service_role' and current_user is distinct from 'postgres' then
    raise exception 'The notification scheduler lock is limited to a trusted worker.';
  end if;
  update public.notification_scheduler_lease
    set locked_until = null,
        owner = null
  where notification_scheduler_lease.id = 1;
  return true;
end;
$$;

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
$$;

alter function public.project_deadline_reminders() owner to postgres;
revoke all on function public.project_deadline_reminders() from public, anon, authenticated;
grant execute on function public.project_deadline_reminders() to postgres, service_role;

alter table public.email_outbox_attachments
  add column if not exists byte_size integer;

alter table public.email_outbox_attachments
  drop constraint if exists email_outbox_attachments_size_check;
alter table public.email_outbox_attachments
  add constraint email_outbox_attachments_size_check
  check (byte_size is null or (byte_size >= 1 and byte_size <= 5242880));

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
  stored_size integer;
begin
  select coalesce((storage.objects.metadata ->> 'size')::integer, 0)
    into stored_size
  from storage.objects
  where storage.objects.bucket_id = p_storage_bucket
    and storage.objects.name = p_storage_path;
  if stored_size is null or stored_size < 1 then
    raise exception 'A stored receipt PDF is required before an attachment can be prepared.';
  end if;
  return public.prepare_receipt_email_attachment_sized(
    p_notification_id, p_storage_bucket, p_storage_path, p_filename, stored_size
  );
end;
$$;

create or replace function public.prepare_receipt_email_attachment_sized(
  p_notification_id uuid,
  p_storage_bucket text,
  p_storage_path text,
  p_filename text,
  p_byte_size integer
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  queued_outbox_id uuid;
  inserted_id uuid;
  recipient_id uuid;
begin
  if auth.role() is distinct from 'service_role' and current_user is distinct from 'postgres' then
    raise exception 'Receipt attachments can be prepared only by a trusted worker.';
  end if;
  if p_storage_bucket is distinct from 'payment-receipts' then
    raise exception 'Receipt attachments must use the private payment-receipts bucket.';
  end if;
  if p_storage_path is null
    or p_storage_path !~ '^receipts/[0-9a-f-]{36}/[A-Za-z0-9._-]+\.pdf$'
    or p_storage_path ~ '\.\.'
  then
    raise exception 'The receipt attachment path is not valid.';
  end if;
  if p_filename is null or p_filename !~ '^[A-Za-z0-9._-]+\.pdf$' then
    raise exception 'The receipt attachment filename is not valid.';
  end if;
  if p_byte_size is null or p_byte_size < 1 or p_byte_size > 5242880 then
    raise exception 'The receipt attachment size is not valid.';
  end if;

  select email_outbox.id, email_outbox.recipient_user_id
    into queued_outbox_id, recipient_id
  from public.email_outbox
  join public.notifications on notifications.id = email_outbox.notification_id
  where email_outbox.notification_id = p_notification_id
    and notifications.event_type = 'payment.receipt';
  if queued_outbox_id is null then
    raise exception 'A queued payment receipt email is required before a receipt attachment can be prepared.';
  end if;
  if p_storage_path !~ ('^receipts/' || recipient_id::text || '/') then
    raise exception 'The receipt attachment path must stay with the notification recipient.';
  end if;

  insert into public.email_outbox_attachments (outbox_id, storage_bucket, storage_path, filename, content_type, byte_size)
  values (queued_outbox_id, p_storage_bucket, p_storage_path, p_filename, 'application/pdf', p_byte_size)
  on conflict (outbox_id, storage_bucket, storage_path) do update
    set filename = excluded.filename,
        byte_size = excluded.byte_size
  returning id into inserted_id;
  return inserted_id;
end;
$$;

create or replace function public.prepare_notification_receipt_link(
  p_notification_id uuid,
  p_token_hash text,
  p_expires_at timestamptz
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  recipient_id uuid;
  inserted_id uuid;
begin
  if auth.role() is distinct from 'service_role' and current_user is distinct from 'postgres' then
    raise exception 'Receipt links can be prepared only by a trusted worker.';
  end if;
  if p_token_hash is null or p_token_hash !~ '^[a-f0-9]{64}$' then
    raise exception 'A hashed receipt token is required.';
  end if;
  if p_expires_at is null or p_expires_at <= timezone('utc', now()) then
    raise exception 'A future receipt-link expiry is required.';
  end if;
  select notifications.recipient_user_id into recipient_id
  from public.notifications
  where notifications.id = p_notification_id
    and notifications.event_type = 'payment.receipt';
  if recipient_id is null then
    raise exception 'A payment receipt notification is required.';
  end if;
  insert into public.notification_receipt_links (notification_id, recipient_user_id, token_hash, expires_at)
  values (p_notification_id, recipient_id, p_token_hash, p_expires_at)
  on conflict (token_hash) do nothing
  returning id into inserted_id;
  return inserted_id;
end;
$$;

alter function public.notification_project_label(integer) owner to postgres;
alter function public.notification_project_link(uuid, integer, boolean) owner to postgres;
alter function public.notify_project_recipient(uuid, text, integer, text, text, text, text, boolean, text) owner to postgres;
alter function public.projects_notify_assignment() owner to postgres;
alter function public.project_assignments_notify() owner to postgres;
alter function public.try_notification_scheduler_lock() owner to postgres;
alter function public.release_notification_scheduler_lock() owner to postgres;
alter function public.prepare_receipt_email_attachment(uuid, text, text, text) owner to postgres;
alter function public.prepare_receipt_email_attachment_sized(uuid, text, text, text, integer) owner to postgres;
alter function public.prepare_notification_receipt_link(uuid, text, timestamptz) owner to postgres;

revoke all on function public.notification_project_label(integer) from public, anon, authenticated;
revoke all on function public.notification_project_link(uuid, integer, boolean) from public, anon, authenticated;
revoke all on function public.notify_project_recipient(uuid, text, integer, text, text, text, text, boolean, text) from public, anon, authenticated;
revoke all on function public.projects_notify_assignment() from public, anon, authenticated;
revoke all on function public.project_assignments_notify() from public, anon, authenticated;
revoke all on function public.try_notification_scheduler_lock() from public, anon, authenticated;
revoke all on function public.release_notification_scheduler_lock() from public, anon, authenticated;
grant execute on function public.try_notification_scheduler_lock() to postgres, service_role;
grant execute on function public.release_notification_scheduler_lock() to postgres, service_role;
revoke all on function public.prepare_receipt_email_attachment(uuid, text, text, text) from public, anon, authenticated;
grant execute on function public.prepare_receipt_email_attachment(uuid, text, text, text) to postgres, service_role;
revoke all on function public.prepare_receipt_email_attachment_sized(uuid, text, text, text, integer) from public, anon, authenticated;
grant execute on function public.prepare_receipt_email_attachment_sized(uuid, text, text, text, integer) to postgres, service_role;
revoke all on function public.prepare_notification_receipt_link(uuid, text, timestamptz) from public, anon, authenticated;
grant execute on function public.prepare_notification_receipt_link(uuid, text, timestamptz) to postgres, service_role;

commit;
