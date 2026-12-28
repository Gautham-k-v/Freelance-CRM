-- Phase 14J group membership lifecycle.
-- Apply after messaging_platform_queries.sql as postgres.
-- Do not run this file on hosted Supabase.

begin;

do $preflight$
begin
  if current_user is distinct from 'postgres' then
    raise exception 'Install group management as postgres.';
  end if;
  if to_regprocedure('public.can_access_conversation(uuid)') is null then
    raise exception 'Messaging access functions are missing.';
  end if;
end
$preflight$;

create or replace function public.can_write_conversation(p_conversation_id uuid)
returns boolean
language sql
stable
security definer
set search_path = pg_catalog, public, pg_temp
as $$
  select public.can_access_conversation(p_conversation_id)
    and not exists (
      select 1
      from public.conversations
      where conversations.id = p_conversation_id
        and conversations.kind = 'group'
        and conversations.archived_at is not null
    )
$$;

create or replace function public.messaging_group_role(p_conversation_id uuid)
returns text
language sql
stable
security definer
set search_path = pg_catalog, public, pg_temp
as $$
  select members.member_role
  from public.conversation_members as members
  join public.conversations
    on conversations.id = members.conversation_id
  where members.conversation_id = p_conversation_id
    and members.user_id = auth.uid()
    and members.left_at is null
    and conversations.kind = 'group'
$$;

create or replace function public.messaging_write_system_message(
  p_conversation_id uuid,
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
    raise exception 'The system message is not valid.';
  end if;

  insert into public.conversation_messages (conversation_id, author_id, body, message_kind)
  values (p_conversation_id, null, clean_body, 'system');

  update public.conversations
  set updated_at = timezone('utc', now())
  where id = p_conversation_id;
end;
$$;

create or replace function public.list_conversation_participants(p_conversation_id uuid)
returns table (
  user_id uuid,
  full_name text,
  email text,
  role text,
  member_role text,
  joined_at timestamptz
)
language plpgsql
stable
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  conversation_kind text;
  project_ref integer;
begin
  if not public.can_access_conversation(p_conversation_id) then
    raise exception 'This conversation is not available.';
  end if;

  select conversations.kind, conversations.project_id
    into conversation_kind, project_ref
  from public.conversations
  where conversations.id = p_conversation_id;

  if conversation_kind = 'project' then
    return query
    select distinct
      profiles.id,
      profiles.full_name,
      profiles.email,
      profiles.role,
      'member'::text,
      null::timestamptz
    from public.profiles
    where profiles.status = 'active'
      and (
        profiles.role = 'admin'
        or public.messaging_user_on_project(profiles.id, project_ref)
      )
    order by coalesce(profiles.full_name, profiles.email), profiles.id;
    return;
  end if;

  return query
  select
    profiles.id,
    profiles.full_name,
    profiles.email,
    profiles.role,
    members.member_role,
    members.joined_at
  from public.conversation_members as members
  join public.profiles on profiles.id = members.user_id
  where members.conversation_id = p_conversation_id
    and members.left_at is null
  order by members.member_role, coalesce(profiles.full_name, profiles.email), profiles.id;
end;
$$;

create or replace function public.add_group_members(
  p_conversation_id uuid,
  p_member_ids uuid[]
)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  actor_role text;
  member_id uuid;
  member_ids uuid[];
  active_count integer;
begin
  if not public.consume_messaging_limit('membership_change', 20, 60) then
    raise exception 'Too many membership changes. Try again shortly.';
  end if;

  actor_role := public.messaging_group_role(p_conversation_id);
  if actor_role is null or actor_role not in ('owner', 'manager') then
    raise exception 'This group cannot be updated.';
  end if;
  if not public.can_write_conversation(p_conversation_id) then
    raise exception 'This conversation is not available.';
  end if;

  select array_agg(distinct member)
    into member_ids
  from unnest(coalesce(p_member_ids, array[]::uuid[])) as member
  where member is not null
    and member <> auth.uid();

  if coalesce(array_length(member_ids, 1), 0) < 1 then
    raise exception 'Select at least one authorized member.';
  end if;

  select count(*)::integer into active_count
  from public.conversation_members
  where conversation_id = p_conversation_id
    and left_at is null;

  if active_count + array_length(member_ids, 1) > 50 then
    raise exception 'A group can include at most 50 members.';
  end if;

  foreach member_id in array member_ids
  loop
    if not public.messaging_direct_allowed(member_id) then
      raise exception 'A selected group member is not authorized.';
    end if;

    insert into public.conversation_members (
      conversation_id, user_id, member_role, joined_at, left_at, history_visible_from
    )
    values (
      p_conversation_id, member_id, 'member', timezone('utc', now()), null, timezone('utc', now())
    )
    on conflict on constraint conversation_members_pkey do update
      set left_at = null,
          member_role = 'member',
          joined_at = timezone('utc', now()),
          history_visible_from = timezone('utc', now());

    perform public.messaging_write_system_message(p_conversation_id, 'A member was added.');
  end loop;
end;
$$;

create or replace function public.remove_group_member(
  p_conversation_id uuid,
  p_user_id uuid
)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  actor_role text;
  target_role text;
begin
  if not public.consume_messaging_limit('membership_change', 20, 60) then
    raise exception 'Too many membership changes. Try again shortly.';
  end if;

  actor_role := public.messaging_group_role(p_conversation_id);
  if actor_role is null or actor_role not in ('owner', 'manager') then
    raise exception 'This group cannot be updated.';
  end if;
  if p_user_id is null or p_user_id = auth.uid() then
    raise exception 'Use leave to exit this group.';
  end if;

  select members.member_role into target_role
  from public.conversation_members as members
  where members.conversation_id = p_conversation_id
    and members.user_id = p_user_id
    and members.left_at is null;

  if target_role is null then
    raise exception 'That member is not in this group.';
  end if;
  if target_role = 'owner' or (actor_role = 'manager' and target_role <> 'member') then
    raise exception 'That member cannot be removed.';
  end if;

  update public.conversation_members
  set left_at = timezone('utc', now())
  where conversation_id = p_conversation_id
    and user_id = p_user_id
    and left_at is null;

  perform public.messaging_write_system_message(p_conversation_id, 'A member was removed.');
end;
$$;

create or replace function public.leave_group_conversation(p_conversation_id uuid)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  actor_role text;
  remaining integer;
begin
  if not public.consume_messaging_limit('membership_change', 20, 60) then
    raise exception 'Too many membership changes. Try again shortly.';
  end if;

  actor_role := public.messaging_group_role(p_conversation_id);
  if actor_role is null then
    raise exception 'This conversation is not available.';
  end if;

  select count(*)::integer into remaining
  from public.conversation_members
  where conversation_id = p_conversation_id
    and left_at is null
    and user_id <> auth.uid();

  if actor_role = 'owner' and remaining > 0 then
    raise exception 'Transfer ownership before leaving this group.';
  end if;

  update public.conversation_members
  set left_at = timezone('utc', now())
  where conversation_id = p_conversation_id
    and user_id = auth.uid()
    and left_at is null;

  if remaining = 0 then
    update public.conversations
    set archived_at = timezone('utc', now()),
        updated_at = timezone('utc', now())
    where id = p_conversation_id;
  else
    perform public.messaging_write_system_message(p_conversation_id, 'A member left.');
  end if;
end;
$$;

create or replace function public.transfer_group_ownership(
  p_conversation_id uuid,
  p_user_id uuid
)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
begin
  if not public.consume_messaging_limit('membership_change', 20, 60) then
    raise exception 'Too many membership changes. Try again shortly.';
  end if;
  if public.messaging_group_role(p_conversation_id) is distinct from 'owner' then
    raise exception 'Only the group owner can transfer ownership.';
  end if;
  if p_user_id is null or p_user_id = auth.uid() then
    raise exception 'Choose another current member.';
  end if;
  if not exists (
    select 1
    from public.conversation_members
    where conversation_id = p_conversation_id
      and user_id = p_user_id
      and left_at is null
  ) then
    raise exception 'That member is not in this group.';
  end if;

  update public.conversation_members
  set member_role = 'manager'
  where conversation_id = p_conversation_id
    and user_id = auth.uid()
    and left_at is null;

  update public.conversation_members
  set member_role = 'owner'
  where conversation_id = p_conversation_id
    and user_id = p_user_id
    and left_at is null;

  perform public.messaging_write_system_message(p_conversation_id, 'Group ownership was transferred.');
end;
$$;

create or replace function public.set_group_member_role(
  p_conversation_id uuid,
  p_user_id uuid,
  p_member_role text
)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
begin
  if not public.consume_messaging_limit('membership_change', 20, 60) then
    raise exception 'Too many membership changes. Try again shortly.';
  end if;
  if public.messaging_group_role(p_conversation_id) is distinct from 'owner' then
    raise exception 'Only the group owner can change member roles.';
  end if;
  if p_member_role not in ('manager', 'member') then
    raise exception 'The member role is not valid.';
  end if;
  if p_user_id is null or p_user_id = auth.uid() then
    raise exception 'The owner role cannot be changed here.';
  end if;

  update public.conversation_members
  set member_role = p_member_role
  where conversation_id = p_conversation_id
    and user_id = p_user_id
    and left_at is null
    and member_role <> 'owner';

  if not found then
    raise exception 'That member role could not be changed.';
  end if;
end;
$$;

create or replace function public.archive_group_conversation(p_conversation_id uuid)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
begin
  if public.messaging_group_role(p_conversation_id) is distinct from 'owner' then
    raise exception 'Only the group owner can archive this group.';
  end if;

  update public.conversations
  set archived_at = timezone('utc', now()),
      updated_at = timezone('utc', now())
  where id = p_conversation_id
    and kind = 'group';

  perform public.messaging_write_system_message(p_conversation_id, 'This group was archived.');
end;
$$;

alter function public.can_write_conversation(uuid) owner to postgres;
alter function public.messaging_group_role(uuid) owner to postgres;
alter function public.messaging_write_system_message(uuid, text) owner to postgres;
alter function public.list_conversation_participants(uuid) owner to postgres;
alter function public.add_group_members(uuid, uuid[]) owner to postgres;
alter function public.remove_group_member(uuid, uuid) owner to postgres;
alter function public.leave_group_conversation(uuid) owner to postgres;
alter function public.transfer_group_ownership(uuid, uuid) owner to postgres;
alter function public.set_group_member_role(uuid, uuid, text) owner to postgres;
alter function public.archive_group_conversation(uuid) owner to postgres;

revoke all on function public.can_write_conversation(uuid) from public, anon;
revoke all on function public.messaging_group_role(uuid) from public, anon, authenticated;
revoke all on function public.messaging_write_system_message(uuid, text) from public, anon, authenticated;
revoke all on function public.list_conversation_participants(uuid) from public, anon;
revoke all on function public.add_group_members(uuid, uuid[]) from public, anon;
revoke all on function public.remove_group_member(uuid, uuid) from public, anon;
revoke all on function public.leave_group_conversation(uuid) from public, anon;
revoke all on function public.transfer_group_ownership(uuid, uuid) from public, anon;
revoke all on function public.set_group_member_role(uuid, uuid, text) from public, anon;
revoke all on function public.archive_group_conversation(uuid) from public, anon;

grant execute on function public.can_write_conversation(uuid) to authenticated;
grant execute on function public.list_conversation_participants(uuid) to authenticated;
grant execute on function public.add_group_members(uuid, uuid[]) to authenticated;
grant execute on function public.remove_group_member(uuid, uuid) to authenticated;
grant execute on function public.leave_group_conversation(uuid) to authenticated;
grant execute on function public.transfer_group_ownership(uuid, uuid) to authenticated;
grant execute on function public.set_group_member_role(uuid, uuid, text) to authenticated;
grant execute on function public.archive_group_conversation(uuid) to authenticated;

commit;
