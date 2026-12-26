-- Rollback for working-local Phase 11B administrator approval objects.
-- Do not run this file on hosted Supabase.
-- Existing account statuses, Google authentication, and registration objects
-- are left unchanged.

begin;

drop trigger if exists record_account_lifecycle_change on public.profiles;
drop trigger if exists profiles_guard_status_cas on public.profiles;
drop function if exists public.record_account_lifecycle_change();
drop function if exists public.profiles_guard_status_cas();
drop function if exists public.cleanup_unfinished_registration_records(uuid);
drop function if exists public.admin_apply_account_status(uuid, text, text, text);
drop function if exists public.admin_list_account_readiness(uuid[]);
drop function if exists public.account_approval_ineligible_reason(uuid);
drop table if exists public.account_lifecycle_audit;

drop policy if exists notifications_select on public.notifications;
create policy notifications_select on public.notifications
  for select to authenticated
  using (
    recipient_user_id = auth.uid()
    and public.app_role() in ('admin', 'client', 'developer')
    and public.profile_status() = 'active'
  );

drop policy if exists notifications_mark_read on public.notifications;
create policy notifications_mark_read on public.notifications
  for update to authenticated
  using (
    recipient_user_id = auth.uid()
    and read_at is null
    and public.app_role() in ('admin', 'client', 'developer')
    and public.profile_status() = 'active'
  )
  with check (
    recipient_user_id = auth.uid()
    and read_at is not null
    and public.app_role() in ('admin', 'client', 'developer')
    and public.profile_status() = 'active'
  );

commit;
