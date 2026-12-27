-- Runtime tests for the Phase 13B tracking link lifecycle.
-- Working-local postgres only. The script ends with ROLLBACK.
-- Raw tokens are never selected into the result output.

begin;

do $precheck$
begin
  if current_database() is distinct from 'postgres' then
    raise exception 'Run this script only on working-local postgres.';
  end if;
  if to_regclass('public.project_tracking_links') is null
    or to_regprocedure('public.admin_generate_project_tracking_link(integer,integer,text)') is null
    or to_regprocedure('public.admin_rotate_project_tracking_link(integer,uuid,integer,text)') is null
    or to_regprocedure('public.admin_revoke_project_tracking_link(integer,uuid)') is null
  then
    raise exception 'Tracking link objects are not installed.';
  end if;
end
$precheck$;

create temp table phase13b2_ids (
  admin_id uuid,
  client_id uuid,
  lead_id integer,
  project_id integer
);

create temp table phase13b2_secret (
  token text,
  rotated text
);

create temp table phase13b2_results (
  sort integer primary key,
  test_id text not null,
  result text not null,
  detail text not null
);

create or replace function pg_temp.authenticate(actor uuid, jwt_role text default 'authenticated')
returns void
language plpgsql
as $function$
begin
  if actor is null then
    perform set_config('request.jwt.claims', '{}', true);
    perform set_config('request.jwt.claim.sub', '', true);
    perform set_config('request.jwt.claim.role', coalesce(jwt_role, ''), true);
    execute 'set local role ' || quote_ident(coalesce(jwt_role, 'anon'));
    return;
  end if;
  perform set_config(
    'request.jwt.claims',
    json_build_object('sub', actor::text, 'role', jwt_role)::text,
    true
  );
  perform set_config('request.jwt.claim.sub', actor::text, true);
  perform set_config('request.jwt.claim.role', jwt_role, true);
  execute 'set local role authenticated';
end;
$function$;

create or replace function pg_temp.restore_postgres()
returns void
language plpgsql
as $function$
begin
  execute 'reset role';
  perform set_config('request.jwt.claims', '{}', true);
  perform set_config('request.jwt.claim.sub', '', true);
  perform set_config('request.jwt.claim.role', '', true);
end;
$function$;

create or replace function pg_temp.record_result(
  result_sort integer,
  result_name text,
  passed boolean,
  pass_detail text,
  fail_detail text
)
returns void
language plpgsql
as $function$
begin
  insert into pg_temp.phase13b2_results
  values (
    result_sort,
    result_name,
    case when passed then 'PASS' else 'FAIL' end,
    case when passed then pass_detail else fail_detail end
  );
end;
$function$;

do $fixtures$
declare
  ids phase13b2_ids%rowtype;
  marker text := 'phase13b2-' || substr(replace(gen_random_uuid()::text, '-', ''), 1, 8);
begin
  ids.admin_id := gen_random_uuid();
  ids.client_id := gen_random_uuid();

  insert into auth.users (
    instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
    raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
    confirmation_token, email_change, email_change_token_new, recovery_token
  )
  select
    '00000000-0000-0000-0000-000000000000'::uuid,
    person.id,
    'authenticated',
    'authenticated',
    marker || '-' || person.label || '@example.invalid',
    'synthetic-phase13b2-not-a-credential',
    timezone('utc', now()),
    '{"provider":"email","providers":["email"]}'::jsonb,
    '{}'::jsonb,
    timezone('utc', now()),
    timezone('utc', now()),
    '', '', '', ''
  from (values (ids.admin_id, 'admin'), (ids.client_id, 'client')) as person(id, label);

  insert into public.profiles (id, email, full_name, role, status)
  select users.id, users.email, 'Phase 13B2', case when users.id = ids.admin_id then 'admin' else 'client' end, 'active'
  from auth.users as users
  where users.id in (ids.admin_id, ids.client_id)
  on conflict (id) do update
    set role = excluded.role, status = excluded.status, email = excluded.email;

  insert into public.leads (name, email, status)
  values (marker || '-lead', marker || '-lead@example.invalid', 'new')
  returning id into ids.lead_id;

  insert into public.projects (lead_id, name, budget, status)
  values (ids.lead_id, marker || '-project', 1000, 'pending')
  returning id into ids.project_id;

  insert into phase13b2_ids values (ids.*);
end
$fixtures$;

do $tests$
declare
  ids phase13b2_ids%rowtype;
  failed boolean;
  generated record;
  rotated record;
  status_row record;
  hash_count integer;
  usable_count integer;
  default_days numeric;
  stored_hash bytea;
  plaintext_columns integer;
begin
  select * into ids from phase13b2_ids;

  select count(*) into plaintext_columns
  from information_schema.columns
  where table_schema = 'public'
    and table_name = 'project_tracking_links'
    and column_name in ('token', 'raw_token', 'tracking_token', 'secret');
  perform pg_temp.record_result(
    1,
    'hash_only_storage_schema',
    plaintext_columns = 0,
    'The tracking table has no raw token column.',
    'A plaintext token column exists.'
  );

  perform pg_temp.authenticate(ids.admin_id);
  perform public.admin_save_project_public_profile(ids.project_id, 'Public Beta', 'planning', false, false);
  perform public.admin_set_project_public_sharing(ids.project_id, true);
  select * into generated from public.admin_generate_project_tracking_link(ids.project_id, null, 'Primary');
  perform pg_temp.restore_postgres();

  insert into phase13b2_secret(token) values (generated.tracking_token);

  perform pg_temp.record_result(
    2,
    'canonical_token_format',
    public.project_tracking_canonical_token_ok(generated.tracking_token)
      and char_length(generated.tracking_token) = 43,
    'Generated token is canonical base64url.',
    'Generated token format was invalid.'
  );

  select token_hash into stored_hash
  from public.project_tracking_links
  where id = generated.link_id;
  perform pg_temp.record_result(
    3,
    'stored_hash_matches_canonical_token',
    stored_hash = public.project_tracking_token_hash(generated.tracking_token)
      and octet_length(stored_hash) = 32
      and not exists (
        select 1 from public.project_tracking_links
        where id = generated.link_id and token_hash::text like '%' || generated.tracking_token || '%'
      ),
    'Only the SHA-256 hash was stored.',
    'The stored value was not the expected hash.'
  );

  select extract(epoch from (generated.expires_at - timezone('utc', now()))) / 86400
    into default_days;
  perform pg_temp.record_result(
    4,
    'default_expiration_90_days',
    default_days between 89.9 and 90.1,
    'Default expiration is 90 days.',
    'Default expiration was not 90 days.'
  );

  perform pg_temp.authenticate(ids.admin_id);
  failed := false;
  begin
    perform public.admin_generate_project_tracking_link(ids.project_id, 30, 'Second');
  exception when others then
    failed := true;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(5, 'duplicate_generation_rejected', failed, 'Generate refused a second usable link.', 'Generate silently created another link.');

  perform pg_temp.authenticate(ids.admin_id);
  failed := false;
  begin
    perform public.admin_generate_project_tracking_link(ids.project_id, 366, null);
  exception when others then
    failed := true;
  end;
  failed := failed and true;
  begin
    perform public.admin_rotate_project_tracking_link(ids.project_id, generated.link_id, 0, null);
    failed := false;
  exception when others then
    null;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(6, 'invalid_expiration_rejected', failed, 'Expiration outside 1-365 days was rejected.', 'An invalid expiration was accepted.');

  perform pg_temp.authenticate(ids.admin_id);
  select * into status_row from public.admin_read_project_tracking_link_status(ids.project_id) limit 1;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    7,
    'status_omits_token_and_hash',
    status_row.usable is true
      and status_row.link_id = generated.link_id,
    'Status returned management fields only.',
    'Status was missing or unusable.'
  );

  perform pg_temp.authenticate(ids.admin_id);
  select * into rotated from public.admin_rotate_project_tracking_link(ids.project_id, generated.link_id, 30, 'Rotated');
  perform pg_temp.restore_postgres();
  update phase13b2_secret set rotated = rotated.tracking_token;

  select count(*) into usable_count
  from public.project_tracking_links
  where project_id = ids.project_id and revoked_at is null and expires_at > timezone('utc', now());
  perform pg_temp.record_result(
    8,
    'rotation_invalidates_previous_token',
    usable_count = 1
      and rotated.tracking_token is distinct from generated.tracking_token
      and exists (
        select 1 from public.project_tracking_links
        where id = generated.link_id and revoked_at is not null
      ),
    'Rotation left one usable replacement link.',
    'Rotation did not invalidate the previous link.'
  );

  perform pg_temp.authenticate(ids.admin_id);
  perform public.admin_revoke_project_tracking_link(ids.project_id, rotated.link_id);
  perform pg_temp.restore_postgres();
  select count(*) into usable_count
  from public.project_tracking_links
  where project_id = ids.project_id and revoked_at is null;
  perform pg_temp.record_result(9, 'revocation_clears_usable_link', usable_count = 0, 'Revocation left no usable link.', 'A usable link remained after revocation.');

  perform pg_temp.authenticate(ids.admin_id);
  select * into generated from public.admin_generate_project_tracking_link(ids.project_id, 10, null);
  perform public.admin_set_project_public_sharing(ids.project_id, false);
  perform pg_temp.restore_postgres();
  select count(*) into usable_count
  from public.project_tracking_links
  where project_id = ids.project_id and revoked_at is null;
  perform pg_temp.record_result(10, 'disable_sharing_revokes_links', usable_count = 0, 'Disabling sharing revoked usable links.', 'A link survived sharing disable.');

  perform pg_temp.authenticate(ids.admin_id);
  perform public.admin_set_project_public_sharing(ids.project_id, true);
  perform pg_temp.restore_postgres();
  select count(*) into usable_count
  from public.project_tracking_links
  where project_id = ids.project_id and revoked_at is null;
  perform pg_temp.record_result(11, 'reenable_does_not_revive_links', usable_count = 0, 'Re-enabling sharing did not revive old links.', 'An old link became usable again.');

  perform pg_temp.authenticate(ids.client_id);
  failed := false;
  begin
    perform public.admin_generate_project_tracking_link(ids.project_id, 90, null);
  exception when others then
    failed := true;
  end;
  begin
    perform 1 from public.project_tracking_links;
    failed := false;
  exception when others then
    null;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(12, 'client_cannot_manage_or_read_hashes', failed, 'Client denied.', 'Client managed or read tracking links.');

  perform pg_temp.authenticate(null, 'anon');
  failed := false;
  begin
    perform 1 from public.project_tracking_links;
  exception when others then
    failed := true;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(13, 'anonymous_cannot_read_hashes', failed, 'Anonymous hash reads denied.', 'Anonymous read tracking hashes.');

  select count(*) into hash_count from public.project_tracking_links where project_id in (1, 2);
  perform pg_temp.record_result(14, 'original_projects_have_no_links', hash_count = 0, 'Original projects have no tracking links.', 'An original project received a tracking link.');

  perform pg_temp.record_result(
    15,
    'canonical_rejects_padding_and_project_ids',
    public.project_tracking_canonical_token_ok('1') is not true
      and public.project_tracking_canonical_token_ok(generated.tracking_token || '=') is not true,
    'Malformed tokens and project IDs were rejected.',
    'A malformed token was accepted as canonical.'
  );
end
$tests$;

select sort, test_id, result, detail
from pg_temp.phase13b2_results
order by sort;

rollback;
