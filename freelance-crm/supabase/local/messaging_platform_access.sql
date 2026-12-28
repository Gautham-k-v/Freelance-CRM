-- Phase 14B messaging authorization and controlled writes.
-- Apply after supabase/local/messaging_platform_schema.sql as postgres.
-- Do not run this file on hosted Supabase.
--
-- Direct and group writes go through SECURITY DEFINER functions.
-- Project chat keeps the existing project_messages REST path, with tighter
-- grants and conversation binding. Employers remain excluded from project
-- chat until the later employer messaging install.

begin;

do $preflight$
begin
  if current_user is distinct from 'postgres' then
    raise exception 'Install messaging access as postgres.';
  end if;

  if to_regclass('public.conversations') is null
    or to_regclass('public.conversation_members') is null
    or to_regclass('public.conversation_messages') is null
    or to_regprocedure('public.can_read_record(text,text)') is null
    or to_regprocedure('public.profile_status()') is null
  then
    raise exception 'Messaging schema or access helpers are missing.';
  end if;
end
$preflight$;

create or replace function public.messaging_account_ready()
returns boolean
language sql
stable
security definer
set search_path = pg_catalog, public, pg_temp
as $$
  select auth.uid() is not null
    and public.profile_status() = 'active'
    and public.app_role() in ('admin', 'developer', 'client', 'employer')
$$;

create or replace function public.messaging_user_on_project(p_user uuid, p_project_id integer)
returns boolean
language sql
stable
security definer
set search_path = pg_catalog, public, pg_temp
as $$
  select p_user is not null
    and p_project_id is not null
    and exists (
      select 1
      from public.projects as projects
      where projects.id = p_project_id
        and (
          projects.client_user_id = p_user
          or projects.developer_user_id = p_user
          or projects.employer_user_id = p_user
          or exists (
            select 1
            from public.project_assignments as assignments
            where assignments.project_id = projects.id
              and assignments.user_id = p_user
          )
          or exists (
            select 1
            from public.access_grants as grants
            where grants.user_id = p_user
              and grants.resource = 'projects'
              and grants.record_id = projects.id::text
          )
        )
    )
$$;

create or replace function public.messaging_shares_project(p_other uuid)
returns boolean
language sql
stable
security definer
set search_path = pg_catalog, public, pg_temp
as $$
  select p_other is not null
    and auth.uid() is not null
    and p_other <> auth.uid()
    and exists (
      select 1
      from public.projects as projects
      where public.messaging_user_on_project(auth.uid(), projects.id)
        and public.messaging_user_on_project(p_other, projects.id)
    )
$$;

create or replace function public.messaging_direct_allowed(p_other uuid)
returns boolean
language plpgsql
stable
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  other_role text;
  other_status text;
begin
  if not public.messaging_account_ready() or p_other is null or p_other = auth.uid() then
    return false;
  end if;

  select profiles.role, profiles.status
    into other_role, other_status
  from public.profiles
  where profiles.id = p_other;

  if other_status is distinct from 'active' or other_role is null then
    return false;
  end if;

  if public.is_admin() or other_role = 'admin' then
    return true;
  end if;

  return public.messaging_shares_project(p_other);
end;
$$;

create or replace function public.can_access_conversation(p_conversation_id uuid)
returns boolean
language plpgsql
stable
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  conversation_row public.conversations%rowtype;
begin
  if not public.messaging_account_ready() or p_conversation_id is null then
    return false;
  end if;

  select * into conversation_row
  from public.conversations
  where conversations.id = p_conversation_id;

  if not found then
    return false;
  end if;

  if conversation_row.kind = 'project' then
    if public.app_role() = 'employer' then
      return false;
    end if;
    return public.is_admin()
      or public.can_read_record('projects', conversation_row.project_id::text);
  end if;

  if conversation_row.kind = 'direct' then
    return exists (
      select 1
      from public.conversation_members as members
      join public.conversation_members as other
        on other.conversation_id = members.conversation_id
       and other.user_id <> members.user_id
       and other.left_at is null
      where members.conversation_id = p_conversation_id
        and members.user_id = auth.uid()
        and members.left_at is null
        and public.messaging_direct_allowed(other.user_id)
    );
  end if;

  return exists (
    select 1
    from public.conversation_members as members
    where members.conversation_id = p_conversation_id
      and members.user_id = auth.uid()
      and members.left_at is null
  );
end;
$$;

create or replace function public.can_write_conversation(p_conversation_id uuid)
returns boolean
language sql
stable
security definer
set search_path = pg_catalog, public, pg_temp
as $$
  select public.can_access_conversation(p_conversation_id)
$$;

create or replace function public.consume_messaging_limit(
  p_action text,
  p_limit integer,
  p_window_seconds integer
)
returns boolean
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  started_at timestamptz;
  seen_count integer;
begin
  if not public.messaging_account_ready() then
    raise exception 'Messaging is not available for this account.';
  end if;

  if p_action is null
    or p_action !~ '^[a-z_]{1,40}$'
    or p_limit is null
    or p_limit < 1
    or p_limit > 300
    or p_window_seconds is null
    or p_window_seconds < 10
    or p_window_seconds > 3600
  then
    raise exception 'The messaging limit request is not valid.';
  end if;

  perform pg_advisory_xact_lock(hashtext(auth.uid()::text), hashtext(p_action));

  select limits.window_started_at, limits.request_count
    into started_at, seen_count
  from public.messaging_rate_limits as limits
  where limits.user_id = auth.uid()
    and limits.action = p_action
  for update;

  if started_at is null then
    insert into public.messaging_rate_limits (user_id, action, window_started_at, request_count)
    values (auth.uid(), p_action, timezone('utc', now()), 1);
    return true;
  end if;

  if started_at <= timezone('utc', now()) - make_interval(secs => p_window_seconds) then
    update public.messaging_rate_limits
    set window_started_at = timezone('utc', now()),
        request_count = 1
    where user_id = auth.uid()
      and action = p_action;
    return true;
  end if;

  if seen_count >= p_limit then
    return false;
  end if;

  update public.messaging_rate_limits
  set request_count = request_count + 1
  where user_id = auth.uid()
    and action = p_action;
  return true;
end;
$$;

create or replace function public.ensure_project_conversation(p_project_id integer)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  v_conversation_id uuid;
begin
  if p_project_id is null then
    raise exception 'The project conversation is not valid.';
  end if;

  select conversations.id
    into v_conversation_id
  from public.conversations
  where conversations.kind = 'project'
    and conversations.project_id = p_project_id;

  if v_conversation_id is not null then
    return v_conversation_id;
  end if;

  insert into public.conversations (kind, project_id)
  values ('project', p_project_id)
  on conflict do nothing;

  select conversations.id
    into v_conversation_id
  from public.conversations
  where conversations.kind = 'project'
    and conversations.project_id = p_project_id;

  if v_conversation_id is null then
    raise exception 'The project conversation could not be created.';
  end if;

  return v_conversation_id;
end;
$$;

create or replace function public.open_direct_conversation(p_other uuid)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  low_id uuid;
  high_id uuid;
  v_conversation_id uuid;
begin
  if not public.consume_messaging_limit('conversation_create', 20, 60) then
    raise exception 'Too many conversation requests. Try again shortly.';
  end if;

  if not public.messaging_direct_allowed(p_other) then
    raise exception 'That direct conversation is not authorized.';
  end if;

  if auth.uid() < p_other then
    low_id := auth.uid();
    high_id := p_other;
  else
    low_id := p_other;
    high_id := auth.uid();
  end if;

  select conversations.id
    into v_conversation_id
  from public.conversations
  where conversations.kind = 'direct'
    and conversations.direct_user_low = low_id
    and conversations.direct_user_high = high_id;

  if v_conversation_id is null then
    insert into public.conversations (kind, direct_user_low, direct_user_high, created_by)
    values ('direct', low_id, high_id, auth.uid())
    returning id into v_conversation_id;
  end if;

  insert into public.conversation_members (conversation_id, user_id, member_role, history_visible_from)
  values
    (v_conversation_id, auth.uid(), 'member', timezone('utc', now()) - interval '100 years'),
    (v_conversation_id, p_other, 'member', timezone('utc', now()) - interval '100 years')
  on conflict on constraint conversation_members_pkey do update
    set left_at = null;

  return v_conversation_id;
end;
$$;

create or replace function public.create_group_conversation(
  p_title text,
  p_description text,
  p_member_ids uuid[]
)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  v_conversation_id uuid;
  member_id uuid;
  clean_title text := btrim(coalesce(p_title, ''));
  clean_description text := nullif(btrim(coalesce(p_description, '')), '');
  member_ids uuid[];
begin
  if not public.consume_messaging_limit('group_create', 10, 60) then
    raise exception 'Too many group requests. Try again shortly.';
  end if;

  if not public.messaging_account_ready() then
    raise exception 'Messaging is not available for this account.';
  end if;

  if char_length(clean_title) < 1 or char_length(clean_title) > 80 then
    raise exception 'The group name is not valid.';
  end if;

  if clean_description is not null and char_length(clean_description) > 500 then
    raise exception 'The group description is not valid.';
  end if;

  select array_agg(distinct member)
    into member_ids
  from unnest(coalesce(p_member_ids, array[]::uuid[])) as member
  where member is not null
    and member <> auth.uid();

  if coalesce(array_length(member_ids, 1), 0) < 1 then
    raise exception 'A group needs at least one other authorized member.';
  end if;

  if array_length(member_ids, 1) > 49 then
    raise exception 'A group can include at most 50 members.';
  end if;

  foreach member_id in array member_ids
  loop
    if not public.messaging_direct_allowed(member_id) then
      raise exception 'A selected group member is not authorized.';
    end if;
  end loop;

  insert into public.conversations (kind, title, description, created_by)
  values ('group', clean_title, clean_description, auth.uid())
  returning id into v_conversation_id;

  insert into public.conversation_members (conversation_id, user_id, member_role, history_visible_from)
  values (v_conversation_id, auth.uid(), 'owner', timezone('utc', now()));

  foreach member_id in array member_ids
  loop
    insert into public.conversation_members (conversation_id, user_id, member_role, history_visible_from)
    values (v_conversation_id, member_id, 'member', timezone('utc', now()));
  end loop;

  insert into public.conversation_messages (conversation_id, author_id, body, message_kind)
  values (v_conversation_id, null, 'Group created.', 'system');

  return v_conversation_id;
end;
$$;

create or replace function public.send_conversation_message(
  p_conversation_id uuid,
  p_body text,
  p_reply_to_id uuid default null,
  p_client_nonce text default null
)
returns public.conversation_messages
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  clean_body text := btrim(coalesce(p_body, ''));
  existing public.conversation_messages%rowtype;
  inserted public.conversation_messages%rowtype;
  conversation_kind text;
begin
  if not public.consume_messaging_limit('message_send', 30, 60) then
    raise exception 'Too many messages. Try again shortly.';
  end if;

  if not public.can_write_conversation(p_conversation_id) then
    raise exception 'This conversation is not available.';
  end if;

  select conversations.kind into conversation_kind
  from public.conversations
  where conversations.id = p_conversation_id;

  if conversation_kind = 'project' then
    raise exception 'Project messages use the project conversation path.';
  end if;

  if char_length(clean_body) < 1 or char_length(clean_body) > 2000 then
    raise exception 'The message text is not valid.';
  end if;

  if p_client_nonce is not null then
    select * into existing
    from public.conversation_messages
    where conversation_id = p_conversation_id
      and author_id = auth.uid()
      and client_nonce = p_client_nonce;
    if found then
      return existing;
    end if;
  end if;

  if p_reply_to_id is not null and not exists (
    select 1
    from public.conversation_messages as messages
    join public.conversation_members as members
      on members.conversation_id = messages.conversation_id
     and members.user_id = auth.uid()
     and members.left_at is null
    where messages.id = p_reply_to_id
      and messages.conversation_id = p_conversation_id
      and messages.created_at >= members.history_visible_from
      and messages.deleted_at is null
  ) then
    raise exception 'The replied message is not available.';
  end if;

  insert into public.conversation_messages (
    conversation_id, author_id, body, message_kind, reply_to_id, client_nonce
  )
  values (
    p_conversation_id, auth.uid(), clean_body, 'user', p_reply_to_id, p_client_nonce
  )
  returning * into inserted;

  update public.conversations
  set updated_at = timezone('utc', now())
  where id = p_conversation_id;

  return inserted;
end;
$$;

create or replace function public.bind_project_message_conversation()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
begin
  if new.project_id is null and new.project_ref is not null then
    new.project_id := new.project_ref::integer;
  end if;

  new.conversation_id := public.ensure_project_conversation(new.project_id);
  new.author_id := coalesce(auth.uid(), new.author_id);
  new.created_at := coalesce(new.created_at, timezone('utc', now()));
  new.message_kind := coalesce(new.message_kind, 'user');
  if new.body is not null then
    new.body := btrim(new.body);
  end if;
  return new;
end;
$$;

create or replace function public.create_project_conversation_row()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
begin
  perform public.ensure_project_conversation(new.id);
  return new;
end;
$$;

drop trigger if exists project_messages_bind_conversation on public.project_messages;
create trigger project_messages_bind_conversation
  before insert on public.project_messages
  for each row execute function public.bind_project_message_conversation();

drop trigger if exists projects_create_conversation on public.projects;
create trigger projects_create_conversation
  after insert on public.projects
  for each row execute function public.create_project_conversation_row();

drop policy if exists conversations_select on public.conversations;
create policy conversations_select on public.conversations
  for select to authenticated
  using (public.can_access_conversation(id));

drop policy if exists conversation_members_select on public.conversation_members;
create policy conversation_members_select on public.conversation_members
  for select to authenticated
  using (public.can_access_conversation(conversation_id));

drop policy if exists conversation_messages_select on public.conversation_messages;
create policy conversation_messages_select on public.conversation_messages
  for select to authenticated
  using (
    public.can_access_conversation(conversation_id)
    and exists (
      select 1
      from public.conversations
      where conversations.id = conversation_messages.conversation_id
        and (
          conversations.kind = 'project'
          or exists (
            select 1
            from public.conversation_members as members
            where members.conversation_id = conversation_messages.conversation_id
              and members.user_id = auth.uid()
              and members.left_at is null
              and conversation_messages.created_at >= members.history_visible_from
          )
        )
    )
  );

drop policy if exists conversation_message_reads_select on public.conversation_message_reads;
create policy conversation_message_reads_select on public.conversation_message_reads
  for select to authenticated
  using (
    exists (
      select 1
      from public.conversation_messages as messages
      where messages.id = conversation_message_reads.message_id
        and public.can_access_conversation(messages.conversation_id)
    )
  );

drop policy if exists conversation_preferences_select on public.conversation_preferences;
create policy conversation_preferences_select on public.conversation_preferences
  for select to authenticated
  using (user_id = auth.uid() and public.can_access_conversation(conversation_id));

drop policy if exists message_attachments_select on public.message_attachments;
create policy message_attachments_select on public.message_attachments
  for select to authenticated
  using (deleted_at is null and public.can_access_conversation(conversation_id));

alter function public.messaging_account_ready() owner to postgres;
alter function public.messaging_user_on_project(uuid, integer) owner to postgres;
alter function public.messaging_shares_project(uuid) owner to postgres;
alter function public.messaging_direct_allowed(uuid) owner to postgres;
alter function public.can_access_conversation(uuid) owner to postgres;
alter function public.can_write_conversation(uuid) owner to postgres;
alter function public.consume_messaging_limit(text, integer, integer) owner to postgres;
alter function public.ensure_project_conversation(integer) owner to postgres;
alter function public.open_direct_conversation(uuid) owner to postgres;
alter function public.create_group_conversation(text, text, uuid[]) owner to postgres;
alter function public.send_conversation_message(uuid, text, uuid, text) owner to postgres;
alter function public.bind_project_message_conversation() owner to postgres;
alter function public.create_project_conversation_row() owner to postgres;

revoke all on function public.messaging_account_ready() from public, anon;
revoke all on function public.messaging_user_on_project(uuid, integer) from public, anon, authenticated;
revoke all on function public.messaging_shares_project(uuid) from public, anon;
revoke all on function public.messaging_direct_allowed(uuid) from public, anon;
revoke all on function public.can_access_conversation(uuid) from public, anon;
revoke all on function public.can_write_conversation(uuid) from public, anon;
revoke all on function public.consume_messaging_limit(text, integer, integer) from public, anon, authenticated;
revoke all on function public.ensure_project_conversation(integer) from public, anon, authenticated;
revoke all on function public.open_direct_conversation(uuid) from public, anon;
revoke all on function public.create_group_conversation(text, text, uuid[]) from public, anon;
revoke all on function public.send_conversation_message(uuid, text, uuid, text) from public, anon;
revoke all on function public.bind_project_message_conversation() from public, anon, authenticated;
revoke all on function public.create_project_conversation_row() from public, anon, authenticated;

grant execute on function public.messaging_account_ready() to authenticated;
grant execute on function public.messaging_shares_project(uuid) to authenticated;
grant execute on function public.messaging_direct_allowed(uuid) to authenticated;
grant execute on function public.can_access_conversation(uuid) to authenticated;
grant execute on function public.can_write_conversation(uuid) to authenticated;
grant execute on function public.open_direct_conversation(uuid) to authenticated;
grant execute on function public.create_group_conversation(text, text, uuid[]) to authenticated;
grant execute on function public.send_conversation_message(uuid, text, uuid, text) to authenticated;

do $publication$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    begin
      alter publication supabase_realtime add table public.conversation_messages;
    exception
      when duplicate_object then null;
    end;
    begin
      alter publication supabase_realtime add table public.conversation_message_reads;
    exception
      when duplicate_object then null;
    end;
    begin
      alter publication supabase_realtime add table public.conversations;
    exception
      when duplicate_object then null;
    end;
  end if;
end
$publication$;

commit;
