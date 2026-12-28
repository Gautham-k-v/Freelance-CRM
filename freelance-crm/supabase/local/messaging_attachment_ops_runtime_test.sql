-- Runtime tests for Phase 14G attachment operations.
-- Run as postgres on freelance_crm_concurrency_test. Ends with ROLLBACK.

begin;

do $precheck$
begin
  if current_database() is distinct from 'freelance_crm_concurrency_test' then
    raise exception 'Run this script only on freelance_crm_concurrency_test.';
  end if;
  if to_regprocedure('public.bind_message_attachment(uuid,text,uuid)') is null then
    raise exception 'Attachment operations are not installed.';
  end if;
end
$precheck$;

create temp table phase14g_ids (
  admin_id uuid,
  client_a uuid,
  client_b uuid,
  lead_id integer,
  project_id integer,
  other_project_id integer,
  conversation_id uuid,
  other_conversation_id uuid,
  attachment_id uuid,
  message_id uuid
);

create temp table phase14g_results (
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
  perform set_config('request.jwt.claims', json_build_object('sub', actor::text, 'role', jwt_role)::text, true);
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
  result_sort integer, result_name text, passed boolean, pass_detail text, fail_detail text
)
returns void
language plpgsql
as $function$
begin
  insert into pg_temp.phase14g_results
  values (result_sort, result_name, case when passed then 'PASS' else 'FAIL' end, case when passed then pass_detail else fail_detail end);
end;
$function$;

do $fixtures$
declare
  ids phase14g_ids%rowtype;
  marker text := 'phase14g-' || substr(replace(gen_random_uuid()::text, '-', ''), 1, 8);
begin
  ids.admin_id := gen_random_uuid();
  ids.client_a := gen_random_uuid();
  ids.client_b := gen_random_uuid();

  insert into auth.users (
    instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
    raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
    confirmation_token, email_change, email_change_token_new, recovery_token
  )
  select
    '00000000-0000-0000-0000-000000000000'::uuid, person.id, 'authenticated', 'authenticated',
    marker || '-' || person.label || '@example.invalid', 'synthetic-phase14g-not-a-credential',
    timezone('utc', now()), '{"provider":"email","providers":["email"]}'::jsonb, '{}'::jsonb,
    timezone('utc', now()), timezone('utc', now()), '', '', '', ''
  from (values (ids.admin_id, 'admin'), (ids.client_a, 'client-a'), (ids.client_b, 'client-b')) as person(id, label);

  update public.profiles
  set role = case when id = ids.admin_id then 'admin' else 'client' end,
      status = 'active',
      full_name = 'Phase 14G fixture'
  where id in (ids.admin_id, ids.client_a, ids.client_b);

  insert into public.leads (name, email, status) values (marker || '-lead', marker || '@example.invalid', 'new')
  returning id into ids.lead_id;
  insert into public.projects (lead_id, name, budget, status, client_user_id)
  values (ids.lead_id, marker || '-project', 1, 'in_progress', ids.client_a)
  returning id into ids.project_id;

  insert into public.leads (name, email, status) values (marker || '-lead-b', marker || '-b@example.invalid', 'new')
  returning id into ids.lead_id;
  insert into public.projects (lead_id, name, budget, status, client_user_id)
  values (ids.lead_id, marker || '-other', 1, 'in_progress', ids.client_b)
  returning id into ids.other_project_id;

  select id into ids.conversation_id from public.conversations where kind = 'project' and project_id = ids.project_id;
  select id into ids.other_conversation_id from public.conversations where kind = 'project' and project_id = ids.other_project_id;

  insert into phase14g_ids (
    admin_id, client_a, client_b, lead_id, project_id, other_project_id, conversation_id, other_conversation_id
  ) values (
    ids.admin_id, ids.client_a, ids.client_b, ids.lead_id, ids.project_id, ids.other_project_id,
    ids.conversation_id, ids.other_conversation_id
  );
end
$fixtures$;

do $tests$
declare
  ids phase14g_ids%rowtype;
  prepared public.message_attachments%rowtype;
  denied boolean;
  listed integer;
begin
  select * into ids from phase14g_ids;

  perform pg_temp.authenticate(ids.client_a);
  prepared := public.prepare_message_attachment(ids.conversation_id, 'notes.pdf', 1200, 'application/pdf');
  perform pg_temp.restore_postgres();
  update phase14g_ids set attachment_id = prepared.id;
  perform pg_temp.record_result(1, 'prepare_authorized', prepared.id is not null, 'authorized prepare succeeded', 'prepare failed');

  denied := false;
  begin
    perform pg_temp.authenticate(ids.client_a);
    perform public.prepare_message_attachment(ids.other_conversation_id, 'notes.pdf', 1200, 'application/pdf');
  exception when others then denied := true;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(2, 'cross_conversation_prepare_denied', denied, 'cross-conversation prepare denied', 'cross-conversation prepare succeeded');

  denied := false;
  begin
    perform pg_temp.authenticate(ids.client_a);
    perform public.prepare_message_attachment(ids.conversation_id, 'page.html', 1200, 'text/html');
  exception when others then denied := true;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(3, 'disallowed_type_denied', denied, 'HTML type denied', 'HTML type accepted');

  denied := false;
  begin
    perform pg_temp.authenticate(ids.client_a);
    perform public.prepare_message_attachment(ids.conversation_id, 'huge.pdf', 10485761, 'application/pdf');
  exception when others then denied := true;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(4, 'oversized_denied', denied, 'oversized file denied', 'oversized file accepted');

  insert into public.project_messages (project_ref, project_id, author_id, body, conversation_id)
  values (ids.project_id::text, ids.project_id, ids.client_a, 'attachment host', ids.conversation_id)
  returning id into ids.message_id;
  update phase14g_ids set message_id = ids.message_id;

  denied := false;
  begin
    perform pg_temp.authenticate(ids.client_a);
    perform public.bind_message_attachment(prepared.id, 'project', ids.message_id);
  exception when others then denied := true;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(5, 'unverified_bind_denied', denied, 'unverified bind denied', 'unverified bind succeeded');

  perform public.mark_message_attachment_verified(prepared.id);
  perform pg_temp.authenticate(ids.client_a);
  perform public.bind_message_attachment(prepared.id, 'project', ids.message_id);
  select count(*) into listed from public.list_message_attachments(ids.conversation_id);
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(6, 'verified_bind_listed', listed = 1, 'verified attachment listed', 'verified attachment missing');

  perform pg_temp.authenticate(ids.client_b);
  denied := false;
  begin
    perform public.list_message_attachments(ids.conversation_id);
  exception when others then denied := true;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(7, 'unrelated_list_denied', denied, 'unrelated list denied', 'unrelated list succeeded');

  perform pg_temp.authenticate(null, 'anon');
  denied := false;
  begin
    perform public.prepare_message_attachment(ids.conversation_id, 'notes.pdf', 1200, 'application/pdf');
  exception when others then denied := true;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(8, 'anonymous_prepare_denied', denied, 'anonymous prepare denied', 'anonymous prepare succeeded');
end
$tests$;

select sort, test_id, result, detail from phase14g_results order by sort;
select count(*) filter (where result = 'PASS') as passed, count(*) as total from phase14g_results;
rollback;
