-- Phase 14P: list LiveKit identities that are still allowed in open meetings.
-- Apply as postgres. Do not run on hosted Supabase.

begin;

do $preflight$
begin
  if current_user is distinct from 'postgres' then
    raise exception 'Install meeting identity reconciliation as postgres.';
  end if;
  if to_regclass('public.meeting_connection_sessions') is null then
    raise exception 'Meeting connection sessions are missing.';
  end if;
end
$preflight$;

create or replace function public.list_allowed_meeting_identities()
returns table (
  room_name text,
  livekit_identity text
)
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
begin
  return query
  select meetings.room_name, sessions.livekit_identity
  from public.meeting_connection_sessions as sessions
  join public.meetings as meetings on meetings.id = sessions.meeting_id
  join public.meeting_participants as participants
    on participants.meeting_id = meetings.id
   and participants.user_id = sessions.user_id
  where meetings.status in ('waiting', 'active')
    and sessions.status in ('issued', 'connected')
    and participants.admission_state = 'admitted'
    and participants.removed_at is null;
end;
$$;

create or replace function public.list_open_meeting_rooms()
returns table (room_name text)
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
begin
  return query
  select meetings.room_name
  from public.meetings
  where meetings.status in ('waiting', 'active');
end;
$$;

alter function public.list_allowed_meeting_identities() owner to postgres;
alter function public.list_open_meeting_rooms() owner to postgres;
revoke all on function public.list_allowed_meeting_identities() from public, anon, authenticated;
revoke all on function public.list_open_meeting_rooms() from public, anon, authenticated;
grant execute on function public.list_allowed_meeting_identities() to service_role;
grant execute on function public.list_open_meeting_rooms() to service_role;

commit;
