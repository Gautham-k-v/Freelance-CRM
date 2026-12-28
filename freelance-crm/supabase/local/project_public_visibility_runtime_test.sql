-- Runtime tests for the Phase 13B public visibility contract.
-- Working-local postgres only. The script ends with ROLLBACK.
-- Do not run it against hosted Supabase. Do not print public secrets.

begin;

do $precheck$
begin
  if current_database() is distinct from 'postgres' then
    raise exception 'Run this script only on working-local postgres.';
  end if;
  if current_user is distinct from 'postgres' then
    raise exception 'Run this script as postgres.';
  end if;
  if to_regclass('public.project_public_profiles') is null
    or to_regprocedure('public.admin_save_project_public_profile(integer,text,text,boolean,boolean,timestamptz)') is null
    or to_regprocedure('public.admin_set_project_public_sharing(integer,boolean,boolean)') is null
  then
    raise exception 'Public visibility objects are not installed.';
  end if;
end
$precheck$;

create temp table phase13b1_ids (
  admin_id uuid,
  pending_admin_id uuid,
  inactive_admin_id uuid,
  rejected_admin_id uuid,
  client_id uuid,
  developer_id uuid,
  employer_id uuid,
  lead_id integer,
  project_id integer,
  other_project_id integer,
  milestone_id uuid,
  other_milestone_id uuid,
  update_id uuid,
  other_update_id uuid
);

create temp table phase13b1_results (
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
  insert into pg_temp.phase13b1_results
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
  ids phase13b1_ids%rowtype;
  marker text := 'phase13b1-' || substr(replace(gen_random_uuid()::text, '-', ''), 1, 8);
begin
  ids.admin_id := gen_random_uuid();
  ids.pending_admin_id := gen_random_uuid();
  ids.inactive_admin_id := gen_random_uuid();
  ids.rejected_admin_id := gen_random_uuid();
  ids.client_id := gen_random_uuid();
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
    'synthetic-phase13b1-not-a-credential',
    timezone('utc', now()),
    '{"provider":"email","providers":["email"]}'::jsonb,
    '{}'::jsonb,
    timezone('utc', now()),
    timezone('utc', now()),
    '', '', '', ''
  from (
    values
      (ids.admin_id, 'admin'),
      (ids.pending_admin_id, 'pending-admin'),
      (ids.inactive_admin_id, 'inactive-admin'),
      (ids.rejected_admin_id, 'rejected-admin'),
      (ids.client_id, 'client'),
      (ids.developer_id, 'developer'),
      (ids.employer_id, 'employer')
  ) as person(id, label);

  insert into public.profiles (id, email, full_name, role, status)
  select
    users.id,
    users.email,
    'Phase 13B1 ' || users.email,
    case users.id
      when ids.admin_id then 'admin'
      when ids.pending_admin_id then 'admin'
      when ids.inactive_admin_id then 'admin'
      when ids.rejected_admin_id then 'admin'
      when ids.developer_id then 'developer'
      when ids.employer_id then 'employer'
      else 'client'
    end,
    case users.id
      when ids.pending_admin_id then 'pending_approval'
      when ids.inactive_admin_id then 'inactive'
      when ids.rejected_admin_id then 'rejected'
      else 'active'
    end
  from auth.users as users
  where users.id in (
    ids.admin_id, ids.pending_admin_id, ids.inactive_admin_id, ids.rejected_admin_id,
    ids.client_id, ids.developer_id, ids.employer_id
  )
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

  insert into public.projects (lead_id, name, budget, status)
  values (ids.lead_id, marker || '-other', 1000, 'pending')
  returning id into ids.other_project_id;

  insert into public.project_milestones (project_ref, project_id, title, detail, status, position)
  values (ids.project_id::text, ids.project_id, 'Internal milestone', 'secret detail', 'pending', 1)
  returning id into ids.milestone_id;

  insert into public.project_milestones (project_ref, project_id, title, detail, status, position)
  values (ids.other_project_id::text, ids.other_project_id, 'Other milestone', 'other detail', 'pending', 1)
  returning id into ids.other_milestone_id;

  insert into public.project_updates (project_ref, project_id, author_id, body)
  values (ids.project_id::text, ids.project_id, ids.admin_id, 'Internal update body')
  returning id into ids.update_id;

  insert into public.project_updates (project_ref, project_id, author_id, body)
  values (ids.other_project_id::text, ids.other_project_id, ids.admin_id, 'Other update body')
  returning id into ids.other_update_id;

  insert into phase13b1_ids values (ids.*);
end
$fixtures$;

do $tests$
declare
  ids phase13b1_ids%rowtype;
  failed boolean;
  profile_count integer;
  sharing_enabled boolean;
  public_title text;
  internal_name text;
  internal_detail text;
  internal_body text;
  is_public boolean;
  stored_public_title text;
begin
  select * into ids from phase13b1_ids;

  select count(*) into profile_count
  from public.project_public_profiles
  where project_id in (1, 2, ids.project_id, ids.other_project_id);
  perform pg_temp.record_result(
    1,
    'existing_projects_remain_private',
    profile_count = 0
      and not exists (select 1 from public.project_milestones as milestones where milestones.id = ids.milestone_id and milestones.is_public)
      and not exists (select 1 from public.project_updates as updates where updates.id = ids.update_id and updates.is_public),
    'New fixtures and original projects have no public sharing.',
    'A project, milestone, or update became public automatically.'
  );

  perform pg_temp.authenticate(ids.admin_id);
  failed := false;
  begin
    perform public.admin_set_project_public_sharing(ids.project_id, true);
  exception when others then
    failed := true;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    2,
    'sharing_requires_public_title',
    failed,
    'Sharing stayed disabled without a public title.',
    'Sharing was enabled without a public title.'
  );

  perform pg_temp.authenticate(ids.admin_id);
  failed := false;
  begin
    perform public.admin_save_project_public_profile(ids.project_id, '   ', 'pending', false, false);
  exception when others then
    failed := true;
  end;
  perform pg_temp.restore_postgres();
  -- blank title is stored as draft null; invalid status must fail
  perform pg_temp.authenticate(ids.admin_id);
  failed := false;
  begin
    perform public.admin_save_project_public_profile(ids.project_id, 'Public Alpha', 'pending', false, false);
  exception when others then
    failed := true;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    3,
    'invalid_public_status_rejected',
    failed,
    'Internal status text was rejected as a public status.',
    'An uncontrolled public status was accepted.'
  );

  perform pg_temp.authenticate(ids.admin_id);
  perform public.admin_save_project_public_profile(ids.project_id, 'Public Alpha', 'in_progress', false, false);
  perform public.admin_set_project_public_sharing(ids.project_id, true);
  perform pg_temp.restore_postgres();

  select profiles.sharing_enabled, profiles.public_title
    into sharing_enabled, public_title
  from public.project_public_profiles as profiles
  where profiles.project_id = ids.project_id;
  select name into internal_name from public.projects where id = ids.project_id;
  perform pg_temp.record_result(
    4,
    'admin_can_enable_sharing_without_changing_internal_name',
    sharing_enabled and public_title = 'Public Alpha' and internal_name like '%-internal-name',
    'Sharing used a separate public title.',
    'Sharing changed internal project data or failed.'
  );

  perform pg_temp.authenticate(ids.admin_id);
  perform public.admin_publish_project_milestone(ids.project_id, ids.milestone_id, 'Approved milestone');
  perform public.admin_publish_project_update(ids.project_id, ids.update_id, 'Approved update');
  perform pg_temp.restore_postgres();

  select milestones.detail, milestones.is_public, milestones.public_title
    into internal_detail, is_public, stored_public_title
  from public.project_milestones as milestones
  where milestones.id = ids.milestone_id;
  select body into internal_body from public.project_updates where id = ids.update_id;
  perform pg_temp.record_result(
    5,
    'publishing_preserves_internal_content',
    is_public and stored_public_title = 'Approved milestone'
      and internal_detail = 'secret detail'
      and internal_body = 'Internal update body',
    'Public text was stored separately from internal content.',
    'Publishing changed internal milestone or update content.'
  );

  perform pg_temp.authenticate(ids.admin_id);
  failed := false;
  begin
    perform public.admin_publish_project_milestone(ids.project_id, ids.other_milestone_id, 'Nope');
  exception when others then
    failed := true;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    6,
    'unrelated_milestone_rejected',
    failed,
    'A milestone from another project was rejected.',
    'An unrelated milestone was published.'
  );

  perform pg_temp.authenticate(ids.client_id);
  failed := false;
  begin
    perform public.admin_save_project_public_profile(ids.project_id, 'Hacked', 'completed', true, true);
  exception when others then
    failed := true;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(7, 'client_management_denied', failed, 'Client denied.', 'Client managed sharing.');

  perform pg_temp.authenticate(ids.developer_id);
  failed := false;
  begin
    perform public.admin_publish_project_milestone(ids.project_id, ids.milestone_id, 'Dev public');
  exception when others then
    failed := true;
  end;
  begin
    update public.project_milestones set is_public = true, public_title = 'Dev public' where id = ids.milestone_id;
    failed := false;
  exception when others then
    null;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(8, 'developer_public_mutation_denied', failed, 'Developer denied.', 'Developer changed public fields.');

  perform pg_temp.authenticate(ids.employer_id);
  failed := false;
  begin
    perform public.admin_set_project_public_sharing(ids.project_id, false);
  exception when others then
    failed := true;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(9, 'employer_management_denied', failed, 'Employer denied.', 'Employer managed sharing.');

  perform pg_temp.authenticate(ids.pending_admin_id);
  failed := false;
  begin
    perform public.admin_read_project_public_profile(ids.project_id);
  exception when others then
    failed := true;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(10, 'pending_admin_denied', failed, 'Pending admin denied.', 'Pending admin read sharing.');

  perform pg_temp.authenticate(ids.inactive_admin_id);
  failed := false;
  begin
    perform public.admin_read_project_public_profile(ids.project_id);
  exception when others then
    failed := true;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(11, 'inactive_admin_denied', failed, 'Inactive admin denied.', 'Inactive admin read sharing.');

  perform pg_temp.authenticate(ids.rejected_admin_id);
  failed := false;
  begin
    perform public.admin_read_project_public_profile(ids.project_id);
  exception when others then
    failed := true;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(12, 'rejected_admin_denied', failed, 'Rejected admin denied.', 'Rejected admin read sharing.');

  perform pg_temp.authenticate(null, 'anon');
  failed := false;
  begin
    perform public.admin_read_project_public_profile(ids.project_id);
  exception when others then
    failed := true;
  end;
  begin
    perform 1 from public.project_public_profiles;
    failed := false;
  exception when others then
    null;
  end;
  begin
    perform 1 from public.projects;
    failed := false;
  exception when others then
    null;
  end;
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(13, 'anonymous_management_and_reads_denied', failed, 'Anonymous denied.', 'Anonymous accessed sharing or projects.');

  perform pg_temp.authenticate(ids.admin_id);
  perform public.admin_unpublish_project_milestone(ids.project_id, ids.milestone_id);
  perform public.admin_unpublish_project_update(ids.project_id, ids.update_id);
  perform pg_temp.restore_postgres();
  perform pg_temp.record_result(
    14,
    'unpublish_hides_public_rows',
    not exists (select 1 from public.project_milestones as milestones where milestones.id = ids.milestone_id and milestones.is_public)
      and not exists (select 1 from public.project_updates as updates where updates.id = ids.update_id and updates.is_public),
    'Unpublished rows are private again.',
    'Unpublish left a public row.'
  );
end
$tests$;

select sort, test_id, result, detail
from pg_temp.phase13b1_results
order by sort;

rollback;
