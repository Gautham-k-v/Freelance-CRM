-- Reverse Phase 14P-C media helpers.
-- Apply only on freelance_crm_concurrency_test as postgres.

begin;

do $preflight$
begin
  if current_user is distinct from 'postgres' then
    raise exception 'Roll back meeting media helpers as postgres.';
  end if;
  if current_database() is distinct from 'freelance_crm_concurrency_test' then
    raise exception 'Meeting media rollback is allowed only on freelance_crm_concurrency_test.';
  end if;
end
$preflight$;

drop function if exists public.record_meeting_webhook_event(text, text, text, text);
drop function if exists public.mark_meeting_media_command(uuid, text, text);
drop function if exists public.list_pending_meeting_media_commands(integer);

commit;
