-- Phase 14K in-app messaging notifications.
-- Apply after messaging_platform_queries.sql as postgres.
-- Notification bodies do not include private message text.
-- Email sending is not enabled.

begin;

do $preflight$
begin
  if current_user is distinct from 'postgres' then
    raise exception 'Install messaging notifications as postgres.';
  end if;
  if to_regprocedure('public.create_notification(uuid,uuid,text,integer,text,text,text,text,text,text)') is null then
    raise exception 'create_notification is missing.';
  end if;
end
$preflight$;

create or replace function public.notify_project_message()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  recipient uuid;
  link text;
begin
  if new.author_id is null or new.deleted_at is not null then
    return new;
  end if;

  for recipient in
    select distinct people.user_id
    from (
      select projects.client_user_id as user_id from public.projects where projects.id = new.project_id
      union
      select projects.developer_user_id from public.projects where projects.id = new.project_id
      union
      select projects.employer_user_id from public.projects where projects.id = new.project_id
      union
      select assignments.user_id from public.project_assignments as assignments where assignments.project_id = new.project_id
      union
      select grants.user_id from public.access_grants as grants
        where grants.resource = 'projects' and grants.record_id = new.project_id::text
      union
      select profiles.id from public.profiles where profiles.role = 'admin' and profiles.status = 'active'
    ) as people
    where people.user_id is not null
      and people.user_id is distinct from new.author_id
  loop
    if exists (
      select 1 from public.conversation_preferences
      where conversation_id = new.conversation_id
        and user_id = recipient
        and muted = true
    ) then
      continue;
    end if;

    select case profiles.role
      when 'client' then '/portal/messages'
      when 'developer' then '/work/messages'
      when 'employer' then '/company/messages'
      else '/messages'
    end
      into link
    from public.profiles
    where profiles.id = recipient;

    perform public.create_notification(
      recipient,
      new.author_id,
      'message.project',
      new.project_id,
      'project_messages',
      replace(new.id::text, '-', ''),
      'New project message',
      'A project conversation has a new message.',
      coalesce(link, '/messages'),
      'message.project:' || replace(new.id::text, '-', '') || ':' || replace(recipient::text, '-', '')
    );
  end loop;

  return new;
end;
$$;

create or replace function public.notify_conversation_message()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  recipient uuid;
  link text;
  event_name text;
begin
  if new.author_id is null or new.message_kind <> 'user' or new.deleted_at is not null then
    return new;
  end if;

  select case conversations.kind when 'direct' then 'message.direct' else 'message.group' end
    into event_name
  from public.conversations
  where conversations.id = new.conversation_id;

  for recipient in
    select members.user_id
    from public.conversation_members as members
    where members.conversation_id = new.conversation_id
      and members.left_at is null
      and members.user_id is distinct from new.author_id
  loop
    if exists (
      select 1 from public.conversation_preferences
      where conversation_id = new.conversation_id
        and user_id = recipient
        and muted = true
    ) then
      continue;
    end if;

    select case profiles.role
      when 'client' then '/portal/messages'
      when 'developer' then '/work/messages'
      when 'employer' then '/company/messages'
      else '/messages'
    end
      into link
    from public.profiles
    where profiles.id = recipient;

    perform public.create_notification(
      recipient,
      new.author_id,
      event_name,
      null,
      'conversation_messages',
      replace(new.id::text, '-', ''),
      'New message',
      'A conversation has a new message.',
      coalesce(link, '/messages'),
      event_name || ':' || replace(new.id::text, '-', '') || ':' || replace(recipient::text, '-', '')
    );
  end loop;

  return new;
end;
$$;

drop trigger if exists project_messages_notify on public.project_messages;
create trigger project_messages_notify
  after insert on public.project_messages
  for each row execute function public.notify_project_message();

drop trigger if exists conversation_messages_notify on public.conversation_messages;
create trigger conversation_messages_notify
  after insert on public.conversation_messages
  for each row execute function public.notify_conversation_message();

alter function public.notify_project_message() owner to postgres;
alter function public.notify_conversation_message() owner to postgres;
revoke all on function public.notify_project_message() from public, anon, authenticated;
revoke all on function public.notify_conversation_message() from public, anon, authenticated;

commit;
