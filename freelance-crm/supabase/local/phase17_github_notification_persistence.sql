-- Phase 17 follow-up: notify administrators only after persistent GitHub failure.
-- Apply on working-local and freelance_crm_concurrency_test after phase17_github_sync.sql.
-- Safe to rerun. Does not store tokens, secrets, or raw GitHub payloads.

begin;

do $$
begin
  if to_regprocedure('public.github_fail_project_sync(integer, text)') is null
    or to_regprocedure('public.github_finish_project_sync(integer, text, text, bigint)') is null then
    raise exception 'Phase 17 GitHub synchronization functions are missing.';
  end if;
end $$;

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

revoke all on function public.github_connect_project(integer, text, text, bigint) from public, anon;
revoke all on function public.github_finish_project_sync(integer, text, text, bigint) from public, anon;
revoke all on function public.github_fail_project_sync(integer, text) from public, anon;
grant execute on function public.github_connect_project(integer, text, text, bigint) to authenticated, postgres, service_role;
grant execute on function public.github_finish_project_sync(integer, text, text, bigint) to authenticated, postgres, service_role;
grant execute on function public.github_fail_project_sync(integer, text) to authenticated, postgres, service_role;

commit;
