-- Reverse Phase 14C realtime authorization.
-- Apply only on a disposable database as postgres.

begin;

do $preflight$
begin
  if current_user is distinct from 'postgres' then
    raise exception 'Roll back messaging realtime as postgres.';
  end if;
  if current_database() is distinct from 'freelance_crm_concurrency_test' then
    raise exception 'Messaging realtime rollback is allowed only on freelance_crm_concurrency_test.';
  end if;
end
$preflight$;

drop policy if exists messaging_realtime_insert on realtime.messages;
drop policy if exists messaging_realtime_select on realtime.messages;
drop function if exists public.publish_messaging_typing(uuid, boolean);
drop table if exists public.messaging_typing;
drop function if exists public.list_conversation_presence(uuid);
drop function if exists public.clear_messaging_presence(uuid);
drop function if exists public.touch_messaging_presence(uuid);
drop function if exists public.messaging_auth_session_id();
drop table if exists public.messaging_presence_sessions;
drop function if exists public.authorize_messaging_typing(uuid);
drop function if exists public.authorize_messaging_realtime(uuid);
drop function if exists public.messaging_realtime_conversation_id();
alter table public.conversation_preferences drop column if exists last_seen_at;

alter table public.project_messages replica identity default;
alter table public.project_message_reads replica identity default;
alter table public.conversation_messages replica identity default;
alter table public.conversation_message_reads replica identity default;

commit;
