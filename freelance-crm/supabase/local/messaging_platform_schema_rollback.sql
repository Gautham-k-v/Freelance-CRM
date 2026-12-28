-- Reverse Phase 14B conversation schema.
-- Apply only on a disposable database as postgres.
-- Do not run this file on working-local or hosted Supabase.
--
-- Original project_messages and project_message_reads rows are preserved.
-- Phase 14 conversation rows, memberships, direct/group messages, preferences,
-- attachments, and limiter rows are removed with the new tables.

begin;

do $preflight$
begin
  if current_user is distinct from 'postgres' then
    raise exception 'Roll back the messaging schema as postgres.';
  end if;

  if current_database() is distinct from 'freelance_crm_concurrency_test' then
    raise exception 'Messaging schema rollback is allowed only on freelance_crm_concurrency_test.';
  end if;
end
$preflight$;

drop table if exists public.message_attachments;
drop table if exists public.conversation_message_reads;
drop table if exists public.conversation_messages;
drop table if exists public.conversation_preferences;
drop table if exists public.conversation_members;
drop table if exists public.messaging_rate_limits;

alter table if exists public.project_messages drop constraint if exists project_messages_kind_check;
alter table if exists public.project_messages drop constraint if exists project_messages_nonce_check;
drop index if exists public.project_messages_nonce_uidx;
drop index if exists public.project_messages_conversation_history_idx;

alter table if exists public.project_messages drop column if exists conversation_id;
alter table if exists public.project_messages drop column if exists reply_to_id;
alter table if exists public.project_messages drop column if exists client_nonce;
alter table if exists public.project_messages drop column if exists edited_at;
alter table if exists public.project_messages drop column if exists deleted_at;
alter table if exists public.project_messages drop column if exists message_kind;

drop table if exists public.conversations;

commit;
