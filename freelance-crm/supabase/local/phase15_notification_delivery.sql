-- Phase 15 notification delivery, preferences, reminders, and monitoring.
-- Apply as postgres on the accepted local baseline.
-- Does not install pg_cron or pg_net.
-- Does not send email.
-- Does not change meeting-media authorization.

begin;

do $preflight$
begin
  if current_user is distinct from 'postgres' then
    raise exception 'Install Phase 15 notification delivery as postgres.';
  end if;
  if to_regclass('public.notifications') is null
    or to_regclass('public.email_outbox') is null
    or to_regclass('public.profiles') is null
    or to_regclass('public.notification_email_status') is null
  then
    raise exception 'notifications, email_outbox, profiles, or notification_email_status is missing.';
  end if;
  if to_regprocedure('public.create_notification(uuid,uuid,text,integer,text,text,text,text,text,text)') is null
    or to_regprocedure('public.enqueue_notification_email(uuid)') is null
    or to_regprocedure('public.claim_email_outbox(integer)') is null
    or to_regprocedure('public.complete_email_outbox(uuid,integer,text,text)') is null
  then
    raise exception 'The existing notification or outbox functions are missing.';
  end if;
end
$preflight$;

alter table public.notifications
  add column if not exists in_app_visible boolean not null default true;

comment on column public.notifications.in_app_visible is
  'False when the recipient disabled in-app delivery for this event category. The row remains for email enqueue and audit.';

create table if not exists public.notification_preferences (
  user_id uuid primary key references public.profiles (id) on delete cascade,
  in_app_activity boolean not null default true,
  in_app_messages boolean not null default true,
  in_app_meetings boolean not null default true,
  in_app_finance boolean not null default true,
  in_app_reminders boolean not null default true,
  email_activity boolean not null default true,
  email_messages boolean not null default true,
  email_meetings boolean not null default true,
  email_finance boolean not null default true,
  email_reminders boolean not null default true,
  updated_at timestamptz not null default now()
);

comment on table public.notification_preferences is
  'Per-user optional notification channels. Missing rows use the documented defaults of all optional channels enabled. Account approval and rejection cannot be suppressed.';

alter table public.notification_preferences enable row level security;
revoke all on public.notification_preferences from anon, public, authenticated, service_role;
grant select, insert, update on public.notification_preferences to authenticated;

drop policy if exists notification_preferences_select on public.notification_preferences;
create policy notification_preferences_select on public.notification_preferences
  for select to authenticated
  using (user_id = auth.uid());

drop policy if exists notification_preferences_insert on public.notification_preferences;
create policy notification_preferences_insert on public.notification_preferences
  for insert to authenticated
  with check (user_id = auth.uid());

drop policy if exists notification_preferences_update on public.notification_preferences;
create policy notification_preferences_update on public.notification_preferences
  for update to authenticated
  using (user_id = auth.uid())
  with check (user_id = auth.uid());

create table if not exists public.notification_event_catalog (
  event_type text primary key,
  category text not null,
  mandatory boolean not null default false,
  description text not null,
  constraint notification_event_catalog_event_check check (event_type ~ '^[a-z][a-z0-9_.]{0,63}$'),
  constraint notification_event_catalog_category_check check (category in ('account', 'activity', 'messages', 'meetings', 'finance', 'reminders'))
);

alter table public.notification_event_catalog enable row level security;
revoke all on public.notification_event_catalog from anon, public, authenticated, service_role;
grant select on public.notification_event_catalog to authenticated;

drop policy if exists notification_event_catalog_select on public.notification_event_catalog;
create policy notification_event_catalog_select on public.notification_event_catalog
  for select to authenticated
  using (true);

insert into public.notification_event_catalog (event_type, category, mandatory, description) values
  ('account.approved', 'account', true, 'Account approval. Mandatory in-app and email when an address exists.'),
  ('account.rejected', 'account', true, 'Account rejection. Mandatory in-app and email when an address exists.'),
  ('task.assigned', 'activity', false, 'Task assignment.'),
  ('task.status', 'activity', false, 'Task status change.'),
  ('task.updated', 'activity', false, 'Task update.'),
  ('task.deleted', 'activity', false, 'Task deletion.'),
  ('project.update', 'activity', false, 'Project update.'),
  ('project.milestone', 'activity', false, 'Project milestone.'),
  ('document.uploaded', 'activity', false, 'Document upload.'),
  ('message.project', 'messages', false, 'Project message notice without private body text.'),
  ('message.direct', 'messages', false, 'Direct message notice without private body text.'),
  ('message.group', 'messages', false, 'Group message notice without private body text.'),
  ('meeting.call.incoming', 'meetings', false, 'Incoming call.'),
  ('meeting.call.missed', 'meetings', false, 'Missed call.'),
  ('meeting.invitation', 'meetings', false, 'Meeting invitation.'),
  ('meeting.cancelled', 'meetings', false, 'Meeting cancellation.'),
  ('meeting.reminder', 'reminders', false, 'Scheduled meeting reminder.'),
  ('task.due_soon', 'reminders', false, 'Upcoming task deadline.'),
  ('task.overdue', 'reminders', false, 'Overdue task.'),
  ('project.due_soon', 'reminders', false, 'Upcoming project deadline.'),
  ('project.overdue', 'reminders', false, 'Overdue project deadline.'),
  ('invoice.due_soon', 'reminders', false, 'Upcoming invoice due date.'),
  ('invoice.overdue', 'reminders', false, 'Overdue invoice.'),
  ('invoice.sent', 'finance', false, 'Invoice sent.'),
  ('invoice.voided', 'finance', false, 'Invoice voided.'),
  ('invoice.paid', 'finance', false, 'Invoice paid.'),
  ('invoice.payment_recorded', 'finance', false, 'Recorded invoice payment.'),
  ('invoice.payment_updated', 'finance', false, 'Updated invoice payment.'),
  ('invoice.payment_removed', 'finance', false, 'Removed invoice payment.'),
  ('invoice.payment_voided', 'finance', false, 'Voided invoice payment.'),
  ('salary.paid', 'finance', false, 'Salary payment recorded.'),
  ('payment.request', 'finance', true, 'Phase 16B payment request. Prepared only. Mandatory client notice.'),
  ('payment.succeeded', 'finance', true, 'Phase 16B verified payment success. Prepared only.'),
  ('payment.failed', 'finance', false, 'Phase 16B payment failure. Prepared only.'),
  ('payment.cancelled', 'finance', false, 'Phase 16B payment cancellation. Prepared only.'),
  ('payment.refunded', 'finance', false, 'Phase 16B refund. Prepared only.'),
  ('payment.receipt', 'finance', true, 'Phase 16C payment receipt. Prepared only.')
on conflict (event_type) do update
set category = excluded.category,
    mandatory = excluded.mandatory,
    description = excluded.description;

create table if not exists public.notification_worker_health (
  worker_name text primary key,
  last_started_at timestamptz,
  last_finished_at timestamptz,
  last_claimed integer not null default 0,
  last_sent integer not null default 0,
  last_failed integer not null default 0,
  last_error text,
  updated_at timestamptz not null default now(),
  constraint notification_worker_health_name_check check (worker_name ~ '^[a-z][a-z0-9_]{0,40}$'),
  constraint notification_worker_health_error_check check (last_error is null or char_length(last_error) between 1 and 200)
);

alter table public.notification_worker_health enable row level security;
revoke all on public.notification_worker_health from anon, public, authenticated, service_role;

create table if not exists public.email_outbox_attachments (
  id uuid primary key default gen_random_uuid(),
  outbox_id uuid not null references public.email_outbox (id) on delete cascade,
  storage_bucket text not null,
  storage_path text not null,
  filename text not null,
  content_type text not null,
  created_at timestamptz not null default now(),
  constraint email_outbox_attachments_bucket_check check (storage_bucket ~ '^[a-z0-9][a-z0-9_-]{0,62}$'),
  constraint email_outbox_attachments_path_check check (char_length(storage_path) between 1 and 400 and storage_path !~ '\.\.'),
  constraint email_outbox_attachments_filename_check check (filename ~ '^[A-Za-z0-9._-]{1,120}$'),
  constraint email_outbox_attachments_type_check check (content_type in ('application/pdf')),
  constraint email_outbox_attachments_unique unique (outbox_id, storage_bucket, storage_path)
);

comment on table public.email_outbox_attachments is
  'Private attachment metadata for later receipt delivery. Phase 15 does not send attachments.';

alter table public.email_outbox_attachments enable row level security;
revoke all on public.email_outbox_attachments from anon, public, authenticated, service_role;

create table if not exists public.notification_receipt_links (
  id uuid primary key default gen_random_uuid(),
  notification_id uuid not null references public.notifications (id) on delete cascade,
  recipient_user_id uuid not null references public.profiles (id) on delete cascade,
  token_hash text not null unique,
  purpose text not null default 'payment.receipt',
  expires_at timestamptz not null,
  consumed_at timestamptz,
  created_at timestamptz not null default now(),
  constraint notification_receipt_links_purpose_check check (purpose = 'payment.receipt'),
  constraint notification_receipt_links_hash_check check (token_hash ~ '^[a-f0-9]{64}$')
);

comment on table public.notification_receipt_links is
  'Hashed authenticated receipt links for Phase 16C. Tokens are never stored in plaintext.';

alter table public.notification_receipt_links enable row level security;
revoke all on public.notification_receipt_links from anon, public, authenticated, service_role;

create or replace function public.notification_event_category(p_event_type text)
returns text
language sql
stable
as $$
  select coalesce(
    (select category from public.notification_event_catalog where event_type = lower(btrim(coalesce(p_event_type, '')))),
    case
      when lower(btrim(coalesce(p_event_type, ''))) like 'account.%' then 'account'
      when lower(btrim(coalesce(p_event_type, ''))) like 'message.%' then 'messages'
      when lower(btrim(coalesce(p_event_type, ''))) like 'meeting.%' then 'meetings'
      when lower(btrim(coalesce(p_event_type, ''))) like 'invoice.%'
        or lower(btrim(coalesce(p_event_type, ''))) like 'payment.%'
        or lower(btrim(coalesce(p_event_type, ''))) like 'salary.%' then 'finance'
      when lower(btrim(coalesce(p_event_type, ''))) like '%.due_soon'
        or lower(btrim(coalesce(p_event_type, ''))) like '%.overdue'
        or lower(btrim(coalesce(p_event_type, ''))) = 'meeting.reminder' then 'reminders'
      else 'activity'
    end
  );
$$;

create or replace function public.notification_event_mandatory(p_event_type text)
returns boolean
language sql
stable
as $$
  select coalesce(
    (select mandatory from public.notification_event_catalog where event_type = lower(btrim(coalesce(p_event_type, '')))),
    lower(btrim(coalesce(p_event_type, ''))) in ('account.approved', 'account.rejected')
  );
$$;

create or replace function public.notification_channel_allowed(
  p_user uuid,
  p_event_type text,
  p_channel text
)
returns boolean
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  category text;
  prefs public.notification_preferences%rowtype;
begin
  if p_user is null or p_channel not in ('in_app', 'email') then
    return false;
  end if;
  if public.notification_event_mandatory(p_event_type) then
    return true;
  end if;
  category := public.notification_event_category(p_event_type);
  select * into prefs from public.notification_preferences where user_id = p_user;
  if not found then
    return true;
  end if;
  if p_channel = 'in_app' then
    return case category
      when 'messages' then prefs.in_app_messages
      when 'meetings' then prefs.in_app_meetings
      when 'finance' then prefs.in_app_finance
      when 'reminders' then prefs.in_app_reminders
      else prefs.in_app_activity
    end;
  end if;
  return case category
    when 'messages' then prefs.email_messages
    when 'meetings' then prefs.email_meetings
    when 'finance' then prefs.email_finance
    when 'reminders' then prefs.email_reminders
    else prefs.email_activity
  end;
end;
$$;

create or replace function public.notifications_guard_read()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if tg_op is distinct from 'UPDATE' then
    raise exception 'notifications_guard_read can only run as a trigger.';
  end if;

  if new.id is distinct from old.id
    or new.recipient_user_id is distinct from old.recipient_user_id
    or new.actor_user_id is distinct from old.actor_user_id
    or new.event_type is distinct from old.event_type
    or new.project_id is distinct from old.project_id
    or new.source_table is distinct from old.source_table
    or new.source_id is distinct from old.source_id
    or new.title is distinct from old.title
    or new.body is distinct from old.body
    or new.link_path is distinct from old.link_path
    or new.dedupe_key is distinct from old.dedupe_key
    or new.created_at is distinct from old.created_at
    or new.in_app_visible is distinct from old.in_app_visible
  then
    raise exception 'Only the read time of your own notification can be changed.';
  end if;

  if old.read_at is not null then
    new.read_at := old.read_at;
    return new;
  end if;

  if new.read_at is null then
    raise exception 'A notification cannot be marked unread.';
  end if;

  new.read_at := timezone('utc', now());
  return new;
end;
$$;

drop policy if exists notifications_select on public.notifications;
create policy notifications_select on public.notifications
  for select to authenticated
  using (
    recipient_user_id = auth.uid()
    and (
      (
        public.app_role() in ('admin', 'client', 'developer', 'employer')
        and public.profile_status() = 'active'
      )
      or event_type in ('account.approved', 'account.rejected')
    )
  );

drop policy if exists notifications_mark_read on public.notifications;
create policy notifications_mark_read on public.notifications
  for update to authenticated
  using (
    recipient_user_id = auth.uid()
    and read_at is null
    and (
      (
        public.app_role() in ('admin', 'client', 'developer', 'employer')
        and public.profile_status() = 'active'
      )
      or event_type in ('account.approved', 'account.rejected')
    )
  )
  with check (
    recipient_user_id = auth.uid()
    and read_at is not null
    and (
      (
        public.app_role() in ('admin', 'client', 'developer', 'employer')
        and public.profile_status() = 'active'
      )
      or event_type in ('account.approved', 'account.rejected')
    )
  );

create or replace function public.enqueue_notification_email(p_notification_id uuid)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  recipient_id uuid;
  event_name text;
  message_subject text;
  message_body text;
  message_template text;
  message_key text;
  destination text;
  inserted_id uuid;
begin
  if p_notification_id is null then
    return false;
  end if;

  select
    notifications.recipient_user_id,
    notifications.event_type,
    btrim(notifications.title),
    coalesce(nullif(btrim(notifications.body), ''), btrim(notifications.title)),
    notifications.event_type,
    notifications.dedupe_key
    into recipient_id, event_name, message_subject, message_body, message_template, message_key
  from public.notifications
  where notifications.id = p_notification_id;

  if recipient_id is null or message_subject is null or message_template is null or message_key is null then
    return false;
  end if;

  if not public.notification_channel_allowed(recipient_id, event_name, 'email') then
    return false;
  end if;

  select nullif(btrim(profiles.email), '')
    into destination
  from public.profiles
  where profiles.id = recipient_id;

  if destination is null then
    select nullif(btrim(users.email), '')
      into destination
    from auth.users
    where users.id = recipient_id;
  end if;

  if destination is null
    or char_length(destination) < 3
    or char_length(destination) > 320
    or destination ~ '[[:space:]]'
    or destination ~ '[\r\n]'
    or position('@' in destination) < 2
    or position('@' in destination) >= char_length(destination)
    or char_length(message_subject) < 1
    or char_length(message_subject) > 160
    or message_subject ~ '[\r\n]'
    or message_body is null
    or char_length(message_body) < 1
    or char_length(message_body) > 2000
  then
    return false;
  end if;

  insert into public.email_outbox (
    notification_id,
    recipient_user_id,
    recipient_email,
    subject,
    body,
    template_key,
    dedupe_key
  )
  values (
    p_notification_id,
    recipient_id,
    destination,
    message_subject,
    message_body,
    message_template,
    message_key
  )
  on conflict do nothing
  returning email_outbox.id into inserted_id;

  return inserted_id is not null;
end;
$$;

create or replace function public.create_notification(
  p_recipient uuid,
  p_actor uuid,
  p_event_type text,
  p_project_id integer,
  p_source_table text,
  p_source_id text,
  p_title text,
  p_body text,
  p_link_path text,
  p_dedupe_key text
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  recipient_role text;
  inserted_id uuid;
  in_app_allowed boolean;
  email_allowed boolean;
  clean_event text := lower(btrim(coalesce(p_event_type, '')));
  clean_title text := btrim(coalesce(p_title, ''));
  clean_key text := btrim(coalesce(p_dedupe_key, ''));
  clean_body text := nullif(btrim(coalesce(p_body, '')), '');
  clean_table text := nullif(lower(btrim(coalesce(p_source_table, ''))), '');
  clean_source text := nullif(btrim(coalesce(p_source_id, '')), '');
  clean_link text := nullif(btrim(coalesce(p_link_path, '')), '');
begin
  if p_recipient is null then
    raise exception 'A notification recipient is required.';
  end if;

  select role into recipient_role from public.profiles where id = p_recipient;
  if recipient_role is null or recipient_role not in ('admin', 'client', 'developer', 'employer') then
    raise exception 'That account cannot receive a CRM notification.';
  end if;

  if clean_event !~ '^[a-z][a-z0-9_.]{0,63}$' then
    raise exception 'A notification event type is required.';
  end if;
  if char_length(clean_title) < 1 or char_length(clean_title) > 160 then
    raise exception 'A notification title is required.';
  end if;
  if clean_body is not null and char_length(clean_body) > 2000 then
    raise exception 'A notification body is too long.';
  end if;
  if clean_table is not null and clean_table !~ '^[a-z_][a-z0-9_]{0,62}$' then
    raise exception 'A notification source table is not valid.';
  end if;
  if clean_source is not null and clean_source !~ '^[A-Za-z0-9_-]{1,80}$' then
    raise exception 'A notification source id is not valid.';
  end if;
  if clean_link is not null and (
    char_length(clean_link) < 2
    or char_length(clean_link) > 300
    or clean_link !~ '^/[A-Za-z0-9/_?&=.-]+$'
    or clean_link ~ '\.\.'
    or left(clean_link, 2) = '//'
  ) then
    raise exception 'A notification link must be an internal path.';
  end if;
  if clean_key !~ '^[A-Za-z0-9_:.-]{1,200}$' then
    raise exception 'A notification dedupe key is required.';
  end if;

  in_app_allowed := public.notification_channel_allowed(p_recipient, clean_event, 'in_app');
  email_allowed := public.notification_channel_allowed(p_recipient, clean_event, 'email');
  if not in_app_allowed and not email_allowed then
    return false;
  end if;

  insert into public.notifications (
    recipient_user_id,
    actor_user_id,
    event_type,
    project_id,
    source_table,
    source_id,
    title,
    body,
    link_path,
    dedupe_key,
    in_app_visible
  )
  values (
    p_recipient,
    p_actor,
    clean_event,
    p_project_id,
    clean_table,
    clean_source,
    clean_title,
    clean_body,
    clean_link,
    clean_key,
    in_app_allowed
  )
  on conflict (dedupe_key) do nothing
  returning id into inserted_id;

  if inserted_id is not null then
    begin
      if public.enqueue_notification_email(inserted_id) then
        insert into public.notification_email_status (notification_id, enqueue_result)
        values (inserted_id, 'queued')
        on conflict (notification_id) do nothing;
      else
        insert into public.notification_email_status (notification_id, enqueue_result)
        values (inserted_id, 'skipped')
        on conflict (notification_id) do nothing;
      end if;
    exception
      when others then
        begin
          insert into public.notification_email_status (notification_id, enqueue_result)
          values (inserted_id, 'failed')
          on conflict (notification_id) do nothing;
        exception
          when others then
            null;
        end;
        raise warning 'The in-app notification was saved, and the email queue did not accept it. SQLSTATE %', sqlstate;
    end;
  end if;

  return inserted_id is not null;
end;
$$;

create or replace function public.claim_email_outbox_for_domain(p_batch_size integer, p_domain text)
returns table (
  id uuid,
  recipient_email text,
  subject text,
  body text,
  template_key text,
  dedupe_key text,
  attempt_count integer,
  max_attempts integer
)
language plpgsql
security definer
set search_path = public
as $$
declare
  clean_domain text := lower(btrim(coalesce(p_domain, '')));
begin
  if p_batch_size is null or p_batch_size < 1 or p_batch_size > 100 then
    raise exception 'The email batch size must be from 1 to 100.';
  end if;
  if clean_domain !~ '^[a-z0-9.-]{1,80}$' or position('.' in clean_domain) = 0 then
    raise exception 'The isolated email domain is not valid.';
  end if;

  update public.email_outbox as exhausted
  set status = 'failed',
      next_attempt_at = null,
      last_error = coalesce(
        nullif(btrim(exhausted.last_error), ''),
        'The email worker stopped before this attempt finished.'
      )
  where exhausted.id in (
    select queue.id
    from public.email_outbox as queue
    where lower(queue.recipient_email) like '%@' || clean_domain
      and (
        (
          queue.status = 'pending'
          and queue.attempt_count >= queue.max_attempts
        )
        or (
          queue.status = 'processing'
          and queue.attempted_at < now() - interval '15 minutes'
          and queue.attempt_count >= queue.max_attempts
        )
      )
    for update skip locked
  );

  return query
  with picked as (
    select queue.id as picked_id
    from public.email_outbox as queue
    where lower(queue.recipient_email) like '%@' || clean_domain
      and (
        (
          queue.status = 'pending'
          and queue.attempt_count < queue.max_attempts
          and (queue.next_attempt_at is null or queue.next_attempt_at <= now())
        )
        or (
          queue.status = 'processing'
          and queue.attempted_at < now() - interval '15 minutes'
          and queue.attempt_count < queue.max_attempts
        )
      )
    order by queue.created_at, queue.id
    for update skip locked
    limit p_batch_size
  )
  update public.email_outbox as queued
  set status = 'processing',
      attempt_count = queued.attempt_count + 1,
      attempted_at = now(),
      next_attempt_at = null
  from picked
  where queued.id = picked.picked_id
  returning
    queued.id,
    queued.recipient_email,
    queued.subject,
    queued.body,
    queued.template_key,
    queued.dedupe_key,
    queued.attempt_count,
    queued.max_attempts;
end;
$$;

create or replace function public.record_notification_worker_health(
  p_worker_name text,
  p_claimed integer,
  p_sent integer,
  p_failed integer,
  p_error text
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  clean_name text := lower(btrim(coalesce(p_worker_name, '')));
  clean_error text := nullif(left(btrim(translate(coalesce(p_error, ''), E'\r\n\t', '   ')), 200), '');
begin
  if auth.role() is distinct from 'service_role' and current_user is distinct from 'postgres' then
    raise exception 'Worker health can be recorded only by a trusted worker.';
  end if;
  if clean_name !~ '^[a-z][a-z0-9_]{0,40}$' then
    raise exception 'The worker name is not valid.';
  end if;

  insert into public.notification_worker_health (
    worker_name, last_started_at, last_finished_at, last_claimed, last_sent, last_failed, last_error, updated_at
  )
  values (
    clean_name, now(), now(), greatest(coalesce(p_claimed, 0), 0), greatest(coalesce(p_sent, 0), 0), greatest(coalesce(p_failed, 0), 0), clean_error, now()
  )
  on conflict (worker_name) do update
  set last_finished_at = now(),
      last_claimed = excluded.last_claimed,
      last_sent = excluded.last_sent,
      last_failed = excluded.last_failed,
      last_error = excluded.last_error,
      updated_at = now();
  return true;
end;
$$;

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

create or replace function public.admin_email_delivery_overview()
returns table (
  pending_count integer,
  processing_count integer,
  sent_count integer,
  failed_count integer,
  last_attempted_at timestamptz,
  worker_name text,
  worker_finished_at timestamptz,
  worker_claimed integer,
  worker_sent integer,
  worker_failed integer,
  worker_error text
)
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if auth.uid() is null or auth.role() is distinct from 'authenticated' then
    raise exception 'Sign in before reviewing notification delivery.';
  end if;
  if not exists (
    select 1 from public.profiles
    where profiles.id = auth.uid() and profiles.role = 'admin' and profiles.status = 'active'
  ) then
    raise exception 'An active admin is required to review notification delivery.';
  end if;

  return query
  select
    (select count(*)::integer from public.email_outbox where status = 'pending'),
    (select count(*)::integer from public.email_outbox where status = 'processing'),
    (select count(*)::integer from public.email_outbox where status = 'sent'),
    (select count(*)::integer from public.email_outbox where status = 'failed'),
    (select max(attempted_at) from public.email_outbox),
    health.worker_name,
    health.last_finished_at,
    health.last_claimed,
    health.last_sent,
    health.last_failed,
    health.last_error
  from (select 1) as seed
  left join public.notification_worker_health as health
    on health.worker_name = 'email_worker';
end;
$$;

create or replace function public.admin_email_deliveries(
  p_status text default null,
  p_limit integer default 50
)
returns table (
  outbox_id uuid,
  notification_id uuid,
  event_type text,
  status text,
  attempt_count integer,
  max_attempts integer,
  next_attempt_at timestamptz,
  attempted_at timestamptz,
  sent_at timestamptz,
  created_at timestamptz,
  error_category text
)
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  bounded_limit integer := least(greatest(coalesce(p_limit, 50), 1), 50);
  clean_status text := nullif(lower(btrim(coalesce(p_status, ''))), '');
begin
  if auth.uid() is null or auth.role() is distinct from 'authenticated' then
    raise exception 'Sign in before reviewing notification delivery.';
  end if;
  if not exists (
    select 1 from public.profiles
    where profiles.id = auth.uid() and profiles.role = 'admin' and profiles.status = 'active'
  ) then
    raise exception 'An active admin is required to review notification delivery.';
  end if;
  if clean_status is not null and clean_status not in ('pending', 'processing', 'sent', 'failed') then
    raise exception 'The delivery status filter is not valid.';
  end if;

  return query
  select
    queue.id,
    queue.notification_id,
    notice.event_type,
    queue.status,
    queue.attempt_count,
    queue.max_attempts,
    queue.next_attempt_at,
    queue.attempted_at,
    queue.sent_at,
    queue.created_at,
    case queue.last_error
      when 'timeout' then 'timeout'
      when 'network' then 'network'
      when 'invalid_api_key' then 'invalid_api_key'
      when 'provider_rate_limited' then 'provider_rate_limited'
      when 'provider_unavailable' then 'provider_unavailable'
      when 'sender_not_verified' then 'sender_not_verified'
      when 'recipient_restricted' then 'recipient_restricted'
      when 'invalid_request' then 'invalid_request'
      when 'provider_rejected' then 'provider_rejected'
      when 'invalid_queue_row' then 'invalid_request'
      else case when queue.last_error is null then null else 'delivery_failed' end
    end
  from public.email_outbox as queue
  join public.notifications as notice on notice.id = queue.notification_id
  where clean_status is null or queue.status = clean_status
  order by queue.created_at desc, queue.id desc
  limit bounded_limit;
end;
$$;

-- Reminder functions reused from the existing SQL files, without pg_cron.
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
$$;

create or replace function public.invoice_due_reminders()
returns integer
language plpgsql
security definer
set search_path = public
as $$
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

create or replace function public.run_notification_reminders()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  task_count integer := 0;
  invoice_count integer := 0;
  project_count integer := 0;
  meeting_count integer := 0;
begin
  if auth.role() is distinct from 'service_role' and current_user is distinct from 'postgres' then
    raise exception 'Notification reminders can be delivered only by a trusted worker.';
  end if;
  task_count := public.task_deadline_reminders();
  invoice_count := public.invoice_due_reminders();
  project_count := public.project_deadline_reminders();
  meeting_count := public.deliver_meeting_reminders();
  perform public.record_notification_worker_health('reminder_worker', task_count + invoice_count + project_count + meeting_count, task_count + invoice_count + project_count + meeting_count, 0, null);
  return jsonb_build_object(
    'tasks', task_count,
    'invoices', invoice_count,
    'projects', project_count,
    'meetings', meeting_count
  );
end;
$$;

alter function public.notification_event_category(text) owner to postgres;
alter function public.notification_event_mandatory(text) owner to postgres;
alter function public.notification_channel_allowed(uuid, text, text) owner to postgres;
alter function public.notifications_guard_read() owner to postgres;
alter function public.enqueue_notification_email(uuid) owner to postgres;
alter function public.create_notification(uuid, uuid, text, integer, text, text, text, text, text, text) owner to postgres;
alter function public.claim_email_outbox_for_domain(integer, text) owner to postgres;
alter function public.record_notification_worker_health(text, integer, integer, integer, text) owner to postgres;
alter function public.prepare_receipt_email_attachment(uuid, text, text, text) owner to postgres;
alter function public.admin_email_delivery_overview() owner to postgres;
alter function public.admin_email_deliveries(text, integer) owner to postgres;
alter function public.task_deadline_reminders() owner to postgres;
alter function public.invoice_due_reminders() owner to postgres;
alter function public.project_deadline_reminders() owner to postgres;
alter function public.run_notification_reminders() owner to postgres;

revoke all on function public.notification_event_category(text) from public, anon, authenticated;
revoke all on function public.notification_event_mandatory(text) from public, anon, authenticated;
revoke all on function public.notification_channel_allowed(uuid, text, text) from public, anon, authenticated, service_role;
revoke all on function public.enqueue_notification_email(uuid) from public, anon, authenticated, service_role;
revoke all on function public.create_notification(uuid, uuid, text, integer, text, text, text, text, text, text) from public, anon, authenticated, service_role;
grant execute on function public.create_notification(uuid, uuid, text, integer, text, text, text, text, text, text) to postgres;
grant execute on function public.enqueue_notification_email(uuid) to postgres;

revoke all on function public.claim_email_outbox_for_domain(integer, text) from public, anon, authenticated;
grant execute on function public.claim_email_outbox_for_domain(integer, text) to postgres, service_role;

revoke all on function public.record_notification_worker_health(text, integer, integer, integer, text) from public, anon, authenticated;
grant execute on function public.record_notification_worker_health(text, integer, integer, integer, text) to postgres, service_role;

revoke all on function public.prepare_receipt_email_attachment(uuid, text, text, text) from public, anon, authenticated;
grant execute on function public.prepare_receipt_email_attachment(uuid, text, text, text) to postgres, service_role;

revoke all on function public.admin_email_delivery_overview() from public, anon, service_role;
grant execute on function public.admin_email_delivery_overview() to postgres, authenticated;
revoke all on function public.admin_email_deliveries(text, integer) from public, anon, service_role;
grant execute on function public.admin_email_deliveries(text, integer) to postgres, authenticated;

revoke all on function public.task_deadline_reminders() from public, anon, authenticated;
grant execute on function public.task_deadline_reminders() to postgres, service_role;
revoke all on function public.invoice_due_reminders() from public, anon, authenticated;
grant execute on function public.invoice_due_reminders() to postgres, service_role;
revoke all on function public.project_deadline_reminders() from public, anon, authenticated;
grant execute on function public.project_deadline_reminders() to postgres, service_role;
revoke all on function public.run_notification_reminders() from public, anon, authenticated;
grant execute on function public.run_notification_reminders() to postgres, service_role;

grant select (in_app_visible) on public.notifications to authenticated;

commit;
