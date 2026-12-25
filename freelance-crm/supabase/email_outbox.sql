-- Email queue for CRM notifications.
-- Run this entire file once in the Supabase SQL Editor after supabase/notifications_system.sql.
-- It creates public.email_outbox and replaces only the body of public.create_notification(uuid, uuid, text, integer, text, text, text, text, text, text).
-- Replacing that function keeps its existing owner and execute privileges.
-- It does not send email, create an Edge Function, or change task, invoice, or payment triggers.
-- It does not disable Row Level Security or grant anonymous or frontend access to the queue.
-- A failed email enqueue does not roll back the in-app notification.

begin;

do $$
declare
  missing text;
begin
  if to_regclass('public.notifications') is null
    or to_regclass('public.profiles') is null
    or to_regclass('auth.users') is null
  then
    raise exception 'public.notifications, public.profiles, and auth.users must already exist. This file does not create them.';
  end if;

  if to_regprocedure('public.create_notification(uuid,uuid,text,integer,text,text,text,text,text,text)') is null then
    raise exception 'public.create_notification(uuid, uuid, text, integer, text, text, text, text, text, text) was not found. Run supabase/notifications_system.sql first.';
  end if;

  if not exists (
    select 1
    from pg_proc function_row
    join pg_namespace function_namespace on function_namespace.oid = function_row.pronamespace
    where function_namespace.nspname = 'public'
      and function_row.proname = 'create_notification'
      and function_row.prosecdef
  ) then
    raise exception 'public.create_notification() is not security definer. This file does not replace it.';
  end if;

  if to_regclass('public.email_outbox') is not null then
    raise exception 'public.email_outbox already exists. This file is meant to run once and did not change anything.';
  end if;

  if to_regprocedure('public.enqueue_notification_email(uuid)') is not null
    or to_regprocedure('public.claim_email_outbox(integer)') is not null
    or to_regprocedure('public.complete_email_outbox(uuid,text,text)') is not null
    or to_regprocedure('public.complete_email_outbox(uuid,integer,text,text)') is not null
  then
    raise exception 'An email queue function already exists. This file does not replace it.';
  end if;

  if not exists (
    select 1
    from information_schema.columns
    where table_schema = 'auth'
      and table_name = 'users'
      and column_name = 'email'
      and udt_name in ('text', 'varchar')
  ) then
    raise exception 'auth.users.email was not found as text or varchar. This file did not create the email queue.';
  end if;

  create temporary table email_outbox_notification_acl (
    proacl aclitem[],
    proowner oid
  ) on commit drop;

  insert into email_outbox_notification_acl (proacl, proowner)
  select function_row.proacl, function_row.proowner
  from pg_proc function_row
  where function_row.oid = to_regprocedure(
    'public.create_notification(uuid,uuid,text,integer,text,text,text,text,text,text)'
  );

  with needed(table_schema, table_name, column_name, udt_name) as (
    values
      ('public', 'notifications', 'id', 'uuid'),
      ('public', 'notifications', 'recipient_user_id', 'uuid'),
      ('public', 'notifications', 'title', 'text'),
      ('public', 'notifications', 'body', 'text'),
      ('public', 'notifications', 'event_type', 'text'),
      ('public', 'notifications', 'dedupe_key', 'text'),
      ('public', 'profiles', 'id', 'uuid'),
      ('public', 'profiles', 'email', 'text'),
      ('auth', 'users', 'id', 'uuid')
  )
  select needed.table_schema || '.' || needed.table_name || '.' || needed.column_name
    into missing
  from needed
  where not exists (
    select 1
    from information_schema.columns
    where table_schema = needed.table_schema
      and table_name = needed.table_name
      and column_name = needed.column_name
      and udt_name = needed.udt_name
  )
  limit 1;

  if missing is not null then
    raise exception '%. This file did not create the email queue.', missing;
  end if;
end $$;

create table public.email_outbox (
  id uuid primary key default gen_random_uuid(),
  notification_id uuid not null,
  recipient_user_id uuid not null,
  recipient_email text not null,
  subject text not null,
  body text not null,
  template_key text not null,
  dedupe_key text not null,
  status text not null default 'pending',
  attempt_count integer not null default 0,
  max_attempts integer not null default 5,
  last_error text,
  created_at timestamptz not null default now(),
  attempted_at timestamptz,
  sent_at timestamptz,
  constraint email_outbox_notification_id_fkey
    foreign key (notification_id) references public.notifications (id) on delete restrict,
  constraint email_outbox_recipient_user_id_fkey
    foreign key (recipient_user_id) references auth.users (id) on delete restrict,
  constraint email_outbox_notification_id_key unique (notification_id),
  constraint email_outbox_dedupe_key_key unique (dedupe_key),
  constraint email_outbox_recipient_email_check check (
    char_length(recipient_email) between 3 and 320
    and position('@' in recipient_email) > 1
    and position('@' in recipient_email) < char_length(recipient_email)
    and recipient_email !~ '[[:space:]]'
  ),
  constraint email_outbox_subject_check check (char_length(subject) between 1 and 160),
  constraint email_outbox_body_check check (char_length(body) between 1 and 2000),
  constraint email_outbox_template_key_check check (template_key ~ '^[a-z][a-z0-9_.]{0,63}$'),
  constraint email_outbox_dedupe_key_check check (dedupe_key ~ '^[A-Za-z0-9_:.-]{1,200}$'),
  constraint email_outbox_status_check check (status in ('pending', 'processing', 'sent', 'failed')),
  constraint email_outbox_attempt_count_check check (
    attempt_count >= 0
    and attempt_count <= max_attempts
  ),
  constraint email_outbox_max_attempts_check check (max_attempts between 1 and 10),
  constraint email_outbox_last_error_check check (
    last_error is null or char_length(last_error) between 1 and 500
  ),
  constraint email_outbox_sent_at_check check (
    (status = 'sent' and sent_at is not null)
    or (status in ('pending', 'processing', 'failed') and sent_at is null)
  )
);

create index email_outbox_status_created_at_idx
  on public.email_outbox (status, created_at);

comment on table public.email_outbox is
  'Outbound email queued from a newly inserted notification. Signed-in users cannot read or change this table. This file does not send the email.';

comment on column public.email_outbox.notification_id is
  'The in-app notification that produced this email. A repeated notification key does not create another row.';

comment on column public.email_outbox.recipient_email is
  'The profile email copied when the row is queued, or the auth user email when the profile email is empty.';

comment on column public.email_outbox.dedupe_key is
  'The same unique key stored on the notification. The sender can pass it to the email provider as an idempotency key.';

alter table public.email_outbox enable row level security;

revoke all on public.email_outbox from anon, public, authenticated, service_role;

-- Copies one new notification into the queue. A missing or unusable email returns false and does not raise.
-- An empty profile email falls through to auth.users. A profile email that fails the check does not.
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

-- The validation, role check, columns, and dedupe conflict behavior match the existing function.
-- Email enqueue runs only after this insert returns a new id, and its failure stays inside this function.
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

  if inserted_id is not null then
    begin
      perform public.enqueue_notification_email(inserted_id);
    exception
      when others then
        raise warning 'The in-app notification was saved, and the email queue did not accept it. SQLSTATE %', sqlstate;
    end;
  end if;

  return inserted_id is not null;
end;
$$;

-- Claims a bounded batch for the trusted sender. Stuck processing rows are recovered here.
create or replace function public.claim_email_outbox(p_batch_size integer)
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
begin
  if p_batch_size is null or p_batch_size < 1 or p_batch_size > 100 then
    raise exception 'The email batch size must be from 1 to 100.';
  end if;

  update public.email_outbox as exhausted
  set status = 'failed',
      last_error = coalesce(
        nullif(btrim(exhausted.last_error), ''),
        'The email worker stopped before this attempt finished.'
      )
  where exhausted.id in (
    select queue.id
    from public.email_outbox as queue
    where (
        queue.status = 'pending'
        and queue.attempt_count >= queue.max_attempts
      )
      or (
        queue.status = 'processing'
        and queue.attempted_at < now() - interval '15 minutes'
        and queue.attempt_count >= queue.max_attempts
      )
    for update skip locked
  );

  return query
  with picked as (
    select queue.id as picked_id
    from public.email_outbox as queue
    where (
        queue.status = 'pending'
        and queue.attempt_count < queue.max_attempts
      )
      or (
        queue.status = 'processing'
        and queue.attempted_at < now() - interval '15 minutes'
        and queue.attempt_count < queue.max_attempts
      )
    order by queue.created_at, queue.id
    for update skip locked
    limit p_batch_size
  )
  update public.email_outbox as queued
  set status = 'processing',
      attempt_count = queued.attempt_count + 1,
      attempted_at = now()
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

-- Records the trusted sender result for the attempt it claimed.
-- A stale worker whose attempt was reclaimed cannot change the row.
create or replace function public.complete_email_outbox(
  p_id uuid,
  p_attempt_count integer,
  p_outcome text,
  p_error text
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  current_attempts integer;
  current_max integer;
  clean_error text;
  updated_id uuid;
begin
  if p_id is null then
    raise exception 'An email queue record is required.';
  end if;
  if p_attempt_count is null or p_attempt_count < 1 then
    raise exception 'The email attempt is required.';
  end if;
  if p_outcome is null or p_outcome not in ('sent', 'failed') then
    raise exception 'The email result must be sent or failed.';
  end if;

  select queue.attempt_count, queue.max_attempts
    into current_attempts, current_max
  from public.email_outbox as queue
  where queue.id = p_id
    and queue.status = 'processing'
    and queue.attempt_count = p_attempt_count
  for update;

  if current_attempts is null then
    return false;
  end if;

  if p_outcome = 'sent' then
    update public.email_outbox as queued
    set status = 'sent',
        sent_at = now(),
        last_error = null
    where queued.id = p_id
      and queued.status = 'processing'
      and queued.attempt_count = p_attempt_count
    returning queued.id into updated_id;
    return updated_id is not null;
  end if;

  clean_error := left(btrim(translate(coalesce(p_error, ''), E'\r\n\t', '   ')), 500);
  if clean_error = '' then
    clean_error := 'The email could not be sent.';
  end if;

  update public.email_outbox as queued
  set status = case
        when current_attempts >= current_max then 'failed'
        else 'pending'
      end,
      last_error = clean_error
  where queued.id = p_id
    and queued.status = 'processing'
    and queued.attempt_count = p_attempt_count
  returning queued.id into updated_id;

  return updated_id is not null;
end;
$$;

revoke all on function public.enqueue_notification_email(uuid)
  from public, anon, authenticated, service_role;
revoke all on function public.claim_email_outbox(integer)
  from public, anon, authenticated, service_role;
revoke all on function public.complete_email_outbox(uuid, integer, text, text)
  from public, anon, authenticated, service_role;

-- REVOKE from public removes the only default execute path. The owner of
-- create_notification needs an explicit grant to call this as security definer.
do $$
declare
  notification_owner name;
begin
  select pg_get_userbyid(saved.proowner)
    into notification_owner
  from email_outbox_notification_acl saved;

  if notification_owner is null
    or notification_owner in ('anon', 'authenticated', 'service_role')
  then
    raise exception 'create_notification has no trusted owner for enqueue execution. The transaction was rolled back.';
  end if;

  execute format(
    'grant execute on function public.enqueue_notification_email(uuid) to %I',
    notification_owner
  );
end $$;

-- create_notification is omitted here. CREATE OR REPLACE keeps the ACL saved above.
grant execute on function public.claim_email_outbox(integer) to service_role;
grant execute on function public.complete_email_outbox(uuid, integer, text, text) to service_role;

do $$
declare
  queue_function text;
begin
  if has_table_privilege('anon', 'public.email_outbox', 'SELECT')
    or has_table_privilege('anon', 'public.email_outbox', 'INSERT')
    or has_table_privilege('anon', 'public.email_outbox', 'UPDATE')
    or has_table_privilege('anon', 'public.email_outbox', 'DELETE')
    or has_table_privilege('authenticated', 'public.email_outbox', 'SELECT')
    or has_table_privilege('authenticated', 'public.email_outbox', 'INSERT')
    or has_table_privilege('authenticated', 'public.email_outbox', 'UPDATE')
    or has_table_privilege('authenticated', 'public.email_outbox', 'DELETE')
    or has_table_privilege('service_role', 'public.email_outbox', 'SELECT')
    or has_table_privilege('service_role', 'public.email_outbox', 'INSERT')
    or has_table_privilege('service_role', 'public.email_outbox', 'UPDATE')
    or has_table_privilege('service_role', 'public.email_outbox', 'DELETE')
  then
    raise exception 'email_outbox grants allow direct table access. The transaction was rolled back.';
  end if;

  if not exists (
    select 1
    from pg_class queue_table
    join pg_namespace queue_namespace on queue_namespace.oid = queue_table.relnamespace
    where queue_namespace.nspname = 'public'
      and queue_table.relname = 'email_outbox'
      and queue_table.relrowsecurity
  ) then
    raise exception 'email_outbox row level security is not enabled. The transaction was rolled back.';
  end if;

  if exists (
    select 1
    from pg_policies
    where schemaname = 'public'
      and tablename = 'email_outbox'
  ) then
    raise exception 'email_outbox must not have a user policy. The transaction was rolled back.';
  end if;

  foreach queue_function in array array[
    'public.enqueue_notification_email(uuid)',
    'public.create_notification(uuid,uuid,text,integer,text,text,text,text,text,text)',
    'public.claim_email_outbox(integer)',
    'public.complete_email_outbox(uuid,integer,text,text)'
  ]
  loop
    if has_function_privilege('public', queue_function, 'execute')
      or has_function_privilege('anon', queue_function, 'execute')
      or has_function_privilege('authenticated', queue_function, 'execute')
    then
      raise exception '% is executable by a frontend role. The transaction was rolled back.', queue_function;
    end if;

    if not exists (
      select 1
      from pg_proc function_row
      join pg_namespace function_namespace on function_namespace.oid = function_row.pronamespace
      where function_namespace.nspname = 'public'
        and function_row.oid = queue_function::regprocedure
        and function_row.prosecdef
        and exists (
          select 1
          from unnest(coalesce(function_row.proconfig, array[]::text[])) as setting
          where setting = 'search_path=public'
        )
    ) then
      raise exception '% is missing security definer or search_path=public. The transaction was rolled back.', queue_function;
    end if;
  end loop;

  if not exists (
    select 1
    from email_outbox_notification_acl saved
    join pg_proc function_row
      on function_row.oid = to_regprocedure(
        'public.create_notification(uuid,uuid,text,integer,text,text,text,text,text,text)'
      )
    where function_row.proacl is not distinct from saved.proacl
      and function_row.proowner is not distinct from saved.proowner
  ) then
    raise exception 'create_notification ownership or execute privileges changed. The transaction was rolled back.';
  end if;

  if not exists (
    select 1
    from email_outbox_notification_acl saved
    where has_function_privilege(
      saved.proowner,
      'public.enqueue_notification_email(uuid)',
      'execute'
    )
  ) then
    raise exception 'The create_notification owner cannot execute enqueue_notification_email. The transaction was rolled back.';
  end if;

  if has_function_privilege('service_role', 'public.enqueue_notification_email(uuid)', 'execute')
    or has_function_privilege(
      'service_role',
      'public.create_notification(uuid,uuid,text,integer,text,text,text,text,text,text)',
      'execute'
    )
  then
    raise exception 'service_role can execute an email function it does not need. The transaction was rolled back.';
  end if;

  if not has_function_privilege('service_role', 'public.claim_email_outbox(integer)', 'execute')
    or not has_function_privilege(
      'service_role',
      'public.complete_email_outbox(uuid,integer,text,text)',
      'execute'
    )
  then
    raise exception 'service_role cannot claim or complete the email queue. The transaction was rolled back.';
  end if;

  if not exists (
    select 1
    from pg_index index_row
    join pg_class index_class on index_class.oid = index_row.indexrelid
    join pg_namespace index_namespace on index_namespace.oid = index_class.relnamespace
    where index_namespace.nspname = 'public'
      and index_class.relname = 'email_outbox_status_created_at_idx'
      and index_row.indrelid = 'public.email_outbox'::regclass
      and index_row.indisvalid
      and index_row.indisready
      and index_row.indnkeyatts = 2
  ) then
    raise exception 'email_outbox is missing the status and created_at index. The transaction was rolled back.';
  end if;
end $$;

commit;
