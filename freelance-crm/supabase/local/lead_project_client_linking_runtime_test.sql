-- Runtime tests for lead-project linking and atomic project creation.
-- Working-local postgres only. The script ends with ROLLBACK.
-- Do not run it against hosted Supabase.

begin;

do $precheck$
begin
  if current_database() is distinct from 'postgres' then
    raise exception 'Run this script only on working-local postgres.';
  end if;
  if current_user is distinct from 'postgres' then
    raise exception 'Run this script as postgres.';
  end if;
  if to_regprocedure('public.review_converted_lead_projects(integer)') is null
    or to_regprocedure('public.link_lead_unassigned_projects(integer,uuid,integer[])') is null
    or to_regprocedure('public.create_project_atomic(text,integer,numeric,text,text,date,date,text,uuid,uuid)') is null
    or to_regprocedure('public.reassign_project_client_expected(text,uuid,uuid)') is null
    or to_regprocedure('public.save_project_atomic(text,uuid,text,uuid,uuid,text,uuid,text,integer,numeric,text,text,date,date,text)') is null
  then
    raise exception 'Required Phase 12 functions are not installed.';
  end if;
end
$precheck$;

create temp table phase12_ids (
  admin_id uuid,
  inactive_admin_id uuid,
  client_id uuid,
  other_client_id uuid,
  inactive_client_id uuid,
  developer_id uuid,
  lead_id integer,
  other_lead_id integer,
  unassigned_a integer,
  unassigned_b integer,
  same_client integer,
  different_client integer,
  unrelated integer
);

create temp table phase12_results (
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
  else
    perform set_config(
      'request.jwt.claims',
      json_build_object('sub', actor::text, 'role', jwt_role)::text,
      true
    );
    perform set_config('request.jwt.claim.sub', actor::text, true);
  end if;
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
  insert into pg_temp.phase12_results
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
  ids phase12_ids%rowtype;
  marker text := 'phase12b-' || substr(replace(gen_random_uuid()::text, '-', ''), 1, 8);
begin
  ids.admin_id := gen_random_uuid();
  ids.inactive_admin_id := gen_random_uuid();
  ids.client_id := gen_random_uuid();
  ids.other_client_id := gen_random_uuid();
  ids.inactive_client_id := gen_random_uuid();
  ids.developer_id := gen_random_uuid();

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
    'synthetic-phase12-not-a-credential',
    timezone('utc', now()),
    '{"provider":"email","providers":["email"]}'::jsonb,
    '{}'::jsonb,
    timezone('utc', now()),
    timezone('utc', now()),
    '', '', '', ''
  from (
    values
      (ids.admin_id, 'admin'),
      (ids.inactive_admin_id, 'inactive-admin'),
      (ids.client_id, 'client'),
      (ids.other_client_id, 'other-client'),
      (ids.inactive_client_id, 'inactive-client'),
      (ids.developer_id, 'developer')
  ) as person(id, label);

  insert into public.profiles (id, email, full_name, role, status)
  select
    users.id,
    users.email,
    'Phase 12 ' || users.email,
    case users.id
      when ids.admin_id then 'admin'
      when ids.inactive_admin_id then 'admin'
      when ids.developer_id then 'developer'
      else 'client'
    end,
    case users.id
      when ids.inactive_admin_id then 'inactive'
      when ids.inactive_client_id then 'inactive'
      else 'active'
    end
  from auth.users as users
  where users.id in (
    ids.admin_id, ids.inactive_admin_id, ids.client_id, ids.other_client_id,
    ids.inactive_client_id, ids.developer_id
  )
  on conflict (id) do update
    set email = excluded.email,
        full_name = excluded.full_name,
        role = excluded.role,
        status = excluded.status;

  insert into public.clients (user_id, company_name)
  values
    (ids.client_id, 'Phase 12 Client'),
    (ids.other_client_id, 'Phase 12 Other'),
    (ids.inactive_client_id, 'Phase 12 Inactive');

  insert into public.leads (name, email, status, client_user_id, converted_at)
  values (marker || '-lead', marker || '-client@example.invalid', 'won', ids.client_id, timezone('utc', now()))
  returning id into ids.lead_id;

  insert into public.leads (name, email, status)
  values (marker || '-other-lead', marker || '-other@example.invalid', 'new')
  returning id into ids.other_lead_id;

  insert into public.projects (lead_id, name, budget, status)
  values (ids.lead_id, marker || '-unassigned-a', 1000, 'pending')
  returning id into ids.unassigned_a;

  insert into public.projects (lead_id, name, budget, status)
  values (ids.lead_id, marker || '-unassigned-b', 1000, 'pending')
  returning id into ids.unassigned_b;

  insert into public.projects (lead_id, name, budget, status, client_user_id)
  values (ids.lead_id, marker || '-same', 1000, 'pending', ids.client_id)
  returning id into ids.same_client;

  insert into public.projects (lead_id, name, budget, status, client_user_id)
  values (ids.lead_id, marker || '-different', 1000, 'pending', ids.other_client_id)
  returning id into ids.different_client;

  insert into public.projects (lead_id, name, budget, status)
  values (ids.other_lead_id, marker || '-unrelated', 1000, 'pending')
  returning id into ids.unrelated;

  insert into phase12_ids values (ids.*);
end
$fixtures$;

-- Conversion-equivalent lead link does not grant project access.
do $conversion_no_grant$
declare
  ids phase12_ids%rowtype;
  grant_count integer;
begin
  select * into ids from phase12_ids;
  select count(*) into grant_count
  from public.access_grants
  where record_id in (ids.unassigned_a::text, ids.unassigned_b::text);
  perform pg_temp.record_result(
    1,
    'conversion_without_confirmation_creates_no_grant',
    grant_count = 0
      and (select client_user_id from public.projects where id = ids.unassigned_a) is null,
    'Unassigned converted-lead projects stayed unlinked.',
    'A project grant or client appeared before confirmation.'
  );
end
$conversion_no_grant$;

do $review$
declare
  ids phase12_ids%rowtype;
  unassigned_count integer;
  same_count integer;
  different_count integer;
  err text;
begin
  select * into ids from phase12_ids;
  perform pg_temp.authenticate(ids.admin_id);
  select
    count(*) filter (where link_state = 'unassigned'),
    count(*) filter (where link_state = 'same_client'),
    count(*) filter (where link_state = 'different_client')
    into unassigned_count, same_count, different_count
  from public.review_converted_lead_projects(ids.lead_id);
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    2,
    'review_classifies_associated_projects',
    unassigned_count = 2 and same_count = 1 and different_count = 1,
    'Review classified unassigned, same-client, and different-client projects.',
    format('Unexpected review counts unassigned=%s same=%s different=%s', unassigned_count, same_count, different_count)
  );

  begin
    perform pg_temp.authenticate(ids.developer_id);
    perform public.review_converted_lead_projects(ids.lead_id);
    err := 'developer review succeeded';
  exception
    when others then
      err := sqlerrm;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    3,
    'non_admin_review_rejected',
    err like '%active admin%',
    'A developer cannot review lead projects.',
    err
  );
end
$review$;

do $link_success$
declare
  ids phase12_ids%rowtype;
  linked integer;
  grant_count integer;
  same_client uuid;
  different_client uuid;
begin
  select * into ids from phase12_ids;
  perform pg_temp.authenticate(ids.admin_id);
  linked := public.link_lead_unassigned_projects(ids.lead_id, ids.client_id, array[ids.unassigned_a]);
  perform pg_temp.restore_postgres();

  select count(*) into grant_count
  from public.access_grants
  where user_id = ids.client_id
    and resource = 'projects'
    and record_id = ids.unassigned_a::text;
  select client_user_id into same_client from public.projects where id = ids.same_client;
  select client_user_id into different_client from public.projects where id = ids.different_client;

  perform pg_temp.record_result(
    4,
    'confirmed_unassigned_link_succeeds',
    linked = 1
      and (select client_user_id from public.projects where id = ids.unassigned_a) = ids.client_id
      and grant_count = 1
      and (select client_user_id from public.projects where id = ids.unassigned_b) is null,
    'Confirmed linking assigned the selected project and created one grant.',
    'Confirmed linking did not produce the expected project and grant state.'
  );
  perform pg_temp.record_result(
    5,
    'same_and_different_client_projects_unchanged',
    same_client = ids.client_id and different_client = ids.other_client_id,
    'Existing same-client and different-client projects stayed unchanged.',
    'An existing project client was overwritten.'
  );
end
$link_success$;

do $rejections$
declare
  ids phase12_ids%rowtype;
  err text;
  before_client uuid;
  before_grants integer;
begin
  select * into ids from phase12_ids;

  begin
    perform pg_temp.authenticate(ids.admin_id);
    perform public.link_lead_unassigned_projects(ids.lead_id, ids.client_id, array[ids.unrelated]);
    err := 'unrelated succeeded';
  exception when others then
    err := sqlerrm;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(6, 'unrelated_project_rejected', err like '%does not belong%', 'Unrelated project selection was rejected.', err);

  begin
    perform pg_temp.authenticate(ids.developer_id);
    perform public.link_lead_unassigned_projects(ids.lead_id, ids.client_id, array[ids.unassigned_b]);
    err := 'developer succeeded';
  exception when others then
    err := sqlerrm;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(7, 'non_admin_link_rejected', err like '%active admin%', 'A developer cannot link lead projects.', err);

  begin
    perform pg_temp.authenticate(ids.inactive_admin_id);
    perform public.link_lead_unassigned_projects(ids.lead_id, ids.client_id, array[ids.unassigned_b]);
    err := 'inactive admin succeeded';
  exception when others then
    err := sqlerrm;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(8, 'inactive_admin_rejected', err like '%active admin%', 'An inactive admin cannot link lead projects.', err);

  begin
    perform pg_temp.authenticate(ids.admin_id);
    perform public.link_lead_unassigned_projects(ids.lead_id, ids.other_client_id, array[ids.unassigned_b]);
    err := 'changed lead succeeded';
  exception when others then
    err := sqlerrm;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(9, 'changed_lead_association_rejected', err like '%lead client association has changed%', 'A changed lead client was rejected.', err);

  update public.leads
    set client_user_id = ids.inactive_client_id
    where id = ids.lead_id;
  begin
    perform pg_temp.authenticate(ids.admin_id);
    perform public.link_lead_unassigned_projects(ids.lead_id, ids.inactive_client_id, array[ids.unassigned_b]);
    err := 'inactive client succeeded';
  exception when others then
    err := sqlerrm;
  end;
  perform pg_temp.restore_postgres();
  update public.leads
    set client_user_id = ids.client_id
    where id = ids.lead_id;
  perform pg_temp.record_result(10, 'inactive_target_client_rejected', err like '%active client%', 'An inactive target client was rejected.', err);

  select client_user_id into before_client from public.projects where id = ids.unassigned_a;
  select count(*) into before_grants from public.access_grants where record_id = ids.unassigned_a::text;
  begin
    perform pg_temp.authenticate(ids.admin_id);
    perform public.link_lead_unassigned_projects(ids.lead_id, ids.client_id, array[ids.unassigned_a]);
    err := 'duplicate succeeded';
  exception when others then
    err := sqlerrm;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    11,
    'duplicate_submission_rejected',
    err like '%already has a client%'
      and (select client_user_id from public.projects where id = ids.unassigned_a) = before_client
      and (select count(*) from public.access_grants where record_id = ids.unassigned_a::text) = before_grants,
    'A duplicate submission did not create another grant.',
    err
  );
end
$rejections$;

do $conflict_and_atomicity$
declare
  ids phase12_ids%rowtype;
  err text;
  linked_b uuid;
  grant_b integer;
begin
  select * into ids from phase12_ids;

  perform pg_temp.authenticate(ids.admin_id);
  perform public.reassign_project_client_expected(ids.unassigned_b::text, null, ids.other_client_id);
  perform pg_temp.restore_postgres();

  begin
    perform pg_temp.authenticate(ids.admin_id);
    perform public.link_lead_unassigned_projects(ids.lead_id, ids.client_id, array[ids.unassigned_b]);
    err := 'stale unassigned succeeded';
  exception when others then
    err := sqlerrm;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    12,
    'concurrent_client_assignment_conflicts',
    err like '%already has a client%'
      and (select client_user_id from public.projects where id = ids.unassigned_b) = ids.other_client_id,
    'A project assigned after review stayed with the concurrent client.',
    err
  );

  -- Restore unassigned_b for the multi-project case by clearing through postgres is not allowed
  -- for this test's remaining assertion. Create two fresh unassigned projects instead.
  insert into public.projects (lead_id, name, budget, status)
  values (ids.lead_id, 'phase12-multi-a', 1000, 'pending')
  returning id into ids.unassigned_a;
  insert into public.projects (lead_id, name, budget, status, client_user_id)
  values (ids.lead_id, 'phase12-multi-b', 1000, 'pending', ids.other_client_id)
  returning id into ids.unassigned_b;
  update phase12_ids set unassigned_a = ids.unassigned_a, unassigned_b = ids.unassigned_b;

  begin
    perform pg_temp.authenticate(ids.admin_id);
    perform public.link_lead_unassigned_projects(ids.lead_id, ids.client_id, array[ids.unassigned_a, ids.unassigned_b]);
    err := 'partial multi succeeded';
  exception when others then
    err := sqlerrm;
  end;
  perform pg_temp.restore_postgres();

  select client_user_id into linked_b from public.projects where id = ids.unassigned_a;
  select count(*) into grant_b from public.access_grants where record_id = ids.unassigned_a::text;
  perform pg_temp.record_result(
    13,
    'multi_project_conflict_rolls_back',
    err like '%already has a client%'
      and linked_b is null
      and grant_b = 0,
    'A multi-project conflict left the unassigned project unlinked.',
    format('err=%s client=%s grants=%s', err, linked_b, grant_b)
  );
end
$conflict_and_atomicity$;

do $create_and_save$
declare
  ids phase12_ids%rowtype;
  created integer;
  grant_count integer;
  saved integer;
  err text;
begin
  select * into ids from phase12_ids;
  perform pg_temp.authenticate(ids.admin_id);
  created := public.create_project_atomic(
    'phase12-created',
    ids.lead_id,
    1500,
    null,
    'pending',
    null,
    null,
    null,
    ids.client_id,
    null
  );
  perform pg_temp.restore_postgres();
  select count(*) into grant_count
  from public.access_grants
  where user_id = ids.client_id and resource = 'projects' and record_id = created::text;
  perform pg_temp.record_result(
    14,
    'atomic_create_writes_client_grant',
    created is not null
      and (select client_user_id from public.projects where id = created) = ids.client_id
      and grant_count = 1,
    'Atomic create assigned the client and created one grant.',
    'Atomic create left a client without the expected grant.'
  );

  perform pg_temp.authenticate(ids.admin_id);
  created := public.create_project_atomic(
    'phase12-unlinked',
    ids.lead_id,
    1500,
    null,
    'pending',
    null,
    null,
    null,
    null,
    null
  );
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    15,
    'atomic_create_allows_unlinked_project',
    (select client_user_id from public.projects where id = created) is null
      and not exists (select 1 from public.access_grants where record_id = created::text),
    'Atomic create can leave a project unlinked.',
    'Unlinked atomic create wrote a client or grant.'
  );

  perform pg_temp.authenticate(ids.admin_id);
  saved := public.save_project_atomic(
    created::text,
    null,
    'unchanged',
    null,
    null,
    'unchanged',
    null,
    'phase12-unlinked-saved',
    ids.lead_id,
    1500,
    null,
    'pending',
    null,
    null,
    null
  );
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    16,
    'save_project_atomic_still_saves',
    saved = created and (select name from public.projects where id = created) = 'phase12-unlinked-saved',
    'save_project_atomic still saves ordinary fields.',
    'save_project_atomic failed after Phase 12 installs.'
  );

  begin
    perform pg_temp.authenticate(ids.admin_id);
    perform public.reassign_project_client_expected(created::text, ids.client_id, ids.other_client_id);
    err := 'stale expected succeeded';
  exception when others then
    err := sqlerrm;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    17,
    'stale_reassignment_still_rejected',
    err like '%client association has changed%',
    'Stale reassignment is still rejected.',
    err
  );
end
$create_and_save$;

do $acceptance_gaps$
declare
  ids phase12_ids%rowtype;
  pending_admin uuid := gen_random_uuid();
  rejected_admin uuid := gen_random_uuid();
  extra_project integer;
  linked integer;
  grant_count integer;
  err text;
  created integer;
  marker text := 'phase12c-' || substr(replace(gen_random_uuid()::text, '-', ''), 1, 8);
begin
  select * into ids from phase12_ids;

  insert into auth.users (
    instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
    raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
    confirmation_token, email_change, email_change_token_new, recovery_token
  )
  values
    (
      '00000000-0000-0000-0000-000000000000'::uuid, pending_admin, 'authenticated', 'authenticated',
      marker || '-pending-admin@example.invalid', 'synthetic-phase12-not-a-credential', timezone('utc', now()),
      '{"provider":"email","providers":["email"]}'::jsonb, '{}'::jsonb, timezone('utc', now()), timezone('utc', now()),
      '', '', '', ''
    ),
    (
      '00000000-0000-0000-0000-000000000000'::uuid, rejected_admin, 'authenticated', 'authenticated',
      marker || '-rejected-admin@example.invalid', 'synthetic-phase12-not-a-credential', timezone('utc', now()),
      '{"provider":"email","providers":["email"]}'::jsonb, '{}'::jsonb, timezone('utc', now()), timezone('utc', now()),
      '', '', '', ''
    );

  insert into public.profiles (id, email, full_name, role, status)
  values
    (pending_admin, marker || '-pending-admin@example.invalid', 'Phase 12 pending admin', 'admin', 'pending_approval'),
    (rejected_admin, marker || '-rejected-admin@example.invalid', 'Phase 12 rejected admin', 'admin', 'rejected')
  on conflict (id) do update
    set role = excluded.role,
        status = excluded.status;

  begin
    perform pg_temp.authenticate(pending_admin);
    perform public.review_converted_lead_projects(ids.lead_id);
    err := 'pending review succeeded';
  exception when others then
    err := sqlerrm;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(18, 'pending_admin_review_rejected', err like '%active admin%', 'A pending admin cannot review lead projects.', err);

  begin
    perform pg_temp.authenticate(rejected_admin);
    perform public.link_lead_unassigned_projects(ids.lead_id, ids.client_id, array[ids.unassigned_a]);
    err := 'rejected link succeeded';
  exception when others then
    err := sqlerrm;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(19, 'rejected_admin_link_rejected', err like '%active admin%', 'A rejected admin cannot link lead projects.', err);

  insert into public.projects (lead_id, name, budget, status)
  values (ids.lead_id, marker || '-unlink', 1000, 'pending')
  returning id into extra_project;

  perform pg_temp.authenticate(ids.admin_id);
  linked := public.link_lead_unassigned_projects(ids.lead_id, ids.client_id, array[extra_project]);
  perform pg_temp.restore_postgres();

  update public.leads
    set client_user_id = null,
        converted_at = null
    where id = ids.lead_id;

  select count(*) into grant_count
  from public.access_grants
  where user_id = ids.client_id and resource = 'projects' and record_id = extra_project::text;

  perform pg_temp.record_result(
    20,
    'lead_unlink_does_not_revoke_project_access',
    linked = 1
      and (select client_user_id from public.projects where id = extra_project) = ids.client_id
      and grant_count = 1,
    'Lead unlinking left the project client and grant in place.',
    'Lead unlinking changed project access.'
  );

  update public.leads
    set client_user_id = ids.client_id,
        converted_at = timezone('utc', now()),
        status = 'won'
    where id = ids.lead_id;

  begin
    perform pg_temp.authenticate(ids.admin_id);
    perform public.link_lead_unassigned_projects(ids.lead_id, ids.client_id, null);
    err := 'null selection succeeded';
  exception when others then
    err := sqlerrm;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(21, 'null_selection_rejected', err like '%at least one%', 'A null project selection was rejected.', err);

  begin
    perform pg_temp.authenticate(ids.admin_id);
    perform public.link_lead_unassigned_projects(ids.lead_id, ids.client_id, array[]::integer[]);
    err := 'empty selection succeeded';
  exception when others then
    err := sqlerrm;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(22, 'empty_selection_rejected', err like '%at least one%', 'An empty project selection was rejected.', err);

  begin
    perform pg_temp.authenticate(ids.admin_id);
    perform public.link_lead_unassigned_projects(ids.lead_id, ids.client_id, array[0]);
    err := 'malformed selection succeeded';
  exception when others then
    err := sqlerrm;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(23, 'malformed_selection_rejected', err like '%project was not found%', 'A malformed project selection was rejected.', err);

  insert into public.projects (lead_id, name, budget, status)
  values (ids.lead_id, marker || '-dup-ids', 1000, 'pending')
  returning id into extra_project;

  begin
    perform pg_temp.authenticate(ids.admin_id);
    perform public.link_lead_unassigned_projects(ids.lead_id, ids.client_id, array[extra_project, extra_project]);
    err := 'duplicate ids succeeded';
  exception when others then
    err := sqlerrm;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    24,
    'duplicate_project_ids_rejected',
    err like '%only once%'
      and (select client_user_id from public.projects where id = extra_project) is null
      and not exists (select 1 from public.access_grants where record_id = extra_project::text),
    'Duplicate project IDs were rejected without creating a grant.',
    err
  );

  perform pg_temp.authenticate(ids.admin_id);
  linked := public.link_lead_unassigned_projects(ids.lead_id, ids.client_id, array[extra_project]);
  perform pg_temp.restore_postgres();
  begin
    perform pg_temp.authenticate(ids.admin_id);
    perform public.link_lead_unassigned_projects(ids.lead_id, ids.client_id, array[extra_project]);
    err := 'replay succeeded';
  exception when others then
    err := sqlerrm;
  end;
  perform pg_temp.restore_postgres();
  select count(*) into grant_count
  from public.access_grants
  where record_id = extra_project::text;
  perform pg_temp.record_result(
    25,
    'replayed_link_does_not_duplicate_grant',
    linked = 1 and err like '%already has a client%' and grant_count = 1,
    'A replayed link request did not create another grant.',
    format('linked=%s err=%s grants=%s', linked, err, grant_count)
  );

  begin
    perform pg_temp.authenticate(ids.developer_id);
    perform public.create_project_atomic(
      marker || '-dev-create', ids.lead_id, 1000, null, 'pending', null, null, null, ids.client_id, null
    );
    err := 'developer create succeeded';
  exception when others then
    err := sqlerrm;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(26, 'non_admin_create_rejected', err like '%active admin%', 'A developer cannot create a project through the atomic RPC.', err);

  begin
    perform pg_temp.authenticate(ids.admin_id);
    created := public.create_project_atomic(
      marker || '-inactive-create', ids.lead_id, 1000, null, 'pending', null, null, null, ids.inactive_client_id, null
    );
    err := 'inactive create succeeded';
  exception when others then
    err := sqlerrm;
    created := null;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    27,
    'ineligible_create_rolls_back',
    created is null
      and err like '%active client%'
      and not exists (select 1 from public.projects where name = marker || '-inactive-create'),
    'An ineligible client create rolled back the project insert.',
    err
  );

  begin
    perform pg_temp.authenticate(ids.admin_id);
    insert into public.projects (lead_id, name, budget, status, client_user_id)
    values (ids.lead_id, marker || '-direct-insert', 1000, 'pending', ids.client_id);
    err := 'direct insert succeeded';
  exception when others then
    err := sqlerrm;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    28,
    'direct_client_insert_rejected',
    err not like '%direct insert succeeded%'
      and not exists (select 1 from public.projects where name = marker || '-direct-insert'),
    'Authenticated direct client INSERT was rejected.',
    err
  );

  begin
    perform pg_temp.authenticate(ids.admin_id);
    update public.projects
      set client_user_id = ids.other_client_id
      where id = extra_project;
    err := 'direct update succeeded';
  exception when others then
    err := sqlerrm;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    29,
    'direct_client_update_rejected',
    (select client_user_id from public.projects where id = extra_project) = ids.client_id,
    'Authenticated direct client UPDATE did not change the project client.',
    err
  );
end
$acceptance_gaps$;

select sort, test_id, result, detail
from phase12_results
order by sort;

do $fail_if_needed$
begin
  if exists (select 1 from phase12_results where result <> 'PASS') then
    raise exception 'Phase 12 backend runtime tests failed.';
  end if;
end
$fail_if_needed$;

rollback;
