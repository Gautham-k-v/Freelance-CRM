-- Phase 14P-O restart admission gate.
-- Apply as postgres. Do not run on hosted Supabase.

begin;

do $preflight$
begin
  if current_user is distinct from 'postgres' then
    raise exception 'Install meeting media restart gate as postgres.';
  end if;
  if to_regclass('public.meeting_media_authorization_health') is null then
    raise exception 'Meeting media authorization health is missing.';
  end if;
end
$preflight$;

alter table public.meeting_media_authorization_health
  add column if not exists livekit_started_at text,
  add column if not exists restart_restore_complete boolean not null default false;

update public.meeting_media_authorization_health
set restart_restore_complete = false,
    admission_ready = false,
    fail_closed = true,
    reason = 'Media authorization startup is incomplete.',
    updated_at = timezone('utc', now())
where id = true;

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
      restart_restore_complete = false,
      reason = 'Media server restart hold is active.',
      updated_at = timezone('utc', now())
  where id = true
  returning * into health_row;

  return health_row;
end;
$$;

create or replace function public.set_meeting_media_livekit_identity(
  p_started_at text,
  p_restore_complete boolean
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
  set livekit_started_at = nullif(p_started_at, ''),
      restart_restore_complete = coalesce(p_restore_complete, false),
      admission_ready = case
        when coalesce(p_restore_complete, false) then admission_ready
        else false
      end,
      updated_at = timezone('utc', now())
  where id = true
  returning * into health_row;

  return health_row;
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
     or health_row.admission_ready is not true
     or health_row.restart_restore_complete is not true
     or health_row.livekit_started_at is null then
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

alter function public.set_meeting_media_restart_hold(timestamptz) owner to postgres;
alter function public.set_meeting_media_livekit_identity(text, boolean) owner to postgres;
alter function public.meeting_media_admission_allowed() owner to postgres;

revoke all on function public.set_meeting_media_restart_hold(timestamptz) from public, anon, authenticated;
revoke all on function public.set_meeting_media_livekit_identity(text, boolean) from public, anon, authenticated;
revoke all on function public.meeting_media_admission_allowed() from public, anon, authenticated;

grant execute on function public.set_meeting_media_restart_hold(timestamptz) to service_role;
grant execute on function public.set_meeting_media_livekit_identity(text, boolean) to service_role;
grant execute on function public.meeting_media_admission_allowed() to service_role;

commit;

notify pgrst, 'reload schema';
