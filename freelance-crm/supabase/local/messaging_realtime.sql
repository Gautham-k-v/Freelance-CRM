-- Phase 14C/14H private realtime authorization, typing limits, and reply checks.
-- Apply after messaging_attachment_ops.sql as postgres.
-- Do not run this file on hosted Supabase.

begin;

do $preflight$
begin
  if current_user is distinct from 'postgres' then
    raise exception 'Install messaging realtime as postgres.';
  end if;
  if to_regprocedure('public.can_access_conversation(uuid)') is null then
    raise exception 'Messaging access functions are missing.';
  end if;
end
$preflight$;

alter table public.project_messages replica identity full;
alter table public.project_message_reads replica identity full;
alter table public.conversation_messages replica identity full;
alter table public.conversation_message_reads replica identity full;

alter table public.conversation_preferences
  add column if not exists last_seen_at timestamptz;

create or replace function public.authorize_messaging_realtime(p_conversation_id uuid)
returns boolean
language sql
stable
security definer
set search_path = pg_catalog, public, pg_temp
as $$
  select public.can_access_conversation(p_conversation_id)
$$;

create or replace function public.authorize_messaging_typing(p_conversation_id uuid)
returns boolean
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
begin
  if not public.can_write_conversation(p_conversation_id) then
    return false;
  end if;
  return public.consume_messaging_limit('typing', 40, 60);
end;
$$;

create table if not exists public.messaging_typing (
  conversation_id uuid not null references public.conversations(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  active boolean not null default false,
  updated_at timestamptz not null default timezone('utc', now()),
  primary key (conversation_id, user_id)
);

alter table public.messaging_typing replica identity full;
alter table public.messaging_typing enable row level security;
revoke all on table public.messaging_typing from public, anon, authenticated;
grant select on table public.messaging_typing to authenticated;

drop policy if exists messaging_typing_select on public.messaging_typing;
create policy messaging_typing_select on public.messaging_typing
  for select to authenticated
  using (public.can_access_conversation(conversation_id));

create table if not exists public.messaging_presence_sessions (
  conversation_id uuid not null references public.conversations(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  session_id uuid not null,
  last_seen_at timestamptz not null default timezone('utc', now()),
  primary key (conversation_id, user_id, session_id)
);

alter table public.messaging_presence_sessions enable row level security;
revoke all on table public.messaging_presence_sessions from public, anon, authenticated;

create or replace function public.messaging_auth_session_id()
returns uuid
language plpgsql
stable
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  raw text;
begin
  raw := nullif(auth.jwt() ->> 'session_id', '');
  if raw is null then
    return null;
  end if;
  return raw::uuid;
exception
  when invalid_text_representation then
    return null;
end;
$$;

create or replace function public.publish_messaging_typing(p_conversation_id uuid, p_active boolean)
returns boolean
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
begin
  if not public.authorize_messaging_typing(p_conversation_id) then
    return false;
  end if;

  insert into public.messaging_typing (conversation_id, user_id, active, updated_at)
  values (p_conversation_id, auth.uid(), coalesce(p_active, false), timezone('utc', now()))
  on conflict (conversation_id, user_id) do update
    set active = excluded.active,
        updated_at = excluded.updated_at;
  return true;
end;
$$;

create or replace function public.touch_messaging_presence(p_conversation_id uuid)
returns boolean
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  current_session uuid;
  hidden boolean;
begin
  if not public.can_access_conversation(p_conversation_id) then
    return false;
  end if;

  current_session := public.messaging_auth_session_id();
  if current_session is null then
    return false;
  end if;

  insert into public.conversation_preferences (conversation_id, user_id, last_seen_at)
  values (p_conversation_id, auth.uid(), timezone('utc', now()))
  on conflict (conversation_id, user_id) do nothing;

  select coalesce(prefs.presence_hidden, false)
    into hidden
  from public.conversation_preferences as prefs
  where prefs.conversation_id = p_conversation_id
    and prefs.user_id = auth.uid();

  if hidden then
    delete from public.messaging_presence_sessions
    where conversation_id = p_conversation_id
      and user_id = auth.uid();
    update public.conversation_preferences
    set last_seen_at = null,
        updated_at = timezone('utc', now())
    where conversation_id = p_conversation_id
      and user_id = auth.uid();
    return true;
  end if;

  insert into public.messaging_presence_sessions (conversation_id, user_id, session_id, last_seen_at)
  values (p_conversation_id, auth.uid(), current_session, timezone('utc', now()))
  on conflict (conversation_id, user_id, session_id) do update
    set last_seen_at = timezone('utc', now());

  update public.conversation_preferences
  set last_seen_at = timezone('utc', now()),
      updated_at = timezone('utc', now())
  where conversation_id = p_conversation_id
    and user_id = auth.uid();

  return true;
end;
$$;

create or replace function public.clear_messaging_presence(p_conversation_id uuid)
returns boolean
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  current_session uuid;
  remaining timestamptz;
begin
  current_session := public.messaging_auth_session_id();
  if current_session is not null then
    delete from public.messaging_presence_sessions
    where conversation_id = p_conversation_id
      and user_id = auth.uid()
      and session_id = current_session;
  end if;

  select max(sessions.last_seen_at)
    into remaining
  from public.messaging_presence_sessions as sessions
  where sessions.conversation_id = p_conversation_id
    and sessions.user_id = auth.uid()
    and sessions.last_seen_at > timezone('utc', now()) - interval '45 seconds';

  update public.conversation_preferences
  set last_seen_at = remaining,
      updated_at = timezone('utc', now())
  where conversation_id = p_conversation_id
    and user_id = auth.uid();
  return true;
end;
$$;

drop function if exists public.list_conversation_presence(uuid);

create function public.list_conversation_presence(p_conversation_id uuid)
returns table (
  user_id uuid,
  presence_hidden boolean,
  online boolean
)
language plpgsql
stable
security definer
set search_path = pg_catalog, public, pg_temp
as $$
begin
  if not public.can_access_conversation(p_conversation_id) then
    raise exception 'This conversation is not available.';
  end if;

  return query
  select
    participants.user_id,
    coalesce(prefs.presence_hidden, false),
    (
      coalesce(prefs.presence_hidden, false) = false
      and exists (
        select 1
        from public.messaging_presence_sessions as sessions
        where sessions.conversation_id = p_conversation_id
          and sessions.user_id = participants.user_id
          and sessions.last_seen_at > timezone('utc', now()) - interval '45 seconds'
      )
    )
  from public.list_conversation_participants(p_conversation_id) as participants
  left join public.conversation_preferences as prefs
    on prefs.conversation_id = p_conversation_id
   and prefs.user_id = participants.user_id;
end;
$$;

create or replace function public.messaging_realtime_conversation_id()
returns uuid
language plpgsql
stable
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  topic text := realtime.topic();
  raw_id text;
begin
  if topic is null then
    return null;
  end if;
  if topic like 'realtime:messaging:%' then
    raw_id := substr(topic, 20);
  elsif topic like 'messaging:%' then
    raw_id := substr(topic, 11);
  else
    return null;
  end if;
  if raw_id !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    return null;
  end if;
  return raw_id::uuid;
end;
$$;

drop policy if exists messaging_realtime_select on realtime.messages;
create policy messaging_realtime_select on realtime.messages
  for select to authenticated
  using (
    public.messaging_realtime_conversation_id() is not null
    and public.can_access_conversation(public.messaging_realtime_conversation_id())
  );

drop policy if exists messaging_realtime_insert on realtime.messages;
create policy messaging_realtime_insert on realtime.messages
  for insert to authenticated
  with check (false);

create or replace function public.send_project_message(
  p_project_id integer,
  p_body text,
  p_reply_to_id uuid default null,
  p_client_nonce text default null
)
returns public.project_messages
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  v_conversation_id uuid;
  clean_body text := btrim(coalesce(p_body, ''));
  existing public.project_messages%rowtype;
  inserted public.project_messages%rowtype;
begin
  if not public.consume_messaging_limit('message_send', 30, 60) then
    raise exception 'Too many messages. Try again shortly.';
  end if;

  v_conversation_id := public.ensure_project_conversation(p_project_id);
  if not public.can_write_conversation(v_conversation_id) then
    raise exception 'This conversation is not available.';
  end if;

  if char_length(clean_body) < 1 or char_length(clean_body) > 2000 then
    raise exception 'The message text is not valid.';
  end if;

  if p_client_nonce is not null then
    select * into existing
    from public.project_messages
    where project_id = p_project_id
      and author_id = auth.uid()
      and client_nonce = p_client_nonce;
    if found then
      return existing;
    end if;
  end if;

  if p_reply_to_id is not null and not exists (
    select 1
    from public.project_messages as messages
    where messages.id = p_reply_to_id
      and messages.conversation_id = v_conversation_id
      and messages.deleted_at is null
  ) then
    raise exception 'The replied message is not available.';
  end if;

  insert into public.project_messages (project_ref, project_id, author_id, body, reply_to_id, client_nonce, conversation_id)
  values (p_project_id::text, p_project_id, auth.uid(), clean_body, p_reply_to_id, p_client_nonce, v_conversation_id)
  returning * into inserted;

  update public.conversations
  set updated_at = timezone('utc', now())
  where id = v_conversation_id;

  return inserted;
end;
$$;

create or replace function public.search_messaging(
  p_query text,
  p_kind text default null,
  p_unread_only boolean default false
)
returns table (
  conversation_id uuid,
  message_id uuid,
  kind text,
  title text,
  snippet text,
  created_at timestamptz
)
language plpgsql
volatile
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  clean_query text := btrim(coalesce(p_query, ''));
  pattern text;
begin
  if not public.consume_messaging_limit('search', 30, 60) then
    raise exception 'Too many search requests. Try again shortly.';
  end if;

  if char_length(clean_query) < 2 or char_length(clean_query) > 80 then
    raise exception 'The search text is not valid.';
  end if;

  pattern := '%' || replace(replace(replace(clean_query, '\', '\\'), '%', '\%'), '_', '\_') || '%';

  return query
  select *
  from (
    select
      inbox.conversation_id,
      null::uuid as message_id,
      inbox.kind,
      inbox.title,
      inbox.title as snippet,
      inbox.last_at as created_at
    from public.list_messaging_inbox() as inbox
    where inbox.title ilike pattern escape '\'
      and (p_kind is null or inbox.kind = p_kind)
      and (not p_unread_only or inbox.unread_count > 0)
    union all
    select
      messages.conversation_id,
      messages.id,
      'project'::text,
      inbox.title,
      left(messages.body, 160),
      messages.created_at
    from public.project_messages as messages
    join public.list_messaging_inbox() as inbox
      on inbox.conversation_id = messages.conversation_id
    where messages.deleted_at is null
      and messages.body ilike pattern escape '\'
      and (p_kind is null or p_kind = 'project')
      and (not p_unread_only or inbox.unread_count > 0)
    union all
    select
      messages.conversation_id,
      messages.id,
      inbox.kind,
      inbox.title,
      left(messages.body, 160),
      messages.created_at
    from public.conversation_messages as messages
    join public.list_messaging_inbox() as inbox
      on inbox.conversation_id = messages.conversation_id
    where messages.deleted_at is null
      and messages.message_kind = 'user'
      and messages.body ilike pattern escape '\'
      and messages.created_at >= public.messaging_history_visible_from(messages.conversation_id)
      and (p_kind is null or inbox.kind = p_kind)
      and (not p_unread_only or inbox.unread_count > 0)
  ) as results
  order by results.created_at desc nulls last
  limit 30;
end;
$$;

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
    join public.profiles on profiles.id = people.user_id
    where people.user_id is not null
      and people.user_id is distinct from new.author_id
      and profiles.status = 'active'
  loop
    if exists (
      select 1 from public.conversation_preferences
      where conversation_id = new.conversation_id
        and user_id = recipient
        and (
          muted = true
          or (last_read_at is not null and last_read_at > timezone('utc', now()) - interval '20 seconds' and marked_unread = false)
        )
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
    join public.profiles on profiles.id = members.user_id
    where members.conversation_id = new.conversation_id
      and members.left_at is null
      and members.user_id is distinct from new.author_id
      and profiles.status = 'active'
  loop
    if exists (
      select 1 from public.conversation_preferences
      where conversation_id = new.conversation_id
        and user_id = recipient
        and (
          muted = true
          or (last_read_at is not null and last_read_at > timezone('utc', now()) - interval '20 seconds' and marked_unread = false)
        )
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

alter function public.authorize_messaging_realtime(uuid) owner to postgres;
alter function public.authorize_messaging_typing(uuid) owner to postgres;
alter function public.publish_messaging_typing(uuid, boolean) owner to postgres;
alter function public.messaging_auth_session_id() owner to postgres;
alter function public.touch_messaging_presence(uuid) owner to postgres;
alter function public.clear_messaging_presence(uuid) owner to postgres;
alter function public.list_conversation_presence(uuid) owner to postgres;
alter function public.messaging_realtime_conversation_id() owner to postgres;
alter function public.send_project_message(integer, text, uuid, text) owner to postgres;
alter function public.search_messaging(text, text, boolean) owner to postgres;
alter function public.notify_project_message() owner to postgres;
alter function public.notify_conversation_message() owner to postgres;

revoke all on function public.authorize_messaging_realtime(uuid) from public, anon;
revoke all on function public.authorize_messaging_typing(uuid) from public, anon;
revoke all on function public.publish_messaging_typing(uuid, boolean) from public, anon;
revoke all on function public.messaging_auth_session_id() from public, anon, authenticated;
revoke all on function public.touch_messaging_presence(uuid) from public, anon;
revoke all on function public.clear_messaging_presence(uuid) from public, anon;
revoke all on function public.list_conversation_presence(uuid) from public, anon;
revoke all on function public.messaging_realtime_conversation_id() from public, anon;
revoke all on function public.send_project_message(integer, text, uuid, text) from public, anon;
revoke all on function public.search_messaging(text, text, boolean) from public, anon;
revoke all on function public.notify_project_message() from public, anon, authenticated;
revoke all on function public.notify_conversation_message() from public, anon, authenticated;

grant execute on function public.authorize_messaging_realtime(uuid) to authenticated;
grant execute on function public.authorize_messaging_typing(uuid) to authenticated;
grant execute on function public.publish_messaging_typing(uuid, boolean) to authenticated;
grant execute on function public.touch_messaging_presence(uuid) to authenticated;
grant execute on function public.clear_messaging_presence(uuid) to authenticated;
grant execute on function public.list_conversation_presence(uuid) to authenticated;
grant execute on function public.messaging_realtime_conversation_id() to authenticated;
grant execute on function public.send_project_message(integer, text, uuid, text) to authenticated;
grant execute on function public.search_messaging(text, text, boolean) to authenticated;

do $publication$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    begin
      alter publication supabase_realtime add table public.messaging_typing;
    exception
      when duplicate_object then null;
    end;
  end if;
end
$publication$;

commit;
