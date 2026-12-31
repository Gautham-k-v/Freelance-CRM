-- Disposable rollback for Phase 17 GitHub synchronization.
-- Demonstrate only on freelance_crm_concurrency_test.
-- Do not run this file on working-local or hosted Supabase.

begin;

do $$
begin
  if current_database() is distinct from 'freelance_crm_concurrency_test' then
    raise exception 'Phase 17 GitHub rollback is limited to freelance_crm_concurrency_test.';
  end if;
end $$;

drop trigger if exists project_github_activity_protect_publication on public.project_github_activity;

drop function if exists public.client_read_published_github_activity(integer);
drop function if exists public.claim_github_sync_jobs(integer);
drop function if exists public.github_unpublish_activity(uuid);
drop function if exists public.github_publish_activity(uuid, text);
drop function if exists public.github_fail_project_sync(integer, text);
drop function if exists public.github_finish_project_sync(integer, text, text, bigint);
drop function if exists public.github_upsert_activity(integer, text, text, text, text, timestamptz, text, text);
drop function if exists public.github_claim_project_sync(integer);
drop function if exists public.github_disconnect_project(integer);
drop function if exists public.github_connect_project(integer, text, text, bigint);
drop function if exists public.github_notify_admins(text, integer, text, text, text);
drop function if exists public.github_activity_protect_publication();
drop function if exists public.github_sanitize_text(text, integer);
drop function if exists public.github_trusted_worker();
drop table if exists public.project_github_publication_audit;
drop table if exists public.project_github_sync_jobs;

alter table public.project_github_activity drop constraint if exists project_github_activity_client_summary_check;
alter table public.project_github_activity drop column if exists client_summary;

alter table public.project_github_connections drop constraint if exists project_github_connections_last_sync_status_check;
alter table public.project_github_connections drop constraint if exists project_github_connections_last_error_code_check;
alter table public.project_github_connections drop constraint if exists project_github_connections_sync_attempt_count_check;
alter table public.project_github_connections drop column if exists last_synced_at;
alter table public.project_github_connections drop column if exists last_sync_status;
alter table public.project_github_connections drop column if exists last_error_code;
alter table public.project_github_connections drop column if exists sync_lease_until;
alter table public.project_github_connections drop column if exists sync_attempt_count;
alter table public.project_github_connections drop column if exists next_sync_at;

delete from public.notification_event_catalog
where event_type in ('github.activity_published', 'github.sync_failed', 'github.authorization_revoked');

commit;
