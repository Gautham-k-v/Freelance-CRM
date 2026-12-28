-- Reverse Phase 14P-B meeting schema.
-- Apply only on a disposable database as postgres.
-- Do not run this file on working-local or hosted Supabase.
-- Meeting rows created after installation are removed with these tables.

begin;

do $preflight$
begin
  if current_user is distinct from 'postgres' then
    raise exception 'Roll back the meeting schema as postgres.';
  end if;

  if current_database() is distinct from 'freelance_crm_concurrency_test' then
    raise exception 'Meeting schema rollback is allowed only on freelance_crm_concurrency_test.';
  end if;
end
$preflight$;

drop policy if exists meetings_select on public.meetings;
drop policy if exists meeting_participants_select on public.meeting_participants;
drop policy if exists meeting_invitations_select on public.meeting_invitations;
drop policy if exists meeting_waiting_requests_select on public.meeting_waiting_requests;
drop policy if exists call_sessions_select on public.call_sessions;

drop trigger if exists meeting_invitations_notify on public.meeting_invitations;
drop function if exists public.notify_meeting_invitation();
drop function if exists public.deliver_meeting_reminders();
drop function if exists public.set_meeting_screen_share_policy(uuid, text);
drop function if exists public.cancel_meeting_admission(uuid);
drop function if exists public.meeting_join_window_open(public.meetings);
drop function if exists public.list_allowed_meeting_identities();
drop function if exists public.list_open_meeting_rooms();
drop function if exists public.list_meetings(uuid, integer, timestamptz, uuid);
drop function if exists public.get_meeting(uuid);
drop function if exists public.issue_meeting_connection_session(uuid);
drop function if exists public.reconcile_meeting_timeouts();
drop function if exists public.end_meeting_for_everyone(uuid);
drop function if exists public.set_meeting_cohost(uuid, uuid, boolean);
drop function if exists public.transfer_meeting_host(uuid, uuid);
drop function if exists public.remove_meeting_participant(uuid, uuid);
drop function if exists public.set_meeting_lock(uuid, boolean);
drop function if exists public.set_raise_hand(uuid, boolean);
drop function if exists public.respond_meeting_invitation(uuid, boolean);
drop function if exists public.cancel_meeting(uuid);
drop function if exists public.update_scheduled_meeting(uuid, text, text, timestamptz, timestamptz, text, boolean);
drop function if exists public.schedule_meeting(uuid, text, text, timestamptz, timestamptz, text, boolean, uuid[]);
drop function if exists public.reject_meeting_participant(uuid, uuid);
drop function if exists public.admit_meeting_participant(uuid, uuid);
drop function if exists public.request_meeting_admission(uuid);
drop function if exists public.leave_meeting(uuid);
drop function if exists public.join_meeting(uuid);
drop function if exists public.start_conversation_meeting(uuid, text, boolean);
drop function if exists public.end_direct_call(uuid);
drop function if exists public.cancel_direct_call(uuid);
drop function if exists public.decline_direct_call(uuid);
drop function if exists public.accept_direct_call(uuid, text);
drop function if exists public.start_direct_call(uuid, text);
drop function if exists public.can_access_meeting(uuid);
drop function if exists public.meeting_history_visible(uuid);
drop function if exists public.consume_meeting_limit(text, integer, integer);
drop function if exists public.meeting_write_audit(uuid, text, text);
drop function if exists public.meeting_enqueue_media_command(uuid, text, text);
drop function if exists public.meeting_new_room_name();
drop function if exists public.meeting_account_ready();

drop table if exists public.meeting_rate_limits;
drop table if exists public.meeting_reminders;
drop table if exists public.meeting_media_commands;
drop table if exists public.meeting_webhook_events;
drop table if exists public.meeting_audit_events;
drop table if exists public.meeting_connection_sessions;
drop table if exists public.call_sessions;
drop table if exists public.meeting_waiting_requests;
drop table if exists public.meeting_invitations;
drop table if exists public.meeting_participants;
drop table if exists public.meetings;

commit;
