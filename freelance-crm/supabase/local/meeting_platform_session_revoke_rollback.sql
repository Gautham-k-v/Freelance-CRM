-- Reverse Phase 14P session-revocation helper to the follow-up definition.
-- Apply only on freelance_crm_concurrency_test as postgres.

begin;

do $preflight$
begin
  if current_user is distinct from 'postgres' then
    raise exception 'Roll back meeting session revocation as postgres.';
  end if;
  if current_database() is distinct from 'freelance_crm_concurrency_test' then
    raise exception 'Meeting session revocation rollback is allowed only on freelance_crm_concurrency_test.';
  end if;
end
$preflight$;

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

  if meeting_row.locked and not had_session and participant_row.joined_at is null then
    raise exception 'This meeting is locked.';
  end if;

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

alter function public.issue_meeting_connection_session(uuid) owner to postgres;
revoke all on function public.issue_meeting_connection_session(uuid) from public, anon;
grant execute on function public.issue_meeting_connection_session(uuid) to authenticated;

commit;
