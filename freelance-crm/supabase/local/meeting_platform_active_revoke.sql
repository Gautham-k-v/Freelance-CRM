-- Phase 14P-FINAL: revoke live meeting media when account or relationship access ends.
-- Apply after meeting_platform_identity_reconcile.sql as postgres.
-- Do not run this file on hosted Supabase.

begin;

do $preflight$
begin
  if current_user is distinct from 'postgres' then
    raise exception 'Install meeting active revocation as postgres.';
  end if;
  if to_regprocedure('public.meeting_enqueue_media_command(uuid,text,text)') is null
    or to_regprocedure('public.list_allowed_meeting_identities()') is null
    or to_regprocedure('public.messaging_user_on_project(uuid,integer)') is null
  then
    raise exception 'Meeting or messaging helpers are missing.';
  end if;
end
$preflight$;

create or replace function public.meeting_user_account_active(p_user_id uuid)
returns boolean
language sql
stable
security definer
set search_path = pg_catalog, public, pg_temp
as $$
  select exists (
    select 1
    from public.profiles
    where profiles.id = p_user_id
      and profiles.status = 'active'
      and profiles.role in ('admin', 'developer', 'client', 'employer')
  );
$$;

create or replace function public.meeting_users_share_direct(p_left uuid, p_right uuid)
returns boolean
language plpgsql
stable
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  left_role text;
  right_role text;
begin
  if p_left is null or p_right is null or p_left = p_right then
    return false;
  end if;
  if not public.meeting_user_account_active(p_left) or not public.meeting_user_account_active(p_right) then
    return false;
  end if;

  select profiles.role into left_role from public.profiles where profiles.id = p_left;
  select profiles.role into right_role from public.profiles where profiles.id = p_right;
  if left_role = 'admin' or right_role = 'admin' then
    return true;
  end if;

  return exists (
    select 1
    from public.projects as projects
    where public.messaging_user_on_project(p_left, projects.id)
      and public.messaging_user_on_project(p_right, projects.id)
  );
end;
$$;

create or replace function public.meeting_user_still_authorized(p_meeting_id uuid, p_user_id uuid)
returns boolean
language plpgsql
stable
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  meeting_row public.meetings%rowtype;
  conversation_row public.conversations%rowtype;
  other_user uuid;
begin
  if p_meeting_id is null or p_user_id is null or not public.meeting_user_account_active(p_user_id) then
    return false;
  end if;

  select * into meeting_row from public.meetings where id = p_meeting_id;
  if not found or meeting_row.status not in ('scheduled', 'waiting', 'active') then
    return false;
  end if;

  select * into conversation_row from public.conversations where id = meeting_row.conversation_id;
  if not found then
    return false;
  end if;

  if conversation_row.kind = 'project' then
    return public.messaging_user_on_project(p_user_id, conversation_row.project_id)
      or exists (
        select 1 from public.profiles
        where profiles.id = p_user_id and profiles.role = 'admin' and profiles.status = 'active'
      );
  end if;

  if conversation_row.kind = 'group' then
    return exists (
      select 1
      from public.conversation_members as members
      where members.conversation_id = conversation_row.id
        and members.user_id = p_user_id
        and members.left_at is null
    );
  end if;

  select members.user_id into other_user
  from public.conversation_members as members
  where members.conversation_id = conversation_row.id
    and members.user_id <> p_user_id
    and members.left_at is null
  limit 1;

  return other_user is not null
    and exists (
      select 1
      from public.conversation_members as members
      where members.conversation_id = conversation_row.id
        and members.user_id = p_user_id
        and members.left_at is null
    )
    and public.meeting_users_share_direct(p_user_id, other_user);
end;
$$;

create or replace function public.meeting_revoke_user_from_open_meetings(p_user_id uuid)
returns integer
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  meeting_row public.meetings%rowtype;
  identity text;
  revoked_count integer := 0;
begin
  if p_user_id is null then
    return 0;
  end if;

  for meeting_row in
    select meetings.*
    from public.meetings as meetings
    join public.meeting_participants as participants
      on participants.meeting_id = meetings.id
    where participants.user_id = p_user_id
      and meetings.status in ('waiting', 'active', 'scheduled')
      and participants.removed_at is null
      and participants.admission_state in ('admitted', 'waiting', 'invited')
  loop
    if public.meeting_user_still_authorized(meeting_row.id, p_user_id) then
      continue;
    end if;

    if meeting_row.host_user_id = p_user_id and meeting_row.status in ('waiting', 'active') then
      update public.meetings
      set status = 'completed',
          ended_at = timezone('utc', now()),
          updated_at = timezone('utc', now())
      where id = meeting_row.id;
      perform public.meeting_enqueue_media_command(meeting_row.id, 'delete_room', null);
    end if;

    update public.meeting_participants
    set admission_state = 'removed',
        removed_at = timezone('utc', now()),
        left_at = timezone('utc', now()),
        hand_raised = false
    where meeting_id = meeting_row.id
      and user_id = p_user_id
      and removed_at is null;

    for identity in
      select sessions.livekit_identity
      from public.meeting_connection_sessions as sessions
      where sessions.meeting_id = meeting_row.id
        and sessions.user_id = p_user_id
        and sessions.status in ('issued', 'connected')
    loop
      perform public.meeting_enqueue_media_command(meeting_row.id, 'remove_participant', identity);
    end loop;

    update public.meeting_connection_sessions
    set status = 'revoked', revoked_at = timezone('utc', now())
    where meeting_id = meeting_row.id
      and user_id = p_user_id
      and status in ('issued', 'connected');

    revoked_count := revoked_count + 1;
  end loop;

  return revoked_count;
end;
$$;

create or replace function public.meeting_revoke_unauthorized_participants()
returns integer
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  target uuid;
  revoked_count integer := 0;
begin
  for target in
    select distinct participants.user_id
    from public.meeting_participants as participants
    join public.meetings as meetings on meetings.id = participants.meeting_id
    where meetings.status in ('waiting', 'active', 'scheduled')
      and participants.removed_at is null
      and participants.admission_state in ('admitted', 'waiting', 'invited')
      and not public.meeting_user_still_authorized(meetings.id, participants.user_id)
  loop
    revoked_count := revoked_count + public.meeting_revoke_user_from_open_meetings(target);
  end loop;
  return revoked_count;
end;
$$;

create or replace function public.list_allowed_meeting_identities()
returns table (
  room_name text,
  livekit_identity text
)
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
begin
  perform public.meeting_revoke_unauthorized_participants();

  return query
  select meetings.room_name, sessions.livekit_identity
  from public.meeting_connection_sessions as sessions
  join public.meetings as meetings on meetings.id = sessions.meeting_id
  join public.meeting_participants as participants
    on participants.meeting_id = meetings.id
   and participants.user_id = sessions.user_id
  where meetings.status in ('waiting', 'active')
    and sessions.status in ('issued', 'connected')
    and participants.admission_state = 'admitted'
    and participants.removed_at is null
    and public.meeting_user_still_authorized(meetings.id, sessions.user_id);
end;
$$;

create or replace function public.meeting_profiles_revoke_media()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
begin
  if new.status is distinct from 'active' or new.role is distinct from old.role then
    perform public.meeting_revoke_user_from_open_meetings(new.id);
  end if;
  return new;
end;
$$;

create or replace function public.meeting_assignment_revoke_media()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
begin
  perform public.meeting_revoke_unauthorized_participants();
  return coalesce(new, old);
end;
$$;

create or replace function public.meeting_project_revoke_media()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
begin
  if new.client_user_id is distinct from old.client_user_id
    or new.developer_user_id is distinct from old.developer_user_id
    or new.employer_user_id is distinct from old.employer_user_id
  then
    perform public.meeting_revoke_unauthorized_participants();
  end if;
  return new;
end;
$$;

create or replace function public.meeting_membership_revoke_media()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
begin
  if new.left_at is not null and old.left_at is null then
    perform public.meeting_revoke_user_from_open_meetings(new.user_id);
  end if;
  return new;
end;
$$;

drop trigger if exists meeting_profiles_revoke_media on public.profiles;
create trigger meeting_profiles_revoke_media
after update of status, role on public.profiles
for each row
execute function public.meeting_profiles_revoke_media();

drop trigger if exists meeting_assignment_revoke_media on public.project_assignments;
create trigger meeting_assignment_revoke_media
after insert or update or delete on public.project_assignments
for each row
execute function public.meeting_assignment_revoke_media();

drop trigger if exists meeting_project_revoke_media on public.projects;
create trigger meeting_project_revoke_media
after update of client_user_id, developer_user_id, employer_user_id on public.projects
for each row
execute function public.meeting_project_revoke_media();

drop trigger if exists meeting_membership_revoke_media on public.conversation_members;
create trigger meeting_membership_revoke_media
after update of left_at on public.conversation_members
for each row
execute function public.meeting_membership_revoke_media();

alter function public.meeting_user_account_active(uuid) owner to postgres;
alter function public.meeting_users_share_direct(uuid, uuid) owner to postgres;
alter function public.meeting_user_still_authorized(uuid, uuid) owner to postgres;
alter function public.meeting_revoke_user_from_open_meetings(uuid) owner to postgres;
alter function public.meeting_revoke_unauthorized_participants() owner to postgres;
alter function public.list_allowed_meeting_identities() owner to postgres;
alter function public.meeting_profiles_revoke_media() owner to postgres;
alter function public.meeting_assignment_revoke_media() owner to postgres;
alter function public.meeting_project_revoke_media() owner to postgres;
alter function public.meeting_membership_revoke_media() owner to postgres;

revoke all on function public.meeting_user_account_active(uuid) from public, anon, authenticated;
revoke all on function public.meeting_users_share_direct(uuid, uuid) from public, anon, authenticated;
revoke all on function public.meeting_user_still_authorized(uuid, uuid) from public, anon, authenticated;
revoke all on function public.meeting_revoke_user_from_open_meetings(uuid) from public, anon, authenticated;
revoke all on function public.meeting_revoke_unauthorized_participants() from public, anon, authenticated;
revoke all on function public.list_allowed_meeting_identities() from public, anon, authenticated;
revoke all on function public.meeting_profiles_revoke_media() from public, anon, authenticated;
revoke all on function public.meeting_assignment_revoke_media() from public, anon, authenticated;
revoke all on function public.meeting_project_revoke_media() from public, anon, authenticated;
revoke all on function public.meeting_membership_revoke_media() from public, anon, authenticated;

grant execute on function public.list_allowed_meeting_identities() to service_role;
grant execute on function public.meeting_revoke_unauthorized_participants() to service_role;

commit;
