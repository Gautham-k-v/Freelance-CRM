-- Runtime tests for Phase 14J group membership.
-- Run as postgres on freelance_crm_concurrency_test. Ends with ROLLBACK.

begin;

do $precheck$
begin
  if current_database() is distinct from 'freelance_crm_concurrency_test' then
    raise exception 'Run this script only on freelance_crm_concurrency_test.';
  end if;
  if current_user is distinct from 'postgres' then
    raise exception 'Run this script as postgres.';
  end if;
  if to_regprocedure('public.add_group_members(uuid,uuid[])') is null then
    raise exception 'Group management is not installed.';
  end if;
end
$precheck$;

create temp table phase14j_ids (
  admin_id uuid,
  client_a uuid,
  client_b uuid,
  developer_id uuid,
  lead_id integer,
  project_id integer,
  group_id uuid
);

create temp table phase14j_results (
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
  insert into pg_temp.phase14j_results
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
  ids phase14j_ids%rowtype;
  marker text := 'phase14j-' || substr(replace(gen_random_uuid()::text, '-', ''), 1, 8);
begin
  ids.admin_id := gen_random_uuid();
  ids.client_a := gen_random_uuid();
  ids.client_b := gen_random_uuid();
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
    'synthetic-phase14j-not-a-credential',
    timezone('utc', now()),
    '{"provider":"email","providers":["email"]}'::jsonb,
    '{}'::jsonb,
    timezone('utc', now()),
    timezone('utc', now()),
    '', '', '', ''
  from (
    values
      (ids.admin_id, 'admin'),
      (ids.client_a, 'client-a'),
      (ids.client_b, 'client-b'),
      (ids.developer_id, 'developer')
  ) as person(id, label);

  update public.profiles
  set role = case id
        when ids.admin_id then 'admin'
        when ids.developer_id then 'developer'
        else 'client'
      end,
      status = 'active',
      full_name = 'Phase 14J fixture'
  where id in (ids.admin_id, ids.client_a, ids.client_b, ids.developer_id);

  insert into public.leads (name, email, status)
  values (marker || '-lead', marker || '@example.invalid', 'new')
  returning id into ids.lead_id;

  insert into public.projects (lead_id, name, budget, status, client_user_id, developer_user_id)
  values (ids.lead_id, marker || '-project', 1, 'in_progress', ids.client_a, ids.developer_id)
  returning id into ids.project_id;

  insert into public.project_assignments (project_id, user_id, project_role, responsibility)
  values (ids.project_id, ids.developer_id, 'frontend', 'phase14j fixture');

  insert into phase14j_ids (admin_id, client_a, client_b, developer_id, lead_id, project_id)
  values (ids.admin_id, ids.client_a, ids.client_b, ids.developer_id, ids.lead_id, ids.project_id);
end
$fixtures$;

do $tests$
declare
  ids phase14j_ids%rowtype;
  denied boolean;
  visible integer;
  participant_count integer;
  owner_role text;
begin
  select * into ids from phase14j_ids;

  perform pg_temp.authenticate(ids.client_a);
  ids.group_id := public.create_group_conversation('Phase 14J group', 'fixture', array[ids.developer_id]);
  perform pg_temp.restore_postgres();
  update phase14j_ids set group_id = ids.group_id;
  perform pg_temp.record_result(
    1, 'group_created', ids.group_id is not null,
    'authorized group created',
    'group creation failed'
  );

  denied := false;
  begin
    perform pg_temp.authenticate(ids.developer_id);
    perform public.add_group_members(ids.group_id, array[ids.admin_id]);
  exception
    when others then denied := true;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    2, 'ordinary_member_cannot_add', denied,
    'ordinary member add was denied',
    'ordinary member added another account'
  );

  denied := false;
  begin
    perform pg_temp.authenticate(ids.client_a);
    perform public.add_group_members(ids.group_id, array[ids.client_b]);
  exception
    when others then denied := true;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    3, 'unrelated_member_denied', denied,
    'unrelated member was rejected',
    'unrelated member was added'
  );

  perform pg_temp.authenticate(ids.client_a);
  perform public.add_group_members(ids.group_id, array[ids.admin_id]);
  perform pg_temp.restore_postgres();
  select count(*) into participant_count
  from public.conversation_members
  where conversation_id = ids.group_id and left_at is null;
  perform pg_temp.record_result(
    4, 'owner_added_authorized_member', participant_count = 3,
    'owner added an authorized administrator',
    'authorized add failed'
  );

  perform pg_temp.authenticate(ids.admin_id);
  select count(*) into visible from public.list_conversation_messages(ids.group_id, null, null, 50);
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    5, 'new_member_history_starts_at_join', visible >= 1,
    'new member can see post-join system messages',
    'new member history query failed'
  );

  denied := false;
  begin
    perform pg_temp.authenticate(ids.client_a);
    perform public.leave_group_conversation(ids.group_id);
  exception
    when others then denied := true;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    6, 'owner_leave_requires_transfer', denied,
    'owner leave without transfer was denied',
    'owner left an occupied group'
  );

  perform pg_temp.authenticate(ids.client_a);
  perform public.transfer_group_ownership(ids.group_id, ids.developer_id);
  perform pg_temp.restore_postgres();
  select member_role into owner_role
  from public.conversation_members
  where conversation_id = ids.group_id and user_id = ids.developer_id;
  perform pg_temp.record_result(
    7, 'ownership_transferred', owner_role = 'owner',
    'ownership moved to the selected member',
    'ownership transfer failed'
  );

  perform pg_temp.authenticate(ids.developer_id);
  perform public.remove_group_member(ids.group_id, ids.admin_id);
  perform pg_temp.restore_postgres();
  perform pg_temp.authenticate(ids.admin_id);
  denied := false;
  begin
    perform public.list_conversation_messages(ids.group_id, null, null, 50);
  exception
    when others then denied := true;
  end;
  if not denied then
    select count(*) into visible from public.list_conversation_messages(ids.group_id, null, null, 50);
    denied := visible = 0;
  end if;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    8, 'removed_member_cannot_read', denied,
    'removed member lost future reads',
    'removed member still read the group'
  );

  perform pg_temp.authenticate(null, 'anon');
  denied := false;
  begin
    perform public.leave_group_conversation(ids.group_id);
  exception
    when others then denied := true;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    9, 'anonymous_membership_denied', denied,
    'anonymous membership RPC failed',
    'anonymous membership RPC succeeded'
  );
end
$tests$;

select sort, test_id, result, detail
from phase14j_results
order by sort;

select
  count(*) filter (where result = 'PASS') as passed,
  count(*) as total
from phase14j_results;

rollback;
