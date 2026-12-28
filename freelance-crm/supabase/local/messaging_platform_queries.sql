-- Phase 14C-14K messaging queries, receipts, search, preferences, and edits.
-- Apply after supabase/local/messaging_platform_access.sql as postgres.
-- Do not run this file on hosted Supabase.

begin;

do $preflight$
begin
  if current_user is distinct from 'postgres' then
    raise exception 'Install messaging queries as postgres.';
  end if;
  if to_regprocedure('public.can_access_conversation(uuid)') is null then
    raise exception 'Messaging access functions are missing.';
  end if;
end
$preflight$;

create or replace function public.messaging_history_visible_from(p_conversation_id uuid)
returns timestamptz
language plpgsql
stable
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  conversation_kind text;
  visible_from timestamptz;
begin
  select conversations.kind into conversation_kind
  from public.conversations
  where conversations.id = p_conversation_id;

  if conversation_kind = 'project' then
    return '-infinity'::timestamptz;
  end if;

  select members.history_visible_from
    into visible_from
  from public.conversation_members as members
  where members.conversation_id = p_conversation_id
    and members.user_id = auth.uid()
    and members.left_at is null;

  return coalesce(visible_from, 'infinity'::timestamptz);
end;
$$;

create or replace function public.list_messaging_inbox()
returns table (
  conversation_id uuid,
  kind text,
  project_id integer,
  title text,
  last_body text,
  last_at timestamptz,
  unread_count integer,
  archived boolean,
  muted boolean,
  pinned boolean,
  marked_unread boolean
)
language plpgsql
stable
security definer
set search_path = pg_catalog, public, pg_temp
as $$
begin
  if not public.messaging_account_ready() then
    return;
  end if;

  return query
  with visible as (
    select conversations.*
    from public.conversations
    where public.can_access_conversation(conversations.id)
  ),
  project_last as (
    select distinct on (messages.conversation_id)
      messages.conversation_id,
      case when messages.deleted_at is not null then 'Message deleted' else messages.body end as last_body,
      messages.created_at as last_at
    from public.project_messages as messages
    join visible on visible.id = messages.conversation_id
    order by messages.conversation_id, messages.created_at desc, messages.id desc
  ),
  direct_last as (
    select distinct on (messages.conversation_id)
      messages.conversation_id,
      case when messages.deleted_at is not null then 'Message deleted' else messages.body end as last_body,
      messages.created_at as last_at
    from public.conversation_messages as messages
    join visible on visible.id = messages.conversation_id
    where messages.created_at >= public.messaging_history_visible_from(messages.conversation_id)
    order by messages.conversation_id, messages.created_at desc, messages.id desc
  ),
  project_unread as (
    select messages.conversation_id, count(*)::integer as unread_count
    from public.project_messages as messages
    join visible on visible.id = messages.conversation_id
    left join public.project_message_reads as reads
      on reads.message_id = messages.id
     and reads.user_id = auth.uid()
    left join public.conversation_preferences as prefs
      on prefs.conversation_id = messages.conversation_id
     and prefs.user_id = auth.uid()
    where messages.author_id is distinct from auth.uid()
      and messages.deleted_at is null
      and reads.message_id is null
      and (prefs.last_read_at is null or messages.created_at > prefs.last_read_at)
    group by messages.conversation_id
  ),
  direct_unread as (
    select messages.conversation_id, count(*)::integer as unread_count
    from public.conversation_messages as messages
    join visible on visible.id = messages.conversation_id
    left join public.conversation_message_reads as reads
      on reads.message_id = messages.id
     and reads.user_id = auth.uid()
    where messages.author_id is distinct from auth.uid()
      and messages.deleted_at is null
      and messages.message_kind = 'user'
      and messages.created_at >= public.messaging_history_visible_from(messages.conversation_id)
      and reads.message_id is null
    group by messages.conversation_id
  )
  select
    visible.id,
    visible.kind,
    visible.project_id,
    case
      when visible.kind = 'project' then coalesce(projects.name, 'Project conversation')
      when visible.kind = 'group' then visible.title
      else coalesce(peer.full_name, peer.email, 'Direct conversation')
    end as title,
    coalesce(project_last.last_body, direct_last.last_body),
    coalesce(project_last.last_at, direct_last.last_at, visible.updated_at),
    coalesce(project_unread.unread_count, direct_unread.unread_count, 0)
      + case when coalesce(prefs.marked_unread, false) then 1 else 0 end,
    coalesce(prefs.archived, false),
    coalesce(prefs.muted, false),
    coalesce(prefs.pinned, false),
    coalesce(prefs.marked_unread, false)
  from visible
  left join public.projects on projects.id = visible.project_id
  left join public.profiles as peer
    on visible.kind = 'direct'
   and peer.id = case
     when visible.direct_user_low = auth.uid() then visible.direct_user_high
     else visible.direct_user_low
   end
  left join project_last on project_last.conversation_id = visible.id
  left join direct_last on direct_last.conversation_id = visible.id
  left join project_unread on project_unread.conversation_id = visible.id
  left join direct_unread on direct_unread.conversation_id = visible.id
  left join public.conversation_preferences as prefs
    on prefs.conversation_id = visible.id
   and prefs.user_id = auth.uid()
  order by coalesce(prefs.pinned, false) desc, coalesce(project_last.last_at, direct_last.last_at, visible.updated_at) desc, visible.id desc;
end;
$$;

create or replace function public.list_conversation_messages(
  p_conversation_id uuid,
  p_before_created_at timestamptz default null,
  p_before_id uuid default null,
  p_limit integer default 50
)
returns table (
  id uuid,
  conversation_id uuid,
  author_id uuid,
  body text,
  message_kind text,
  reply_to_id uuid,
  created_at timestamptz,
  edited_at timestamptz,
  deleted_at timestamptz,
  source text
)
language plpgsql
stable
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  conversation_kind text;
  page_limit integer := least(greatest(coalesce(p_limit, 50), 1), 50);
  visible_from timestamptz;
begin
  if not public.can_access_conversation(p_conversation_id) then
    raise exception 'This conversation is not available.';
  end if;

  select conversations.kind into conversation_kind
  from public.conversations
  where conversations.id = p_conversation_id;

  visible_from := public.messaging_history_visible_from(p_conversation_id);

  if conversation_kind = 'project' then
    return query
    select
      messages.id,
      messages.conversation_id,
      messages.author_id,
      case when messages.deleted_at is not null then '' else messages.body end,
      messages.message_kind,
      messages.reply_to_id,
      messages.created_at,
      messages.edited_at,
      messages.deleted_at,
      'project'::text
    from public.project_messages as messages
    where messages.conversation_id = p_conversation_id
      and (
        p_before_created_at is null
        or (messages.created_at, messages.id) < (p_before_created_at, p_before_id)
      )
    order by messages.created_at desc, messages.id desc
    limit page_limit;
    return;
  end if;

  return query
  select
    messages.id,
    messages.conversation_id,
    messages.author_id,
    case when messages.deleted_at is not null then '' else messages.body end,
    messages.message_kind,
    messages.reply_to_id,
    messages.created_at,
    messages.edited_at,
    messages.deleted_at,
    'conversation'::text
  from public.conversation_messages as messages
  where messages.conversation_id = p_conversation_id
    and messages.created_at >= visible_from
    and (
      p_before_created_at is null
      or (messages.created_at, messages.id) < (p_before_created_at, p_before_id)
    )
  order by messages.created_at desc, messages.id desc
  limit page_limit;
end;
$$;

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

  insert into public.project_messages (project_ref, project_id, author_id, body, reply_to_id, client_nonce, conversation_id)
  values (p_project_id::text, p_project_id, auth.uid(), clean_body, p_reply_to_id, p_client_nonce, v_conversation_id)
  returning * into inserted;

  update public.conversations
  set updated_at = timezone('utc', now())
  where id = v_conversation_id;

  return inserted;
end;
$$;

create or replace function public.mark_conversation_read(p_conversation_id uuid)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  conversation_kind text;
begin
  if not public.can_access_conversation(p_conversation_id) then
    raise exception 'This conversation is not available.';
  end if;

  select conversations.kind into conversation_kind
  from public.conversations
  where conversations.id = p_conversation_id;

  if conversation_kind = 'project' then
    insert into public.project_message_reads (message_id, user_id)
    select messages.id, auth.uid()
    from public.project_messages as messages
    where messages.conversation_id = p_conversation_id
      and messages.author_id is distinct from auth.uid()
    on conflict do nothing;
  else
    insert into public.conversation_message_reads (message_id, user_id)
    select messages.id, auth.uid()
    from public.conversation_messages as messages
    where messages.conversation_id = p_conversation_id
      and messages.author_id is distinct from auth.uid()
      and messages.created_at >= public.messaging_history_visible_from(p_conversation_id)
    on conflict do nothing;
  end if;

  insert into public.conversation_preferences (conversation_id, user_id, last_read_at, marked_unread, updated_at)
  values (p_conversation_id, auth.uid(), timezone('utc', now()), false, timezone('utc', now()))
  on conflict (conversation_id, user_id) do update
    set last_read_at = timezone('utc', now()),
        marked_unread = false,
        updated_at = timezone('utc', now());
end;
$$;

create or replace function public.messaging_unread_total()
returns integer
language sql
stable
security definer
set search_path = pg_catalog, public, pg_temp
as $$
  select coalesce(sum(inbox.unread_count), 0)::integer
  from public.list_messaging_inbox() as inbox
  where inbox.archived = false
$$;

create or replace function public.set_conversation_preference(
  p_conversation_id uuid,
  p_archived boolean default null,
  p_muted boolean default null,
  p_pinned boolean default null,
  p_marked_unread boolean default null,
  p_presence_hidden boolean default null
)
returns public.conversation_preferences
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  saved public.conversation_preferences%rowtype;
begin
  if not public.can_access_conversation(p_conversation_id) then
    raise exception 'This conversation is not available.';
  end if;

  insert into public.conversation_preferences (conversation_id, user_id)
  values (p_conversation_id, auth.uid())
  on conflict (conversation_id, user_id) do nothing;

  update public.conversation_preferences
  set archived = coalesce(p_archived, archived),
      muted = coalesce(p_muted, muted),
      pinned = coalesce(p_pinned, pinned),
      marked_unread = coalesce(p_marked_unread, marked_unread),
      presence_hidden = coalesce(p_presence_hidden, presence_hidden),
      updated_at = timezone('utc', now())
  where conversation_id = p_conversation_id
    and user_id = auth.uid()
  returning * into saved;

  return saved;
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
begin
  if not public.consume_messaging_limit('search', 30, 60) then
    raise exception 'Too many search requests. Try again shortly.';
  end if;

  if char_length(clean_query) < 2 or char_length(clean_query) > 80 then
    raise exception 'The search text is not valid.';
  end if;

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
    where inbox.title ilike '%' || clean_query || '%'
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
      and messages.body ilike '%' || clean_query || '%'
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
      and messages.body ilike '%' || clean_query || '%'
      and messages.created_at >= public.messaging_history_visible_from(messages.conversation_id)
      and (p_kind is null or inbox.kind = p_kind)
      and (not p_unread_only or inbox.unread_count > 0)
  ) as results
  order by results.created_at desc nulls last
  limit 30;
end;
$$;

create or replace function public.edit_own_message(
  p_source text,
  p_message_id uuid,
  p_body text
)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  clean_body text := btrim(coalesce(p_body, ''));
begin
  if char_length(clean_body) < 1 or char_length(clean_body) > 2000 then
    raise exception 'The message text is not valid.';
  end if;

  if p_source = 'project' then
    update public.project_messages
    set body = clean_body,
        edited_at = timezone('utc', now())
    where id = p_message_id
      and author_id = auth.uid()
      and deleted_at is null
      and public.can_write_conversation(conversation_id);
    if not found then
      raise exception 'The message could not be edited.';
    end if;
    return;
  end if;

  update public.conversation_messages
  set body = clean_body,
      edited_at = timezone('utc', now())
  where id = p_message_id
    and author_id = auth.uid()
    and deleted_at is null
    and message_kind = 'user'
    and public.can_write_conversation(conversation_id);
  if not found then
    raise exception 'The message could not be edited.';
  end if;
end;
$$;

create or replace function public.delete_own_message(
  p_source text,
  p_message_id uuid
)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
begin
  if p_source = 'project' then
    update public.project_messages
    set body = '',
        deleted_at = timezone('utc', now())
    where id = p_message_id
      and author_id = auth.uid()
      and deleted_at is null
      and public.can_write_conversation(conversation_id);
    if not found then
      raise exception 'The message could not be deleted.';
    end if;
  else
    update public.conversation_messages
    set body = '',
        deleted_at = timezone('utc', now())
    where id = p_message_id
      and author_id = auth.uid()
      and deleted_at is null
      and message_kind = 'user'
      and public.can_write_conversation(conversation_id);
    if not found then
      raise exception 'The message could not be deleted.';
    end if;
  end if;

  update public.message_attachments
  set deleted_at = timezone('utc', now())
  where (project_message_id = p_message_id or conversation_message_id = p_message_id)
    and deleted_at is null;
end;
$$;

create or replace function public.list_direct_candidates()
returns table (
  user_id uuid,
  full_name text,
  email text,
  role text
)
language sql
stable
security definer
set search_path = pg_catalog, public, pg_temp
as $$
  select profiles.id, profiles.full_name, profiles.email, profiles.role
  from public.profiles
  where public.messaging_direct_allowed(profiles.id)
  order by coalesce(profiles.full_name, profiles.email), profiles.id
  limit 50
$$;

create or replace function public.list_conversation_receipts(p_conversation_id uuid, p_message_id uuid)
returns table (
  user_id uuid,
  read_at timestamptz
)
language plpgsql
stable
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  conversation_kind text;
begin
  if not public.can_access_conversation(p_conversation_id) then
    raise exception 'This conversation is not available.';
  end if;

  select conversations.kind into conversation_kind
  from public.conversations
  where conversations.id = p_conversation_id;

  if conversation_kind = 'project' then
    return query
    select reads.user_id, reads.read_at
    from public.project_message_reads as reads
    join public.project_messages as messages on messages.id = reads.message_id
    where messages.id = p_message_id
      and messages.conversation_id = p_conversation_id;
    return;
  end if;

  return query
  select reads.user_id, reads.read_at
  from public.conversation_message_reads as reads
  join public.conversation_messages as messages on messages.id = reads.message_id
  where messages.id = p_message_id
    and messages.conversation_id = p_conversation_id;
end;
$$;

-- Project message body check currently forbids empty bodies. Deleted project
-- messages store an empty body, so relax that check while keeping live limits.
alter table public.project_messages drop constraint if exists project_messages_body_check;
alter table public.project_messages
  add constraint project_messages_body_check check (
    (deleted_at is not null and body = '')
    or (deleted_at is null and char_length(btrim(body)) between 1 and 2000)
  );

alter function public.messaging_history_visible_from(uuid) owner to postgres;
alter function public.list_messaging_inbox() owner to postgres;
alter function public.list_conversation_messages(uuid, timestamptz, uuid, integer) owner to postgres;
alter function public.send_project_message(integer, text, uuid, text) owner to postgres;
alter function public.mark_conversation_read(uuid) owner to postgres;
alter function public.messaging_unread_total() owner to postgres;
alter function public.set_conversation_preference(uuid, boolean, boolean, boolean, boolean, boolean) owner to postgres;
alter function public.search_messaging(text, text, boolean) owner to postgres;
alter function public.edit_own_message(text, uuid, text) owner to postgres;
alter function public.delete_own_message(text, uuid) owner to postgres;
alter function public.list_direct_candidates() owner to postgres;
alter function public.list_conversation_receipts(uuid, uuid) owner to postgres;

revoke all on function public.messaging_history_visible_from(uuid) from public, anon, authenticated;
revoke all on function public.list_messaging_inbox() from public, anon;
revoke all on function public.list_conversation_messages(uuid, timestamptz, uuid, integer) from public, anon;
revoke all on function public.send_project_message(integer, text, uuid, text) from public, anon;
revoke all on function public.mark_conversation_read(uuid) from public, anon;
revoke all on function public.messaging_unread_total() from public, anon;
revoke all on function public.set_conversation_preference(uuid, boolean, boolean, boolean, boolean, boolean) from public, anon;
revoke all on function public.search_messaging(text, text, boolean) from public, anon;
revoke all on function public.edit_own_message(text, uuid, text) from public, anon;
revoke all on function public.delete_own_message(text, uuid) from public, anon;
revoke all on function public.list_direct_candidates() from public, anon;
revoke all on function public.list_conversation_receipts(uuid, uuid) from public, anon;

grant execute on function public.list_messaging_inbox() to authenticated;
grant execute on function public.list_conversation_messages(uuid, timestamptz, uuid, integer) to authenticated;
grant execute on function public.send_project_message(integer, text, uuid, text) to authenticated;
grant execute on function public.mark_conversation_read(uuid) to authenticated;
grant execute on function public.messaging_unread_total() to authenticated;
grant execute on function public.set_conversation_preference(uuid, boolean, boolean, boolean, boolean, boolean) to authenticated;
grant execute on function public.search_messaging(text, text, boolean) to authenticated;
grant execute on function public.edit_own_message(text, uuid, text) to authenticated;
grant execute on function public.delete_own_message(text, uuid) to authenticated;
grant execute on function public.list_direct_candidates() to authenticated;
grant execute on function public.list_conversation_receipts(uuid, uuid) to authenticated;

commit;
