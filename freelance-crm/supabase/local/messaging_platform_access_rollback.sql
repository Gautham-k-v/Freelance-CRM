-- Reverse Phase 14B messaging authorization.
-- Apply only on a disposable database as postgres.
-- Do not run this file on working-local or hosted Supabase.

begin;

do $preflight$
begin
  if current_user is distinct from 'postgres' then
    raise exception 'Roll back messaging access as postgres.';
  end if;

  if current_database() is distinct from 'freelance_crm_concurrency_test' then
    raise exception 'Messaging access rollback is allowed only on freelance_crm_concurrency_test.';
  end if;
end
$preflight$;

drop trigger if exists project_messages_bind_conversation on public.project_messages;
drop trigger if exists projects_create_conversation on public.projects;

drop policy if exists conversations_select on public.conversations;
drop policy if exists conversation_members_select on public.conversation_members;
drop policy if exists conversation_messages_select on public.conversation_messages;
drop policy if exists conversation_message_reads_select on public.conversation_message_reads;
drop policy if exists conversation_preferences_select on public.conversation_preferences;
drop policy if exists message_attachments_select on public.message_attachments;

drop function if exists public.send_conversation_message(uuid, text, uuid, text);
drop function if exists public.create_group_conversation(text, text, uuid[]);
drop function if exists public.open_direct_conversation(uuid);
drop function if exists public.ensure_project_conversation(integer);
drop function if exists public.consume_messaging_limit(text, integer, integer);
drop function if exists public.can_write_conversation(uuid);
drop function if exists public.can_access_conversation(uuid);
drop function if exists public.messaging_direct_allowed(uuid);
drop function if exists public.messaging_shares_project(uuid);
drop function if exists public.messaging_user_on_project(uuid, integer);
drop function if exists public.messaging_account_ready();
drop function if exists public.bind_project_message_conversation();
drop function if exists public.create_project_conversation_row();

do $publication$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    begin
      alter publication supabase_realtime drop table public.conversation_messages;
    exception
      when undefined_object then null;
    end;
    begin
      alter publication supabase_realtime drop table public.conversation_message_reads;
    exception
      when undefined_object then null;
    end;
    begin
      alter publication supabase_realtime drop table public.conversations;
    exception
      when undefined_object then null;
    end;
  end if;
end
$publication$;

commit;
