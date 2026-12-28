-- Reverse Phase 14K messaging notifications.
-- Apply only on a disposable database as postgres.

begin;

do $preflight$
begin
  if current_user is distinct from 'postgres' then
    raise exception 'Roll back messaging notifications as postgres.';
  end if;
  if current_database() is distinct from 'freelance_crm_concurrency_test' then
    raise exception 'Messaging notification rollback is allowed only on freelance_crm_concurrency_test.';
  end if;
end
$preflight$;

drop trigger if exists conversation_messages_notify on public.conversation_messages;
drop trigger if exists project_messages_notify on public.project_messages;
drop function if exists public.notify_conversation_message();
drop function if exists public.notify_project_message();

commit;
