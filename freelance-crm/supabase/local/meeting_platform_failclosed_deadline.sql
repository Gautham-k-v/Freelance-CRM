-- Phase 14P-R69-FIX deadline enforcement and fail-closed admission.
-- Apply as postgres. Do not run on hosted Supabase.

begin;

do $preflight$
begin
  if current_user is distinct from 'postgres' then
    raise exception 'Install meeting media deadline health as postgres.';
  end if;
  if to_regclass('public.meeting_media_authorization_health') is null then
    raise exception 'Meeting media authorization health is missing.';
  end if;
end
$preflight$;

alter table public.meeting_media_authorization_health
  add column if not exists edge_heartbeat_at timestamptz,
  add column if not exists supervisor_heartbeat_at timestamptz,
  add column if not exists worker_success_at timestamptz,
  add column if not exists edge_success_at timestamptz,
  add column if not exists admission_ready boolean not null default false,
  add column if not exists startup_complete boolean not null default false,
  add column if not exists recovery_complete boolean not null default false,
  add column if not exists enforcement_deadline_at timestamptz,
  add column if not exists restart_hold_until timestamptz,
  add column if not exists pending_command_count integer not null default 0;

alter table public.meeting_media_authorization_health
  alter column fail_closed set default true,
  alter column admission_ready set default false,
  alter column startup_complete set default false,
  alter column recovery_complete set default false;

update public.meeting_media_authorization_health
set fail_closed = true,
    reason = 'Media authorization startup is incomplete.',
    admission_ready = false,
    startup_complete = false,
    recovery_complete = false,
    updated_at = timezone('utc', now())
where id = true;

drop function if exists public.touch_meeting_media_heartbeat(text);
drop function if exists public.set_meeting_media_fail_closed(boolean, text, boolean);
drop function if exists public.get_meeting_media_authorization_health();

create or replace function public.touch_meeting_media_heartbeat(p_role text)
returns public.meeting_media_authorization_health
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  health_row public.meeting_media_authorization_health%rowtype;
begin
  if p_role not in ('worker', 'watchdog', 'edge', 'supervisor') then
    raise exception 'The media health role is not valid.';
  end if;

  update public.meeting_media_authorization_health
  set worker_heartbeat_at = case when p_role = 'worker' then timezone('utc', now()) else worker_heartbeat_at end,
      watchdog_heartbeat_at = case when p_role = 'watchdog' then timezone('utc', now()) else watchdog_heartbeat_at end,
      edge_heartbeat_at = case when p_role = 'edge' then timezone('utc', now()) else edge_heartbeat_at end,
      supervisor_heartbeat_at = case when p_role = 'supervisor' then timezone('utc', now()) else supervisor_heartbeat_at end,
      updated_at = timezone('utc', now())
  where id = true
  returning * into health_row;

  return health_row;
end;
$$;

create or replace function public.mark_meeting_media_reconcile_success(p_role text)
returns public.meeting_media_authorization_health
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  health_row public.meeting_media_authorization_health%rowtype;
begin
  if p_role not in ('worker', 'edge') then
    raise exception 'The media reconcile role is not valid.';
  end if;

  update public.meeting_media_authorization_health
  set worker_success_at = case when p_role = 'worker' then timezone('utc', now()) else worker_success_at end,
      edge_success_at = case when p_role = 'edge' then timezone('utc', now()) else edge_success_at end,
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
      admission_ready = case when p_fail_closed then false else admission_ready end,
      recovery_complete = case when p_fail_closed then false else recovery_complete end,
      updated_at = timezone('utc', now())
  where id = true
  returning * into health_row;

  return health_row;
end;
$$;

create or replace function public.set_meeting_media_startup_state(
  p_startup_complete boolean,
  p_recovery_complete boolean,
  p_admission_ready boolean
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
  set startup_complete = p_startup_complete,
      recovery_complete = p_recovery_complete,
      admission_ready = p_admission_ready and p_startup_complete and p_recovery_complete and fail_closed = false,
      updated_at = timezone('utc', now())
  where id = true
  returning * into health_row;

  return health_row;
end;
$$;

create or replace function public.set_meeting_media_enforcement_deadline(p_deadline timestamptz)
returns public.meeting_media_authorization_health
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  health_row public.meeting_media_authorization_health%rowtype;
begin
  update public.meeting_media_authorization_health
  set enforcement_deadline_at = case
        when p_deadline is null then null
        when enforcement_deadline_at is null then p_deadline
        else least(enforcement_deadline_at, p_deadline)
      end,
      updated_at = timezone('utc', now())
  where id = true
  returning * into health_row;

  return health_row;
end;
$$;

create or replace function public.set_meeting_media_restart_hold(p_hold_until timestamptz)
returns public.meeting_media_authorization_health
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  health_row public.meeting_media_authorization_health%rowtype;
begin
  update public.meeting_media_authorization_health
  set restart_hold_until = p_hold_until,
      fail_closed = true,
      livekit_stopped = false,
      admission_ready = false,
      recovery_complete = false,
      reason = 'Media server restart hold is active.',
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

create or replace function public.get_meeting_media_enforcement_snapshot()
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  health_row public.meeting_media_authorization_health%rowtype;
  pending jsonb;
  pending_count integer;
  oldest timestamptz;
begin
  select * into health_row
  from public.meeting_media_authorization_health
  where id = true;

  if not found then
    raise exception 'Meeting media authorization health is not available.';
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
           'meeting_id', rooms.meeting_id,
           'room_name', rooms.room_name,
           'oldest_created_at', rooms.oldest_created_at
         ) order by rooms.oldest_created_at), '[]'::jsonb),
         count(*)::integer,
         min(rooms.oldest_created_at)
    into pending, pending_count, oldest
  from public.list_pending_meeting_media_rooms() as rooms;

  update public.meeting_media_authorization_health
  set pending_command_count = pending_count,
      updated_at = timezone('utc', now())
  where id = true
  returning * into health_row;

  return jsonb_build_object(
    'health', to_jsonb(health_row),
    'pending', pending,
    'pending_count', pending_count,
    'oldest_created_at', oldest,
    'db_now', timezone('utc', now())
  );
end;
$$;

create or replace function public.meeting_media_admission_allowed()
returns boolean
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  health_row public.meeting_media_authorization_health%rowtype;
  pending_count integer;
  now_ts timestamptz := timezone('utc', now());
begin
  select * into health_row
  from public.meeting_media_authorization_health
  where id = true;

  if not found then
    return false;
  end if;

  select count(*)::integer into pending_count
  from public.meeting_media_commands
  where status in ('requested', 'pending', 'failed');

  if health_row.fail_closed
     or health_row.livekit_stopped
     or health_row.startup_complete is not true
     or health_row.recovery_complete is not true
     or health_row.admission_ready is not true then
    return false;
  end if;

  if health_row.worker_heartbeat_at is null
     or now_ts - health_row.worker_heartbeat_at > interval '2000 milliseconds'
     or health_row.watchdog_heartbeat_at is null
     or now_ts - health_row.watchdog_heartbeat_at > interval '1500 milliseconds'
     or health_row.worker_success_at is null
     or now_ts - health_row.worker_success_at > interval '2500 milliseconds' then
    return false;
  end if;

  if health_row.restart_hold_until is not null and now_ts < health_row.restart_hold_until then
    return false;
  end if;

  if pending_count > 0 and (health_row.fail_closed or health_row.recovery_complete is not true) then
    return false;
  end if;

  return true;
end;
$$;

alter function public.touch_meeting_media_heartbeat(text) owner to postgres;
alter function public.mark_meeting_media_reconcile_success(text) owner to postgres;
alter function public.set_meeting_media_fail_closed(boolean, text, boolean) owner to postgres;
alter function public.set_meeting_media_startup_state(boolean, boolean, boolean) owner to postgres;
alter function public.set_meeting_media_enforcement_deadline(timestamptz) owner to postgres;
alter function public.set_meeting_media_restart_hold(timestamptz) owner to postgres;
alter function public.get_meeting_media_authorization_health() owner to postgres;
alter function public.get_meeting_media_enforcement_snapshot() owner to postgres;
alter function public.meeting_media_admission_allowed() owner to postgres;

revoke all on function public.touch_meeting_media_heartbeat(text) from public, anon, authenticated;
revoke all on function public.mark_meeting_media_reconcile_success(text) from public, anon, authenticated;
revoke all on function public.set_meeting_media_fail_closed(boolean, text, boolean) from public, anon, authenticated;
revoke all on function public.set_meeting_media_startup_state(boolean, boolean, boolean) from public, anon, authenticated;
revoke all on function public.set_meeting_media_enforcement_deadline(timestamptz) from public, anon, authenticated;
revoke all on function public.set_meeting_media_restart_hold(timestamptz) from public, anon, authenticated;
revoke all on function public.get_meeting_media_authorization_health() from public, anon, authenticated;
revoke all on function public.get_meeting_media_enforcement_snapshot() from public, anon, authenticated;
revoke all on function public.meeting_media_admission_allowed() from public, anon, authenticated;

grant execute on function public.touch_meeting_media_heartbeat(text) to service_role;
grant execute on function public.mark_meeting_media_reconcile_success(text) to service_role;
grant execute on function public.set_meeting_media_fail_closed(boolean, text, boolean) to service_role;
grant execute on function public.set_meeting_media_startup_state(boolean, boolean, boolean) to service_role;
grant execute on function public.set_meeting_media_enforcement_deadline(timestamptz) to service_role;
grant execute on function public.set_meeting_media_restart_hold(timestamptz) to service_role;
grant execute on function public.get_meeting_media_authorization_health() to service_role;
grant execute on function public.get_meeting_media_enforcement_snapshot() to service_role;
grant execute on function public.meeting_media_admission_allowed() to service_role;

commit;

notify pgrst, 'reload schema';
