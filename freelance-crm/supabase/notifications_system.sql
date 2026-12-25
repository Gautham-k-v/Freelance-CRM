-- CRM activity notifications.
-- Run this file once in the Supabase SQL Editor after the profile and project scripts.
-- The opening check refuses this file after the email outbox or delivery-status table exists.
-- It does not change invoice status, payment status, or project progress.
-- It does not disable Row Level Security or grant anonymous access.
-- Authenticated users cannot insert or delete rows. Future database triggers insert through create_notification.

begin;

do $legacy_guard$
begin
  if to_regclass('public.email_outbox') is not null
    or to_regclass('public.notification_email_status') is not null
    or to_regprocedure('public.enqueue_notification_email(uuid)') is not null
  then
    raise exception 'Email delivery is already installed. supabase/notifications_system.sql was not applied.';
  end if;
end
$legacy_guard$;

do $$
declare
  project_id_type text;
begin
  if to_regclass('public.profiles') is null
    or to_regclass('public.projects') is null
    or to_regprocedure('public.app_role()') is null
    or to_regprocedure('public.profile_status()') is null
  then
    raise exception 'Notifications need the existing profiles, projects, app_role(), and profile_status(). This file does not create them.';
  end if;

  select format_type(a.atttypid, a.atttypmod)
    into project_id_type
  from pg_attribute a
  where a.attrelid = 'public.projects'::regclass
    and a.attname = 'id'
    and a.attnum > 0
    and not a.attisdropped;

  if project_id_type is distinct from 'integer' then
    raise exception 'public.projects.id is %, not integer. Notification project links were not created.', coalesce(project_id_type, 'missing');
  end if;
end $$;

create table if not exists public.notifications (
  id uuid primary key default gen_random_uuid(),
  recipient_user_id uuid not null,
  actor_user_id uuid,
  event_type text not null,
  project_id integer,
  source_table text,
  source_id text,
  title text not null,
  body text,
  link_path text,
  dedupe_key text not null,
  read_at timestamptz,
  created_at timestamptz not null default timezone('utc', now()),
  constraint notifications_dedupe_key_key unique (dedupe_key),
  constraint notifications_event_type_check check (event_type ~ '^[a-z][a-z0-9_.]{0,63}$'),
  constraint notifications_title_check check (char_length(btrim(title)) between 1 and 160),
  constraint notifications_body_check check (body is null or char_length(body) <= 2000),
  constraint notifications_source_table_check check (source_table is null or source_table ~ '^[a-z_][a-z0-9_]{0,62}$'),
  constraint notifications_source_id_check check (source_id is null or source_id ~ '^[A-Za-z0-9_-]{1,80}$'),
  constraint notifications_link_path_check check (
    link_path is null
    or (
      char_length(link_path) between 2 and 300
      and link_path ~ '^/[A-Za-z0-9/_?&=.-]+$'
      and link_path !~ '\.\.'
      and left(link_path, 2) <> '//'
    )
  ),
  constraint notifications_dedupe_key_check check (dedupe_key ~ '^[A-Za-z0-9_:.-]{1,200}$')
);

do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'notifications_recipient_user_id_fkey') then
    alter table public.notifications
      add constraint notifications_recipient_user_id_fkey
      foreign key (recipient_user_id) references auth.users (id) on delete restrict;
  end if;

  if not exists (select 1 from pg_constraint where conname = 'notifications_actor_user_id_fkey') then
    alter table public.notifications
      add constraint notifications_actor_user_id_fkey
      foreign key (actor_user_id) references auth.users (id) on delete set null;
  end if;

  if not exists (select 1 from pg_constraint where conname = 'notifications_project_id_fkey') then
    alter table public.notifications
      add constraint notifications_project_id_fkey
      foreign key (project_id) references public.projects (id) on delete set null;
  end if;
end $$;

create index if not exists notifications_recipient_idx
  on public.notifications (recipient_user_id);

create index if not exists notifications_recipient_read_idx
  on public.notifications (recipient_user_id, read_at);

create index if not exists notifications_recipient_created_idx
  on public.notifications (recipient_user_id, created_at desc);

comment on table public.notifications is
  'CRM activity alerts. Project-message unread state stays in project_messages and project_message_reads.';

comment on column public.notifications.dedupe_key is
  'Unique for the whole table. A key shared by two recipients must include the recipient id.';

alter table public.notifications enable row level security;

revoke all on public.notifications from anon, public, authenticated, service_role;
grant select on public.notifications to authenticated;
grant update (read_at) on public.notifications to authenticated;

-- Employers are excluded. Inactive clients and developers cannot read alerts.
drop policy if exists notifications_select on public.notifications;
create policy notifications_select on public.notifications
  for select to authenticated
  using (
    recipient_user_id = auth.uid()
    and public.app_role() in ('admin', 'client', 'developer')
    and (
      public.app_role() = 'admin'
      or public.profile_status() = 'active'
    )
  );

-- The column grant already blocks every field except read_at.
-- The policy also limits the row to an unread alert owned by the signed-in user.
drop policy if exists notifications_mark_read on public.notifications;
create policy notifications_mark_read on public.notifications
  for update to authenticated
  using (
    recipient_user_id = auth.uid()
    and read_at is null
    and public.app_role() in ('admin', 'client', 'developer')
    and (
      public.app_role() = 'admin'
      or public.profile_status() = 'active'
    )
  )
  with check (
    recipient_user_id = auth.uid()
    and read_at is not null
    and public.app_role() in ('admin', 'client', 'developer')
    and (
      public.app_role() = 'admin'
      or public.profile_status() = 'active'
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

revoke all on function public.notifications_guard_read()
from public, anon, authenticated, service_role;

drop trigger if exists notifications_guard_read on public.notifications;
create trigger notifications_guard_read
  before update on public.notifications
  for each row execute function public.notifications_guard_read();

-- Future event triggers call this. The frontend role cannot.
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
  if recipient_role is null or recipient_role not in ('admin', 'client', 'developer') then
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
    recipient_user_id,
    actor_user_id,
    event_type,
    project_id,
    source_table,
    source_id,
    title,
    body,
    link_path,
    dedupe_key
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
    clean_key
  )
  on conflict (dedupe_key) do nothing
  returning id into inserted_id;

  return inserted_id is not null;
end;
$$;

revoke all on function public.create_notification(uuid, uuid, text, integer, text, text, text, text, text, text)
  from public, anon, authenticated, service_role;

commit;
