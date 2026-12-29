-- Reverse Phase 14P follow-up objects.
-- Apply only on freelance_crm_concurrency_test as postgres.

begin;

do $preflight$
begin
  if current_user is distinct from 'postgres' then
    raise exception 'Roll back meeting follow-up objects as postgres.';
  end if;
  if current_database() is distinct from 'freelance_crm_concurrency_test' then
    raise exception 'Meeting follow-up rollback is allowed only on freelance_crm_concurrency_test.';
  end if;
end
$preflight$;

drop trigger if exists meeting_invitations_notify on public.meeting_invitations;
drop function if exists public.notify_meeting_invitation();
drop function if exists public.deliver_meeting_reminders();
drop function if exists public.set_meeting_screen_share_policy(uuid, text);
drop function if exists public.cancel_meeting_admission(uuid);
drop function if exists public.meeting_join_window_open(public.meetings);

commit;
