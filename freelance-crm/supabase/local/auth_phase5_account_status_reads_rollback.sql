-- Rollback for supabase/local/auth_phase5_account_status_reads.sql.
-- Restores the previous salary_records_select and grants_select policies.
-- Do not run this file on hosted Supabase.

begin;

drop policy if exists salary_records_select on public.salary_records;
create policy salary_records_select on public.salary_records
  for select to authenticated
  using (
    public.is_admin()
    or (
      employee_user_id = auth.uid()
      and public.app_role() = 'developer'
    )
  );

drop policy if exists grants_select on public.access_grants;
create policy grants_select on public.access_grants
  for select to authenticated
  using (
    user_id = auth.uid()
    or public.is_admin()
  );

commit;
