-- Phase 15A project notification runtime checks.
-- Run as postgres on freelance_crm_concurrency_test. Ends with ROLLBACK.

begin;

do $precheck$
begin
  if current_database() is distinct from 'freelance_crm_concurrency_test' then
    raise exception 'Run this script only on freelance_crm_concurrency_test.';
  end if;
  if to_regprocedure('public.projects_notify_assignment()') is null then
    raise exception 'Phase 15A project notification triggers are missing.';
  end if;
end
$precheck$;

do $test$
declare
  v_client uuid;
  v_developer uuid;
  v_employer uuid;
  v_other_client uuid;
  v_project integer;
  v_assignment uuid;
  v_created integer;
  v_assigned integer;
  v_removed integer;
  v_duplicate integer;
  v_reassigned integer;
begin
  select clients.user_id into v_client
  from public.clients
  join public.profiles on profiles.id = clients.user_id
  where profiles.status = 'active' and profiles.role = 'client'
  limit 1;
  select employees.user_id into v_developer
  from public.employees
  join public.profiles on profiles.id = employees.user_id
  where profiles.status = 'active' and profiles.role = 'developer'
  limit 1;
  select employers.user_id into v_employer
  from public.employers
  join public.profiles on profiles.id = employers.user_id
  where profiles.status = 'active' and profiles.role = 'employer'
  limit 1;
  select id into v_other_client from public.profiles where role = 'client' and status = 'active' and id is distinct from v_client limit 1;

  insert into public.projects (name, lead_id, budget, status, client_user_id, employer_user_id)
  values ('Phase 15A fixture project', 2, 0, 'pending', v_client, v_employer)
  returning id into v_project;

  select count(*) into v_created
  from public.notifications
  where recipient_user_id = v_client
    and event_type = 'project.created'
    and notifications.project_id = v_project
    and source_id = v_project::text;
  if v_created <> 1 then
    raise exception 'Project creation did not notify the assigned client.';
  end if;

  select count(*) into v_assigned
  from public.notifications
  where recipient_user_id = v_employer
    and event_type = 'project.employer_assigned'
    and notifications.project_id = v_project
    and source_id = v_project::text;
  if v_assigned <> 1 then
    raise exception 'Employer assignment notification was not created.';
  end if;

  insert into public.project_assignments (project_id, user_id)
  values (v_project, v_developer)
  returning id into v_assignment;

  select count(*) into v_assigned
  from public.notifications
  where recipient_user_id = v_developer
    and event_type = 'project.developer_assigned'
    and source_id = v_assignment::text;
  if v_assigned <> 1 then
    raise exception 'Developer assignment notification was not created.';
  end if;

  insert into public.project_assignments (project_id, user_id)
  values (v_project, v_developer)
  on conflict (project_id, user_id) do nothing;
  select count(*) into v_duplicate
  from public.notifications
  where recipient_user_id = v_developer
    and event_type = 'project.developer_assigned'
    and notifications.project_id = v_project;
  if v_duplicate <> 1 then
    raise exception 'Developer assignment created a duplicate notification.';
  end if;

  if v_other_client is not null and exists (
    select 1 from public.notifications
    where recipient_user_id = v_other_client
      and source_id = v_project::text
  ) then
    raise exception 'An unrelated client received a project notification.';
  end if;

  delete from public.project_assignments where id = v_assignment;
  select count(*) into v_removed
  from public.notifications
  where recipient_user_id = v_developer
    and event_type = 'project.developer_removed'
    and source_id = v_assignment::text
    and link_path = '/work/notifications'
    and notifications.project_id is null;
  if v_removed <> 1 then
    raise exception 'Developer removal notification was not privacy-safe.';
  end if;

  update public.projects set client_user_id = null where id = v_project;
  select count(*) into v_removed
  from public.notifications
  where recipient_user_id = v_client
    and event_type = 'project.client_removed'
    and link_path = '/portal/notifications'
    and body not like '%Phase 15A fixture project%';
  if v_removed < 1 then
    raise exception 'Client removal notification exposed project details or was missing.';
  end if;

  if v_other_client is not null then
    update public.projects set client_user_id = v_other_client where id = v_project;
    update public.projects set created_at = timezone('utc', now()) - interval '10 minutes' where id = v_project;
    update public.projects set client_user_id = v_client where id = v_project;
    select count(*) into v_reassigned
    from public.notifications
    where recipient_user_id = v_client
      and event_type = 'project.reassigned'
      and notifications.project_id = v_project;
    if v_reassigned <> 1 then
      raise exception 'Project reassignment did not notify the new client.';
    end if;
  end if;

  update public.projects set name = 'Phase 15A fixture project renamed' where id = v_project;
  select count(*) into v_duplicate
  from public.notifications
  where notifications.project_id = v_project
    and event_type like 'project.%';
  -- rename must not create additional assignment notifications
  if exists (
    select 1 from public.notifications
    where source_id = v_project::text
      and event_type = 'project.created'
      and recipient_user_id = v_client
    having count(*) > 1
  ) then
    raise exception 'A minor project edit created a duplicate creation notification.';
  end if;

  raise notice 'phase 15A project notification checks passed';
end
$test$;

rollback;
