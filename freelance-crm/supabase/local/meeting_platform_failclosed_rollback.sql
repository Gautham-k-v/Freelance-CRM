-- Rollback Phase 14P-R69 fail-closed media authorization health.
-- Apply as postgres. Do not run on hosted Supabase.

begin;

drop function if exists public.list_pending_meeting_media_rooms();
drop function if exists public.get_meeting_media_authorization_health();
drop function if exists public.set_meeting_media_fail_closed(boolean, text, boolean);
drop function if exists public.touch_meeting_media_heartbeat(text);
drop table if exists public.meeting_media_authorization_health;

commit;
