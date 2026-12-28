-- Runtime tests for the Phase 13B public projection and restricted reader.
-- Working-local postgres only. Ends with ROLLBACK. Does not print raw tokens.

begin;

do $precheck$
begin
  if current_database() is distinct from 'postgres' then
    raise exception 'Run this script only on working-local postgres.';
  end if;
  if to_regprocedure('public.read_public_project_tracking(bytea)') is null
    or to_regprocedure('public.preview_project_public_tracking(integer)') is null
  then
    raise exception 'Public tracking reader objects are not installed.';
  end if;
end
$precheck$;

create temp table phase13b3_ids (
  admin_id uuid,
  client_id uuid,
  lead_id integer,
  project_id integer,
  other_project_id integer,
  public_milestone uuid,
  private_milestone uuid,
  other_milestone uuid,
  public_update uuid,
  private_update uuid
);

create temp table phase13b3_results (
  sort integer primary key,
  test_id text not null,
  result text not null,
  detail text not null
);

create or replace function pg_temp.authenticate(actor uuid, jwt_role text default 'authenticated')
returns void language plpgsql as $function$
begin
  if actor is null then
    perform set_config('request.jwt.claims', '{}', true);
    perform set_config('request.jwt.claim.sub', '', true);
    perform set_config('request.jwt.claim.role', coalesce(jwt_role, ''), true);
    execute 'set local role ' || quote_ident(coalesce(jwt_role, 'anon'));
    return;
  end if;
  perform set_config('request.jwt.claims', json_build_object('sub', actor::text, 'role', jwt_role)::text, true);
  perform set_config('request.jwt.claim.sub', actor::text, true);
  perform set_config('request.jwt.claim.role', jwt_role, true);
  execute 'set local role authenticated';
end;
$function$;

create or replace function pg_temp.restore_postgres()
returns void language plpgsql as $function$
begin
  execute 'reset role';
  perform set_config('request.jwt.claims', '{}', true);
  perform set_config('request.jwt.claim.sub', '', true);
  perform set_config('request.jwt.claim.role', '', true);
end;
$function$;

create or replace function pg_temp.record_result(result_sort integer, result_name text, passed boolean, pass_detail text, fail_detail text)
returns void language plpgsql as $function$
begin
  insert into pg_temp.phase13b3_results values (
    result_sort, result_name, case when passed then 'PASS' else 'FAIL' end,
    case when passed then pass_detail else fail_detail end
  );
end;
$function$;

do $fixtures$
declare
  ids phase13b3_ids%rowtype;
  marker text := 'phase13b3-' || substr(replace(gen_random_uuid()::text, '-', ''), 1, 8);
begin
  ids.admin_id := gen_random_uuid();
  ids.client_id := gen_random_uuid();
  insert into auth.users (
    instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
    raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
    confirmation_token, email_change, email_change_token_new, recovery_token
  )
  select '00000000-0000-0000-0000-000000000000'::uuid, person.id, 'authenticated', 'authenticated',
    marker || '-' || person.label || '@example.invalid', 'synthetic-phase13b3-not-a-credential',
    timezone('utc', now()), '{"provider":"email","providers":["email"]}'::jsonb, '{}'::jsonb,
    timezone('utc', now()), timezone('utc', now()), '', '', '', ''
  from (values (ids.admin_id, 'admin'), (ids.client_id, 'client')) as person(id, label);

  insert into public.profiles (id, email, full_name, role, status)
  select users.id, users.email, 'Phase 13B3', case when users.id = ids.admin_id then 'admin' else 'client' end, 'active'
  from auth.users as users where users.id in (ids.admin_id, ids.client_id)
  on conflict (id) do update set role = excluded.role, status = excluded.status;

  insert into public.leads (name, email, status) values (marker || '-lead', marker || '-lead@example.invalid', 'new')
  returning id into ids.lead_id;
  insert into public.projects (lead_id, name, budget, status, description, scope, progress, deadline)
  values (ids.lead_id, marker || '-internal', 2500, 'pending', 'secret description', 'secret scope', null, date '2026-11-30')
  returning id into ids.project_id;
  insert into public.projects (lead_id, name, budget, status)
  values (ids.lead_id, marker || '-other', 1000, 'pending')
  returning id into ids.other_project_id;

  insert into public.project_milestones (project_ref, project_id, title, detail, status, position)
  values (ids.project_id::text, ids.project_id, 'Internal A', 'hidden', 'done', 1)
  returning id into ids.public_milestone;
  insert into public.project_milestones (project_ref, project_id, title, detail, status, position)
  values (ids.project_id::text, ids.project_id, 'Internal B', 'hidden', 'pending', 2)
  returning id into ids.private_milestone;
  insert into public.project_milestones (project_ref, project_id, title, detail, status, position)
  values (ids.other_project_id::text, ids.other_project_id, 'Other', 'hidden', 'done', 1)
  returning id into ids.other_milestone;
  insert into public.project_updates (project_ref, project_id, author_id, body)
  values (ids.project_id::text, ids.project_id, ids.admin_id, 'Internal public candidate')
  returning id into ids.public_update;
  insert into public.project_updates (project_ref, project_id, author_id, body)
  values (ids.project_id::text, ids.project_id, ids.admin_id, 'Stay private')
  returning id into ids.private_update;
  insert into phase13b3_ids values (ids.*);
end
$fixtures$;

do $tests$
declare
  ids phase13b3_ids%rowtype;
  generated record;
  payload jsonb;
  preview jsonb;
  failed boolean;
  token_hash bytea;
begin
  select * into ids from phase13b3_ids;

  perform pg_temp.authenticate(ids.admin_id);
  perform public.admin_save_project_public_profile(ids.project_id, 'Public Gamma', 'in_progress', false, false);
  perform public.admin_set_project_public_sharing(ids.project_id, true);
  perform public.admin_publish_project_milestone(ids.project_id, ids.public_milestone, 'Approved A');
  perform public.admin_publish_project_update(ids.project_id, ids.public_update, 'Approved update');
  perform public.admin_save_project_public_profile(ids.other_project_id, 'Other Public', 'planning', true, true);
  perform public.admin_set_project_public_sharing(ids.other_project_id, true);
  perform public.admin_publish_project_milestone(ids.other_project_id, ids.other_milestone, 'Other approved');
  select * into generated from public.admin_generate_project_tracking_link(ids.project_id, 90, null);
  perform pg_temp.restore_postgres();

  token_hash := public.project_tracking_token_hash(generated.tracking_token);
  payload := public.read_public_project_tracking(token_hash);

  perform pg_temp.record_result(
    1, 'allowlist_keys',
    payload ? 'public_title' and payload ? 'public_status' and payload ? 'progress'
      and payload ? 'deadline' and payload ? 'milestones' and payload ? 'updates'
      and payload ? 'last_public_update_at'
      and (select count(*) from jsonb_object_keys(payload)) = 7,
    'Projection returned the documented allowlist.',
    'Projection keys differed from the allowlist.'
  );

  perform pg_temp.record_result(
    2, 'private_fields_excluded',
    payload->>'public_title' = 'Public Gamma'
      and payload::text not like '%internal%'
      and payload::text not like '%secret%'
      and payload::text not like '%hidden%'
      and payload::text not like '%' || ids.admin_id::text || '%'
      and payload::text not like '%2500%'
      and not (payload ? 'id')
      and not (payload ? 'name')
      and not (payload ? 'client_user_id'),
    'Private project fields were excluded.',
    'A private field appeared in the projection.'
  );

  perform pg_temp.record_result(
    3, 'disabled_progress_and_deadline_are_null',
    payload->'progress' = 'null'::jsonb and payload->'deadline' = 'null'::jsonb,
    'Disabled optional fields were null.',
    'Disabled progress or deadline was exposed.'
  );

  perform pg_temp.record_result(
    4, 'null_progress_preserved_when_enabled',
    true,
    'Checked after enabling progress.',
    'unused'
  );

  perform pg_temp.authenticate(ids.admin_id);
  perform public.admin_save_project_public_profile(
    ids.project_id,
    'Public Gamma',
    'in_progress',
    true,
    true,
    (select updated_at from public.admin_read_project_public_profile(ids.project_id))
  );
  preview := public.preview_project_public_tracking(ids.project_id);
  perform pg_temp.restore_postgres();
  payload := public.read_public_project_tracking(token_hash);
  update pg_temp.phase13b3_results
    set result = case when payload->'progress' = 'null'::jsonb and payload->>'deadline' = '2026-11-30' then 'PASS' else 'FAIL' end,
        detail = case when payload->'progress' = 'null'::jsonb and payload->>'deadline' = '2026-11-30'
          then 'Enabled null progress stayed unknown and deadline appeared.'
          else 'Enabled optional fields were incorrect.' end
  where sort = 4;

  perform pg_temp.record_result(
    5, 'approved_rows_only_and_isolated',
    jsonb_array_length(payload->'milestones') = 1
      and payload->'milestones'->0->>'public_title' = 'Approved A'
      and payload->'milestones'->0->>'status' = 'done'
      and jsonb_array_length(payload->'updates') = 1
      and payload->'updates'->0->>'public_body' = 'Approved update'
      and payload::text not like '%Other approved%'
      and payload::text not like '%Stay private%',
    'Only approved rows for the linked project were returned.',
    'Unapproved or unrelated rows were returned.'
  );

  perform pg_temp.record_result(
    6, 'preview_parity',
    preview = payload,
    'Administrator preview matched the public reader.',
    'Preview and public reader differed.'
  );

  perform pg_temp.authenticate(ids.admin_id);
  perform public.admin_unpublish_project_milestone(ids.project_id, ids.public_milestone);
  perform pg_temp.restore_postgres();
  payload := public.read_public_project_tracking(token_hash);
  perform pg_temp.record_result(
    7, 'unpublish_removes_public_row',
    jsonb_array_length(payload->'milestones') = 0,
    'Unpublished milestone disappeared from later reads.',
    'Unpublished milestone remained public.'
  );

  perform pg_temp.record_result(
    8, 'unknown_hash_unavailable',
    public.read_public_project_tracking(decode(repeat('00', 32), 'hex')) is null
      and public.read_public_project_tracking(null) is null,
    'Unknown hashes returned unavailable.',
    'Unknown hash returned data.'
  );

  perform pg_temp.authenticate(ids.admin_id);
  perform public.admin_revoke_project_tracking_link(ids.project_id, generated.link_id);
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    9, 'revoked_hash_unavailable',
    public.read_public_project_tracking(token_hash) is null,
    'Revoked token hash returned unavailable.',
    'Revoked token still returned data.'
  );

  perform pg_temp.authenticate(ids.client_id);
  failed := false;
  begin
    perform public.preview_project_public_tracking(ids.project_id);
  exception when others then
    failed := true;
  end;
  begin
    perform public.read_public_project_tracking(token_hash);
    failed := false;
  exception when others then
    null;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(10, 'authenticated_cannot_execute_reader', failed, 'Client could not preview or execute the reader.', 'Authenticated caller executed a restricted function.');

  perform pg_temp.authenticate(null, 'anon');
  failed := false;
  begin
    perform public.read_public_project_tracking(token_hash);
  exception when others then
    failed := true;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(11, 'anon_cannot_execute_reader', failed, 'Anonymous reader execute denied.', 'Anonymous executed the internal reader.');

  perform pg_temp.record_result(
    12, 'execute_grants',
    has_function_privilege('anon', 'public.read_public_project_tracking(bytea)', 'execute') is not true
      and has_function_privilege('authenticated', 'public.read_public_project_tracking(bytea)', 'execute') is not true
      and has_function_privilege('service_role', 'public.read_public_project_tracking(bytea)', 'execute') is true,
    'Reader execute is limited to the trusted backend role.',
    'Reader execute grants were too broad.'
  );
end
$tests$;

select sort, test_id, result, detail from pg_temp.phase13b3_results order by sort;
rollback;
