-- Reverse Phase 14P identity reconciliation helpers.
-- Apply only on freelance_crm_concurrency_test as postgres.

begin;

do $preflight$
begin
  if current_user is distinct from 'postgres' then
    raise exception 'Roll back meeting identity reconciliation as postgres.';
  end if;
  if current_database() is distinct from 'freelance_crm_concurrency_test' then
    raise exception 'Meeting identity reconciliation rollback is allowed only on freelance_crm_concurrency_test.';
  end if;
end
$preflight$;

drop function if exists public.list_allowed_meeting_identities();
drop function if exists public.list_open_meeting_rooms();

commit;
