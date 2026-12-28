-- Phase 14P-B meeting authorization and lifecycle RPCs.
-- Apply after meeting_platform_schema.sql as postgres.
-- Do not run this file on hosted Supabase.

begin;

do $preflight$
begin
  if current_user is distinct from 'postgres' then
    raise exception 'Install meeting access as postgres.';
  end if;
  if to_regclass('public.meetings') is null
    or to_regprocedure('public.can_access_conversation(uuid)') is null
    or to_regprocedure('public.messaging_account_ready()') is null
  then
    raise exception 'Meeting schema or messaging helpers are missing.';
  end if;
end
$preflight$;

create or replace function public.meeting_account_ready()
returns boolean
language sql
stable
security definer
set search_path = pg_catalog, public, pg_temp
as $$
  select public.messaging_account_ready()
$$;

create or replace function public.meeting_new_room_name()
returns text
language sql
volatile
security definer
set search_path = pg_catalog, public, pg_temp
as $$
  select 'mtg_' || replace(gen_random_uuid()::text, '-', '')
$$;

create or replace function public.consume_meeting_limit(
  p_action text,
  p_limit integer,
  p_window_seconds integer
)
returns boolean
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  started_at timestamptz;
  seen_count integer;
begin
  if not public.meeting_account_ready() then
    raise exception 'Meetings are not available for this account.';
  end if;

  if p_action is null
    or p_action !~ '^[a-z_]{1,40}$'
    or p_limit is null
    or p_limit < 1
    or p_limit > 120
    or p_window_seconds is null
    or p_window_seconds < 10
    or p_window_seconds > 3600
  then
    raise exception 'The meeting limit request is not valid.';
  end if;

  perform pg_advisory_xact_lock(hashtext(auth.uid()::text), hashtext('meeting:' || p_action));

  select limits.window_started_at, limits.request_count
    into started_at, seen_count
  from public.meeting_rate_limits as limits
  where limits.user_id = auth.uid()
    and limits.action = p_action
  for update;

  if started_at is null then
    insert into public.meeting_rate_limits (user_id, action, window_started_at, request_count)
    values (auth.uid(), p_action, timezone('utc', now()), 1);
    return true;
  end if;

  if started_at <= timezone('utc', now()) - make_interval(secs => p_window_seconds) then
    update public.meeting_rate_limits
    set window_started_at = timezone('utc', now()),
        request_count = 1
    where user_id = auth.uid()
      and action = p_action;
    return true;
  end if;

  if seen_count >= p_limit then
    return false;
  end if;

  update public.meeting_rate_limits
  set request_count = request_count + 1
  where user_id = auth.uid()
    and action = p_action;
  return true;
end;
$$;

create or replace function public.meeting_write_audit(
  p_meeting_id uuid,
  p_event_type text,
  p_detail text default null
)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
begin
  insert into public.meeting_audit_events (meeting_id, actor_id, event_type, detail)
  values (p_meeting_id, auth.uid(), p_event_type, nullif(btrim(coalesce(p_detail, '')), ''));
end;
$$;

create or replace function public.meeting_enqueue_media_command(
  p_meeting_id uuid,
  p_command_type text,
  p_target_identity text default null
)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  command_id uuid;
begin
  insert into public.meeting_media_commands (meeting_id, command_type, target_identity, status)
  values (p_meeting_id, p_command_type, p_target_identity, 'requested')
  returning id into command_id;
  return command_id;
end;
$$;

create or replace function public.meeting_history_visible(p_meeting_id uuid)
returns boolean
language plpgsql
stable
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  meeting_row public.meetings%rowtype;
  conversation_kind text;
  visible_from timestamptz;
begin
  if not public.meeting_account_ready() or p_meeting_id is null then
    return false;
  end if;

  select * into meeting_row from public.meetings where id = p_meeting_id;
  if not found or not public.can_access_conversation(meeting_row.conversation_id) then
    return false;
  end if;

  select conversations.kind into conversation_kind
  from public.conversations
  where conversations.id = meeting_row.conversation_id;

  if conversation_kind = 'project' then
    return true;
  end if;

  select members.history_visible_from
    into visible_from
  from public.conversation_members as members
  where members.conversation_id = meeting_row.conversation_id
    and members.user_id = auth.uid()
    and members.left_at is null;

  if visible_from is null then
    return false;
  end if;

  return meeting_row.created_at >= visible_from;
end;
$$;

create or replace function public.can_access_meeting(p_meeting_id uuid)
returns boolean
language plpgsql
stable
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  meeting_row public.meetings%rowtype;
begin
  if not public.meeting_history_visible(p_meeting_id) then
    return false;
  end if;

  select * into meeting_row from public.meetings where id = p_meeting_id;

  if meeting_row.kind = 'direct_call' then
    return exists (
      select 1
      from public.call_sessions as calls
      where calls.meeting_id = p_meeting_id
        and auth.uid() in (calls.caller_id, calls.callee_id)
    );
  end if;

  if meeting_row.status in ('scheduled', 'waiting', 'active')
    and public.can_access_conversation(meeting_row.conversation_id)
  then
    return true;
  end if;

  return exists (
    select 1
    from public.meeting_participants as participants
    where participants.meeting_id = p_meeting_id
      and participants.user_id = auth.uid()
  ) or meeting_row.host_user_id = auth.uid()
    or meeting_row.created_by = auth.uid();
end;
$$;

create or replace function public.start_direct_call(
  p_conversation_id uuid,
  p_media_mode text
)
returns public.call_sessions
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  conversation_row public.conversations%rowtype;
  other_id uuid;
  existing public.call_sessions%rowtype;
  meeting_row public.meetings%rowtype;
  call_row public.call_sessions%rowtype;
  clean_mode text := lower(btrim(coalesce(p_media_mode, '')));
begin
  if not public.meeting_account_ready() then
    raise exception 'Meetings are not available for this account.';
  end if;
  if not public.consume_meeting_limit('call_create', 8, 60) then
    raise exception 'Too many call requests. Try again shortly.';
  end if;
  if clean_mode not in ('audio', 'video') then
    raise exception 'The call type is not valid.';
  end if;
  if not public.can_access_conversation(p_conversation_id) then
    raise exception 'This conversation is not available.';
  end if;

  select * into conversation_row
  from public.conversations
  where id = p_conversation_id
  for update;

  if conversation_row.kind is distinct from 'direct' then
    raise exception 'Direct calls require a direct conversation.';
  end if;

  other_id := case
    when conversation_row.direct_user_low = auth.uid() then conversation_row.direct_user_high
    else conversation_row.direct_user_low
  end;

  if other_id is null or not public.messaging_direct_allowed(other_id) then
    raise exception 'That direct call is not authorized.';
  end if;

  perform public.reconcile_meeting_timeouts();

  select * into existing
  from public.call_sessions
  where conversation_id = p_conversation_id
    and status in ('ringing', 'accepted')
  for update;

  if found then
    if existing.status = 'ringing' and existing.callee_id = auth.uid() then
      return public.accept_direct_call(existing.id, null);
    end if;
    if existing.caller_id = auth.uid() or existing.callee_id = auth.uid() then
      return existing;
    end if;
    raise exception 'A call is already in progress.';
  end if;

  if exists (
    select 1
    from public.call_sessions as calls
    where calls.status in ('ringing', 'accepted')
      and auth.uid() in (calls.caller_id, calls.callee_id)
  ) or exists (
    select 1
    from public.call_sessions as calls
    where calls.status in ('ringing', 'accepted')
      and other_id in (calls.caller_id, calls.callee_id)
  ) then
    insert into public.meetings (
      conversation_id, room_name, kind, status, media_mode, host_user_id, created_by,
      waiting_room, ended_at
    ) values (
      p_conversation_id, public.meeting_new_room_name(), 'direct_call', 'cancelled', clean_mode,
      auth.uid(), auth.uid(), false, timezone('utc', now())
    ) returning * into meeting_row;

    insert into public.call_sessions (
      meeting_id, conversation_id, caller_id, callee_id, status, media_mode, timeout_at, ended_at
    ) values (
      meeting_row.id, p_conversation_id, auth.uid(), other_id, 'busy', clean_mode,
      timezone('utc', now()), timezone('utc', now())
    ) returning * into call_row;

    perform public.meeting_write_audit(meeting_row.id, 'call.busy', null);
    return call_row;
  end if;

  insert into public.meetings (
    conversation_id, room_name, kind, status, media_mode, host_user_id, created_by, waiting_room
  ) values (
    p_conversation_id, public.meeting_new_room_name(), 'direct_call', 'waiting', clean_mode,
    auth.uid(), auth.uid(), false
  ) returning * into meeting_row;

  insert into public.meeting_participants (meeting_id, user_id, participant_role, admission_state)
  values
    (meeting_row.id, auth.uid(), 'host', 'admitted'),
    (meeting_row.id, other_id, 'participant', 'invited');

  insert into public.call_sessions (
    meeting_id, conversation_id, caller_id, callee_id, status, media_mode, timeout_at
  ) values (
    meeting_row.id, p_conversation_id, auth.uid(), other_id, 'ringing', clean_mode,
    timezone('utc', now()) + interval '45 seconds'
  ) returning * into call_row;

  perform public.meeting_write_audit(meeting_row.id, 'call.ringing', clean_mode);
  return call_row;
end;
$$;

create or replace function public.accept_direct_call(
  p_call_id uuid,
  p_session_key text default null
)
returns public.call_sessions
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  call_row public.call_sessions%rowtype;
begin
  if not public.meeting_account_ready() then
    raise exception 'Meetings are not available for this account.';
  end if;

  perform public.reconcile_meeting_timeouts();

  select * into call_row from public.call_sessions where id = p_call_id for update;
  if not found or call_row.callee_id <> auth.uid() then
    raise exception 'This call is not available.';
  end if;
  if not public.can_access_conversation(call_row.conversation_id) then
    raise exception 'This conversation is not available.';
  end if;
  if call_row.status = 'accepted' then
    return call_row;
  end if;
  if call_row.status is distinct from 'ringing' then
    raise exception 'This call can no longer be accepted.';
  end if;

  update public.call_sessions
  set status = 'accepted',
      started_at = timezone('utc', now()),
      accepted_session_id = case
        when p_session_key ~ '^[A-Za-z0-9_-]{8,80}$' then accepted_session_id
        else accepted_session_id
      end
  where id = p_call_id
  returning * into call_row;

  update public.meetings
  set status = 'active',
      started_at = timezone('utc', now()),
      updated_at = timezone('utc', now())
  where id = call_row.meeting_id
    and status in ('waiting', 'scheduled');

  update public.meeting_participants
  set admission_state = 'admitted',
      joined_at = coalesce(joined_at, timezone('utc', now()))
  where meeting_id = call_row.meeting_id
    and user_id = auth.uid();

  perform public.meeting_write_audit(call_row.meeting_id, 'call.accepted', null);
  return call_row;
end;
$$;

create or replace function public.decline_direct_call(p_call_id uuid)
returns public.call_sessions
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  call_row public.call_sessions%rowtype;
begin
  if not public.meeting_account_ready() then
    raise exception 'Meetings are not available for this account.';
  end if;

  select * into call_row from public.call_sessions where id = p_call_id for update;
  if not found or call_row.callee_id <> auth.uid() then
    raise exception 'This call is not available.';
  end if;
  if call_row.status = 'declined' then
    return call_row;
  end if;
  if call_row.status is distinct from 'ringing' then
    raise exception 'This call can no longer be declined.';
  end if;

  update public.call_sessions
  set status = 'declined', ended_at = timezone('utc', now())
  where id = p_call_id
  returning * into call_row;

  update public.meetings
  set status = 'cancelled', ended_at = timezone('utc', now()), updated_at = timezone('utc', now())
  where id = call_row.meeting_id;

  perform public.meeting_enqueue_media_command(call_row.meeting_id, 'delete_room', null);
  perform public.meeting_write_audit(call_row.meeting_id, 'call.declined', null);
  return call_row;
end;
$$;

create or replace function public.cancel_direct_call(p_call_id uuid)
returns public.call_sessions
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  call_row public.call_sessions%rowtype;
begin
  if not public.meeting_account_ready() then
    raise exception 'Meetings are not available for this account.';
  end if;

  select * into call_row from public.call_sessions where id = p_call_id for update;
  if not found or call_row.caller_id <> auth.uid() then
    raise exception 'This call is not available.';
  end if;
  if call_row.status = 'cancelled' then
    return call_row;
  end if;
  if call_row.status is distinct from 'ringing' then
    raise exception 'This call can no longer be cancelled.';
  end if;

  update public.call_sessions
  set status = 'cancelled', ended_at = timezone('utc', now())
  where id = p_call_id
  returning * into call_row;

  update public.meetings
  set status = 'cancelled', ended_at = timezone('utc', now()), updated_at = timezone('utc', now())
  where id = call_row.meeting_id;

  perform public.meeting_enqueue_media_command(call_row.meeting_id, 'delete_room', null);
  perform public.meeting_write_audit(call_row.meeting_id, 'call.cancelled', null);
  return call_row;
end;
$$;

create or replace function public.end_direct_call(p_call_id uuid)
returns public.call_sessions
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  call_row public.call_sessions%rowtype;
  elapsed integer;
begin
  if not public.meeting_account_ready() then
    raise exception 'Meetings are not available for this account.';
  end if;

  select * into call_row from public.call_sessions where id = p_call_id for update;
  if not found or auth.uid() not in (call_row.caller_id, call_row.callee_id) then
    raise exception 'This call is not available.';
  end if;
  if call_row.status = 'ended' then
    return call_row;
  end if;
  if call_row.status is distinct from 'accepted' then
    raise exception 'This call can no longer be ended.';
  end if;

  elapsed := greatest(0, floor(extract(epoch from (timezone('utc', now()) - call_row.started_at)))::integer);

  update public.call_sessions
  set status = 'ended',
      ended_at = timezone('utc', now()),
      duration_seconds = elapsed
  where id = p_call_id
  returning * into call_row;

  update public.meetings
  set status = 'completed', ended_at = timezone('utc', now()), updated_at = timezone('utc', now())
  where id = call_row.meeting_id;

  update public.meeting_connection_sessions
  set status = 'revoked', revoked_at = timezone('utc', now())
  where meeting_id = call_row.meeting_id
    and status in ('issued', 'connected');

  perform public.meeting_enqueue_media_command(call_row.meeting_id, 'delete_room', null);
  perform public.meeting_write_audit(call_row.meeting_id, 'call.ended', elapsed::text);
  return call_row;
end;
$$;

create or replace function public.start_conversation_meeting(
  p_conversation_id uuid,
  p_media_mode text,
  p_waiting_room boolean default true
)
returns public.meetings
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  conversation_row public.conversations%rowtype;
  meeting_row public.meetings%rowtype;
  clean_mode text := lower(btrim(coalesce(p_media_mode, '')));
  meeting_kind text;
begin
  if not public.meeting_account_ready() then
    raise exception 'Meetings are not available for this account.';
  end if;
  if not public.consume_meeting_limit('meeting_create', 8, 60) then
    raise exception 'Too many meeting requests. Try again shortly.';
  end if;
  if clean_mode not in ('audio', 'video') then
    raise exception 'The meeting type is not valid.';
  end if;
  if not public.can_write_conversation(p_conversation_id) then
    raise exception 'This conversation is not available.';
  end if;

  select * into conversation_row from public.conversations where id = p_conversation_id for update;
  if conversation_row.kind not in ('project', 'group') then
    raise exception 'Group meetings require a project or group conversation.';
  end if;

  meeting_kind := conversation_row.kind;

  select * into meeting_row
  from public.meetings
  where conversation_id = p_conversation_id
    and kind in ('project', 'group')
    and status in ('waiting', 'active')
  for update;

  if found then
    return meeting_row;
  end if;

  insert into public.meetings (
    conversation_id, room_name, kind, status, media_mode, host_user_id, created_by,
    waiting_room, started_at, screen_share_policy
  ) values (
    p_conversation_id,
    public.meeting_new_room_name(),
    meeting_kind,
    case when coalesce(p_waiting_room, true) then 'waiting' else 'active' end,
    clean_mode,
    auth.uid(),
    auth.uid(),
    coalesce(p_waiting_room, true),
    case when coalesce(p_waiting_room, true) then null else timezone('utc', now()) end,
    'everyone'
  ) returning * into meeting_row;

  insert into public.meeting_participants (meeting_id, user_id, participant_role, admission_state, joined_at)
  values (meeting_row.id, auth.uid(), 'host', 'admitted', timezone('utc', now()));

  perform public.meeting_write_audit(meeting_row.id, 'meeting.started', meeting_kind);
  return meeting_row;
end;
$$;

create or replace function public.join_meeting(p_meeting_id uuid)
returns public.meeting_participants
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  meeting_row public.meetings%rowtype;
  participant_row public.meeting_participants%rowtype;
  admitted_count integer;
begin
  if not public.meeting_account_ready() then
    raise exception 'Meetings are not available for this account.';
  end if;
  if not public.can_access_meeting(p_meeting_id) and not public.meeting_history_visible(p_meeting_id) then
    raise exception 'This meeting is not available.';
  end if;

  select * into meeting_row from public.meetings where id = p_meeting_id for update;
  if meeting_row.status not in ('waiting', 'active', 'scheduled') then
    raise exception 'This meeting is not open.';
  end if;
  if not public.can_access_conversation(meeting_row.conversation_id) then
    raise exception 'This conversation is not available.';
  end if;

  select * into participant_row
  from public.meeting_participants
  where meeting_id = p_meeting_id and user_id = auth.uid()
  for update;

  if found and participant_row.admission_state = 'removed' then
    raise exception 'This meeting is not available.';
  end if;
  if found and participant_row.admission_state = 'rejected' then
    raise exception 'This meeting is not available.';
  end if;
  if found and participant_row.admission_state = 'admitted' then
    update public.meeting_participants
    set left_at = null, joined_at = coalesce(joined_at, timezone('utc', now()))
    where meeting_id = p_meeting_id and user_id = auth.uid()
    returning * into participant_row;
    return participant_row;
  end if;

  if meeting_row.locked and (not found or participant_row.admission_state is distinct from 'admitted') then
    raise exception 'This meeting is locked.';
  end if;

  if meeting_row.waiting_room and meeting_row.host_user_id <> auth.uid() then
    return public.request_meeting_admission(p_meeting_id);
  end if;

  select count(*) into admitted_count
  from public.meeting_participants
  where meeting_id = p_meeting_id
    and admission_state = 'admitted'
    and removed_at is null;

  if admitted_count >= meeting_row.capacity then
    raise exception 'This meeting is full.';
  end if;

  insert into public.meeting_participants (meeting_id, user_id, participant_role, admission_state, joined_at)
  values (p_meeting_id, auth.uid(), 'participant', 'admitted', timezone('utc', now()))
  on conflict (meeting_id, user_id) do update
    set admission_state = 'admitted',
        joined_at = coalesce(public.meeting_participants.joined_at, timezone('utc', now())),
        left_at = null,
        removed_at = null
  returning * into participant_row;

  if meeting_row.status = 'waiting' then
    update public.meetings
    set status = 'active', started_at = coalesce(started_at, timezone('utc', now())), updated_at = timezone('utc', now())
    where id = p_meeting_id;
  end if;

  perform public.meeting_write_audit(p_meeting_id, 'meeting.joined', null);
  return participant_row;
end;
$$;

create or replace function public.request_meeting_admission(p_meeting_id uuid)
returns public.meeting_participants
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  meeting_row public.meetings%rowtype;
  participant_row public.meeting_participants%rowtype;
begin
  if not public.meeting_account_ready() then
    raise exception 'Meetings are not available for this account.';
  end if;
  if not public.consume_meeting_limit('admission_request', 10, 60) then
    raise exception 'Too many admission requests. Try again shortly.';
  end if;

  select * into meeting_row from public.meetings where id = p_meeting_id for update;
  if not found or meeting_row.status not in ('waiting', 'active') then
    raise exception 'This meeting is not available.';
  end if;
  if not public.can_access_conversation(meeting_row.conversation_id) then
    raise exception 'This conversation is not available.';
  end if;
  if meeting_row.locked then
    raise exception 'This meeting is locked.';
  end if;

  insert into public.meeting_participants (meeting_id, user_id, participant_role, admission_state)
  values (p_meeting_id, auth.uid(), 'participant', 'waiting')
  on conflict (meeting_id, user_id) do update
    set admission_state = case
      when public.meeting_participants.admission_state in ('removed', 'rejected') then public.meeting_participants.admission_state
      else 'waiting'
    end
  returning * into participant_row;

  if participant_row.admission_state in ('removed', 'rejected') then
    raise exception 'This meeting is not available.';
  end if;

  insert into public.meeting_waiting_requests (meeting_id, requester_id, expires_at)
  values (p_meeting_id, auth.uid(), timezone('utc', now()) + interval '10 minutes')
  on conflict (meeting_id, requester_id) where status = 'pending' do nothing;

  perform public.meeting_write_audit(p_meeting_id, 'meeting.waiting', null);
  return participant_row;
end;
$$;

create or replace function public.admit_meeting_participant(p_meeting_id uuid, p_user_id uuid)
returns public.meeting_participants
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  meeting_row public.meetings%rowtype;
  participant_row public.meeting_participants%rowtype;
  admitted_count integer;
begin
  if not public.meeting_account_ready() then
    raise exception 'Meetings are not available for this account.';
  end if;

  select * into meeting_row from public.meetings where id = p_meeting_id for update;
  if not found
    or (
      auth.uid() is distinct from meeting_row.host_user_id
      and auth.uid() is distinct from meeting_row.cohost_user_id
    )
  then
    raise exception 'This meeting is not available.';
  end if;

  select count(*) into admitted_count
  from public.meeting_participants
  where meeting_id = p_meeting_id
    and admission_state = 'admitted'
    and removed_at is null;

  if admitted_count >= meeting_row.capacity then
    raise exception 'This meeting is full.';
  end if;

  update public.meeting_participants
  set admission_state = 'admitted',
      joined_at = coalesce(joined_at, timezone('utc', now())),
      left_at = null
  where meeting_id = p_meeting_id
    and user_id = p_user_id
    and admission_state = 'waiting'
  returning * into participant_row;

  if not found then
    raise exception 'That admission request is not available.';
  end if;

  update public.meeting_waiting_requests
  set status = 'admitted', decided_by = auth.uid(), decided_at = timezone('utc', now())
  where meeting_id = p_meeting_id
    and requester_id = p_user_id
    and status = 'pending';

  if meeting_row.status = 'waiting' then
    update public.meetings
    set status = 'active', started_at = coalesce(started_at, timezone('utc', now())), updated_at = timezone('utc', now())
    where id = p_meeting_id;
  end if;

  perform public.meeting_write_audit(p_meeting_id, 'meeting.admitted', null);
  return participant_row;
end;
$$;

create or replace function public.reject_meeting_participant(p_meeting_id uuid, p_user_id uuid)
returns public.meeting_participants
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  meeting_row public.meetings%rowtype;
  participant_row public.meeting_participants%rowtype;
begin
  if not public.meeting_account_ready() then
    raise exception 'Meetings are not available for this account.';
  end if;

  select * into meeting_row from public.meetings where id = p_meeting_id for update;
  if not found
    or (
      auth.uid() is distinct from meeting_row.host_user_id
      and auth.uid() is distinct from meeting_row.cohost_user_id
    )
  then
    raise exception 'This meeting is not available.';
  end if;

  update public.meeting_participants
  set admission_state = 'rejected'
  where meeting_id = p_meeting_id
    and user_id = p_user_id
    and admission_state = 'waiting'
  returning * into participant_row;

  if not found then
    raise exception 'That admission request is not available.';
  end if;

  update public.meeting_waiting_requests
  set status = 'rejected', decided_by = auth.uid(), decided_at = timezone('utc', now())
  where meeting_id = p_meeting_id
    and requester_id = p_user_id
    and status = 'pending';

  perform public.meeting_write_audit(p_meeting_id, 'meeting.rejected', null);
  return participant_row;
end;
$$;

create or replace function public.leave_meeting(p_meeting_id uuid)
returns public.meeting_participants
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  meeting_row public.meetings%rowtype;
  participant_row public.meeting_participants%rowtype;
  successor uuid;
begin
  if not public.meeting_account_ready() then
    raise exception 'Meetings are not available for this account.';
  end if;

  select * into meeting_row from public.meetings where id = p_meeting_id for update;
  if not found then
    raise exception 'This meeting is not available.';
  end if;

  update public.meeting_participants
  set admission_state = case when admission_state = 'admitted' then 'left' else admission_state end,
      left_at = timezone('utc', now()),
      hand_raised = false
  where meeting_id = p_meeting_id
    and user_id = auth.uid()
  returning * into participant_row;

  if not found then
    raise exception 'This meeting is not available.';
  end if;

  update public.meeting_connection_sessions
  set status = 'revoked', revoked_at = timezone('utc', now())
  where meeting_id = p_meeting_id
    and user_id = auth.uid()
    and status in ('issued', 'connected');

  if meeting_row.host_user_id = auth.uid() and meeting_row.status in ('waiting', 'active') then
    select participants.user_id into successor
    from public.meeting_participants as participants
    where participants.meeting_id = p_meeting_id
      and participants.user_id <> auth.uid()
      and participants.admission_state = 'admitted'
    order by case when participants.participant_role = 'cohost' then 0 else 1 end, participants.joined_at, participants.user_id
    limit 1;

    if successor is null then
      update public.meetings
      set status = 'completed', ended_at = timezone('utc', now()), updated_at = timezone('utc', now())
      where id = p_meeting_id;
      perform public.meeting_enqueue_media_command(p_meeting_id, 'delete_room', null);
    else
      update public.meetings
      set host_user_id = successor,
          cohost_user_id = case when cohost_user_id = successor then null else cohost_user_id end,
          updated_at = timezone('utc', now())
      where id = p_meeting_id;
      update public.meeting_participants
      set participant_role = 'host'
      where meeting_id = p_meeting_id and user_id = successor;
    end if;
  end if;

  perform public.meeting_write_audit(p_meeting_id, 'meeting.left', null);
  return participant_row;
end;
$$;

create or replace function public.schedule_meeting(
  p_conversation_id uuid,
  p_title text,
  p_agenda text,
  p_start timestamptz,
  p_end timestamptz,
  p_time_zone text,
  p_waiting_room boolean,
  p_invitee_ids uuid[]
)
returns public.meetings
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  conversation_row public.conversations%rowtype;
  meeting_row public.meetings%rowtype;
  clean_title text := btrim(coalesce(p_title, ''));
  clean_agenda text := nullif(btrim(coalesce(p_agenda, '')), '');
  clean_zone text := btrim(coalesce(p_time_zone, ''));
  invitee uuid;
begin
  if not public.meeting_account_ready() then
    raise exception 'Meetings are not available for this account.';
  end if;
  if not public.consume_meeting_limit('meeting_schedule', 8, 60) then
    raise exception 'Too many meeting requests. Try again shortly.';
  end if;
  if not public.can_write_conversation(p_conversation_id) then
    raise exception 'This conversation is not available.';
  end if;
  if char_length(clean_title) < 1 or char_length(clean_title) > 80 then
    raise exception 'The meeting title is not valid.';
  end if;
  if clean_agenda is not null and char_length(clean_agenda) > 1000 then
    raise exception 'The meeting agenda is not valid.';
  end if;
  if char_length(clean_zone) < 1 or char_length(clean_zone) > 64 then
    raise exception 'The meeting time zone is not valid.';
  end if;
  if p_start is null or p_end is null or p_end <= p_start then
    raise exception 'The meeting time is not valid.';
  end if;
  if p_end > p_start + interval '8 hours' then
    raise exception 'The meeting duration is not valid.';
  end if;

  select * into conversation_row from public.conversations where id = p_conversation_id;
  if conversation_row.kind not in ('project', 'group') then
    raise exception 'Scheduled meetings require a project or group conversation.';
  end if;

  insert into public.meetings (
    conversation_id, room_name, kind, status, media_mode, title, agenda, time_zone,
    scheduled_start, scheduled_end, host_user_id, created_by, waiting_room, screen_share_policy
  ) values (
    p_conversation_id, public.meeting_new_room_name(), 'scheduled', 'scheduled', 'video',
    clean_title, clean_agenda, clean_zone, p_start, p_end, auth.uid(), auth.uid(),
    coalesce(p_waiting_room, true), 'everyone'
  ) returning * into meeting_row;

  insert into public.meeting_participants (meeting_id, user_id, participant_role, admission_state)
  values (meeting_row.id, auth.uid(), 'host', 'admitted');

  foreach invitee in array coalesce(p_invitee_ids, array[]::uuid[])
  loop
    if invitee is null or invitee = auth.uid() then
      continue;
    end if;
    if conversation_row.kind = 'group' and not exists (
      select 1 from public.conversation_members
      where conversation_id = p_conversation_id and user_id = invitee and left_at is null
    ) then
      raise exception 'A selected invitee is not authorized.';
    end if;
    if conversation_row.kind = 'project' and not public.messaging_user_on_project(invitee, conversation_row.project_id)
      and not exists (
        select 1 from public.profiles where id = invitee and role = 'admin' and status = 'active'
      )
    then
      raise exception 'A selected invitee is not authorized.';
    end if;

    insert into public.meeting_invitations (meeting_id, invitee_id)
    values (meeting_row.id, invitee);
    insert into public.meeting_participants (meeting_id, user_id, participant_role, admission_state)
    values (meeting_row.id, invitee, 'participant', 'invited')
    on conflict do nothing;
    insert into public.meeting_reminders (meeting_id, recipient_id, remind_at)
    values (meeting_row.id, invitee, p_start - interval '10 minutes')
    on conflict do nothing;
  end loop;

  insert into public.meeting_reminders (meeting_id, recipient_id, remind_at)
  values (meeting_row.id, auth.uid(), p_start - interval '10 minutes')
  on conflict do nothing;

  perform public.meeting_write_audit(meeting_row.id, 'meeting.scheduled', null);
  return meeting_row;
end;
$$;

create or replace function public.update_scheduled_meeting(
  p_meeting_id uuid,
  p_title text,
  p_agenda text,
  p_start timestamptz,
  p_end timestamptz,
  p_time_zone text,
  p_waiting_room boolean
)
returns public.meetings
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  meeting_row public.meetings%rowtype;
  clean_title text := btrim(coalesce(p_title, ''));
  clean_agenda text := nullif(btrim(coalesce(p_agenda, '')), '');
  clean_zone text := btrim(coalesce(p_time_zone, ''));
begin
  if not public.meeting_account_ready() then
    raise exception 'Meetings are not available for this account.';
  end if;

  select * into meeting_row from public.meetings where id = p_meeting_id for update;
  if not found or meeting_row.host_user_id <> auth.uid() or meeting_row.status is distinct from 'scheduled' then
    raise exception 'This meeting is not available.';
  end if;
  if char_length(clean_title) < 1 or char_length(clean_title) > 80 then
    raise exception 'The meeting title is not valid.';
  end if;
  if p_start is null or p_end is null or p_end <= p_start or p_end > p_start + interval '8 hours' then
    raise exception 'The meeting time is not valid.';
  end if;

  update public.meetings
  set title = clean_title,
      agenda = clean_agenda,
      scheduled_start = p_start,
      scheduled_end = p_end,
      time_zone = clean_zone,
      waiting_room = coalesce(p_waiting_room, waiting_room),
      updated_at = timezone('utc', now())
  where id = p_meeting_id
  returning * into meeting_row;

  update public.meeting_reminders
  set remind_at = p_start - interval '10 minutes',
      status = 'pending',
      sent_at = null
  where meeting_id = p_meeting_id
    and status in ('pending', 'sent');

  perform public.meeting_write_audit(p_meeting_id, 'meeting.updated', null);
  return meeting_row;
end;
$$;

create or replace function public.cancel_meeting(p_meeting_id uuid)
returns public.meetings
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  meeting_row public.meetings%rowtype;
begin
  if not public.meeting_account_ready() then
    raise exception 'Meetings are not available for this account.';
  end if;

  select * into meeting_row from public.meetings where id = p_meeting_id for update;
  if not found or meeting_row.host_user_id <> auth.uid() then
    raise exception 'This meeting is not available.';
  end if;
  if meeting_row.status in ('completed', 'cancelled') then
    return meeting_row;
  end if;

  update public.meetings
  set status = 'cancelled', ended_at = timezone('utc', now()), updated_at = timezone('utc', now())
  where id = p_meeting_id
  returning * into meeting_row;

  update public.meeting_reminders
  set status = 'cancelled'
  where meeting_id = p_meeting_id and status = 'pending';

  update public.meeting_invitations
  set status = 'revoked', responded_at = timezone('utc', now())
  where meeting_id = p_meeting_id and status = 'pending';

  update public.meeting_connection_sessions
  set status = 'revoked', revoked_at = timezone('utc', now())
  where meeting_id = p_meeting_id and status in ('issued', 'connected');

  perform public.meeting_enqueue_media_command(p_meeting_id, 'delete_room', null);
  perform public.meeting_write_audit(p_meeting_id, 'meeting.cancelled', null);
  return meeting_row;
end;
$$;

create or replace function public.respond_meeting_invitation(p_meeting_id uuid, p_accept boolean)
returns public.meeting_invitations
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  invitation_row public.meeting_invitations%rowtype;
begin
  if not public.meeting_account_ready() then
    raise exception 'Meetings are not available for this account.';
  end if;
  if not public.can_access_meeting(p_meeting_id) then
    raise exception 'This meeting is not available.';
  end if;

  update public.meeting_invitations
  set status = case when coalesce(p_accept, false) then 'accepted' else 'declined' end,
      responded_at = timezone('utc', now())
  where meeting_id = p_meeting_id
    and invitee_id = auth.uid()
    and status = 'pending'
  returning * into invitation_row;

  if not found then
    raise exception 'That invitation is not available.';
  end if;

  return invitation_row;
end;
$$;

create or replace function public.set_raise_hand(p_meeting_id uuid, p_raised boolean)
returns public.meeting_participants
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  participant_row public.meeting_participants%rowtype;
begin
  if not public.meeting_account_ready() then
    raise exception 'Meetings are not available for this account.';
  end if;

  update public.meeting_participants
  set hand_raised = coalesce(p_raised, false)
  where meeting_id = p_meeting_id
    and user_id = auth.uid()
    and admission_state = 'admitted'
  returning * into participant_row;

  if not found then
    raise exception 'This meeting is not available.';
  end if;
  return participant_row;
end;
$$;

create or replace function public.set_meeting_lock(p_meeting_id uuid, p_locked boolean)
returns public.meetings
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  meeting_row public.meetings%rowtype;
begin
  if not public.meeting_account_ready() then
    raise exception 'Meetings are not available for this account.';
  end if;

  update public.meetings
  set locked = coalesce(p_locked, false), updated_at = timezone('utc', now())
  where id = p_meeting_id
    and host_user_id = auth.uid()
    and status in ('waiting', 'active')
  returning * into meeting_row;

  if not found then
    raise exception 'This meeting is not available.';
  end if;
  perform public.meeting_write_audit(p_meeting_id, case when meeting_row.locked then 'meeting.locked' else 'meeting.unlocked' end, null);
  return meeting_row;
end;
$$;

create or replace function public.remove_meeting_participant(p_meeting_id uuid, p_user_id uuid)
returns public.meeting_participants
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  meeting_row public.meetings%rowtype;
  participant_row public.meeting_participants%rowtype;
  identity text;
begin
  if not public.meeting_account_ready() then
    raise exception 'Meetings are not available for this account.';
  end if;

  select * into meeting_row from public.meetings where id = p_meeting_id for update;
  if not found
    or (
      auth.uid() is distinct from meeting_row.host_user_id
      and auth.uid() is distinct from meeting_row.cohost_user_id
    )
  then
    raise exception 'This meeting is not available.';
  end if;
  if p_user_id = meeting_row.host_user_id then
    raise exception 'The host cannot be removed.';
  end if;

  update public.meeting_participants
  set admission_state = 'removed',
      removed_at = timezone('utc', now()),
      left_at = timezone('utc', now()),
      hand_raised = false
  where meeting_id = p_meeting_id
    and user_id = p_user_id
  returning * into participant_row;

  if not found then
    raise exception 'That participant is not available.';
  end if;

  for identity in
    select livekit_identity
    from public.meeting_connection_sessions
    where meeting_id = p_meeting_id
      and user_id = p_user_id
      and status in ('issued', 'connected')
  loop
    perform public.meeting_enqueue_media_command(p_meeting_id, 'remove_participant', identity);
  end loop;

  update public.meeting_connection_sessions
  set status = 'revoked', revoked_at = timezone('utc', now())
  where meeting_id = p_meeting_id
    and user_id = p_user_id
    and status in ('issued', 'connected');

  perform public.meeting_write_audit(p_meeting_id, 'meeting.removed', null);
  return participant_row;
end;
$$;

create or replace function public.transfer_meeting_host(p_meeting_id uuid, p_user_id uuid)
returns public.meetings
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  meeting_row public.meetings%rowtype;
begin
  if not public.meeting_account_ready() then
    raise exception 'Meetings are not available for this account.';
  end if;

  select * into meeting_row from public.meetings where id = p_meeting_id for update;
  if not found or meeting_row.host_user_id <> auth.uid() then
    raise exception 'This meeting is not available.';
  end if;
  if not exists (
    select 1 from public.meeting_participants
    where meeting_id = p_meeting_id and user_id = p_user_id and admission_state = 'admitted'
  ) then
    raise exception 'That participant is not available.';
  end if;

  update public.meeting_participants
  set participant_role = 'participant'
  where meeting_id = p_meeting_id and user_id = auth.uid();

  update public.meeting_participants
  set participant_role = 'host'
  where meeting_id = p_meeting_id and user_id = p_user_id;

  update public.meetings
  set host_user_id = p_user_id,
      cohost_user_id = case when cohost_user_id = p_user_id then null else cohost_user_id end,
      updated_at = timezone('utc', now())
  where id = p_meeting_id
  returning * into meeting_row;

  perform public.meeting_write_audit(p_meeting_id, 'meeting.host_transferred', null);
  return meeting_row;
end;
$$;

create or replace function public.set_meeting_cohost(p_meeting_id uuid, p_user_id uuid, p_enabled boolean)
returns public.meetings
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  meeting_row public.meetings%rowtype;
begin
  if not public.meeting_account_ready() then
    raise exception 'Meetings are not available for this account.';
  end if;

  select * into meeting_row from public.meetings where id = p_meeting_id for update;
  if not found or meeting_row.host_user_id <> auth.uid() then
    raise exception 'This meeting is not available.';
  end if;
  if p_user_id = auth.uid() then
    raise exception 'The host cannot be assigned as co-host.';
  end if;

  if coalesce(p_enabled, false) then
    if not exists (
      select 1 from public.meeting_participants
      where meeting_id = p_meeting_id and user_id = p_user_id and admission_state = 'admitted'
    ) then
      raise exception 'That participant is not available.';
    end if;
    update public.meeting_participants
    set participant_role = 'participant'
    where meeting_id = p_meeting_id and participant_role = 'cohost';
    update public.meeting_participants
    set participant_role = 'cohost'
    where meeting_id = p_meeting_id and user_id = p_user_id;
    update public.meetings
    set cohost_user_id = p_user_id, updated_at = timezone('utc', now())
    where id = p_meeting_id
    returning * into meeting_row;
  else
    update public.meeting_participants
    set participant_role = 'participant'
    where meeting_id = p_meeting_id and user_id = p_user_id and participant_role = 'cohost';
    update public.meetings
    set cohost_user_id = null, updated_at = timezone('utc', now())
    where id = p_meeting_id
    returning * into meeting_row;
  end if;

  perform public.meeting_write_audit(p_meeting_id, 'meeting.cohost_changed', null);
  return meeting_row;
end;
$$;

create or replace function public.end_meeting_for_everyone(p_meeting_id uuid)
returns public.meetings
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  meeting_row public.meetings%rowtype;
begin
  if not public.meeting_account_ready() then
    raise exception 'Meetings are not available for this account.';
  end if;

  select * into meeting_row from public.meetings where id = p_meeting_id for update;
  if not found
    or (
      auth.uid() is distinct from meeting_row.host_user_id
      and auth.uid() is distinct from meeting_row.cohost_user_id
    )
  then
    raise exception 'This meeting is not available.';
  end if;
  if meeting_row.status in ('completed', 'cancelled') then
    return meeting_row;
  end if;

  update public.meetings
  set status = 'completed', ended_at = timezone('utc', now()), updated_at = timezone('utc', now())
  where id = p_meeting_id
  returning * into meeting_row;

  update public.meeting_connection_sessions
  set status = 'revoked', revoked_at = timezone('utc', now())
  where meeting_id = p_meeting_id and status in ('issued', 'connected');

  perform public.meeting_enqueue_media_command(p_meeting_id, 'delete_room', null);
  perform public.meeting_write_audit(p_meeting_id, 'meeting.ended', null);
  return meeting_row;
end;
$$;

create or replace function public.reconcile_meeting_timeouts()
returns integer
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  changed integer := 0;
  call_row public.call_sessions%rowtype;
  request_row public.meeting_waiting_requests%rowtype;
begin
  for call_row in
    select * from public.call_sessions
    where status = 'ringing' and timeout_at <= timezone('utc', now())
    for update
  loop
    update public.call_sessions
    set status = 'missed', ended_at = timezone('utc', now())
    where id = call_row.id;
    update public.meetings
    set status = 'cancelled', ended_at = timezone('utc', now()), updated_at = timezone('utc', now())
    where id = call_row.meeting_id and status not in ('completed', 'cancelled');
    perform public.meeting_enqueue_media_command(call_row.meeting_id, 'delete_room', null);
    changed := changed + 1;
  end loop;

  for request_row in
    select * from public.meeting_waiting_requests
    where status = 'pending' and expires_at <= timezone('utc', now())
    for update
  loop
    update public.meeting_waiting_requests
    set status = 'expired', decided_at = timezone('utc', now())
    where id = request_row.id;
    update public.meeting_participants
    set admission_state = 'left', left_at = timezone('utc', now())
    where meeting_id = request_row.meeting_id
      and user_id = request_row.requester_id
      and admission_state = 'waiting';
    changed := changed + 1;
  end loop;

  return changed;
end;
$$;

create or replace function public.issue_meeting_connection_session(p_meeting_id uuid)
returns public.meeting_connection_sessions
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  meeting_row public.meetings%rowtype;
  participant_row public.meeting_participants%rowtype;
  session_row public.meeting_connection_sessions%rowtype;
  identity text;
begin
  if not public.meeting_account_ready() then
    raise exception 'Meetings are not available for this account.';
  end if;
  if not public.consume_meeting_limit('token_issue', 20, 60) then
    raise exception 'Too many meeting token requests. Try again shortly.';
  end if;

  perform public.reconcile_meeting_timeouts();

  select * into meeting_row from public.meetings where id = p_meeting_id for update;
  if not found or meeting_row.status not in ('waiting', 'active') then
    raise exception 'This meeting is not available.';
  end if;
  if not public.can_access_conversation(meeting_row.conversation_id) then
    raise exception 'This conversation is not available.';
  end if;

  select * into participant_row
  from public.meeting_participants
  where meeting_id = p_meeting_id and user_id = auth.uid();

  if not found or participant_row.admission_state is distinct from 'admitted' or participant_row.removed_at is not null then
    raise exception 'This meeting is not available.';
  end if;

  for identity in
    select livekit_identity
    from public.meeting_connection_sessions
    where meeting_id = p_meeting_id
      and user_id = auth.uid()
      and status in ('issued', 'connected')
  loop
    perform public.meeting_enqueue_media_command(p_meeting_id, 'remove_participant', identity);
  end loop;

  update public.meeting_connection_sessions
  set status = 'revoked', revoked_at = timezone('utc', now())
  where meeting_id = p_meeting_id
    and user_id = auth.uid()
    and status in ('issued', 'connected');

  identity := 'mcs_' || replace(gen_random_uuid()::text, '-', '');

  insert into public.meeting_connection_sessions (
    meeting_id, user_id, livekit_identity, status, expires_at
  ) values (
    p_meeting_id, auth.uid(), identity, 'issued', timezone('utc', now()) + interval '60 seconds'
  ) returning * into session_row;

  return session_row;
end;
$$;

create or replace function public.get_meeting(p_meeting_id uuid)
returns public.meetings
language plpgsql
stable
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  meeting_row public.meetings%rowtype;
begin
  if not public.can_access_meeting(p_meeting_id) then
    raise exception 'This meeting is not available.';
  end if;
  select * into meeting_row from public.meetings where id = p_meeting_id;
  return meeting_row;
end;
$$;

create or replace function public.list_meetings(
  p_conversation_id uuid default null,
  p_limit integer default 20,
  p_before timestamptz default null,
  p_before_id uuid default null
)
returns setof public.meetings
language plpgsql
stable
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  clean_limit integer := least(greatest(coalesce(p_limit, 20), 1), 50);
begin
  if not public.meeting_account_ready() then
    raise exception 'Meetings are not available for this account.';
  end if;

  return query
  select meetings.*
  from public.meetings
  where public.can_access_meeting(meetings.id)
    and (p_conversation_id is null or meetings.conversation_id = p_conversation_id)
    and (
      p_before is null
      or meetings.created_at < p_before
      or (meetings.created_at = p_before and meetings.id < p_before_id)
    )
  order by meetings.created_at desc, meetings.id desc
  limit clean_limit;
end;
$$;

alter function public.meeting_account_ready() owner to postgres;
alter function public.meeting_new_room_name() owner to postgres;
alter function public.consume_meeting_limit(text, integer, integer) owner to postgres;
alter function public.meeting_write_audit(uuid, text, text) owner to postgres;
alter function public.meeting_enqueue_media_command(uuid, text, text) owner to postgres;
alter function public.meeting_history_visible(uuid) owner to postgres;
alter function public.can_access_meeting(uuid) owner to postgres;
alter function public.start_direct_call(uuid, text) owner to postgres;
alter function public.accept_direct_call(uuid, text) owner to postgres;
alter function public.decline_direct_call(uuid) owner to postgres;
alter function public.cancel_direct_call(uuid) owner to postgres;
alter function public.end_direct_call(uuid) owner to postgres;
alter function public.start_conversation_meeting(uuid, text, boolean) owner to postgres;
alter function public.join_meeting(uuid) owner to postgres;
alter function public.request_meeting_admission(uuid) owner to postgres;
alter function public.admit_meeting_participant(uuid, uuid) owner to postgres;
alter function public.reject_meeting_participant(uuid, uuid) owner to postgres;
alter function public.leave_meeting(uuid) owner to postgres;
alter function public.schedule_meeting(uuid, text, text, timestamptz, timestamptz, text, boolean, uuid[]) owner to postgres;
alter function public.update_scheduled_meeting(uuid, text, text, timestamptz, timestamptz, text, boolean) owner to postgres;
alter function public.cancel_meeting(uuid) owner to postgres;
alter function public.respond_meeting_invitation(uuid, boolean) owner to postgres;
alter function public.set_raise_hand(uuid, boolean) owner to postgres;
alter function public.set_meeting_lock(uuid, boolean) owner to postgres;
alter function public.remove_meeting_participant(uuid, uuid) owner to postgres;
alter function public.transfer_meeting_host(uuid, uuid) owner to postgres;
alter function public.set_meeting_cohost(uuid, uuid, boolean) owner to postgres;
alter function public.end_meeting_for_everyone(uuid) owner to postgres;
alter function public.reconcile_meeting_timeouts() owner to postgres;
alter function public.issue_meeting_connection_session(uuid) owner to postgres;
alter function public.get_meeting(uuid) owner to postgres;
alter function public.list_meetings(uuid, integer, timestamptz, uuid) owner to postgres;

revoke all on function public.meeting_account_ready() from public, anon;
revoke all on function public.meeting_new_room_name() from public, anon, authenticated;
revoke all on function public.consume_meeting_limit(text, integer, integer) from public, anon, authenticated;
revoke all on function public.meeting_write_audit(uuid, text, text) from public, anon, authenticated;
revoke all on function public.meeting_enqueue_media_command(uuid, text, text) from public, anon, authenticated;
revoke all on function public.meeting_history_visible(uuid) from public, anon;
revoke all on function public.can_access_meeting(uuid) from public, anon;
revoke all on function public.start_direct_call(uuid, text) from public, anon;
revoke all on function public.accept_direct_call(uuid, text) from public, anon;
revoke all on function public.decline_direct_call(uuid) from public, anon;
revoke all on function public.cancel_direct_call(uuid) from public, anon;
revoke all on function public.end_direct_call(uuid) from public, anon;
revoke all on function public.start_conversation_meeting(uuid, text, boolean) from public, anon;
revoke all on function public.join_meeting(uuid) from public, anon;
revoke all on function public.request_meeting_admission(uuid) from public, anon;
revoke all on function public.admit_meeting_participant(uuid, uuid) from public, anon;
revoke all on function public.reject_meeting_participant(uuid, uuid) from public, anon;
revoke all on function public.leave_meeting(uuid) from public, anon;
revoke all on function public.schedule_meeting(uuid, text, text, timestamptz, timestamptz, text, boolean, uuid[]) from public, anon;
revoke all on function public.update_scheduled_meeting(uuid, text, text, timestamptz, timestamptz, text, boolean) from public, anon;
revoke all on function public.cancel_meeting(uuid) from public, anon;
revoke all on function public.respond_meeting_invitation(uuid, boolean) from public, anon;
revoke all on function public.set_raise_hand(uuid, boolean) from public, anon;
revoke all on function public.set_meeting_lock(uuid, boolean) from public, anon;
revoke all on function public.remove_meeting_participant(uuid, uuid) from public, anon;
revoke all on function public.transfer_meeting_host(uuid, uuid) from public, anon;
revoke all on function public.set_meeting_cohost(uuid, uuid, boolean) from public, anon;
revoke all on function public.end_meeting_for_everyone(uuid) from public, anon;
revoke all on function public.reconcile_meeting_timeouts() from public, anon;
revoke all on function public.issue_meeting_connection_session(uuid) from public, anon;
revoke all on function public.get_meeting(uuid) from public, anon;
revoke all on function public.list_meetings(uuid, integer, timestamptz, uuid) from public, anon;

grant execute on function public.meeting_account_ready() to authenticated;
grant execute on function public.meeting_history_visible(uuid) to authenticated;
grant execute on function public.can_access_meeting(uuid) to authenticated;
grant execute on function public.start_direct_call(uuid, text) to authenticated;
grant execute on function public.accept_direct_call(uuid, text) to authenticated;
grant execute on function public.decline_direct_call(uuid) to authenticated;
grant execute on function public.cancel_direct_call(uuid) to authenticated;
grant execute on function public.end_direct_call(uuid) to authenticated;
grant execute on function public.start_conversation_meeting(uuid, text, boolean) to authenticated;
grant execute on function public.join_meeting(uuid) to authenticated;
grant execute on function public.request_meeting_admission(uuid) to authenticated;
grant execute on function public.admit_meeting_participant(uuid, uuid) to authenticated;
grant execute on function public.reject_meeting_participant(uuid, uuid) to authenticated;
grant execute on function public.leave_meeting(uuid) to authenticated;
grant execute on function public.schedule_meeting(uuid, text, text, timestamptz, timestamptz, text, boolean, uuid[]) to authenticated;
grant execute on function public.update_scheduled_meeting(uuid, text, text, timestamptz, timestamptz, text, boolean) to authenticated;
grant execute on function public.cancel_meeting(uuid) to authenticated;
grant execute on function public.respond_meeting_invitation(uuid, boolean) to authenticated;
grant execute on function public.set_raise_hand(uuid, boolean) to authenticated;
grant execute on function public.set_meeting_lock(uuid, boolean) to authenticated;
grant execute on function public.remove_meeting_participant(uuid, uuid) to authenticated;
grant execute on function public.transfer_meeting_host(uuid, uuid) to authenticated;
grant execute on function public.set_meeting_cohost(uuid, uuid, boolean) to authenticated;
grant execute on function public.end_meeting_for_everyone(uuid) to authenticated;
grant execute on function public.reconcile_meeting_timeouts() to authenticated;
grant execute on function public.issue_meeting_connection_session(uuid) to authenticated;
grant execute on function public.get_meeting(uuid) to authenticated;
grant execute on function public.list_meetings(uuid, integer, timestamptz, uuid) to authenticated;

grant select on table public.meetings to authenticated;
grant select on table public.meeting_participants to authenticated;
grant select on table public.meeting_invitations to authenticated;
grant select on table public.meeting_waiting_requests to authenticated;
grant select on table public.call_sessions to authenticated;

drop policy if exists meetings_select on public.meetings;
create policy meetings_select on public.meetings
  for select to authenticated
  using (public.can_access_meeting(id));

drop policy if exists meeting_participants_select on public.meeting_participants;
create policy meeting_participants_select on public.meeting_participants
  for select to authenticated
  using (public.can_access_meeting(meeting_id));

drop policy if exists meeting_invitations_select on public.meeting_invitations;
create policy meeting_invitations_select on public.meeting_invitations
  for select to authenticated
  using (public.can_access_meeting(meeting_id) or invitee_id = auth.uid());

drop policy if exists meeting_waiting_requests_select on public.meeting_waiting_requests;
create policy meeting_waiting_requests_select on public.meeting_waiting_requests
  for select to authenticated
  using (
    requester_id = auth.uid()
    or exists (
      select 1 from public.meetings
      where meetings.id = meeting_id
        and (
          auth.uid() = meetings.host_user_id
          or auth.uid() = meetings.cohost_user_id
        )
    )
  );

drop policy if exists call_sessions_select on public.call_sessions;
create policy call_sessions_select on public.call_sessions
  for select to authenticated
  using (
    public.meeting_account_ready()
    and auth.uid() in (caller_id, callee_id)
    and public.can_access_conversation(conversation_id)
  );

do $publication$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    begin
      alter publication supabase_realtime add table public.meetings;
    exception when duplicate_object then null;
    end;
    begin
      alter publication supabase_realtime add table public.call_sessions;
    exception when duplicate_object then null;
    end;
    begin
      alter publication supabase_realtime add table public.meeting_participants;
    exception when duplicate_object then null;
    end;
    begin
      alter publication supabase_realtime add table public.meeting_waiting_requests;
    exception when duplicate_object then null;
    end;
  end if;
end
$publication$;

commit;
