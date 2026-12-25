-- Rollback for auth_phase1_profile_privileges_disposable.sql.
-- Restores the disposable catalog grants observed before Phase 2 synchronization.
-- This file refuses every database except freelance_crm_concurrency_test.

begin;

do $preflight$
begin
  if current_database() is distinct from 'freelance_crm_concurrency_test' then
    raise exception 'Refusing disposable privilege rollback. Current database is %.', current_database();
  end if;
end
$preflight$;

grant select, insert, update, delete, truncate, trigger, references, maintain
  on table public.profiles
  to authenticated;

commit;
