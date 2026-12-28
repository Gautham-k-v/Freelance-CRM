-- Phase 14B conversation schema.
-- Apply on a disposable database first, then working-local, as postgres.
-- Do not run this file on hosted Supabase.
--
-- Existing project_messages and project_message_reads rows keep their ids,
-- authors, timestamps, project associations, and receipts. This file adds a
-- conversation identity for each project and new tables for direct and group
-- conversations. Project chat membership is not stored independently.

begin;

do $preflight$
begin
  if current_user is distinct from 'postgres' then
    raise exception 'Install the messaging schema as postgres.';
  end if;

  if to_regclass('public.projects') is null
    or to_regclass('public.profiles') is null
    or to_regclass('public.project_messages') is null
    or to_regclass('public.project_message_reads') is null
  then
    raise exception 'projects, profiles, project_messages, or project_message_reads is missing.';
  end if;
end
$preflight$;

create table if not exists public.conversations (
  id uuid primary key default gen_random_uuid(),
  kind text not null,
  project_id integer references public.projects(id) on delete cascade,
  direct_user_low uuid references public.profiles(id) on delete cascade,
  direct_user_high uuid references public.profiles(id) on delete cascade,
  title text,
  description text,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default timezone('utc', now()),
  updated_at timestamptz not null default timezone('utc', now()),
  archived_at timestamptz,
  constraint conversations_kind_check check (kind in ('project', 'direct', 'group')),
  constraint conversations_project_shape_check check (
    (kind = 'project' and project_id is not null and direct_user_low is null and direct_user_high is null)
    or (kind = 'direct' and project_id is null and direct_user_low is not null and direct_user_high is not null and direct_user_low < direct_user_high)
    or (kind = 'group' and project_id is null and direct_user_low is null and direct_user_high is null)
  ),
  constraint conversations_title_check check (
    title is null
    or (title = btrim(title) and char_length(title) between 1 and 80)
  ),
  constraint conversations_description_check check (
    description is null
    or (description = btrim(description) and char_length(description) between 1 and 500)
  ),
  constraint conversations_group_title_check check (
    kind <> 'group' or title is not null
  )
);

create unique index if not exists conversations_project_uidx
  on public.conversations (project_id)
  where kind = 'project';

create unique index if not exists conversations_direct_pair_uidx
  on public.conversations (direct_user_low, direct_user_high)
  where kind = 'direct';

create index if not exists conversations_kind_updated_idx
  on public.conversations (kind, updated_at desc, id desc);

create table if not exists public.conversation_members (
  conversation_id uuid not null references public.conversations(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  member_role text not null default 'member',
  joined_at timestamptz not null default timezone('utc', now()),
  left_at timestamptz,
  history_visible_from timestamptz not null default timezone('utc', now()),
  primary key (conversation_id, user_id),
  constraint conversation_members_role_check check (member_role in ('owner', 'manager', 'member')),
  constraint conversation_members_left_check check (left_at is null or left_at >= joined_at)
);

create index if not exists conversation_members_user_active_idx
  on public.conversation_members (user_id, conversation_id)
  where left_at is null;

create table if not exists public.conversation_messages (
  id uuid primary key default gen_random_uuid(),
  conversation_id uuid not null references public.conversations(id) on delete cascade,
  author_id uuid references public.profiles(id) on delete set null,
  body text not null,
  message_kind text not null default 'user',
  reply_to_id uuid references public.conversation_messages(id) on delete set null,
  client_nonce text,
  created_at timestamptz not null default timezone('utc', now()),
  edited_at timestamptz,
  deleted_at timestamptz,
  constraint conversation_messages_kind_check check (message_kind in ('user', 'system')),
  constraint conversation_messages_body_check check (
    (deleted_at is not null and body = '')
    or (deleted_at is null and char_length(btrim(body)) between 1 and 2000)
  ),
  constraint conversation_messages_nonce_check check (
    client_nonce is null
    or client_nonce ~ '^[A-Za-z0-9_-]{8,80}$'
  ),
  constraint conversation_messages_system_author_check check (
    message_kind <> 'system' or author_id is null
  )
);

create unique index if not exists conversation_messages_nonce_uidx
  on public.conversation_messages (conversation_id, author_id, client_nonce)
  where client_nonce is not null and author_id is not null;

create index if not exists conversation_messages_history_idx
  on public.conversation_messages (conversation_id, created_at desc, id desc);

create table if not exists public.conversation_message_reads (
  message_id uuid not null references public.conversation_messages(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  read_at timestamptz not null default timezone('utc', now()),
  primary key (message_id, user_id)
);

create index if not exists conversation_message_reads_user_idx
  on public.conversation_message_reads (user_id, read_at desc);

alter table public.project_messages
  add column if not exists conversation_id uuid references public.conversations(id) on delete cascade;

alter table public.project_messages
  add column if not exists reply_to_id uuid references public.project_messages(id) on delete set null;

alter table public.project_messages
  add column if not exists client_nonce text;

alter table public.project_messages
  add column if not exists edited_at timestamptz;

alter table public.project_messages
  add column if not exists deleted_at timestamptz;

alter table public.project_messages
  add column if not exists message_kind text not null default 'user';

do $project_message_constraints$
begin
  if not exists (
    select 1 from pg_constraint
    where conname = 'project_messages_kind_check'
  ) then
    alter table public.project_messages
      add constraint project_messages_kind_check
      check (message_kind in ('user', 'system'));
  end if;

  if not exists (
    select 1 from pg_constraint
    where conname = 'project_messages_nonce_check'
  ) then
    alter table public.project_messages
      add constraint project_messages_nonce_check
      check (
        client_nonce is null
        or client_nonce ~ '^[A-Za-z0-9_-]{8,80}$'
      );
  end if;
end
$project_message_constraints$;

create unique index if not exists project_messages_nonce_uidx
  on public.project_messages (project_id, author_id, client_nonce)
  where client_nonce is not null;

create index if not exists project_messages_conversation_history_idx
  on public.project_messages (conversation_id, created_at desc, id desc);

create table if not exists public.conversation_preferences (
  conversation_id uuid not null references public.conversations(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  archived boolean not null default false,
  muted boolean not null default false,
  pinned boolean not null default false,
  marked_unread boolean not null default false,
  last_read_at timestamptz,
  last_read_message_id uuid,
  presence_hidden boolean not null default false,
  last_seen_at timestamptz,
  updated_at timestamptz not null default timezone('utc', now()),
  primary key (conversation_id, user_id)
);

create table if not exists public.message_attachments (
  id uuid primary key default gen_random_uuid(),
  conversation_id uuid not null references public.conversations(id) on delete cascade,
  project_message_id uuid references public.project_messages(id) on delete cascade,
  conversation_message_id uuid references public.conversation_messages(id) on delete cascade,
  owner_id uuid not null references public.profiles(id) on delete cascade,
  object_name text not null,
  display_name text not null,
  byte_size integer not null,
  detected_type text not null,
  created_at timestamptz not null default timezone('utc', now()),
  deleted_at timestamptz,
  constraint message_attachments_one_message_check check (
    (project_message_id is not null and conversation_message_id is null)
    or (project_message_id is null and conversation_message_id is not null)
    or (project_message_id is null and conversation_message_id is null)
  ),
  constraint message_attachments_object_check check (
    object_name ~ '^[0-9a-f-]{36}/[0-9a-f-]{36}$'
  ),
  constraint message_attachments_display_check check (
    display_name = btrim(display_name)
    and char_length(display_name) between 1 and 120
    and display_name !~ '[\\/]'
  ),
  constraint message_attachments_size_check check (byte_size between 1 and 10485760),
  constraint message_attachments_type_check check (
    detected_type in ('image/jpeg', 'image/png', 'image/webp', 'image/gif', 'application/pdf')
  )
);

create unique index if not exists message_attachments_object_uidx
  on public.message_attachments (object_name);

create index if not exists message_attachments_conversation_idx
  on public.message_attachments (conversation_id, created_at desc);

create table if not exists public.messaging_rate_limits (
  user_id uuid not null references public.profiles(id) on delete cascade,
  action text not null,
  window_started_at timestamptz not null,
  request_count integer not null,
  primary key (user_id, action),
  constraint messaging_rate_limits_action_check check (action ~ '^[a-z_]{1,40}$'),
  constraint messaging_rate_limits_count_check check (request_count > 0)
);

insert into public.conversations (kind, project_id, created_at, updated_at)
select 'project', projects.id, timezone('utc', now()), timezone('utc', now())
from public.projects
where not exists (
  select 1
  from public.conversations
  where conversations.kind = 'project'
    and conversations.project_id = projects.id
);

update public.project_messages as messages
set conversation_id = conversations.id
from public.conversations
where conversations.kind = 'project'
  and conversations.project_id = messages.project_id
  and messages.conversation_id is null;

alter table public.conversations enable row level security;
alter table public.conversation_members enable row level security;
alter table public.conversation_messages enable row level security;
alter table public.conversation_message_reads enable row level security;
alter table public.conversation_preferences enable row level security;
alter table public.message_attachments enable row level security;
alter table public.messaging_rate_limits enable row level security;

revoke all on table public.conversations from public, anon, authenticated;
revoke all on table public.conversation_members from public, anon, authenticated;
revoke all on table public.conversation_messages from public, anon, authenticated;
revoke all on table public.conversation_message_reads from public, anon, authenticated;
revoke all on table public.conversation_preferences from public, anon, authenticated;
revoke all on table public.message_attachments from public, anon, authenticated;
revoke all on table public.messaging_rate_limits from public, anon, authenticated;

grant select on table public.conversations to authenticated;
grant select on table public.conversation_members to authenticated;
grant select on table public.conversation_messages to authenticated;
grant select on table public.conversation_message_reads to authenticated;
grant select on table public.conversation_preferences to authenticated;
grant select on table public.message_attachments to authenticated;

revoke update, delete, truncate, references, trigger on table public.project_messages from authenticated;
revoke update, delete, truncate, references, trigger on table public.project_message_reads from authenticated;
grant select, insert on table public.project_messages to authenticated;
grant select, insert on table public.project_message_reads to authenticated;

commit;
