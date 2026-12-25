-- Authentication Phase 5: inactive and pending accounts must not keep salary or grant reads.
-- Run on working-local postgres and freelance_crm_concurrency_test only.
-- Do not run this file on hosted Supabase.
--
-- salary_records_select let a developer read their own salary rows from app_role() alone.
-- grants_select let any signed-in user read their own access_grants rows from auth.uid() alone.
-- is_admin() already requires an active admin. The self-read branches did not require active status.
-- This file replaces only those two SELECT policies. It does not change app_role().

begin;

do $preflight$
begin
  if current_database() not in ('postgres', 'freelance_crm_concurrency_test') then
    raise exception 'Run this file only on working-local postgres or freelance_crm_concurrency_test. Current database is %.', current_database();
  end if;

  if to_regclass('public.salary_records') is null
    or to_regclass('public.access_grants') is null
    or to_regprocedure('public.is_admin()') is null
    or to_regprocedure('public.app_role()') is null
    or to_regprocedure('public.profile_status()') is null
  then
    raise exception 'salary_records, access_grants, is_admin(), app_role(), or profile_status() was not found.';
  end if;
end
$preflight$;

drop policy if exists salary_records_select on public.salary_records;
create policy salary_records_select on public.salary_records
  for select to authenticated
  using (
    public.is_admin()
    or (
      employee_user_id = auth.uid()
      and public.app_role() = 'developer'
      and public.profile_status() = 'active'
    )
  );

drop policy if exists grants_select on public.access_grants;
create policy grants_select on public.access_grants
  for select to authenticated
  using (
    public.is_admin()
    or (
      user_id = auth.uid()
      and public.profile_status() = 'active'
    )
  );

comment on policy salary_records_select on public.salary_records is
  'An active admin can read every salary record. An active developer can read only rows for their own user id.';

comment on policy grants_select on public.access_grants is
  'An active admin can read every access grant. An active user can read only their own grants.';

commit;
