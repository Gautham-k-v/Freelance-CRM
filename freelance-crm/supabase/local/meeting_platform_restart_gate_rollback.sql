-- Rollback Phase 14P-O restart admission gate columns.
-- Apply as postgres. Do not run on hosted Supabase.

begin;

drop function if exists public.set_meeting_media_livekit_identity(text, boolean);

alter table public.meeting_media_authorization_health
  drop column if exists livekit_started_at,
  drop column if exists restart_restore_complete;

commit;
