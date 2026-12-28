-- Phase 13B anonymous tracking abuse protection.
-- Apply after supabase/local/project_public_tracking_reader.sql as postgres.
-- Do not run this file on hosted Supabase.
--
-- Working-local Kong overwrites X-Real-IP with the TCP peer and does not
-- configure set_real_ip_from, so a caller cannot replace that value. The Edge
-- Function keys limiter rows on a SHA-256 of that overwritten address.
-- X-Forwarded-For remains unused because its provenance is not overwrite-only.
-- Hosted header provenance is unverified until deployment.
--
-- Documented limits:
--   track_read per network identity: 120 requests / 60 seconds
--   track_bad per network identity: 40 malformed requests / 60 seconds
--   track_read global-read: 600 requests / 60 seconds
-- Per-token quotas are not used, so one caller cannot exhaust a specific
-- tracking link for every visitor. Working-local Docker clients often share
-- one gateway address, so local tests observe one network bucket.
--
-- If the limiter is unavailable, callers must fail closed.

begin;

do $preflight$
begin
  if current_user is distinct from 'postgres' then
    raise exception 'Install tracking abuse protection as postgres.';
  end if;
end
$preflight$;

create table if not exists public.project_tracking_rate_limits (
  bucket text not null,
  actor_key text not null,
  window_started_at timestamptz not null,
  request_count integer not null,
  primary key (bucket, actor_key),
  constraint project_tracking_rate_limits_bucket_check check (bucket ~ '^[a-z_]{1,40}$'),
  constraint project_tracking_rate_limits_actor_check check (actor_key ~ '^[a-z0-9_-]{4,64}$'),
  constraint project_tracking_rate_limits_count_check check (request_count > 0)
);

alter table public.project_tracking_rate_limits enable row level security;
revoke all on table public.project_tracking_rate_limits from public, anon, authenticated;
grant select, insert, update, delete on table public.project_tracking_rate_limits to postgres, service_role;

create or replace function public.consume_project_tracking_limit(
  p_bucket text,
  p_actor_key text,
  p_limit integer,
  p_window_seconds integer
)
returns boolean
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $function$
declare
  started_at timestamptz;
  seen_count integer;
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'Tracking limits can be checked only by the server.';
  end if;

  if p_bucket is null
    or p_bucket !~ '^[a-z_]{1,40}$'
    or p_actor_key is null
    or p_actor_key !~ '^[a-z0-9_-]{4,64}$'
    or p_limit is null
    or p_limit < 1
    or p_limit > 1000
    or p_window_seconds is null
    or p_window_seconds < 30
    or p_window_seconds > 3600
  then
    raise exception 'The tracking limit request is not valid.';
  end if;

  delete from public.project_tracking_rate_limits
  where window_started_at <= timezone('utc', now()) - interval '2 days';

  perform pg_advisory_xact_lock(hashtext(p_bucket), hashtext(p_actor_key));

  select limits.window_started_at, limits.request_count
    into started_at, seen_count
  from public.project_tracking_rate_limits as limits
  where limits.bucket = p_bucket
    and limits.actor_key = p_actor_key
  for update;

  if started_at is null then
    insert into public.project_tracking_rate_limits (bucket, actor_key, window_started_at, request_count)
    values (p_bucket, p_actor_key, timezone('utc', now()), 1);
    return true;
  end if;

  if started_at <= timezone('utc', now()) - make_interval(secs => p_window_seconds) then
    update public.project_tracking_rate_limits
    set window_started_at = timezone('utc', now()),
        request_count = 1
    where bucket = p_bucket
      and actor_key = p_actor_key;
    return true;
  end if;

  if seen_count >= p_limit then
    return false;
  end if;

  update public.project_tracking_rate_limits
  set request_count = request_count + 1
  where bucket = p_bucket
    and actor_key = p_actor_key;
  return true;
end;
$function$;

alter function public.consume_project_tracking_limit(text, text, integer, integer) owner to postgres;
revoke all on function public.consume_project_tracking_limit(text, text, integer, integer) from public, anon, authenticated;
grant execute on function public.consume_project_tracking_limit(text, text, integer, integer) to postgres, service_role;

commit;
