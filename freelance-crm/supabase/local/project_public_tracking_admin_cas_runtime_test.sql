-- Runtime tests for Phase 13C administrator expected-state corrections.
-- Working-local postgres only. The script ends with ROLLBACK.
-- Raw tokens are never selected into the result output.

begin;

do $precheck$
begin
  if current_database() is distinct from 'postgres' then
    raise exception 'Run this script only on working-local postgres.';
  end if;
  if current_user is distinct from 'postgres' then
    raise exception 'Run this script as postgres.';
  end if;
  if to_regprocedure('public.admin_save_project_public_profile(integer,text,text,boolean,boolean,timestamptz)') is null
    or to_regprocedure('public.admin_set_project_public_sharing(integer,boolean,boolean)') is null
    or to_regprocedure('public.admin_rotate_project_tracking_link(integer,uuid,integer,text)') is null
    or to_regprocedure('public.admin_revoke_project_tracking_link(integer,uuid)') is null
    or to_regprocedure('public.admin_read_project_public_content(integer)') is null
  then
    raise exception 'Administrator tracking expected-state corrections are not installed.';
  end if;
end
$precheck$;

create temp table phase13c_ids (
  admin_id uuid,
  client_id uuid,
  lead_id integer,
  project_id integer,
  milestone_id uuid,
  update_id uuid
);

create temp table phase13c_results (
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
  perform set_config('request.jwt.claim.role', coalesce(jwt_role, ''), true);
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
  insert into pg_temp.phase13c_results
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
  ids phase13c_ids%rowtype;
  marker text := 'phase13c-' || substr(replace(gen_random_uuid()::text, '-', ''), 1, 8);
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
    'synthetic-phase13c-not-a-credential',
    timezone('utc', now()),
    '{"provider":"email","providers":["email"]}'::jsonb,
    '{}'::jsonb,
    timezone('utc', now()),
    timezone('utc', now()),
    '', '', '', ''
  from (
    values
      (ids.admin_id, 'admin'),
      (ids.client_id, 'client')
  ) as person(id, label);

  insert into public.profiles (id, email, full_name, role, status)
  select
    users.id,
    users.email,
    'Phase 13C ' || users.email,
    case when users.id = ids.admin_id then 'admin' else 'client' end,
    'active'
  from auth.users as users
  where users.id in (ids.admin_id, ids.client_id)
  on conflict (id) do update
    set email = excluded.email,
        full_name = excluded.full_name,
        role = excluded.role,
        status = excluded.status;

  insert into public.leads (name, email, status)
  values (marker || '-lead', marker || '-lead@example.invalid', 'new')
  returning id into ids.lead_id;

  insert into public.projects (lead_id, name, budget, status, description, progress, deadline)
  values (ids.lead_id, marker || '-internal-name', 1000, 'pending', 'internal description', null, date '2026-12-31')
  returning id into ids.project_id;

  insert into public.project_milestones (project_ref, project_id, title, detail, status, position)
  values (ids.project_id::text, ids.project_id, 'Internal milestone', 'secret detail', 'pending', 1)
  returning id into ids.milestone_id;

  insert into public.project_updates (project_ref, project_id, author_id, body)
  values (ids.project_id::text, ids.project_id, ids.admin_id, 'Internal update body')
  returning id into ids.update_id;

  insert into phase13c_ids values (ids.*);
end
$fixtures$;

do $tests$
declare
  ids phase13c_ids%rowtype;
  failed boolean;
  first_updated timestamptz;
  second_updated timestamptz;
  generated record;
  rotated record;
  content_count integer;
  public_milestone_title text;
  public_update_body text;
  original_profiles integer;
begin
  select * into ids from phase13c_ids;

  perform pg_temp.authenticate(ids.admin_id);
  perform public.admin_save_project_public_profile(ids.project_id, 'Public CAS', 'planning', false, false);
  select updated_at into first_updated
  from public.admin_read_project_public_profile(ids.project_id);
  perform public.admin_save_project_public_profile(
    ids.project_id, 'Public CAS 2', 'in_progress', true, false, first_updated
  );
  select updated_at into second_updated
  from public.admin_read_project_public_profile(ids.project_id);
  failed := false;
  begin
    perform public.admin_save_project_public_profile(
      ids.project_id, 'Stale title', 'completed', true, true, first_updated
    );
  exception when others then
    failed := sqlerrm like '%public configuration has changed%';
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    1,
    'stale_configuration_save_rejected',
    failed and second_updated is distinct from first_updated
      and exists (
        select 1 from public.project_public_profiles
        where project_id = ids.project_id and public_title = 'Public CAS 2'
      ),
    'A stale configuration save was rejected.',
    'A stale configuration save overwrote the current public profile.'
  );

  perform pg_temp.authenticate(ids.admin_id);
  perform public.admin_set_project_public_sharing(ids.project_id, true, false);
  failed := false;
  begin
    perform public.admin_set_project_public_sharing(ids.project_id, false, false);
  exception when others then
    failed := sqlerrm like '%sharing state has changed%';
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    2,
    'stale_sharing_change_rejected',
    failed and exists (
      select 1 from public.project_public_profiles
      where project_id = ids.project_id and sharing_enabled
    ),
    'A stale sharing change was rejected.',
    'A stale sharing change disabled the current sharing state.'
  );

  perform pg_temp.authenticate(ids.admin_id);
  select * into generated from public.admin_generate_project_tracking_link(ids.project_id, 30, null);
  select * into rotated from public.admin_rotate_project_tracking_link(ids.project_id, generated.link_id, 15, null);
  failed := false;
  begin
    perform public.admin_rotate_project_tracking_link(ids.project_id, generated.link_id, 15, null);
  exception when others then
    failed := sqlerrm like '%tracking link has changed%';
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    3,
    'stale_rotate_rejected',
    failed and exists (
      select 1 from public.project_tracking_links
      where id = rotated.link_id and revoked_at is null
    ),
    'Rotation of a replaced link identity was rejected.',
    'A stale rotation revoked the current tracking link.'
  );

  perform pg_temp.authenticate(ids.admin_id);
  failed := false;
  begin
    perform public.admin_revoke_project_tracking_link(ids.project_id, generated.link_id);
  exception when others then
    failed := sqlerrm like '%tracking link has changed%';
  end;
  perform public.admin_revoke_project_tracking_link(ids.project_id, rotated.link_id);
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    4,
    'stale_revoke_rejected_then_current_revoked',
    failed and exists (
      select 1 from public.project_tracking_links
      where id = rotated.link_id and revoked_at is not null
    ),
    'Revocation required the confirmed current link identity.',
    'A stale revocation succeeded or the current link stayed usable.'
  );

  perform pg_temp.authenticate(ids.admin_id);
  perform public.admin_publish_project_milestone(ids.project_id, ids.milestone_id, 'Approved CAS milestone');
  perform public.admin_publish_project_update(ids.project_id, ids.update_id, 'Approved CAS update');
  select count(*) into content_count from public.admin_read_project_public_content(ids.project_id);
  select public_text into public_milestone_title
  from public.admin_read_project_public_content(ids.project_id)
  where item_kind = 'milestone' and item_id = ids.milestone_id;
  select public_text into public_update_body
  from public.admin_read_project_public_content(ids.project_id)
  where item_kind = 'update' and item_id = ids.update_id;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    5,
    'admin_can_read_public_content',
    content_count = 2
      and public_milestone_title = 'Approved CAS milestone'
      and public_update_body = 'Approved CAS update',
    'Administrators can read public milestone and update text through the dedicated RPC.',
    'The administrator public content RPC did not return the approved public text.'
  );

  perform pg_temp.authenticate(ids.client_id);
  failed := false;
  begin
    perform 1 from public.admin_read_project_public_content(ids.project_id);
  exception when others then
    failed := true;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    6,
    'client_cannot_read_public_content_rpc',
    failed,
    'Clients cannot read administrator public content.',
    'A client invoked the administrator public content RPC.'
  );

  select count(*) into original_profiles
  from public.project_public_profiles
  where project_id in (1, 2);
  perform pg_temp.record_result(
    7,
    'original_projects_remain_private',
    original_profiles = 0
      and not exists (select 1 from public.project_tracking_links where project_id in (1, 2)),
    'Original projects stayed private.',
    'An original project received public tracking state.'
  );
end
$tests$;

select sort, test_id, result, detail
from pg_temp.phase13c_results
order by sort;

rollback;
