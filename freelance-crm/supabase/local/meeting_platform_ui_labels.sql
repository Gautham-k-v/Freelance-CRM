-- Phase 14P-UI admitted-participant display labels.
-- Apply after meeting_platform_access.sql as postgres.
-- Does not grant media credentials or conversation access.
-- Do not run this file on hosted Supabase.

begin;

do $preflight$
begin
  if current_user is distinct from 'postgres' then
    raise exception 'Install meeting UI labels as postgres.';
  end if;
  if to_regclass('public.meeting_connection_sessions') is null
    or to_regprocedure('public.meeting_account_ready()') is null
    or to_regprocedure('public.can_access_meeting(uuid)') is null
  then
    raise exception 'Meeting helpers are missing.';
  end if;
end
$preflight$;

create or replace function public.list_meeting_participant_labels(p_meeting_id uuid)
returns table (
  user_id uuid,
  full_name text,
  participant_role text,
  admission_state text,
  hand_raised boolean,
  livekit_identity text
)
language plpgsql
stable
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  meeting_row public.meetings%rowtype;
  caller_role text;
  can_see_waiting boolean;
begin
  if p_meeting_id is null or not public.meeting_account_ready() then
    raise exception 'Meetings are not available for this account.';
  end if;

  if not public.can_access_meeting(p_meeting_id) then
    raise exception 'This meeting is not available.';
  end if;

  select * into meeting_row from public.meetings where id = p_meeting_id;
  if not found or meeting_row.status not in ('waiting', 'active') then
    raise exception 'This meeting is not available.';
  end if;

  if not exists (
    select 1
    from public.meeting_participants as participants
    where participants.meeting_id = p_meeting_id
      and participants.user_id = auth.uid()
      and participants.admission_state = 'admitted'
      and participants.removed_at is null
  ) then
    raise exception 'This meeting is not available.';
  end if;

  select participants.participant_role
    into caller_role
  from public.meeting_participants as participants
  where participants.meeting_id = p_meeting_id
    and participants.user_id = auth.uid()
    and participants.removed_at is null;

  can_see_waiting := caller_role in ('host', 'cohost')
    or meeting_row.host_user_id = auth.uid()
    or meeting_row.cohost_user_id = auth.uid();

  return query
  select
    participants.user_id,
    coalesce(nullif(btrim(profiles.full_name), ''), 'Participant'),
    participants.participant_role,
    participants.admission_state,
    participants.hand_raised,
    case
      when participants.admission_state = 'admitted' then sessions.livekit_identity
      else null
    end
  from public.meeting_participants as participants
  join public.profiles as profiles
    on profiles.id = participants.user_id
  left join lateral (
    select connection_sessions.livekit_identity
    from public.meeting_connection_sessions as connection_sessions
    where connection_sessions.meeting_id = participants.meeting_id
      and connection_sessions.user_id = participants.user_id
      and connection_sessions.status in ('issued', 'connected')
    order by connection_sessions.issued_at desc
    limit 1
  ) as sessions on true
  where participants.meeting_id = p_meeting_id
    and participants.removed_at is null
    and (
      participants.admission_state = 'admitted'
      or (can_see_waiting and participants.admission_state = 'waiting')
    );
end;
$$;

revoke all on function public.list_meeting_participant_labels(uuid) from public, anon;
grant execute on function public.list_meeting_participant_labels(uuid) to authenticated;

commit;
