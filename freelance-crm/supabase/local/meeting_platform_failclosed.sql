-- Phase 14P-R69 fail-closed media authorization health.
-- Apply as postgres. Do not run on hosted Supabase.

begin;

do $preflight$
begin
  if current_user is distinct from 'postgres' then
    raise exception 'Install meeting media fail-closed health as postgres.';
  end if;
  if to_regclass('public.meeting_media_commands') is null then
    raise exception 'Meeting media commands are missing.';
  end if;
end
$preflight$;

create table if not exists public.meeting_media_authorization_health (
  id boolean primary key default true check (id),
  fail_closed boolean not null default false,
  reason text,
  worker_heartbeat_at timestamptz,
  watchdog_heartbeat_at timestamptz,
  livekit_stopped boolean not null default false,
  updated_at timestamptz not null default timezone('utc', now())
);

insert into public.meeting_media_authorization_health (id)
values (true)
on conflict (id) do nothing;

alter table public.meeting_media_authorization_health enable row level security;
revoke all on table public.meeting_media_authorization_health from public, anon, authenticated;

create or replace function public.touch_meeting_media_heartbeat(p_role text)
returns public.meeting_media_authorization_health
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  health_row public.meeting_media_authorization_health%rowtype;
begin
  if p_role not in ('worker', 'watchdog') then
    raise exception 'The media health role is not valid.';
  end if;

  update public.meeting_media_authorization_health
  set worker_heartbeat_at = case when p_role = 'worker' then timezone('utc', now()) else worker_heartbeat_at end,
      watchdog_heartbeat_at = case when p_role = 'watchdog' then timezone('utc', now()) else watchdog_heartbeat_at end,
      updated_at = timezone('utc', now())
  where id = true
  returning * into health_row;

  return health_row;
end;
$$;

create or replace function public.set_meeting_media_fail_closed(
  p_fail_closed boolean,
  p_reason text default null,
  p_livekit_stopped boolean default null
)
returns public.meeting_media_authorization_health
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  health_row public.meeting_media_authorization_health%rowtype;
begin
  update public.meeting_media_authorization_health
  set fail_closed = p_fail_closed,
      reason = case when p_fail_closed then left(coalesce(p_reason, 'Media authorization is unavailable.'), 200) else null end,
      livekit_stopped = coalesce(p_livekit_stopped, livekit_stopped),
      updated_at = timezone('utc', now())
  where id = true
  returning * into health_row;

  return health_row;
end;
$$;

create or replace function public.get_meeting_media_authorization_health()
returns public.meeting_media_authorization_health
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  health_row public.meeting_media_authorization_health%rowtype;
begin
  select * into health_row
  from public.meeting_media_authorization_health
  where id = true;

  if not found then
    raise exception 'Meeting media authorization health is not available.';
  end if;

  return health_row;
end;
$$;

create or replace function public.list_pending_meeting_media_rooms()
returns table (
  meeting_id uuid,
  room_name text,
  oldest_created_at timestamptz
)
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
begin
  return query
  select
    commands.meeting_id,
    meetings.room_name,
    min(commands.created_at) as oldest_created_at
  from public.meeting_media_commands as commands
  join public.meetings as meetings on meetings.id = commands.meeting_id
  where commands.status in ('requested', 'pending', 'failed')
  group by commands.meeting_id, meetings.room_name;
end;
$$;

alter function public.touch_meeting_media_heartbeat(text) owner to postgres;
alter function public.set_meeting_media_fail_closed(boolean, text, boolean) owner to postgres;
alter function public.get_meeting_media_authorization_health() owner to postgres;
alter function public.list_pending_meeting_media_rooms() owner to postgres;

revoke all on function public.touch_meeting_media_heartbeat(text) from public, anon, authenticated;
revoke all on function public.set_meeting_media_fail_closed(boolean, text, boolean) from public, anon, authenticated;
revoke all on function public.get_meeting_media_authorization_health() from public, anon, authenticated;
revoke all on function public.list_pending_meeting_media_rooms() from public, anon, authenticated;

grant execute on function public.touch_meeting_media_heartbeat(text) to service_role;
grant execute on function public.set_meeting_media_fail_closed(boolean, text, boolean) to service_role;
grant execute on function public.get_meeting_media_authorization_health() to service_role;
grant execute on function public.list_pending_meeting_media_rooms() to service_role;

commit;
