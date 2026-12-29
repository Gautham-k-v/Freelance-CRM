-- Rollback Phase 14P-R69-FIX deadline health columns.
-- Apply as postgres. Do not run on hosted Supabase.

begin;

drop function if exists public.meeting_media_admission_allowed();
drop function if exists public.get_meeting_media_enforcement_snapshot();
drop function if exists public.set_meeting_media_restart_hold(timestamptz);
drop function if exists public.set_meeting_media_enforcement_deadline(timestamptz);
drop function if exists public.set_meeting_media_startup_state(boolean, boolean, boolean);
drop function if exists public.mark_meeting_media_reconcile_success(text);

alter table public.meeting_media_authorization_health
  drop column if exists edge_heartbeat_at,
  drop column if exists supervisor_heartbeat_at,
  drop column if exists worker_success_at,
  drop column if exists edge_success_at,
  drop column if exists admission_ready,
  drop column if exists startup_complete,
  drop column if exists recovery_complete,
  drop column if exists enforcement_deadline_at,
  drop column if exists restart_hold_until,
  drop column if exists pending_command_count;

commit;
