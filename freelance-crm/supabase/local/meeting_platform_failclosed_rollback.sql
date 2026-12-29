-- Rollback Phase 14P-R69 fail-closed media authorization health.
-- Apply as postgres. Do not run on hosted Supabase.

begin;

drop function if exists public.meeting_media_admission_allowed();
drop function if exists public.get_meeting_media_enforcement_snapshot();
drop function if exists public.set_meeting_media_restart_hold(timestamptz);
drop function if exists public.set_meeting_media_enforcement_deadline(timestamptz);
drop function if exists public.set_meeting_media_startup_state(boolean, boolean, boolean);
drop function if exists public.mark_meeting_media_reconcile_success(text);
drop function if exists public.list_pending_meeting_media_rooms();
drop function if exists public.get_meeting_media_authorization_health();
drop function if exists public.set_meeting_media_fail_closed(boolean, text, boolean);
drop function if exists public.touch_meeting_media_heartbeat(text);
drop table if exists public.meeting_media_authorization_health;

commit;
