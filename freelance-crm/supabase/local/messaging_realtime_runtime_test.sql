-- Runtime tests for Phase 14C realtime authorization helpers.
-- Run as postgres on freelance_crm_concurrency_test. Ends with ROLLBACK.

begin;

do $precheck$
begin
  if current_database() is distinct from 'freelance_crm_concurrency_test' then
    raise exception 'Run this script only on freelance_crm_concurrency_test.';
  end if;
  if to_regprocedure('public.authorize_messaging_realtime(uuid)') is null then
    raise exception 'Messaging realtime is not installed.';
  end if;
end
$precheck$;

create temp table phase14c_ids (
  client_a uuid,
  client_b uuid,
  lead_id integer,
  project_id integer,
  conversation_id uuid
);
create temp table phase14c_results (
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
  perform set_config('request.jwt.claim.role', coalesce(jwt_role, ''), true);
  execute 'set local role authenticated';
end;
$function$;

create or replace function pg_temp.restore_postgres()
returns void language plpgsql as $function$
begin
  execute 'reset role';
  perform set_config('request.jwt.claims', '{}', true);
end;
$function$;

create or replace function pg_temp.record_result(
  result_sort integer, result_name text, passed boolean, pass_detail text, fail_detail text
)
returns void language plpgsql as $function$
begin
  insert into pg_temp.phase14c_results
  values (result_sort, result_name, case when passed then 'PASS' else 'FAIL' end, case when passed then pass_detail else fail_detail end);
end;
$function$;

do $fixtures$
declare
  ids phase14c_ids%rowtype;
  marker text := 'phase14c-' || substr(replace(gen_random_uuid()::text, '-', ''), 1, 8);
begin
  ids.client_a := gen_random_uuid();
  ids.client_b := gen_random_uuid();
  insert into auth.users (
    instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
    raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
    confirmation_token, email_change, email_change_token_new, recovery_token
  )
  select '00000000-0000-0000-0000-000000000000'::uuid, person.id, 'authenticated', 'authenticated',
    marker || '-' || person.label || '@example.invalid', 'synthetic-phase14c-not-a-credential',
    timezone('utc', now()), '{"provider":"email","providers":["email"]}'::jsonb, '{}'::jsonb,
    timezone('utc', now()), timezone('utc', now()), '', '', '', ''
  from (values (ids.client_a, 'client-a'), (ids.client_b, 'client-b')) as person(id, label);

  update public.profiles set role = 'client', status = 'active', full_name = 'Phase 14C fixture'
  where id in (ids.client_a, ids.client_b);

  insert into public.leads (name, email, status) values (marker || '-lead', marker || '@example.invalid', 'new')
  returning id into ids.lead_id;
  insert into public.projects (lead_id, name, budget, status, client_user_id)
  values (ids.lead_id, marker || '-project', 1, 'in_progress', ids.client_a)
  returning id into ids.project_id;
  select id into ids.conversation_id from public.conversations where kind = 'project' and project_id = ids.project_id;
  insert into phase14c_ids values (ids.client_a, ids.client_b, ids.lead_id, ids.project_id, ids.conversation_id);
end
$fixtures$;

do $tests$
declare
  ids phase14c_ids%rowtype;
  allowed boolean;
  denied boolean;
  reply_denied boolean := false;
  first_id uuid;
begin
  select * into ids from phase14c_ids;

  perform pg_temp.authenticate(ids.client_a);
  allowed := public.authorize_messaging_realtime(ids.conversation_id);
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(1, 'member_realtime_allowed', allowed, 'authorized member allowed', 'authorized member denied');

  perform pg_temp.authenticate(ids.client_b);
  allowed := public.authorize_messaging_realtime(ids.conversation_id);
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(2, 'unrelated_realtime_denied', allowed is not true, 'unrelated member denied', 'unrelated member allowed');

  perform pg_temp.authenticate(null, 'anon');
  denied := false;
  begin
    perform public.authorize_messaging_realtime(ids.conversation_id);
  exception when others then denied := true;
  end;
  if not denied then
    allowed := public.authorize_messaging_realtime(ids.conversation_id);
    denied := allowed is not true;
  end if;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(3, 'anonymous_realtime_denied', denied, 'anonymous realtime denied', 'anonymous realtime allowed');

  perform pg_temp.authenticate(ids.client_a);
  first_id := (public.send_project_message(ids.project_id, 'first', null, 'nonce14c01')).id;
  begin
    perform public.send_project_message(ids.project_id, 'reply', gen_random_uuid(), 'nonce14c02');
  exception when others then reply_denied := true;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(4, 'foreign_reply_denied', reply_denied and first_id is not null, 'foreign reply denied', 'foreign reply accepted');

  perform pg_temp.authenticate(ids.client_a);
  allowed := public.authorize_messaging_typing(ids.conversation_id);
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(5, 'typing_authorized', allowed, 'typing authorization succeeded', 'typing authorization failed');
end
$tests$;

select sort, test_id, result, detail from phase14c_results order by sort;
select count(*) filter (where result = 'PASS') as passed, count(*) as total from phase14c_results;
rollback;
