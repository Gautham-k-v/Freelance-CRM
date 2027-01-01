-- Phase 17: GitHub connection health, sanitized synchronization, and publication controls.
-- Apply after supabase/github_integration.sql and Phase 16C receipt files.
-- Do not run this file on hosted Supabase.
--
-- This file does not store tokens, secrets, raw payloads, emails, diffs, file lists,
-- branch names, or review text.
-- It does not grant developer or employer GitHub access.
-- Refresh must not change client_visible.

begin;

do $$
begin
  if to_regclass('public.project_github_connections') is null
    or to_regclass('public.project_github_activity') is null then
    raise exception 'Phase 17 needs the GitHub foundation tables.';
  end if;
  if to_regclass('public.project_github_sync_jobs') is not null then
    raise exception 'public.project_github_sync_jobs already exists. This file is meant to run once and did not change anything.';
  end if;
end $$;

alter table public.project_github_connections
  add column if not exists last_synced_at timestamptz,
  add column if not exists last_sync_status text not null default 'idle',
  add column if not exists last_error_code text,
  add column if not exists sync_lease_until timestamptz,
  add column if not exists sync_attempt_count integer not null default 0,
  add column if not exists next_sync_at timestamptz;

alter table public.project_github_connections
  drop constraint if exists project_github_connections_last_sync_status_check,
  drop constraint if exists project_github_connections_last_error_code_check,
  drop constraint if exists project_github_connections_sync_attempt_count_check;

alter table public.project_github_connections
  add constraint project_github_connections_last_sync_status_check
    check (last_sync_status in (
      'idle', 'synchronizing', 'succeeded', 'failed', 'rate_limited',
      'authorization_required', 'disconnected'
    )),
  add constraint project_github_connections_last_error_code_check
    check (
      last_error_code is null
      or last_error_code in (
        'not_configured', 'authorization_required', 'rate_limited', 'not_found',
        'revoked', 'disconnected', 'conflict', 'timeout', 'provider_unavailable', 'sync_failed'
      )
    ),
  add constraint project_github_connections_sync_attempt_count_check
    check (sync_attempt_count >= 0);

alter table public.project_github_activity
  add column if not exists client_summary text;

alter table public.project_github_activity
  drop constraint if exists project_github_activity_client_summary_check;

alter table public.project_github_activity
  add constraint project_github_activity_client_summary_check
    check (
      client_summary is null
      or (
        char_length(btrim(client_summary)) between 1 and 500
        and position('@' in client_summary) = 0
      )
    );

create table public.project_github_sync_jobs (
  id uuid primary key default gen_random_uuid(),
  connection_id uuid not null unique,
  project_id integer not null unique,
  status text not null default 'pending',
  attempt_count integer not null default 0,
  next_attempt_at timestamptz not null default timezone('utc', now()),
  lease_until timestamptz,
  last_error_code text,
  created_at timestamptz not null default timezone('utc', now()),
  updated_at timestamptz not null default timezone('utc', now()),
  constraint project_github_sync_jobs_connection_id_fkey
    foreign key (connection_id) references public.project_github_connections (id) on delete cascade,
  constraint project_github_sync_jobs_project_id_fkey
    foreign key (project_id) references public.projects (id) on delete cascade,
  constraint project_github_sync_jobs_status_check
    check (status in ('pending', 'running', 'succeeded', 'failed')),
  constraint project_github_sync_jobs_attempt_count_check
    check (attempt_count >= 0),
  constraint project_github_sync_jobs_last_error_code_check
    check (
      last_error_code is null
      or last_error_code in (
        'not_configured', 'authorization_required', 'rate_limited', 'not_found',
        'revoked', 'disconnected', 'conflict', 'timeout', 'provider_unavailable', 'sync_failed'
      )
    )
);

create table public.project_github_publication_audit (
  id uuid primary key default gen_random_uuid(),
  activity_id uuid not null,
  project_id integer not null,
  client_visible boolean not null,
  client_summary text,
  changed_by uuid,
  changed_at timestamptz not null default timezone('utc', now()),
  constraint project_github_publication_audit_activity_id_fkey
    foreign key (activity_id) references public.project_github_activity (id) on delete cascade,
  constraint project_github_publication_audit_project_id_fkey
    foreign key (project_id) references public.projects (id) on delete cascade,
  constraint project_github_publication_audit_changed_by_fkey
    foreign key (changed_by) references auth.users (id) on delete set null
);

create trigger project_github_sync_jobs_touch_updated_at
  before update on public.project_github_sync_jobs
  for each row execute function public.touch_updated_at();

alter table public.project_github_sync_jobs enable row level security;
alter table public.project_github_publication_audit enable row level security;

revoke all on public.project_github_sync_jobs from anon, public, authenticated, service_role;
revoke all on public.project_github_publication_audit from anon, public, authenticated, service_role;
grant select on public.project_github_sync_jobs to authenticated;
grant select on public.project_github_publication_audit to authenticated;

create policy project_github_sync_jobs_admin_select on public.project_github_sync_jobs
  for select to authenticated
  using (public.is_admin());

create policy project_github_publication_audit_admin_select on public.project_github_publication_audit
  for select to authenticated
  using (public.is_admin());

insert into public.notification_event_catalog (event_type, category, mandatory, description) values
  ('github.activity_published', 'activity', false, 'Published development activity for a client project.'),
  ('github.sync_failed', 'activity', false, 'Persistent GitHub synchronization failure.'),
  ('github.authorization_revoked', 'activity', false, 'GitHub repository authorization was revoked.')
on conflict (event_type) do update
set category = excluded.category,
    mandatory = excluded.mandatory,
    description = excluded.description;

create or replace function public.github_trusted_worker()
returns boolean
language sql
stable
as $$
  select auth.role() = 'service_role' or current_user = 'postgres';
$$;

create or replace function public.github_sanitize_text(p_value text, p_limit integer)
returns text
language plpgsql
immutable
as $$
declare
  cleaned text;
begin
  cleaned := btrim(regexp_replace(regexp_replace(coalesce(p_value, ''), '<[^>]*>', ' ', 'g'), '\s+', ' ', 'g'));
  cleaned := replace(cleaned, '@', '');
  if cleaned = '' then
    return '';
  end if;
  return left(cleaned, greatest(1, least(coalesce(p_limit, 500), 500)));
end;
$$;

create or replace function public.github_activity_protect_publication()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if tg_op = 'INSERT' then
    if current_setting('crm.github_publication', true) is distinct from '1' then
      new.client_visible := false;
      new.client_summary := null;
    end if;
    return new;
  end if;

  if (
    new.client_visible is distinct from old.client_visible
    or new.client_summary is distinct from old.client_summary
  ) and current_setting('crm.github_publication', true) is distinct from '1' then
    raise exception 'GitHub publication can change only through the publication function.';
  end if;
  return new;
end;
$$;

drop trigger if exists project_github_activity_protect_publication on public.project_github_activity;
create trigger project_github_activity_protect_publication
  before insert or update on public.project_github_activity
  for each row execute function public.github_activity_protect_publication();

create or replace function public.github_notify_admins(p_event_type text, p_project_id integer, p_title text, p_body text, p_dedupe text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  admin_id uuid;
begin
  for admin_id in
    select id from public.profiles where role = 'admin' and status = 'active'
  loop
    perform public.create_notification(
      admin_id,
      null,
      p_event_type,
      p_project_id,
      'project_github_connections',
      p_project_id::text,
      p_title,
      p_body,
      '/projects/' || p_project_id::text,
      p_dedupe || ':' || admin_id::text
    );
  end loop;
end;
$$;

create or replace function public.github_connect_project(
  p_project_id integer,
  p_owner text,
  p_repo_name text,
  p_github_repo_id bigint
)
returns public.project_github_connections
language plpgsql
security definer
set search_path = public
as $$
declare
  connection_row public.project_github_connections%rowtype;
  canonical_url text;
begin
  if not public.is_admin() then
    raise exception 'Only an active administrator can connect a GitHub repository.';
  end if;
  if p_project_id is null or not exists (select 1 from public.projects where id = p_project_id) then
    raise exception 'The project was not found.';
  end if;
  if p_github_repo_id is null or p_github_repo_id <= 0 then
    raise exception 'A verified GitHub repository id is required.';
  end if;
  if p_owner is null or p_repo_name is null then
    raise exception 'A canonical GitHub owner and repository name are required.';
  end if;

  canonical_url := 'https://github.com/' || p_owner || '/' || p_repo_name;

  select * into connection_row
  from public.project_github_connections
  where project_id = p_project_id
  for update;

  if found then
    update public.project_github_connections
    set owner = p_owner,
        repo_name = p_repo_name,
        github_repo_id = p_github_repo_id,
        html_url = canonical_url,
        status = 'active',
        connected_at = timezone('utc', now()),
        connected_by = auth.uid(),
        last_sync_status = 'idle',
        last_error_code = null,
        sync_lease_until = null,
        sync_attempt_count = 0,
        next_sync_at = timezone('utc', now())
    where id = connection_row.id
    returning * into connection_row;
  else
    insert into public.project_github_connections (
      project_id, owner, repo_name, github_repo_id, html_url, status, connected_by, next_sync_at
    ) values (
      p_project_id, p_owner, p_repo_name, p_github_repo_id, canonical_url, 'active', auth.uid(), timezone('utc', now())
    )
    returning * into connection_row;
  end if;

  insert into public.project_github_sync_jobs (connection_id, project_id, status, next_attempt_at)
  values (connection_row.id, p_project_id, 'pending', timezone('utc', now()))
  on conflict (connection_id) do update
    set status = 'pending',
        next_attempt_at = timezone('utc', now()),
        last_error_code = null,
        lease_until = null;

  return connection_row;
end;
$$;

create or replace function public.github_disconnect_project(p_project_id integer)
returns public.project_github_connections
language plpgsql
security definer
set search_path = public
as $$
declare
  connection_row public.project_github_connections%rowtype;
begin
  if not public.is_admin() then
    raise exception 'Only an active administrator can disconnect a GitHub repository.';
  end if;

  update public.project_github_connections
  set status = 'disconnected',
      last_sync_status = 'disconnected',
      last_error_code = 'disconnected',
      sync_lease_until = null
  where project_id = p_project_id
  returning * into connection_row;

  if not found then
    raise exception 'This project is not connected to GitHub.';
  end if;

  update public.project_github_sync_jobs
  set status = 'failed',
      last_error_code = 'disconnected',
      lease_until = null
  where project_id = p_project_id;

  return connection_row;
end;
$$;

create or replace function public.github_claim_project_sync(p_project_id integer)
returns public.project_github_connections
language plpgsql
security definer
set search_path = public
as $$
declare
  connection_row public.project_github_connections%rowtype;
begin
  if not public.is_admin() and not public.github_trusted_worker() then
    raise exception 'Only an active administrator or the trusted worker can synchronize GitHub activity.';
  end if;

  select * into connection_row
  from public.project_github_connections
  where project_id = p_project_id
  for update;

  if not found then
    raise exception 'This project is not connected to GitHub.';
  end if;
  if connection_row.status is distinct from 'active' then
    raise exception 'This project is disconnected from GitHub.';
  end if;
  if connection_row.sync_lease_until is not null
    and connection_row.sync_lease_until > timezone('utc', now()) then
    raise exception 'Another synchronization is already running for this project.';
  end if;

  update public.project_github_connections
  set last_sync_status = 'synchronizing',
      last_error_code = null,
      sync_lease_until = timezone('utc', now()) + interval '90 seconds',
      sync_attempt_count = sync_attempt_count + 1
  where id = connection_row.id
  returning * into connection_row;

  update public.project_github_sync_jobs
  set status = 'running',
      attempt_count = attempt_count + 1,
      lease_until = connection_row.sync_lease_until
  where connection_id = connection_row.id;

  return connection_row;
end;
$$;

create or replace function public.github_upsert_activity(
  p_project_id integer,
  p_activity_type text,
  p_github_id text,
  p_title text,
  p_author_name text,
  p_activity_at timestamptz,
  p_html_url text,
  p_pull_request_state text
)
returns public.project_github_activity
language plpgsql
security definer
set search_path = public
as $$
declare
  activity_row public.project_github_activity%rowtype;
  clean_title text;
  clean_author text;
begin
  if not public.is_admin() and not public.github_trusted_worker() then
    raise exception 'Only an active administrator or the trusted worker can store GitHub activity.';
  end if;
  if not exists (
    select 1 from public.project_github_connections
    where project_id = p_project_id and status = 'active'
  ) then
    raise exception 'This project is not connected to GitHub.';
  end if;

  clean_title := public.github_sanitize_text(p_title, 500);
  if clean_title = '' then
    clean_title := 'Untitled GitHub activity';
  end if;
  clean_author := public.github_sanitize_text(p_author_name, 120);

  insert into public.project_github_activity (
    project_id, activity_type, github_id, title, author_name, activity_at, html_url, pull_request_state, client_visible
  ) values (
    p_project_id, p_activity_type, p_github_id, clean_title, clean_author, p_activity_at, p_html_url, p_pull_request_state, false
  )
  on conflict (project_id, activity_type, github_id) do update
    set title = excluded.title,
        author_name = excluded.author_name,
        activity_at = excluded.activity_at,
        html_url = excluded.html_url,
        pull_request_state = excluded.pull_request_state
    where public.project_github_activity.activity_at <= excluded.activity_at
  returning * into activity_row;

  if activity_row.id is null then
    select * into activity_row
    from public.project_github_activity
    where project_id = p_project_id
      and activity_type = p_activity_type
      and github_id = p_github_id;
  end if;

  return activity_row;
end;
$$;

create or replace function public.github_finish_project_sync(
  p_project_id integer,
  p_owner text,
  p_repo_name text,
  p_github_repo_id bigint
)
returns public.project_github_connections
language plpgsql
security definer
set search_path = public
as $$
declare
  connection_row public.project_github_connections%rowtype;
begin
  if not public.is_admin() and not public.github_trusted_worker() then
    raise exception 'Only an active administrator or the trusted worker can finish GitHub synchronization.';
  end if;

  update public.project_github_connections
  set owner = coalesce(nullif(p_owner, ''), owner),
      repo_name = coalesce(nullif(p_repo_name, ''), repo_name),
      github_repo_id = coalesce(p_github_repo_id, github_repo_id),
      html_url = 'https://github.com/' || coalesce(nullif(p_owner, ''), owner) || '/' || coalesce(nullif(p_repo_name, ''), repo_name),
      last_synced_at = timezone('utc', now()),
      last_sync_status = 'succeeded',
      last_error_code = null,
      sync_lease_until = null,
      sync_attempt_count = 0,
      next_sync_at = timezone('utc', now()) + interval '15 minutes'
  where project_id = p_project_id
    and status = 'active'
  returning * into connection_row;

  if not found then
    raise exception 'This project is not connected to GitHub.';
  end if;

  update public.project_github_sync_jobs
  set status = 'succeeded',
      lease_until = null,
      last_error_code = null,
      next_attempt_at = connection_row.next_sync_at
  where project_id = p_project_id;

  return connection_row;
end;
$$;

create or replace function public.github_fail_project_sync(p_project_id integer, p_error_code text)
returns public.project_github_connections
language plpgsql
security definer
set search_path = public
as $$
declare
  connection_row public.project_github_connections%rowtype;
  sanitized text;
  next_status text;
  backoff interval;
begin
  if not public.is_admin() and not public.github_trusted_worker() then
    raise exception 'Only an active administrator or the trusted worker can record a GitHub synchronization failure.';
  end if;

  sanitized := case
    when p_error_code in (
      'not_configured', 'authorization_required', 'rate_limited', 'not_found',
      'revoked', 'disconnected', 'conflict', 'timeout', 'provider_unavailable', 'sync_failed'
    ) then p_error_code
    else 'sync_failed'
  end;

  next_status := case
    when sanitized = 'rate_limited' then 'rate_limited'
    when sanitized in ('authorization_required', 'revoked', 'not_found') then 'authorization_required'
    when sanitized = 'disconnected' then 'disconnected'
    else 'failed'
  end;

  backoff := case
    when sanitized = 'rate_limited' then interval '30 minutes'
    when sanitized in ('authorization_required', 'revoked', 'not_found') then interval '60 minutes'
    else interval '15 minutes'
  end;

  update public.project_github_connections
  set last_sync_status = next_status,
      last_error_code = sanitized,
      sync_lease_until = null,
      next_sync_at = timezone('utc', now()) + backoff
  where project_id = p_project_id
  returning * into connection_row;

  if not found then
    raise exception 'This project is not connected to GitHub.';
  end if;

  update public.project_github_sync_jobs
  set status = 'failed',
      lease_until = null,
      last_error_code = sanitized,
      next_attempt_at = connection_row.next_sync_at
  where project_id = p_project_id;

  if connection_row.sync_attempt_count >= 3
    and sanitized in ('authorization_required', 'revoked', 'not_found') then
    perform public.github_notify_admins(
      'github.authorization_revoked',
      p_project_id,
      'GitHub authorization required',
      'A project GitHub connection needs administrator attention.',
      'github.authorization_revoked:' || p_project_id::text
    );
  elsif connection_row.sync_attempt_count >= 3 then
    perform public.github_notify_admins(
      'github.sync_failed',
      p_project_id,
      'GitHub synchronization failed',
      'A project GitHub synchronization failed repeatedly.',
      'github.sync_failed:' || p_project_id::text || ':' || sanitized
    );
  end if;

  return connection_row;
end;
$$;

create or replace function public.github_publish_activity(p_activity_id uuid, p_client_summary text)
returns public.project_github_activity
language plpgsql
security definer
set search_path = public
as $$
declare
  activity_row public.project_github_activity%rowtype;
  summary text;
  client_id uuid;
begin
  if not public.is_admin() then
    raise exception 'Only an active administrator can publish GitHub activity.';
  end if;

  select * into activity_row from public.project_github_activity where id = p_activity_id for update;
  if not found then
    raise exception 'The GitHub activity row was not found.';
  end if;

  summary := public.github_sanitize_text(coalesce(nullif(p_client_summary, ''), activity_row.title), 500);
  if summary = '' then
    summary := 'Published development activity';
  end if;

  perform set_config('crm.github_publication', '1', true);
  update public.project_github_activity
  set client_visible = true,
      client_summary = summary
  where id = p_activity_id
  returning * into activity_row;

  insert into public.project_github_publication_audit (
    activity_id, project_id, client_visible, client_summary, changed_by
  ) values (
    activity_row.id, activity_row.project_id, true, activity_row.client_summary, auth.uid()
  );

  select client_user_id into client_id from public.projects where id = activity_row.project_id;
  if client_id is not null then
    perform public.create_notification(
      client_id,
      auth.uid(),
      'github.activity_published',
      activity_row.project_id,
      'project_github_activity',
      activity_row.id::text,
      'Development activity published',
      'New development activity is available on your project.',
      '/portal/projects/' || activity_row.project_id::text,
      'github.activity_published:' || activity_row.id::text
    );
  end if;

  return activity_row;
end;
$$;

create or replace function public.github_unpublish_activity(p_activity_id uuid)
returns public.project_github_activity
language plpgsql
security definer
set search_path = public
as $$
declare
  activity_row public.project_github_activity%rowtype;
begin
  if not public.is_admin() then
    raise exception 'Only an active administrator can unpublish GitHub activity.';
  end if;

  perform set_config('crm.github_publication', '1', true);
  update public.project_github_activity
  set client_visible = false
  where id = p_activity_id
  returning * into activity_row;

  if not found then
    raise exception 'The GitHub activity row was not found.';
  end if;

  insert into public.project_github_publication_audit (
    activity_id, project_id, client_visible, client_summary, changed_by
  ) values (
    activity_row.id, activity_row.project_id, false, activity_row.client_summary, auth.uid()
  );

  return activity_row;
end;
$$;

create or replace function public.claim_github_sync_jobs(p_limit integer default 2)
returns setof public.project_github_connections
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.github_trusted_worker() then
    raise exception 'The GitHub synchronization worker is limited to a trusted worker.';
  end if;

  update public.project_github_sync_jobs
  set status = 'pending',
      lease_until = null
  where status = 'running'
    and lease_until is not null
    and lease_until < timezone('utc', now());

  update public.project_github_connections
  set last_sync_status = case when last_sync_status = 'synchronizing' then 'failed' else last_sync_status end,
      sync_lease_until = null
  where sync_lease_until is not null
    and sync_lease_until < timezone('utc', now());

  return query
  with due as (
    select job.id, job.project_id
    from public.project_github_sync_jobs job
    join public.project_github_connections connection_row
      on connection_row.id = job.connection_id
    where connection_row.status = 'active'
      and job.status in ('pending', 'failed', 'succeeded')
      and job.next_attempt_at <= timezone('utc', now())
      and (job.lease_until is null or job.lease_until < timezone('utc', now()))
      and (connection_row.sync_lease_until is null or connection_row.sync_lease_until < timezone('utc', now()))
    order by job.next_attempt_at, job.created_at
    limit greatest(1, least(coalesce(p_limit, 2), 3))
    for update of job skip locked
  ), claimed as (
    update public.project_github_sync_jobs job
    set status = 'running',
        attempt_count = job.attempt_count + 1,
        lease_until = timezone('utc', now()) + interval '90 seconds'
    from due
    where job.id = due.id
    returning job.project_id
  )
  update public.project_github_connections connection_row
  set last_sync_status = 'synchronizing',
      last_error_code = null,
      sync_lease_until = timezone('utc', now()) + interval '90 seconds',
      sync_attempt_count = connection_row.sync_attempt_count + 1
  from claimed
  where connection_row.project_id = claimed.project_id
  returning connection_row.*;
end;
$$;

revoke all on function public.github_trusted_worker() from public, anon, authenticated;
revoke all on function public.github_sanitize_text(text, integer) from public, anon, authenticated;
revoke all on function public.github_notify_admins(text, integer, text, text, text) from public, anon, authenticated, service_role;
revoke all on function public.github_connect_project(integer, text, text, bigint) from public, anon;
revoke all on function public.github_disconnect_project(integer) from public, anon;
revoke all on function public.github_claim_project_sync(integer) from public, anon;
revoke all on function public.github_upsert_activity(integer, text, text, text, text, timestamptz, text, text) from public, anon;
revoke all on function public.github_finish_project_sync(integer, text, text, bigint) from public, anon;
revoke all on function public.github_fail_project_sync(integer, text) from public, anon;
revoke all on function public.github_publish_activity(uuid, text) from public, anon;
revoke all on function public.github_unpublish_activity(uuid) from public, anon;
revoke all on function public.claim_github_sync_jobs(integer) from public, anon, authenticated;

grant execute on function public.github_connect_project(integer, text, text, bigint) to authenticated, postgres, service_role;
grant execute on function public.github_disconnect_project(integer) to authenticated, postgres, service_role;
grant execute on function public.github_claim_project_sync(integer) to authenticated, postgres, service_role;
grant execute on function public.github_upsert_activity(integer, text, text, text, text, timestamptz, text, text) to authenticated, postgres, service_role;
grant execute on function public.github_finish_project_sync(integer, text, text, bigint) to authenticated, postgres, service_role;
grant execute on function public.github_fail_project_sync(integer, text) to authenticated, postgres, service_role;
grant execute on function public.github_publish_activity(uuid, text) to authenticated, postgres, service_role;
grant execute on function public.github_unpublish_activity(uuid) to authenticated, postgres, service_role;
grant execute on function public.claim_github_sync_jobs(integer) to postgres, service_role;
grant execute on function public.github_trusted_worker() to postgres, service_role;

comment on table public.project_github_sync_jobs is
  'Durable GitHub synchronization jobs. No tokens, payloads, or repository contents.';
comment on table public.project_github_publication_audit is
  'Administrator publication changes for sanitized GitHub activity.';
comment on column public.project_github_activity.client_summary is
  'Administrator-approved client-facing summary. Hidden until publication.';

do $$
begin
  if exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name in (
        'project_github_connections',
        'project_github_activity',
        'project_github_sync_jobs',
        'project_github_publication_audit'
      )
      and column_name in (
        'token', 'access_token', 'secret', 'payload', 'email', 'diff', 'branch', 'files', 'raw'
      )
  ) then
    raise exception 'A GitHub table contains a forbidden token, secret, payload, email, or raw column.';
  end if;
end $$;

commit;
