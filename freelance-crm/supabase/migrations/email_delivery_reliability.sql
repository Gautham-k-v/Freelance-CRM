-- SEC-08 email delivery reliability.
-- Run this after supabase/email_outbox.sql and supabase/project_activity_email.sql.
-- It adds retry timing, an active-admin requeue, and server-side rate limits.
-- It does not send email, change notification text, or grant the outbox to the browser.
-- Do not run it against production from this change.

begin;

do $preflight$
begin
  if to_regclass('public.email_outbox') is null
    or to_regclass('public.profiles') is null
    or to_regclass('public.project_updates') is null
    or to_regclass('storage.objects') is null
  then
    raise exception 'email_outbox, profiles, project_updates, or storage.objects was not found.';
  end if;

  if to_regprocedure('public.claim_email_outbox(integer)') is null
    or to_regprocedure('public.complete_email_outbox(uuid,integer,text,text)') is null
    or to_regprocedure('auth.uid()') is null
    or to_regprocedure('auth.role()') is null
  then
    raise exception 'claim_email_outbox, complete_email_outbox, auth.uid(), or auth.role() was not found.';
  end if;
end
$preflight$;

alter table public.email_outbox
  add column if not exists next_attempt_at timestamptz;

comment on column public.email_outbox.next_attempt_at is
  'The earliest time a failed attempt may be claimed again. Null means a pending row can be claimed immediately.';

create table if not exists public.rate_limit_counters (
  bucket text not null,
  actor_id uuid not null,
  window_started_at timestamptz not null,
  request_count integer not null,
  primary key (bucket, actor_id),
  constraint rate_limit_counters_bucket_check check (bucket ~ '^[a-z_]{1,40}$'),
  constraint rate_limit_counters_count_check check (request_count > 0)
);

alter table public.rate_limit_counters enable row level security;
revoke all on public.rate_limit_counters from anon, public, authenticated, service_role;

-- Ten invitations an hour is enough for a small team and stops an admin session from mailing a long list.
-- Twenty project updates and thirty file uploads an hour cover a working session without an open loop.
create or replace function public.consume_rate_limit(
  p_bucket text,
  p_actor uuid,
  p_limit integer,
  p_window_seconds integer
)
returns boolean
language plpgsql
security definer
set search_path = public
as $function$
declare
  actor uuid;
  started_at timestamptz;
  seen_count integer;
begin
  if auth.role() = 'service_role' then
    actor := p_actor;
  elsif auth.role() = 'authenticated' and auth.uid() is not null then
    actor := auth.uid();
  else
    raise exception 'Sign in before continuing.';
  end if;

  if actor is null
    or p_bucket is null
    or p_bucket !~ '^[a-z_]{1,40}$'
    or p_limit is null
    or p_limit < 1
    or p_limit > 100
    or p_window_seconds is null
    or p_window_seconds < 60
    or p_window_seconds > 86400
  then
    raise exception 'The rate limit request is not valid.';
  end if;

  perform pg_advisory_xact_lock(hashtext(p_bucket), hashtext(actor::text));

  select counters.window_started_at, counters.request_count
    into started_at, seen_count
  from public.rate_limit_counters as counters
  where counters.bucket = p_bucket
    and counters.actor_id = actor
  for update;

  if started_at is null then
    insert into public.rate_limit_counters (bucket, actor_id, window_started_at, request_count)
    values (p_bucket, actor, now(), 1);
    return true;
  end if;

  if started_at <= now() - make_interval(secs => p_window_seconds) then
    update public.rate_limit_counters
    set window_started_at = now(),
        request_count = 1
    where bucket = p_bucket
      and actor_id = actor;
    return true;
  end if;

  if seen_count >= p_limit then
    return false;
  end if;

  update public.rate_limit_counters
  set request_count = request_count + 1
  where bucket = p_bucket
    and actor_id = actor;
  return true;
end;
$function$;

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
as $function$
begin
  if p_batch_size is null or p_batch_size < 1 or p_batch_size > 100 then
    raise exception 'The email batch size must be from 1 to 100.';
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
        and (queue.next_attempt_at is null or queue.next_attempt_at <= now())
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
$function$;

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
as $function$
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
        last_error = null,
        next_attempt_at = null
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
      last_error = clean_error,
      next_attempt_at = case
        when current_attempts >= current_max then null
        when current_attempts = 1 then now() + interval '5 minutes'
        when current_attempts = 2 then now() + interval '15 minutes'
        when current_attempts = 3 then now() + interval '30 minutes'
        else now() + interval '60 minutes'
      end
  where queued.id = p_id
    and queued.status = 'processing'
    and queued.attempt_count = p_attempt_count
  returning queued.id into updated_id;

  return updated_id is not null;
end;
$function$;

create or replace function public.admin_failed_emails()
returns table (
  id uuid,
  subject text,
  last_error text,
  attempt_count integer,
  created_at timestamptz
)
language plpgsql
stable
security definer
set search_path = public
as $function$
begin
  if auth.uid() is null or auth.role() is distinct from 'authenticated' then
    raise exception 'Sign in before reviewing failed emails.';
  end if;

  if not exists (
    select 1
    from public.profiles
    where profiles.id = auth.uid()
      and profiles.role = 'admin'
      and profiles.status = 'active'
  ) then
    raise exception 'An active admin is required to review failed emails.';
  end if;

  return query
  select
    queue.id,
    queue.subject,
    queue.last_error,
    queue.attempt_count,
    queue.created_at
  from public.email_outbox as queue
  where queue.status = 'failed'
  order by queue.created_at desc, queue.id desc
  limit 50;
end;
$function$;

create or replace function public.requeue_failed_email(p_id uuid)
returns boolean
language plpgsql
security definer
set search_path = public
as $function$
declare
  updated_id uuid;
begin
  if auth.uid() is null or auth.role() is distinct from 'authenticated' then
    raise exception 'Sign in before retrying a failed email.';
  end if;
  if p_id is null then
    raise exception 'A failed email is required.';
  end if;

  if not exists (
    select 1
    from public.profiles
    where profiles.id = auth.uid()
      and profiles.role = 'admin'
      and profiles.status = 'active'
  ) then
    raise exception 'An active admin is required to retry a failed email.';
  end if;

  update public.email_outbox as queue
  set status = 'pending',
      attempt_count = 0,
      last_error = null,
      sent_at = null,
      next_attempt_at = now(),
      attempted_at = null
  where queue.id = p_id
    and queue.status = 'failed'
  returning queue.id into updated_id;

  return updated_id is not null;
end;
$function$;

create or replace function public.project_updates_limit_inserts()
returns trigger
language plpgsql
security definer
set search_path = public
as $function$
begin
  if auth.uid() is null then
    return new;
  end if;
  if not public.consume_rate_limit('project_updates', auth.uid(), 20, 3600) then
    raise exception 'Too many project updates were posted. Try again later.';
  end if;
  return new;
end;
$function$;

create or replace function public.project_files_limit_uploads()
returns trigger
language plpgsql
security definer
set search_path = public
as $function$
begin
  if new.bucket_id is distinct from 'project-files' or auth.uid() is null then
    return new;
  end if;
  if not public.consume_rate_limit('project_file_uploads', auth.uid(), 30, 3600) then
    raise exception 'Too many files were uploaded. Try again later.';
  end if;
  return new;
end;
$function$;

drop trigger if exists project_updates_limit_inserts on public.project_updates;
create trigger project_updates_limit_inserts
  before insert on public.project_updates
  for each row
  execute function public.project_updates_limit_inserts();

drop trigger if exists project_files_limit_uploads on storage.objects;
create trigger project_files_limit_uploads
  before insert on storage.objects
  for each row
  execute function public.project_files_limit_uploads();

alter function public.consume_rate_limit(text, uuid, integer, integer) owner to postgres;
alter function public.claim_email_outbox(integer) owner to postgres;
alter function public.complete_email_outbox(uuid, integer, text, text) owner to postgres;
alter function public.admin_failed_emails() owner to postgres;
alter function public.requeue_failed_email(uuid) owner to postgres;
alter function public.project_updates_limit_inserts() owner to postgres;
alter function public.project_files_limit_uploads() owner to postgres;

revoke all on function public.consume_rate_limit(text, uuid, integer, integer) from public, anon, authenticated;
grant execute on function public.consume_rate_limit(text, uuid, integer, integer) to postgres, service_role;

revoke all on function public.claim_email_outbox(integer) from public, anon, authenticated;
grant execute on function public.claim_email_outbox(integer) to postgres, service_role;

revoke all on function public.complete_email_outbox(uuid, integer, text, text) from public, anon, authenticated;
grant execute on function public.complete_email_outbox(uuid, integer, text, text) to postgres, service_role;

revoke all on function public.admin_failed_emails() from public, anon, service_role;
grant execute on function public.admin_failed_emails() to postgres, authenticated;

revoke all on function public.requeue_failed_email(uuid) from public, anon, service_role;
grant execute on function public.requeue_failed_email(uuid) to postgres, authenticated;

revoke all on function public.project_updates_limit_inserts() from public, anon, authenticated, service_role;
revoke all on function public.project_files_limit_uploads() from public, anon, authenticated, service_role;
grant execute on function public.project_updates_limit_inserts() to postgres;
grant execute on function public.project_files_limit_uploads() to postgres;

commit;
