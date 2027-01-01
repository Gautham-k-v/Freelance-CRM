-- Disposable rollback for Phase 17 client publication privacy.
-- Restore the previous client select policy. Do not run this on working-local
-- unless a later authorized rollback is required. Prefer the disposable database.

begin;

do $$
begin
  if current_database() is distinct from 'freelance_crm_concurrency_test' then
    raise exception 'Phase 17 client privacy rollback is limited to freelance_crm_concurrency_test.';
  end if;
end $$;

drop function if exists public.client_read_published_github_activity(integer);

drop policy if exists project_github_activity_client_select on public.project_github_activity;
create policy project_github_activity_client_select on public.project_github_activity
  for select to authenticated
  using (
    public.app_role() = 'client'
    and public.profile_status() = 'active'
    and client_visible = true
    and exists (
      select 1
      from public.projects
      where projects.id = project_github_activity.project_id
        and projects.client_user_id = auth.uid()
    )
  );

commit;
