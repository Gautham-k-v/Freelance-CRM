-- Phase 13B secure project tracking link lifecycle.
-- Apply after supabase/local/project_public_visibility.sql as postgres.
-- Do not run this file on hosted Supabase.
--
-- Raw tokens are generated here and returned once. Only SHA-256 hashes are
-- stored. The one-active-link invariant is: at most one row per project with
-- revoked_at IS NULL. Expired predecessors are retired in the same
-- transaction before a replacement is inserted. A time-dependent now()
-- predicate is not used in the unique index.
--
-- Default expiration is 90 days. Maximum expiration is 365 days.
-- Generate refuses an existing usable link. Rotation is explicit.

begin;

do $preflight$
begin
  if current_user is distinct from 'postgres' then
    raise exception 'Install project tracking links as postgres.';
  end if;

  if to_regclass('public.project_public_profiles') is null
    or to_regprocedure('public.admin_require_active_administrator()') is null
    or to_regprocedure('extensions.gen_random_bytes(integer)') is null
    or to_regprocedure('extensions.digest(bytea,text)') is null
  then
    raise exception 'Public visibility objects or pgcrypto functions in extensions are missing.';
  end if;
end
$preflight$;

create table if not exists public.project_tracking_links (
  id uuid primary key default gen_random_uuid(),
  project_id integer not null references public.projects(id) on delete cascade,
  token_hash bytea not null,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default timezone('utc', now()),
  expires_at timestamptz not null,
  revoked_at timestamptz,
  label text,
  constraint project_tracking_links_hash_length check (octet_length(token_hash) = 32),
  constraint project_tracking_links_expiry_check check (expires_at > created_at),
  constraint project_tracking_links_revoke_check check (
    revoked_at is null or revoked_at >= created_at
  ),
  constraint project_tracking_links_label_check check (
    label is null
    or (
      label = btrim(label)
      and char_length(label) between 1 and 40
    )
  ),
  constraint project_tracking_links_token_hash_key unique (token_hash)
);

create unique index if not exists project_tracking_links_one_unrevoked_idx
  on public.project_tracking_links (project_id)
  where revoked_at is null;

create index if not exists project_tracking_links_project_created_idx
  on public.project_tracking_links (project_id, created_at desc);

alter table public.project_tracking_links enable row level security;
revoke all on table public.project_tracking_links from public, anon, authenticated, service_role;
grant select, insert, update, delete on table public.project_tracking_links to postgres;

create or replace function public.project_tracking_canonical_token_ok(candidate text)
returns boolean
language plpgsql
immutable
security definer
set search_path = pg_catalog, public, pg_temp
as $function$
declare
  decoded bytea;
  recoded text;
begin
  if candidate is null or candidate !~ '^[A-Za-z0-9_-]{43}$' then
    return false;
  end if;

  begin
    decoded := decode(translate(candidate, '-_', '+/') || '=', 'base64');
  exception when others then
    return false;
  end;

  if decoded is null or octet_length(decoded) <> 32 then
    return false;
  end if;

  recoded := translate(rtrim(encode(decoded, 'base64'), '='), '+/', '-_');
  return recoded = candidate;
end;
$function$;

create or replace function public.project_tracking_token_hash(candidate text)
returns bytea
language plpgsql
immutable
security definer
set search_path = pg_catalog, public, pg_temp
as $function$
begin
  if public.project_tracking_canonical_token_ok(candidate) is not true then
    raise exception 'The tracking token is not valid.';
  end if;
  return extensions.digest(convert_to(candidate, 'UTF8'), 'sha256');
end;
$function$;

create or replace function public.project_tracking_new_token()
returns text
language plpgsql
volatile
security definer
set search_path = pg_catalog, public, pg_temp
as $function$
declare
  raw bytea;
  token text;
begin
  raw := extensions.gen_random_bytes(32);
  token := translate(rtrim(encode(raw, 'base64'), '='), '+/', '-_');
  if public.project_tracking_canonical_token_ok(token) is not true then
    raise exception 'A tracking token could not be generated.';
  end if;
  return token;
end;
$function$;

create or replace function public.project_tracking_expiry(expires_in_days integer)
returns timestamptz
language plpgsql
stable
security definer
set search_path = pg_catalog, public, pg_temp
as $function$
declare
  days integer;
begin
  days := coalesce(expires_in_days, 90);
  if days < 1 or days > 365 then
    raise exception 'The tracking link expiration is not valid.';
  end if;
  return timezone('utc', now()) + make_interval(days => days);
end;
$function$;

create or replace function public.project_tracking_lock_project(target_project_id integer)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $function$
begin
  if target_project_id is null then
    raise exception 'The project is not available.';
  end if;

  perform 1 from public.projects where id = target_project_id for update;
  if not found then
    raise exception 'The project is not available.';
  end if;

  perform 1
  from public.project_public_profiles
  where project_id = target_project_id
  for update;
end;
$function$;

create or replace function public.project_tracking_retire_unusable(target_project_id integer)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $function$
begin
  update public.project_tracking_links
  set revoked_at = timezone('utc', now())
  where project_id = target_project_id
    and revoked_at is null
    and expires_at <= timezone('utc', now());
end;
$function$;

create or replace function public.admin_set_project_public_sharing(
  target_project_id integer,
  next_sharing_enabled boolean
)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $function$
declare
  actor uuid;
  current_title text;
begin
  actor := public.admin_require_active_administrator();

  if target_project_id is null or next_sharing_enabled is null then
    raise exception 'The project is not available.';
  end if;

  perform public.project_tracking_lock_project(target_project_id);

  select public_title
    into current_title
  from public.project_public_profiles
  where project_id = target_project_id;

  if next_sharing_enabled and (current_title is null or char_length(current_title) < 1) then
    raise exception 'A public title is required before sharing can be enabled.';
  end if;

  insert into public.project_public_profiles (
    project_id,
    sharing_enabled,
    public_title,
    show_progress,
    show_deadline,
    updated_at,
    updated_by
  )
  values (
    target_project_id,
    next_sharing_enabled,
    current_title,
    false,
    false,
    timezone('utc', now()),
    actor
  )
  on conflict (project_id) do update
  set sharing_enabled = excluded.sharing_enabled,
      updated_at = excluded.updated_at,
      updated_by = excluded.updated_by;

  if next_sharing_enabled is not true then
    update public.project_tracking_links
    set revoked_at = timezone('utc', now())
    where project_id = target_project_id
      and revoked_at is null;
  end if;
end;
$function$;

create or replace function public.admin_generate_project_tracking_link(
  target_project_id integer,
  expires_in_days integer default 90,
  next_label text default null
)
returns table (
  link_id uuid,
  tracking_token text,
  expires_at timestamptz
)
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $function$
declare
  actor uuid;
  sharing boolean;
  title text;
  cleaned_label text;
  token text;
  token_hash bytea;
  new_id uuid;
  expiry timestamptz;
  usable_count integer;
begin
  actor := public.admin_require_active_administrator();
  perform public.project_tracking_lock_project(target_project_id);

  select sharing_enabled, public_title
    into sharing, title
  from public.project_public_profiles
  where project_id = target_project_id;

  if sharing is not true or title is null then
    raise exception 'Sharing must be enabled with a public title before a link can be generated.';
  end if;

  perform public.project_tracking_retire_unusable(target_project_id);

  select count(*)
    into usable_count
  from public.project_tracking_links as links
  where links.project_id = target_project_id
    and links.revoked_at is null
    and links.expires_at > timezone('utc', now());

  if usable_count > 0 then
    raise exception 'A usable tracking link already exists. Rotate the link to replace it.';
  end if;

  cleaned_label := nullif(btrim(coalesce(next_label, '')), '');
  if cleaned_label is not null and char_length(cleaned_label) > 40 then
    raise exception 'The tracking link label is not valid.';
  end if;

  expiry := public.project_tracking_expiry(expires_in_days);
  token := public.project_tracking_new_token();
  token_hash := public.project_tracking_token_hash(token);

  insert into public.project_tracking_links (
    project_id, token_hash, created_by, expires_at, label
  )
  values (
    target_project_id, token_hash, actor, expiry, cleaned_label
  )
  returning id into new_id;

  return query select new_id, token, expiry;
end;
$function$;

create or replace function public.admin_read_project_tracking_link_status(target_project_id integer)
returns table (
  link_id uuid,
  label text,
  created_at timestamptz,
  expires_at timestamptz,
  revoked_at timestamptz,
  usable boolean
)
language plpgsql
stable
security definer
set search_path = pg_catalog, public, pg_temp
as $function$
begin
  perform public.admin_require_active_administrator();

  if target_project_id is null or not exists (
    select 1 from public.projects where id = target_project_id
  ) then
    raise exception 'The project is not available.';
  end if;

  return query
  select
    links.id,
    links.label,
    links.created_at,
    links.expires_at,
    links.revoked_at,
    (
      links.revoked_at is null
      and links.expires_at > timezone('utc', now())
    ) as usable
  from public.project_tracking_links as links
  where links.project_id = $1
  order by links.created_at desc, links.id desc;
end;
$function$;

create or replace function public.admin_rotate_project_tracking_link(
  target_project_id integer,
  expires_in_days integer default 90,
  next_label text default null
)
returns table (
  link_id uuid,
  tracking_token text,
  expires_at timestamptz
)
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $function$
declare
  actor uuid;
  sharing boolean;
  title text;
  cleaned_label text;
  token text;
  token_hash bytea;
  new_id uuid;
  expiry timestamptz;
  current_id uuid;
begin
  actor := public.admin_require_active_administrator();
  perform public.project_tracking_lock_project(target_project_id);

  select sharing_enabled, public_title
    into sharing, title
  from public.project_public_profiles
  where project_id = target_project_id;

  if sharing is not true or title is null then
    raise exception 'Sharing must be enabled with a public title before a link can be rotated.';
  end if;

  select links.id
    into current_id
  from public.project_tracking_links as links
  where links.project_id = target_project_id
    and links.revoked_at is null
  for update;

  if current_id is null then
    raise exception 'There is no tracking link to rotate.';
  end if;

  cleaned_label := nullif(btrim(coalesce(next_label, '')), '');
  if cleaned_label is not null and char_length(cleaned_label) > 40 then
    raise exception 'The tracking link label is not valid.';
  end if;

  expiry := public.project_tracking_expiry(expires_in_days);
  token := public.project_tracking_new_token();
  token_hash := public.project_tracking_token_hash(token);

  update public.project_tracking_links as links
  set revoked_at = timezone('utc', now())
  where links.id = current_id
    and links.revoked_at is null;

  if not found then
    raise exception 'The tracking link could not be rotated.';
  end if;

  insert into public.project_tracking_links (
    project_id, token_hash, created_by, expires_at, label
  )
  values (
    target_project_id, token_hash, actor, expiry, cleaned_label
  )
  returning id into new_id;

  return query select new_id, token, expiry;
end;
$function$;

create or replace function public.admin_revoke_project_tracking_link(target_project_id integer)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $function$
begin
  perform public.admin_require_active_administrator();
  perform public.project_tracking_lock_project(target_project_id);

  update public.project_tracking_links
  set revoked_at = timezone('utc', now())
  where project_id = target_project_id
    and revoked_at is null;

  if not found then
    raise exception 'There is no tracking link to revoke.';
  end if;
end;
$function$;

alter function public.project_tracking_canonical_token_ok(text) owner to postgres;
alter function public.project_tracking_token_hash(text) owner to postgres;
alter function public.project_tracking_new_token() owner to postgres;
alter function public.project_tracking_expiry(integer) owner to postgres;
alter function public.project_tracking_lock_project(integer) owner to postgres;
alter function public.project_tracking_retire_unusable(integer) owner to postgres;
alter function public.admin_set_project_public_sharing(integer, boolean) owner to postgres;
alter function public.admin_generate_project_tracking_link(integer, integer, text) owner to postgres;
alter function public.admin_read_project_tracking_link_status(integer) owner to postgres;
alter function public.admin_rotate_project_tracking_link(integer, integer, text) owner to postgres;
alter function public.admin_revoke_project_tracking_link(integer) owner to postgres;

revoke all on function public.project_tracking_canonical_token_ok(text) from public, anon, authenticated, service_role;
revoke all on function public.project_tracking_token_hash(text) from public, anon, authenticated, service_role;
revoke all on function public.project_tracking_new_token() from public, anon, authenticated, service_role;
revoke all on function public.project_tracking_expiry(integer) from public, anon, authenticated, service_role;
revoke all on function public.project_tracking_lock_project(integer) from public, anon, authenticated, service_role;
revoke all on function public.project_tracking_retire_unusable(integer) from public, anon, authenticated, service_role;
revoke all on function public.admin_generate_project_tracking_link(integer, integer, text) from public, anon, service_role;
revoke all on function public.admin_read_project_tracking_link_status(integer) from public, anon, service_role;
revoke all on function public.admin_rotate_project_tracking_link(integer, integer, text) from public, anon, service_role;
revoke all on function public.admin_revoke_project_tracking_link(integer) from public, anon, service_role;

grant execute on function public.admin_generate_project_tracking_link(integer, integer, text) to authenticated;
grant execute on function public.admin_read_project_tracking_link_status(integer) to authenticated;
grant execute on function public.admin_rotate_project_tracking_link(integer, integer, text) to authenticated;
grant execute on function public.admin_revoke_project_tracking_link(integer) to authenticated;

comment on table public.project_tracking_links is
  'Hash-only project tracking links. At most one non-revoked row exists per project. Raw tokens are never stored.';

commit;
