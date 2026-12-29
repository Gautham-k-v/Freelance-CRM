-- Runtime tests for the Phase 14P-B meeting schema and authorization.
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
  if to_regclass('public.meetings') is null
    or to_regprocedure('public.start_direct_call(uuid,text)') is null
    or to_regprocedure('public.start_conversation_meeting(uuid,text,boolean)') is null
  then
    raise exception 'Meeting platform objects are not installed.';
  end if;
end
$precheck$;

create temp table phase14p_ids (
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
  group_id uuid,
  call_id uuid,
  meeting_id uuid
);

create temp table phase14p_results (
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
  insert into pg_temp.phase14p_results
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
  ids phase14p_ids%rowtype;
  marker text := 'phase14p-' || substr(replace(gen_random_uuid()::text, '-', ''), 1, 8);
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
    'synthetic-phase14p-not-a-credential',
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
      full_name = 'Phase 14P fixture'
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

  insert into phase14p_ids (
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
  ids phase14p_ids%rowtype;
  v_direct_id uuid;
  v_group_id uuid;
  call_row public.call_sessions%rowtype;
  meeting_row public.meetings%rowtype;
  participant_row public.meeting_participants%rowtype;
  session_row public.meeting_connection_sessions%rowtype;
  visible integer;
  denied boolean;
  project_conversation uuid;
begin
  select * into ids from phase14p_ids;

  perform pg_temp.authenticate(ids.client_a);
  v_direct_id := public.open_direct_conversation(ids.developer_id);
  perform pg_temp.restore_postgres();
  update phase14p_ids set direct_id = v_direct_id;

  perform pg_temp.authenticate(ids.admin_id);
  v_group_id := public.create_group_conversation('Phase 14P group', 'fixture', array[ids.client_a, ids.developer_id]);
  perform pg_temp.restore_postgres();
  update phase14p_ids set group_id = v_group_id;

  select conversations.id into project_conversation
  from public.conversations
  where conversations.kind = 'project' and conversations.project_id = ids.project_id;

  perform pg_temp.authenticate(ids.pending_id);
  denied := false;
  begin
    perform public.start_direct_call(v_direct_id, 'audio');
  exception when others then
    denied := true;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(1, 'pending_denied', denied, 'Pending accounts cannot start calls.', 'Pending account started a call.');

  perform pg_temp.authenticate(null, 'anon');
  denied := false;
  begin
    perform public.start_direct_call(v_direct_id, 'audio');
  exception when others then
    denied := true;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(2, 'anon_denied', denied, 'Anonymous callers cannot start calls.', 'Anonymous caller started a call.');

  perform pg_temp.authenticate(ids.client_b);
  denied := false;
  begin
    perform public.start_direct_call(v_direct_id, 'video');
  exception when others then
    denied := true;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(3, 'unrelated_direct_denied', denied, 'Unrelated clients cannot start a private direct call.', 'Unrelated client started a private call.');

  perform pg_temp.authenticate(ids.client_a);
  call_row := public.start_direct_call(v_direct_id, 'video');
  perform pg_temp.restore_postgres();
  update phase14p_ids set call_id = call_row.id, meeting_id = call_row.meeting_id;
  perform pg_temp.record_result(4, 'direct_call_created', call_row.status = 'ringing', 'Authorized direct call entered ringing.', 'Direct call did not enter ringing.');

  perform pg_temp.authenticate(ids.admin_id);
  select count(*) into visible from public.call_sessions where id = call_row.id;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(5, 'admin_private_call_hidden', visible = 0, 'Administrators do not automatically see private direct calls.', 'Administrator saw a private direct call.');

  perform pg_temp.authenticate(ids.developer_id);
  call_row := public.accept_direct_call(call_row.id, 'device-one');
  session_row := public.issue_meeting_connection_session(call_row.meeting_id);
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(6, 'callee_accept_and_session', call_row.status = 'accepted' and session_row.status = 'issued', 'Callee accepted and received a connection session.', 'Callee could not accept or obtain a session.');

  perform pg_temp.authenticate(ids.client_a);
  call_row := public.end_direct_call(call_row.id);
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(7, 'call_ended_server_duration', call_row.status = 'ended' and call_row.duration_seconds is not null, 'Call duration was recorded from server timestamps.', 'Call end did not record server duration.');

  perform pg_temp.authenticate(ids.developer_id);
  meeting_row := public.start_conversation_meeting(project_conversation, 'video', true);
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(8, 'project_meeting_started', meeting_row.status = 'waiting' and meeting_row.capacity = 8, 'Assigned developer started a project meeting.', 'Project meeting did not start.');

  perform pg_temp.authenticate(ids.client_b);
  denied := false;
  begin
    perform public.join_meeting(meeting_row.id);
  exception when others then
    denied := true;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(9, 'unrelated_project_join_denied', denied, 'Unrelated clients cannot join a project meeting.', 'Unrelated client joined a project meeting.');

  perform pg_temp.authenticate(ids.client_a);
  participant_row := public.join_meeting(meeting_row.id);
  denied := false;
  begin
    perform public.issue_meeting_connection_session(meeting_row.id);
  exception when others then
    denied := true;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    10,
    'waiting_room_blocks_token',
    participant_row.admission_state = 'waiting' and denied,
    'Waiting participants cannot obtain a connection session.',
    'Waiting participant received media admission or a session.'
  );

  perform pg_temp.authenticate(ids.developer_id);
  participant_row := public.admit_meeting_participant(meeting_row.id, ids.client_a);
  perform pg_temp.restore_postgres();
  perform pg_temp.authenticate(ids.client_a);
  session_row := public.issue_meeting_connection_session(meeting_row.id);
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(11, 'host_admit_then_session', participant_row.admission_state = 'admitted' and session_row.livekit_identity like 'mcs_%', 'Host admission unlocked a connection session.', 'Admission did not unlock a connection session.');

  perform pg_temp.authenticate(ids.client_a);
  denied := false;
  begin
    perform public.end_meeting_for_everyone(meeting_row.id);
  exception when others then
    denied := true;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(12, 'participant_cannot_end', denied, 'Ordinary participants cannot end a meeting for everyone.', 'Ordinary participant ended the meeting.');

  perform pg_temp.authenticate(ids.client_a);
  meeting_row := public.schedule_meeting(
    project_conversation,
    'Phase 14P review',
    'Fixture agenda',
    timezone('utc', now()) + interval '2 hours',
    timezone('utc', now()) + interval '3 hours',
    'Asia/Kolkata',
    true,
    array[ids.developer_id]
  );
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(13, 'scheduled_meeting_created', meeting_row.status = 'scheduled', 'Authorized client scheduled a project meeting.', 'Scheduled meeting was not created.');

  perform pg_temp.authenticate(ids.employer_id);
  denied := false;
  begin
    perform public.start_conversation_meeting(
      (select id from public.conversations where kind = 'project' and project_id = ids.other_project_id),
      'audio',
      false
    );
  exception when others then
    denied := true;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(14, 'employer_unrelated_denied', denied, 'Employers cannot start meetings on unrelated projects.', 'Employer started a meeting on an unrelated project.');
end
$tests$;

select sort, test_id, result, detail
from phase14p_results
order by sort;

rollback;
