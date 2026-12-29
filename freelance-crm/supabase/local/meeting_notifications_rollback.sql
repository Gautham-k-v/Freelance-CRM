-- Reverse Phase 14P-I meeting notifications.
-- Apply only on freelance_crm_concurrency_test as postgres.

begin;

do $preflight$
begin
  if current_user is distinct from 'postgres' then
    raise exception 'Roll back meeting notifications as postgres.';
  end if;
  if current_database() is distinct from 'freelance_crm_concurrency_test' then
    raise exception 'Meeting notification rollback is allowed only on freelance_crm_concurrency_test.';
  end if;
end
$preflight$;

drop trigger if exists call_sessions_notify on public.call_sessions;
drop function if exists public.notify_meeting_call();

commit;
