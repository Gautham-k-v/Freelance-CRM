-- Phase 14P follow-up authorization, join window, reminders, and host media policy.
-- Apply after meeting_platform_access.sql and meeting_notifications.sql as postgres.
-- Do not run this file on hosted Supabase.

begin;

do $preflight$
begin
  if current_user is distinct from 'postgres' then
    raise exception 'Install meeting follow-up objects as postgres.';
  end if;
  if to_regprocedure('public.join_meeting(uuid)') is null
    or to_regprocedure('public.issue_meeting_connection_session(uuid)') is null
    or to_regprocedure('public.create_notification(uuid,uuid,text,integer,text,text,text,text,text,text)') is null
  then
    raise exception 'Meeting platform or notification helpers are missing.';
  end if;
end
$preflight$;

create or replace function public.meeting_join_window_open(p_meeting public.meetings)
returns boolean
language plpgsql
stable
security definer
set search_path = pg_catalog, public, pg_temp
as $$
begin
  if p_meeting.status in ('waiting', 'active') then
    return true;
  end if;
  if p_meeting.status is distinct from 'scheduled' then
    return false;
  end if;
  if p_meeting.scheduled_start is null or p_meeting.scheduled_end is null then
    return false;
  end if;
  return timezone('utc', now()) >= p_meeting.scheduled_start - interval '10 minutes'
    and timezone('utc', now()) <= p_meeting.scheduled_end;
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
  if not public.meeting_join_window_open(meeting_row) then
    raise exception 'This meeting is not open for joining yet.';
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

  if meeting_row.status = 'scheduled' then
    update public.meetings
    set status = case when waiting_room then 'waiting' else 'active' end,
        started_at = coalesce(started_at, timezone('utc', now())),
        updated_at = timezone('utc', now())
    where id = p_meeting_id
    returning * into meeting_row;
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
  had_session boolean := false;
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

  select exists (
    select 1
    from public.meeting_connection_sessions
    where meeting_id = p_meeting_id
      and user_id = auth.uid()
      and status in ('issued', 'connected', 'revoked')
  ) into had_session;

  -- Locked meetings still allow already-admitted participants to reconnect.
  if meeting_row.locked and not had_session and participant_row.joined_at is null then
    raise exception 'This meeting is locked.';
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

create or replace function public.cancel_meeting_admission(p_meeting_id uuid)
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
  set admission_state = 'left',
      left_at = timezone('utc', now())
  where meeting_id = p_meeting_id
    and user_id = auth.uid()
    and admission_state = 'waiting'
  returning * into participant_row;

  if not found then
    raise exception 'That admission request is not available.';
  end if;

  update public.meeting_waiting_requests
  set status = 'cancelled', decided_at = timezone('utc', now())
  where meeting_id = p_meeting_id
    and requester_id = auth.uid()
    and status = 'pending';

  perform public.meeting_write_audit(p_meeting_id, 'meeting.admission_cancelled', null);
  return participant_row;
end;
$$;

create or replace function public.set_meeting_screen_share_policy(p_meeting_id uuid, p_policy text)
returns public.meetings
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  meeting_row public.meetings%rowtype;
  clean_policy text := lower(btrim(coalesce(p_policy, '')));
begin
  if not public.meeting_account_ready() then
    raise exception 'Meetings are not available for this account.';
  end if;
  if clean_policy not in ('host_only', 'everyone', 'disabled') then
    raise exception 'The screen-sharing policy is not valid.';
  end if;

  update public.meetings
  set screen_share_policy = clean_policy,
      updated_at = timezone('utc', now())
  where id = p_meeting_id
    and host_user_id = auth.uid()
    and status in ('waiting', 'active')
  returning * into meeting_row;

  if not found then
    raise exception 'This meeting is not available.';
  end if;

  perform public.meeting_write_audit(p_meeting_id, 'meeting.screen_share_policy', clean_policy);
  return meeting_row;
end;
$$;

create or replace function public.deliver_meeting_reminders()
returns integer
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  reminder_row public.meeting_reminders%rowtype;
  meeting_row public.meetings%rowtype;
  recipient_role text;
  link text;
  delivered integer := 0;
begin
  if current_user is distinct from 'postgres' and auth.role() is distinct from 'service_role' then
    raise exception 'Meeting reminders can be delivered only by a trusted worker.';
  end if;

  for reminder_row in
    select *
    from public.meeting_reminders
    where status = 'pending'
      and remind_at <= timezone('utc', now())
    for update skip locked
  loop
    select * into meeting_row from public.meetings where id = reminder_row.meeting_id;
    if not found or meeting_row.status in ('cancelled', 'completed') then
      update public.meeting_reminders
      set status = 'cancelled'
      where id = reminder_row.id;
      continue;
    end if;

    if not exists (
      select 1 from public.profiles
      where id = reminder_row.recipient_id and status = 'active'
    ) then
      update public.meeting_reminders
      set status = 'cancelled'
      where id = reminder_row.id;
      continue;
    end if;

    if meeting_row.kind = 'group' and not exists (
      select 1 from public.conversation_members
      where conversation_id = meeting_row.conversation_id
        and user_id = reminder_row.recipient_id
        and left_at is null
    ) then
      update public.meeting_reminders
      set status = 'cancelled'
      where id = reminder_row.id;
      continue;
    end if;

    select role into recipient_role from public.profiles where id = reminder_row.recipient_id;
    link := case recipient_role
      when 'client' then '/portal/messages'
      when 'developer' then '/work/messages'
      when 'employer' then '/company/messages'
      else '/messages'
    end;

    perform public.create_notification(
      reminder_row.recipient_id,
      meeting_row.host_user_id,
      'meeting.reminder',
      null,
      'meetings',
      replace(meeting_row.id::text, '-', ''),
      'Meeting reminder',
      'A scheduled meeting is starting soon.',
      link,
      'meeting.reminder:' || reminder_row.id::text
    );

    update public.meeting_reminders
    set status = 'sent', sent_at = timezone('utc', now())
    where id = reminder_row.id;
    delivered := delivered + 1;
  end loop;

  return delivered;
end;
$$;

create or replace function public.notify_meeting_invitation()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  meeting_row public.meetings%rowtype;
  recipient_role text;
  link text := '/messages';
begin
  select * into meeting_row from public.meetings where id = new.meeting_id;
  if not found then
    return new;
  end if;

  select role into recipient_role from public.profiles where id = new.invitee_id;
  if recipient_role = 'client' then
    link := '/portal/messages';
  elsif recipient_role = 'developer' then
    link := '/work/messages';
  elsif recipient_role = 'employer' then
    link := '/company/messages';
  end if;

  if tg_op = 'INSERT' then
    perform public.create_notification(
      new.invitee_id,
      meeting_row.host_user_id,
      'meeting.invitation',
      null,
      'meetings',
      replace(meeting_row.id::text, '-', ''),
      'Meeting invitation',
      'Open Messages to accept or decline.',
      link,
      'meeting.invitation:' || new.id::text
    );
  elsif new.status = 'revoked' and old.status is distinct from 'revoked' then
    perform public.create_notification(
      new.invitee_id,
      meeting_row.host_user_id,
      'meeting.cancelled',
      null,
      'meetings',
      replace(meeting_row.id::text, '-', ''),
      'Meeting cancelled',
      'A scheduled meeting was cancelled.',
      link,
      'meeting.cancelled:' || new.id::text
    );
  end if;
  return new;
end;
$$;

drop trigger if exists meeting_invitations_notify on public.meeting_invitations;
create trigger meeting_invitations_notify
after insert or update of status on public.meeting_invitations
for each row execute function public.notify_meeting_invitation();

alter function public.meeting_join_window_open(public.meetings) owner to postgres;
alter function public.join_meeting(uuid) owner to postgres;
alter function public.issue_meeting_connection_session(uuid) owner to postgres;
alter function public.cancel_meeting_admission(uuid) owner to postgres;
alter function public.set_meeting_screen_share_policy(uuid, text) owner to postgres;
alter function public.deliver_meeting_reminders() owner to postgres;
alter function public.notify_meeting_invitation() owner to postgres;

revoke all on function public.meeting_join_window_open(public.meetings) from public, anon, authenticated;
revoke all on function public.cancel_meeting_admission(uuid) from public, anon;
revoke all on function public.set_meeting_screen_share_policy(uuid, text) from public, anon;
revoke all on function public.deliver_meeting_reminders() from public, anon, authenticated;
revoke all on function public.notify_meeting_invitation() from public, anon, authenticated;

grant execute on function public.cancel_meeting_admission(uuid) to authenticated;
grant execute on function public.set_meeting_screen_share_policy(uuid, text) to authenticated;
grant execute on function public.deliver_meeting_reminders() to service_role;

commit;
