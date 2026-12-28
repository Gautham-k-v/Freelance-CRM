-- Phase 14P-C media-administration helpers.
-- Apply after meeting_platform_access.sql as postgres.
-- Do not run this file on hosted Supabase.

begin;

do $preflight$
begin
  if current_user is distinct from 'postgres' then
    raise exception 'Install meeting media helpers as postgres.';
  end if;
  if to_regclass('public.meeting_media_commands') is null then
    raise exception 'Meeting schema is missing.';
  end if;
end
$preflight$;

create or replace function public.list_pending_meeting_media_commands(p_limit integer default 20)
returns table (
  id uuid,
  meeting_id uuid,
  room_name text,
  command_type text,
  target_identity text,
  status text,
  attempt_count integer
)
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
begin
  return query
  select
    commands.id,
    commands.meeting_id,
    meetings.room_name,
    commands.command_type,
    commands.target_identity,
    commands.status,
    commands.attempt_count
  from public.meeting_media_commands as commands
  join public.meetings as meetings on meetings.id = commands.meeting_id
  where commands.status in ('requested', 'pending', 'failed')
    and commands.attempt_count < 8
  order by commands.created_at, commands.id
  limit least(greatest(coalesce(p_limit, 20), 1), 50);
end;
$$;

create or replace function public.mark_meeting_media_command(
  p_command_id uuid,
  p_status text,
  p_error text default null
)
returns public.meeting_media_commands
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  command_row public.meeting_media_commands%rowtype;
begin
  if p_status not in ('pending', 'confirmed', 'failed') then
    raise exception 'The media command status is not valid.';
  end if;

  update public.meeting_media_commands
  set status = p_status,
      attempt_count = attempt_count + 1,
      last_error = case when p_status = 'failed' then left(coalesce(p_error, 'Media administration failed.'), 200) else null end,
      updated_at = timezone('utc', now())
  where id = p_command_id
  returning * into command_row;

  if not found then
    raise exception 'That media command is not available.';
  end if;
  return command_row;
end;
$$;

create or replace function public.record_meeting_webhook_event(
  p_event_id text,
  p_event_type text,
  p_room_name text,
  p_identity text default null
)
returns boolean
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  meeting_row public.meetings%rowtype;
  inserted_id text;
begin
  if p_event_id is null or p_event_id !~ '^[A-Za-z0-9_.:-]{1,120}$' then
    raise exception 'The webhook event is not valid.';
  end if;

  insert into public.meeting_webhook_events (event_id, event_type)
  values (p_event_id, left(coalesce(p_event_type, 'unknown'), 64))
  on conflict (event_id) do nothing
  returning event_id into inserted_id;

  if inserted_id is null then
    return false;
  end if;

  if p_room_name is not null then
    select * into meeting_row from public.meetings where room_name = p_room_name;
    if found then
      update public.meeting_webhook_events
      set meeting_id = meeting_row.id
      where event_id = p_event_id;
    end if;
  end if;

  if p_identity is not null and p_event_type = 'participant_joined' then
    update public.meeting_connection_sessions
    set status = 'connected'
    where livekit_identity = p_identity
      and status = 'issued';
  end if;

  if p_identity is not null and p_event_type in ('participant_left', 'participant_connection_aborted') then
    update public.meeting_connection_sessions
    set status = case when status = 'revoked' then status else 'expired' end
    where livekit_identity = p_identity
      and status in ('issued', 'connected');
  end if;

  return true;
end;
$$;

alter function public.list_pending_meeting_media_commands(integer) owner to postgres;
alter function public.mark_meeting_media_command(uuid, text, text) owner to postgres;
alter function public.record_meeting_webhook_event(text, text, text, text) owner to postgres;

revoke all on function public.list_pending_meeting_media_commands(integer) from public, anon, authenticated;
revoke all on function public.mark_meeting_media_command(uuid, text, text) from public, anon, authenticated;
revoke all on function public.record_meeting_webhook_event(text, text, text, text) from public, anon, authenticated;

grant execute on function public.list_pending_meeting_media_commands(integer) to service_role;
grant execute on function public.mark_meeting_media_command(uuid, text, text) to service_role;
grant execute on function public.record_meeting_webhook_event(text, text, text, text) to service_role;

commit;
