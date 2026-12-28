-- Reverse Phase 14 query functions.
-- Apply only on a disposable database as postgres.

begin;

do $preflight$
begin
  if current_user is distinct from 'postgres' then
    raise exception 'Roll back messaging queries as postgres.';
  end if;
  if current_database() is distinct from 'freelance_crm_concurrency_test' then
    raise exception 'Messaging query rollback is allowed only on freelance_crm_concurrency_test.';
  end if;
end
$preflight$;

drop function if exists public.list_conversation_receipts(uuid, uuid);
drop function if exists public.list_direct_candidates();
drop function if exists public.delete_own_message(text, uuid);
drop function if exists public.edit_own_message(text, uuid, text);
drop function if exists public.search_messaging(text, text, boolean);
drop function if exists public.set_conversation_preference(uuid, boolean, boolean, boolean, boolean, boolean);
drop function if exists public.messaging_unread_total();
drop function if exists public.mark_conversation_read(uuid);
drop function if exists public.send_project_message(integer, text, uuid, text);
drop function if exists public.list_conversation_messages(uuid, timestamptz, uuid, integer);
drop function if exists public.list_messaging_inbox();
drop function if exists public.messaging_history_visible_from(uuid);

alter table public.project_messages drop constraint if exists project_messages_body_check;
alter table public.project_messages
  add constraint project_messages_body_check
  check (char_length(btrim(body)) >= 1 and char_length(btrim(body)) <= 2000);

commit;
