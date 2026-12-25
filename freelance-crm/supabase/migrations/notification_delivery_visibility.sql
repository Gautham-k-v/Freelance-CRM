-- Notification email delivery visibility.
-- Run this after supabase/project_activity_email.sql and
-- supabase/migrations/email_delivery_reliability.sql.
--
-- create_notification() still saves the in-app notification when enqueue fails.
-- The exception is still caught here. Project, invoice, and file triggers are
-- not changed.
--
-- notifications_guard_read() rejects every notification update except the read
-- time. This file therefore does not add a column to public.notifications and
-- does not update existing notification rows. A new private table records
-- whether a future enqueue was queued, skipped because no usable address was
-- found, or failed with an exception. Older notifications have no status row.
-- A missing status row is not treated as an error.
--
-- A missing outbox row is not rebuilt. The original recipient address is chosen
-- when the outbox row is inserted and is not stored on the notification.

begin;

do $preflight$
begin
  if to_regclass('public.notifications') is null
    or to_regclass('public.email_outbox') is null
    or to_regclass('public.profiles') is null
  then
    raise exception 'notifications, email_outbox, or profiles was not found. Delivery visibility was not added.';
  end if;

  if to_regprocedure('public.create_notification(uuid,uuid,text,integer,text,text,text,text,text,text)') is null
    or to_regprocedure('public.enqueue_notification_email(uuid)') is null
    or to_regprocedure('auth.uid()') is null
    or to_regprocedure('auth.role()') is null
  then
    raise exception 'create_notification(), enqueue_notification_email(), or auth helpers were not found.';
  end if;

  if not exists (
    select 1
    from pg_proc
    where oid = 'public.create_notification(uuid,uuid,text,integer,text,text,text,text,text,text)'::regprocedure
      and prosecdef
  ) then
    raise exception 'create_notification() is not security definer. It was not replaced.';
  end if;
end
$preflight$;

create table if not exists public.notification_email_status (
  notification_id uuid primary key,
  enqueue_result text not null,
  recorded_at timestamptz not null default now(),
  constraint notification_email_status_notification_id_fkey
    foreign key (notification_id) references public.notifications (id) on delete cascade,
  constraint notification_email_status_result_check
    check (enqueue_result in ('queued', 'skipped', 'failed'))
);

create index if not exists notification_email_status_failed_idx
  on public.notification_email_status (notification_id)
  where enqueue_result = 'failed';

create index if not exists notification_email_status_queued_recorded_idx
  on public.notification_email_status (recorded_at desc, notification_id)
  where enqueue_result = 'queued';

alter table public.notification_email_status enable row level security;

revoke all on public.notification_email_status from anon, public, authenticated, service_role;

comment on table public.notification_email_status is
  'Private enqueue result for a notification. queued means an outbox row was inserted. skipped means no usable recipient address was found. failed means enqueue raised. No row means the result was not recorded. Signed-in users cannot read this table.';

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
as $function$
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
$function$;

create or replace function public.admin_notification_delivery_problems(
  p_limit integer default 50,
  p_before timestamptz default null,
  p_before_id uuid default null
)
returns table (
  notification_id uuid,
  created_at timestamptz,
  delivery_state text,
  error_category text,
  outbox_id uuid,
  event_type text
)
language plpgsql
stable
security definer
set search_path = public
as $function$
declare
  bounded_limit integer := least(greatest(coalesce(p_limit, 50), 1), 50);
begin
  if auth.uid() is null or auth.role() is distinct from 'authenticated' then
    raise exception 'Sign in before reviewing notification delivery.';
  end if;

  if (p_before is null) is distinct from (p_before_id is null) then
    raise exception 'A delivery review page needs both a time and a notification id.';
  end if;

  if not exists (
    select 1
    from public.profiles
    where profiles.id = auth.uid()
      and profiles.role = 'admin'
      and profiles.status = 'active'
  ) then
    raise exception 'An active admin is required to review notification delivery.';
  end if;

  return query
  with problems as (
    (
      select
        notice.id as problem_notification_id,
        notice.created_at as problem_created_at,
        'failed'::text as problem_state,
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
          else 'delivery_failed'
        end as problem_category,
        queue.id as problem_outbox_id,
        notice.event_type as problem_event_type
      from public.email_outbox as queue
      join public.notifications as notice
        on notice.id = queue.notification_id
      where queue.status = 'failed'
        and (
          p_before is null
          or (notice.created_at, notice.id) < (p_before, p_before_id)
        )
      order by notice.created_at desc, notice.id desc
      limit bounded_limit
    )

    union all

    (
      select
        notice.id,
        notice.created_at,
        'missing_outbox'::text,
        'enqueue_failed'::text,
        null::uuid,
        notice.event_type
      from public.notification_email_status as status_row
      join public.notifications as notice
        on notice.id = status_row.notification_id
      where status_row.enqueue_result = 'failed'
        and not exists (
          select 1
          from public.email_outbox as queue
          where queue.notification_id = notice.id
        )
        and (
          p_before is null
          or (notice.created_at, notice.id) < (p_before, p_before_id)
        )
      order by notice.created_at desc, notice.id desc
      limit bounded_limit
    )

    union all

    (
      select
        notice.id,
        notice.created_at,
        'missing_outbox'::text,
        'outbox_missing'::text,
        null::uuid,
        notice.event_type
      from (
        select status_row.notification_id
        from public.notification_email_status as status_row
        where status_row.enqueue_result = 'queued'
        order by status_row.recorded_at desc, status_row.notification_id desc
        limit 200
      ) as recent_queued
      join public.notifications as notice
        on notice.id = recent_queued.notification_id
      where not exists (
        select 1
        from public.email_outbox as queue
        where queue.notification_id = notice.id
      )
        and (
          p_before is null
          or (notice.created_at, notice.id) < (p_before, p_before_id)
        )
      order by notice.created_at desc, notice.id desc
      limit bounded_limit
    )
  )
  select
    problems.problem_notification_id,
    problems.problem_created_at,
    problems.problem_state,
    problems.problem_category,
    problems.problem_outbox_id,
    problems.problem_event_type
  from problems
  order by problems.problem_created_at desc, problems.problem_notification_id desc
  limit bounded_limit;
end;
$function$;

alter function public.create_notification(uuid, uuid, text, integer, text, text, text, text, text, text) owner to postgres;
alter function public.admin_notification_delivery_problems(integer, timestamptz, uuid) owner to postgres;

revoke all on function public.create_notification(uuid, uuid, text, integer, text, text, text, text, text, text) from public, anon, authenticated, service_role;
grant execute on function public.create_notification(uuid, uuid, text, integer, text, text, text, text, text, text) to postgres;
revoke all on function public.admin_notification_delivery_problems(integer, timestamptz, uuid) from public, anon, service_role;
grant execute on function public.admin_notification_delivery_problems(integer, timestamptz, uuid) to postgres, authenticated;

comment on function public.admin_notification_delivery_problems(integer, timestamptz, uuid) is
  'Active-admin list of failed email deliveries and notifications whose enqueue failed or whose outbox row is missing. It does not return addresses, subjects, or bodies. Skipped and unrecorded notifications are omitted.';

commit;
