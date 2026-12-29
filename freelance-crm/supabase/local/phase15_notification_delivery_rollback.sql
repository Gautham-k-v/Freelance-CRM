-- Rollback Phase 15 notification delivery additions.
-- Restores the accepted Phase 14 notification read policies.
-- Does not delete original notifications or original outbox rows.
-- Does not drop meeting reminder delivery.

begin;

do $preflight$
begin
  if current_user is distinct from 'postgres' then
    raise exception 'Roll back Phase 15 notification delivery as postgres.';
  end if;
end
$preflight$;

drop function if exists public.run_notification_reminders();
drop function if exists public.task_deadline_reminders();
drop function if exists public.invoice_due_reminders();
drop function if exists public.project_deadline_reminders();
drop function if exists public.admin_email_deliveries(text, integer);
drop function if exists public.admin_email_delivery_overview();
drop function if exists public.prepare_receipt_email_attachment(uuid, text, text, text);
drop function if exists public.record_notification_worker_health(text, integer, integer, integer, text);
drop function if exists public.claim_email_outbox_for_domain(integer, text);
drop function if exists public.notification_channel_allowed(uuid, text, text);
drop function if exists public.notification_event_mandatory(text);
drop function if exists public.notification_event_category(text);

drop table if exists public.notification_receipt_links;
drop table if exists public.email_outbox_attachments;
drop table if exists public.notification_worker_health;
drop table if exists public.notification_event_catalog;
drop table if exists public.notification_preferences;

drop policy if exists notifications_select on public.notifications;
create policy notifications_select on public.notifications
  for select to authenticated
  using (
    recipient_user_id = auth.uid()
    and (
      (
        public.app_role() in ('admin', 'client', 'developer')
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
        public.app_role() in ('admin', 'client', 'developer')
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
        public.app_role() in ('admin', 'client', 'developer')
        and public.profile_status() = 'active'
      )
      or event_type in ('account.approved', 'account.rejected')
    )
  );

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

create or replace function public.enqueue_notification_email(p_notification_id uuid)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  recipient_id uuid;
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
    btrim(notifications.title),
    coalesce(nullif(btrim(notifications.body), ''), btrim(notifications.title)),
    notifications.event_type,
    notifications.dedupe_key
    into recipient_id, message_subject, message_body, message_template, message_key
  from public.notifications
  where notifications.id = p_notification_id;

  if recipient_id is null or message_subject is null or message_template is null or message_key is null then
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
    or position('@' in destination) < 2
    or position('@' in destination) >= char_length(destination)
    or char_length(message_subject) < 1
    or char_length(message_subject) > 160
    or message_body is null
    or char_length(message_body) < 1
    or char_length(message_body) > 2000
  then
    return false;
  end if;

  insert into public.email_outbox (
    notification_id, recipient_user_id, recipient_email, subject, body, template_key, dedupe_key
  )
  values (
    p_notification_id, recipient_id, destination, message_subject, message_body, message_template, message_key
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

  insert into public.notifications (
    recipient_user_id, actor_user_id, event_type, project_id, source_table, source_id, title, body, link_path, dedupe_key
  )
  values (
    p_recipient, p_actor, clean_event, p_project_id, clean_table, clean_source, clean_title, clean_body, clean_link, clean_key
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

alter function public.enqueue_notification_email(uuid) owner to postgres;
alter function public.create_notification(uuid, uuid, text, integer, text, text, text, text, text, text) owner to postgres;
revoke all on function public.enqueue_notification_email(uuid) from public, anon, authenticated, service_role;
revoke all on function public.create_notification(uuid, uuid, text, integer, text, text, text, text, text, text) from public, anon, authenticated, service_role;
grant execute on function public.create_notification(uuid, uuid, text, integer, text, text, text, text, text, text) to postgres;
grant execute on function public.enqueue_notification_email(uuid) to postgres;

alter table public.notifications drop column if exists in_app_visible;

alter function public.notifications_guard_read() owner to postgres;

commit;
