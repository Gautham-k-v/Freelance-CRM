-- Runtime tests for Phase 14 inbox, pagination, unread, search, and edits.
-- Run as postgres on freelance_crm_concurrency_test. Ends with ROLLBACK.

begin;

do $precheck$
begin
  if current_database() is distinct from 'freelance_crm_concurrency_test' then
    raise exception 'Run this script only on freelance_crm_concurrency_test.';
  end if;
  if to_regprocedure('public.list_messaging_inbox()') is null then
    raise exception 'Messaging query functions are not installed.';
  end if;
end
$precheck$;

create temp table phase14q_ids (
  admin_id uuid,
  client_id uuid,
  stranger_id uuid,
  lead_id integer,
  project_id integer,
  conversation_id uuid,
  first_message uuid,
  last_message uuid
);

create temp table phase14q_results (
  sort integer primary key,
  test_id text not null,
  result text not null,
  detail text not null
);

create or replace function pg_temp.authenticate(actor uuid)
returns void
language plpgsql
as $function$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', actor::text, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', actor::text, true);
  perform set_config('request.jwt.claim.role', 'authenticated', true);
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

do $fixtures$
declare
  ids phase14q_ids%rowtype;
  marker text := 'phase14q-' || substr(replace(gen_random_uuid()::text, '-', ''), 1, 8);
  n integer;
  message_id uuid;
begin
  ids.admin_id := gen_random_uuid();
  ids.client_id := gen_random_uuid();
  ids.stranger_id := gen_random_uuid();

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
    'synthetic-phase14q-not-a-credential',
    timezone('utc', now()),
    '{"provider":"email","providers":["email"]}'::jsonb,
    '{}'::jsonb,
    timezone('utc', now()),
    timezone('utc', now()),
    '', '', '', ''
  from (values (ids.admin_id, 'admin'), (ids.client_id, 'client'), (ids.stranger_id, 'stranger')) as person(id, label);

  update public.profiles
  set role = case id when ids.admin_id then 'admin' else 'client' end,
      status = 'active',
      full_name = 'Phase 14Q fixture'
  where id in (ids.admin_id, ids.client_id, ids.stranger_id);

  insert into public.leads (name, email, status)
  values (marker || '-lead', marker || '@example.invalid', 'new')
  returning id into ids.lead_id;

  insert into public.projects (lead_id, name, budget, status, client_user_id)
  values (ids.lead_id, marker || '-project', 1, 'in_progress', ids.client_id)
  returning id into ids.project_id;

  select conversations.id into ids.conversation_id
  from public.conversations
  where kind = 'project' and project_id = ids.project_id;

  for n in 1..55 loop
    insert into public.project_messages (project_ref, project_id, author_id, body, client_nonce, conversation_id, created_at)
    values (
      ids.project_id::text,
      ids.project_id,
      ids.admin_id,
      'Phase 14Q message ' || n,
      'nonce14q' || lpad(n::text, 2, '0'),
      ids.conversation_id,
      timezone('utc', now()) + (n || ' milliseconds')::interval
    )
    returning id into message_id;
    if n = 1 then
      ids.first_message := message_id;
    end if;
    ids.last_message := message_id;
  end loop;

  insert into phase14q_ids values (ids.*);
end
$fixtures$;

do $tests$
declare
  ids phase14q_ids%rowtype;
  page_count integer;
  older_count integer;
  unread integer;
  inbox_unread integer;
  found_search integer;
  hidden_search integer;
  edited text;
begin
  select * into ids from phase14q_ids;

  perform pg_temp.authenticate(ids.client_id);
  select count(*) into page_count
  from public.list_conversation_messages(ids.conversation_id, null, null, 50);
  perform pg_temp.restore_postgres();
  insert into phase14q_results values (
    1, 'bounded_first_page',
    case when page_count = 50 then 'PASS' else 'FAIL' end,
    'first page count ' || page_count
  );

  perform pg_temp.authenticate(ids.client_id);
  select count(*) into older_count
  from public.list_conversation_messages(
    ids.conversation_id,
    (select created_at from public.project_messages where id = ids.last_message),
    ids.last_message,
    50
  );
  perform pg_temp.restore_postgres();
  insert into phase14q_results values (
    2, 'older_page_available',
    case when older_count > 0 then 'PASS' else 'FAIL' end,
    'older page count ' || older_count
  );

  perform pg_temp.authenticate(ids.client_id);
  select unread_count into inbox_unread
  from public.list_messaging_inbox()
  where conversation_id = ids.conversation_id;
  unread := public.messaging_unread_total();
  perform pg_temp.restore_postgres();
  insert into phase14q_results values (
    3, 'unread_excludes_nothing_own',
    case when inbox_unread = 55 and unread >= 55 then 'PASS' else 'FAIL' end,
    'client unread ' || coalesce(inbox_unread, -1)
  );

  perform pg_temp.authenticate(ids.admin_id);
  select unread_count into inbox_unread
  from public.list_messaging_inbox()
  where conversation_id = ids.conversation_id;
  perform pg_temp.restore_postgres();
  insert into phase14q_results values (
    4, 'own_messages_not_unread',
    case when coalesce(inbox_unread, 0) = 0 then 'PASS' else 'FAIL' end,
    'admin unread ' || coalesce(inbox_unread, -1)
  );

  perform pg_temp.authenticate(ids.client_id);
  perform public.mark_conversation_read(ids.conversation_id);
  select unread_count into inbox_unread
  from public.list_messaging_inbox()
  where conversation_id = ids.conversation_id;
  perform pg_temp.restore_postgres();
  insert into phase14q_results values (
    5, 'mark_read_clears_unread',
    case when coalesce(inbox_unread, -1) = 0 then 'PASS' else 'FAIL' end,
    'client unread after read ' || coalesce(inbox_unread, -1)
  );

  perform pg_temp.authenticate(ids.client_id);
  select count(*) into found_search
  from public.search_messaging('Phase 14Q message 55', 'project', false);
  perform pg_temp.restore_postgres();
  insert into phase14q_results values (
    6, 'authorized_search_hits',
    case when found_search > 0 then 'PASS' else 'FAIL' end,
    'authorized hits ' || found_search
  );

  perform pg_temp.authenticate(ids.stranger_id);
  select count(*) into hidden_search
  from public.search_messaging('Phase 14Q message 55', 'project', false);
  perform pg_temp.restore_postgres();
  insert into phase14q_results values (
    7, 'unauthorized_search_hidden',
    case when hidden_search = 0 then 'PASS' else 'FAIL' end,
    'stranger hits ' || hidden_search
  );

  perform pg_temp.authenticate(ids.admin_id);
  perform public.edit_own_message('project', ids.last_message, 'Phase 14Q edited');
  perform pg_temp.restore_postgres();
  select body into edited from public.project_messages where id = ids.last_message;
  insert into phase14q_results values (
    8, 'author_can_edit',
    case when edited = 'Phase 14Q edited' then 'PASS' else 'FAIL' end,
    'edited body stored'
  );

  perform pg_temp.authenticate(ids.admin_id);
  perform public.delete_own_message('project', ids.last_message);
  perform pg_temp.restore_postgres();
  insert into phase14q_results values (
    9, 'author_can_delete',
    case when exists (
      select 1 from public.project_messages
      where id = ids.last_message and deleted_at is not null and body = ''
    ) then 'PASS' else 'FAIL' end,
    'deleted placeholder stored'
  );
end
$tests$;

select sort, test_id, result, detail from phase14q_results order by sort;
select count(*) filter (where result = 'PASS') as passed, count(*) as total from phase14q_results;

rollback;
