-- Runtime tests for the Phase 14B messaging schema and authorization.
-- Run as postgres on freelance_crm_concurrency_test. The script ends with ROLLBACK.
-- Do not run it against working-local or hosted Supabase.

begin;

do $precheck$
begin
  if current_database() is distinct from 'freelance_crm_concurrency_test' then
    raise exception 'Run this script only on freelance_crm_concurrency_test.';
  end if;
  if current_user is distinct from 'postgres' then
    raise exception 'Run this script as postgres.';
  end if;
  if to_regclass('public.conversations') is null
    or to_regprocedure('public.open_direct_conversation(uuid)') is null
    or to_regprocedure('public.send_conversation_message(uuid,text,uuid,text)') is null
  then
    raise exception 'Messaging platform objects are not installed.';
  end if;
end
$precheck$;

create temp table phase14b_ids (
  admin_id uuid,
  pending_id uuid,
  client_a uuid,
  client_b uuid,
  developer_id uuid,
  employer_id uuid,
  lead_id integer,
  project_id integer,
  other_project_id integer,
  direct_id uuid,
  group_id uuid
);

create temp table phase14b_results (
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
  insert into pg_temp.phase14b_results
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
  ids phase14b_ids%rowtype;
  marker text := 'phase14b-' || substr(replace(gen_random_uuid()::text, '-', ''), 1, 8);
begin
  ids.admin_id := gen_random_uuid();
  ids.pending_id := gen_random_uuid();
  ids.client_a := gen_random_uuid();
  ids.client_b := gen_random_uuid();
  ids.developer_id := gen_random_uuid();
  ids.employer_id := gen_random_uuid();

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
    'synthetic-phase14b-not-a-credential',
    timezone('utc', now()),
    '{"provider":"email","providers":["email"]}'::jsonb,
    '{}'::jsonb,
    timezone('utc', now()),
    timezone('utc', now()),
    '', '', '', ''
  from (
    values
      (ids.admin_id, 'admin'),
      (ids.pending_id, 'pending'),
      (ids.client_a, 'client-a'),
      (ids.client_b, 'client-b'),
      (ids.developer_id, 'developer'),
      (ids.employer_id, 'employer')
  ) as person(id, label);

  update public.profiles
  set role = case id
        when ids.admin_id then 'admin'
        when ids.pending_id then 'client'
        when ids.developer_id then 'developer'
        when ids.employer_id then 'employer'
        else 'client'
      end,
      status = case when id = ids.pending_id then 'pending_approval' else 'active' end,
      full_name = 'Phase 14B fixture'
  where id in (
    ids.admin_id, ids.pending_id, ids.client_a, ids.client_b, ids.developer_id, ids.employer_id
  );

  insert into public.leads (name, email, status)
  values (marker || '-lead', marker || '@example.invalid', 'new')
  returning id into ids.lead_id;

  insert into public.projects (lead_id, name, budget, status, client_user_id, developer_user_id, employer_user_id)
  values (ids.lead_id, marker || '-project', 1, 'in_progress', ids.client_a, ids.developer_id, ids.employer_id)
  returning id into ids.project_id;

  insert into public.leads (name, email, status)
  values (marker || '-lead-b', marker || '-b@example.invalid', 'new')
  returning id into ids.lead_id;

  insert into public.projects (lead_id, name, budget, status, client_user_id)
  values (ids.lead_id, marker || '-other', 1, 'in_progress', ids.client_b)
  returning id into ids.other_project_id;

  insert into public.project_assignments (project_id, user_id, project_role, responsibility)
  values (ids.project_id, ids.developer_id, 'frontend', 'phase14b fixture');

  insert into phase14b_ids (
    admin_id, pending_id, client_a, client_b, developer_id, employer_id,
    lead_id, project_id, other_project_id
  ) values (
    ids.admin_id, ids.pending_id, ids.client_a, ids.client_b, ids.developer_id, ids.employer_id,
    ids.lead_id, ids.project_id, ids.other_project_id
  );
end
$fixtures$;

do $tests$
declare
  ids phase14b_ids%rowtype;
  conversation_count integer;
  visible_count integer;
  first_id uuid;
  second_id uuid;
  sent public.conversation_messages%rowtype;
  denied boolean;
begin
  select * into ids from phase14b_ids;

  select count(*) into conversation_count
  from public.conversations
  where kind = 'project' and project_id in (ids.project_id, ids.other_project_id);
  perform pg_temp.record_result(
    1, 'project_conversations_created', conversation_count = 2,
    'both fixture projects received a conversation',
    'project conversation count was ' || conversation_count
  );

  perform pg_temp.authenticate(ids.admin_id);
  ids.direct_id := public.open_direct_conversation(ids.client_a);
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    2, 'admin_opens_direct_conversation', ids.direct_id is not null,
    'admin opened a direct conversation',
    'admin could not open a direct conversation'
  );

  perform pg_temp.authenticate(ids.admin_id);
  second_id := public.open_direct_conversation(ids.client_a);
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    3, 'direct_conversation_reused', second_id = ids.direct_id,
    'the same pair reused one conversation',
    'direct conversation was duplicated'
  );

  denied := false;
  begin
    perform pg_temp.authenticate(ids.client_a);
    perform public.open_direct_conversation(ids.client_b);
  exception
    when others then denied := true;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    4, 'unrelated_clients_cannot_dm', denied,
    'unrelated clients were denied',
    'unrelated clients opened a direct conversation'
  );

  denied := false;
  begin
    perform pg_temp.authenticate(ids.pending_id);
    perform public.open_direct_conversation(ids.admin_id);
  exception
    when others then denied := true;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    5, 'pending_account_denied', denied,
    'pending account was denied',
    'pending account opened a conversation'
  );

  perform pg_temp.authenticate(ids.client_a);
  select count(*) into visible_count
  from public.conversations
  where kind = 'project' and project_id = ids.other_project_id;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    6, 'unrelated_project_conversation_hidden', visible_count = 0,
    'client A cannot see client B project conversation',
    'client A saw an unrelated project conversation'
  );

  perform pg_temp.authenticate(ids.employer_id);
  select count(*) into visible_count
  from public.conversations
  where kind = 'project' and project_id = ids.project_id;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    7, 'employer_sees_owned_project_conversation', visible_count = 1,
    'employer can read the owned project conversation',
    'employer could not read the owned project conversation'
  );

  denied := false;
  begin
    perform pg_temp.authenticate(ids.client_a);
    insert into public.conversation_messages (conversation_id, author_id, body)
    values (ids.direct_id, ids.client_a, 'direct insert');
  exception
    when others then denied := true;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    8, 'direct_message_insert_denied', denied,
    'direct REST insert into conversation_messages failed',
    'direct REST insert succeeded'
  );

  perform pg_temp.authenticate(ids.admin_id);
  sent := public.send_conversation_message(ids.direct_id, 'Phase 14B admin note', null, 'nonce14b01');
  first_id := sent.id;
  sent := public.send_conversation_message(ids.direct_id, 'Phase 14B admin note', null, 'nonce14b01');
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    9, 'idempotent_direct_send', first_id = sent.id,
    'retry reused the original message',
    'retry created a second message'
  );

  perform pg_temp.authenticate(ids.client_a);
  ids.group_id := public.create_group_conversation('Phase 14B group', 'fixture', array[ids.developer_id]);
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    10, 'shared_project_group_created', ids.group_id is not null,
    'client created a group with the assigned developer',
    'authorized group creation failed'
  );

  denied := false;
  begin
    perform pg_temp.authenticate(ids.client_a);
    perform public.create_group_conversation('Bad group', null, array[ids.client_b]);
  exception
    when others then denied := true;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    11, 'unrelated_group_member_denied', denied,
    'unrelated group member was rejected',
    'unrelated group member was accepted'
  );

  perform pg_temp.authenticate(null, 'anon');
  denied := false;
  begin
    perform public.open_direct_conversation(ids.admin_id);
  exception
    when others then denied := true;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    12, 'anonymous_rpc_denied', denied,
    'anonymous conversation RPC failed',
    'anonymous conversation RPC succeeded'
  );

  update phase14b_ids set direct_id = ids.direct_id, group_id = ids.group_id;
end
$tests$;

select sort, test_id, result, detail
from phase14b_results
order by sort;

select
  count(*) filter (where result = 'PASS') as passed,
  count(*) as total
from phase14b_results;

rollback;
