-- Phase 14P-B meeting schema.
-- Apply on a disposable database first, then working-local, as postgres.
-- Do not run this file on hosted Supabase.
-- Existing conversations, messages, and receipts are preserved.

begin;

do $preflight$
begin
  if current_user is distinct from 'postgres' then
    raise exception 'Install the meeting schema as postgres.';
  end if;

  if to_regclass('public.conversations') is null
    or to_regclass('public.profiles') is null
    or to_regprocedure('public.can_access_conversation(uuid)') is null
  then
    raise exception 'Messaging conversations or access helpers are missing.';
  end if;
end
$preflight$;

create table if not exists public.meetings (
  id uuid primary key default gen_random_uuid(),
  conversation_id uuid not null references public.conversations(id) on delete cascade,
  room_name text not null,
  kind text not null,
  status text not null,
  media_mode text not null default 'video',
  title text,
  agenda text,
  time_zone text,
  scheduled_start timestamptz,
  scheduled_end timestamptz,
  host_user_id uuid not null references public.profiles(id),
  cohost_user_id uuid references public.profiles(id),
  created_by uuid not null references public.profiles(id),
  waiting_room boolean not null default false,
  locked boolean not null default false,
  screen_share_policy text not null default 'host_only',
  capacity integer not null default 8,
  started_at timestamptz,
  ended_at timestamptz,
  created_at timestamptz not null default timezone('utc', now()),
  updated_at timestamptz not null default timezone('utc', now()),
  constraint meetings_room_name_key unique (room_name),
  constraint meetings_kind_check check (kind in ('direct_call', 'project', 'group', 'scheduled')),
  constraint meetings_status_check check (status in ('scheduled', 'waiting', 'active', 'completed', 'cancelled')),
  constraint meetings_media_mode_check check (media_mode in ('audio', 'video')),
  constraint meetings_screen_share_policy_check check (screen_share_policy in ('host_only', 'everyone', 'disabled')),
  constraint meetings_capacity_check check (capacity between 2 and 8),
  constraint meetings_room_name_check check (room_name ~ '^mtg_[a-f0-9]{32}$'),
  constraint meetings_title_check check (
    title is null or (title = btrim(title) and char_length(title) between 1 and 80)
  ),
  constraint meetings_agenda_check check (
    agenda is null or (agenda = btrim(agenda) and char_length(agenda) between 1 and 1000)
  ),
  constraint meetings_time_zone_check check (
    time_zone is null or (time_zone = btrim(time_zone) and char_length(time_zone) between 1 and 64)
  ),
  constraint meetings_schedule_check check (
    scheduled_end is null
    or scheduled_start is null
    or scheduled_end > scheduled_start
  ),
  constraint meetings_terminal_end_check check (
    (status in ('completed', 'cancelled') and ended_at is not null)
    or (status not in ('completed', 'cancelled'))
  )
);

create index if not exists meetings_conversation_status_idx
  on public.meetings (conversation_id, status, created_at desc, id desc);

create index if not exists meetings_host_idx
  on public.meetings (host_user_id, status);

create unique index if not exists meetings_one_open_direct_uidx
  on public.meetings (conversation_id)
  where kind = 'direct_call' and status in ('waiting', 'active');

create table if not exists public.meeting_participants (
  meeting_id uuid not null references public.meetings(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  participant_role text not null default 'participant',
  admission_state text not null default 'invited',
  hand_raised boolean not null default false,
  joined_at timestamptz,
  left_at timestamptz,
  removed_at timestamptz,
  created_at timestamptz not null default timezone('utc', now()),
  primary key (meeting_id, user_id),
  constraint meeting_participants_role_check check (participant_role in ('host', 'cohost', 'participant')),
  constraint meeting_participants_admission_check check (
    admission_state in ('invited', 'waiting', 'admitted', 'rejected', 'left', 'removed')
  )
);

create index if not exists meeting_participants_user_idx
  on public.meeting_participants (user_id, meeting_id);

create table if not exists public.meeting_invitations (
  id uuid primary key default gen_random_uuid(),
  meeting_id uuid not null references public.meetings(id) on delete cascade,
  invitee_id uuid not null references public.profiles(id) on delete cascade,
  status text not null default 'pending',
  responded_at timestamptz,
  created_at timestamptz not null default timezone('utc', now()),
  constraint meeting_invitations_unique unique (meeting_id, invitee_id),
  constraint meeting_invitations_status_check check (status in ('pending', 'accepted', 'declined', 'revoked'))
);

create table if not exists public.meeting_waiting_requests (
  id uuid primary key default gen_random_uuid(),
  meeting_id uuid not null references public.meetings(id) on delete cascade,
  requester_id uuid not null references public.profiles(id) on delete cascade,
  status text not null default 'pending',
  expires_at timestamptz not null,
  decided_by uuid references public.profiles(id),
  decided_at timestamptz,
  created_at timestamptz not null default timezone('utc', now()),
  constraint meeting_waiting_requests_status_check check (
    status in ('pending', 'admitted', 'rejected', 'cancelled', 'expired')
  )
);

create unique index if not exists meeting_waiting_requests_pending_uidx
  on public.meeting_waiting_requests (meeting_id, requester_id)
  where status = 'pending';

create table if not exists public.call_sessions (
  id uuid primary key default gen_random_uuid(),
  meeting_id uuid not null unique references public.meetings(id) on delete cascade,
  conversation_id uuid not null references public.conversations(id) on delete cascade,
  caller_id uuid not null references public.profiles(id),
  callee_id uuid not null references public.profiles(id),
  status text not null,
  media_mode text not null,
  timeout_at timestamptz not null,
  accepted_session_id uuid,
  started_at timestamptz,
  ended_at timestamptz,
  duration_seconds integer,
  created_at timestamptz not null default timezone('utc', now()),
  constraint call_sessions_status_check check (
    status in ('ringing', 'accepted', 'declined', 'busy', 'cancelled', 'missed', 'ended', 'failed')
  ),
  constraint call_sessions_media_mode_check check (media_mode in ('audio', 'video')),
  constraint call_sessions_pair_check check (caller_id <> callee_id),
  constraint call_sessions_duration_check check (duration_seconds is null or duration_seconds >= 0)
);

create unique index if not exists call_sessions_one_open_uidx
  on public.call_sessions (conversation_id)
  where status in ('ringing', 'accepted');

create table if not exists public.meeting_connection_sessions (
  id uuid primary key default gen_random_uuid(),
  meeting_id uuid not null references public.meetings(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  livekit_identity text not null,
  status text not null default 'issued',
  issued_at timestamptz not null default timezone('utc', now()),
  expires_at timestamptz not null,
  revoked_at timestamptz,
  constraint meeting_connection_sessions_identity_key unique (livekit_identity),
  constraint meeting_connection_sessions_identity_check check (livekit_identity ~ '^mcs_[a-f0-9]{32}$'),
  constraint meeting_connection_sessions_status_check check (status in ('issued', 'connected', 'revoked', 'expired'))
);

create index if not exists meeting_connection_sessions_user_idx
  on public.meeting_connection_sessions (meeting_id, user_id, status);

create table if not exists public.meeting_audit_events (
  id uuid primary key default gen_random_uuid(),
  meeting_id uuid references public.meetings(id) on delete set null,
  actor_id uuid references public.profiles(id) on delete set null,
  event_type text not null,
  detail text,
  created_at timestamptz not null default timezone('utc', now()),
  constraint meeting_audit_events_type_check check (event_type ~ '^[a-z][a-z0-9_.]{0,63}$'),
  constraint meeting_audit_events_detail_check check (detail is null or char_length(detail) <= 300)
);

create index if not exists meeting_audit_events_meeting_idx
  on public.meeting_audit_events (meeting_id, created_at desc, id desc);

create table if not exists public.meeting_webhook_events (
  event_id text primary key,
  meeting_id uuid references public.meetings(id) on delete set null,
  event_type text not null,
  received_at timestamptz not null default timezone('utc', now()),
  constraint meeting_webhook_events_id_check check (event_id ~ '^[A-Za-z0-9_.:-]{1,120}$')
);

create table if not exists public.meeting_media_commands (
  id uuid primary key default gen_random_uuid(),
  meeting_id uuid not null references public.meetings(id) on delete cascade,
  command_type text not null,
  target_identity text,
  status text not null default 'requested',
  attempt_count integer not null default 0,
  last_error text,
  created_at timestamptz not null default timezone('utc', now()),
  updated_at timestamptz not null default timezone('utc', now()),
  constraint meeting_media_commands_type_check check (
    command_type in ('remove_participant', 'delete_room', 'update_permissions', 'mute_published')
  ),
  constraint meeting_media_commands_status_check check (
    status in ('requested', 'pending', 'confirmed', 'failed')
  ),
  constraint meeting_media_commands_attempt_check check (attempt_count between 0 and 20)
);

create table if not exists public.meeting_reminders (
  id uuid primary key default gen_random_uuid(),
  meeting_id uuid not null references public.meetings(id) on delete cascade,
  recipient_id uuid not null references public.profiles(id) on delete cascade,
  remind_at timestamptz not null,
  status text not null default 'pending',
  sent_at timestamptz,
  constraint meeting_reminders_unique unique (meeting_id, recipient_id, remind_at),
  constraint meeting_reminders_status_check check (status in ('pending', 'sent', 'cancelled'))
);

create table if not exists public.meeting_rate_limits (
  user_id uuid not null references public.profiles(id) on delete cascade,
  action text not null,
  window_started_at timestamptz not null,
  request_count integer not null,
  primary key (user_id, action),
  constraint meeting_rate_limits_action_check check (action ~ '^[a-z_]{1,40}$'),
  constraint meeting_rate_limits_count_check check (request_count >= 0)
);

alter table public.meetings enable row level security;
alter table public.meeting_participants enable row level security;
alter table public.meeting_invitations enable row level security;
alter table public.meeting_waiting_requests enable row level security;
alter table public.call_sessions enable row level security;
alter table public.meeting_connection_sessions enable row level security;
alter table public.meeting_audit_events enable row level security;
alter table public.meeting_webhook_events enable row level security;
alter table public.meeting_media_commands enable row level security;
alter table public.meeting_reminders enable row level security;
alter table public.meeting_rate_limits enable row level security;

revoke all on table public.meetings from public, anon, authenticated;
revoke all on table public.meeting_participants from public, anon, authenticated;
revoke all on table public.meeting_invitations from public, anon, authenticated;
revoke all on table public.meeting_waiting_requests from public, anon, authenticated;
revoke all on table public.call_sessions from public, anon, authenticated;
revoke all on table public.meeting_connection_sessions from public, anon, authenticated;
revoke all on table public.meeting_audit_events from public, anon, authenticated;
revoke all on table public.meeting_webhook_events from public, anon, authenticated;
revoke all on table public.meeting_media_commands from public, anon, authenticated;
revoke all on table public.meeting_reminders from public, anon, authenticated;
revoke all on table public.meeting_rate_limits from public, anon, authenticated;

commit;
