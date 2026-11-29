-- Employer portal verification queries.
-- This file is a comment. Running it in the Supabase SQL Editor does not execute anything.
-- Copy one block at a time into a new query, replace the placeholder ids, and end with ROLLBACK.
-- Do not commit a transaction that changes a grant or an assignment.
-- Direct table checks must use SET LOCAL ROLE authenticated. The SQL editor otherwise bypasses row level security.
-- The read functions are SECURITY DEFINER. They still use auth.uid() from the settings below.

/*
-- 1. Function signatures, security mode, search_path, and execute grants.
select
  routine_name,
  data_type,
  security_type,
  routine_definition is not null as has_body
from information_schema.routines
where routine_schema = 'public'
  and routine_name in (
    'employer_can_read_project',
    'employer_company_profile',
    'employer_project_list',
    'employer_project_detail',
    'employer_project_milestones',
    'employer_project_tasks',
    'employer_project_developer_names'
  )
order by routine_name;

select
  proname,
  prosecdef as security_definer,
  proconfig
from pg_proc
join pg_namespace on pg_namespace.oid = pg_proc.pronamespace
where nspname = 'public'
  and proname like 'employer_%'
order by proname;

select routine_name, grantee, privilege_type
from information_schema.routine_privileges
where routine_schema = 'public'
  and routine_name like 'employer_%'
order by routine_name, grantee;

-- Helper execution denial: authenticated must not appear for employer_can_read_project.

-- 2. Row level security and policies.
select namespace.nspname, relation.relname, relation.relrowsecurity
from pg_class relation
join pg_namespace namespace on namespace.oid = relation.relnamespace
where (namespace.nspname = 'public' and relation.relname in (
        'projects', 'project_milestones', 'project_updates', 'tasks',
        'task_updates', 'project_messages', 'project_message_reads', 'employers'
      ))
   or (namespace.nspname = 'storage' and relation.relname = 'objects')
order by namespace.nspname, relation.relname;

select schemaname, tablename, policyname, cmd, roles, qual
from pg_policies
where (schemaname = 'public' and tablename in (
        'projects', 'project_milestones', 'project_updates', 'tasks',
        'task_updates', 'project_messages', 'project_message_reads', 'employers'
      ))
   or (schemaname = 'storage' and tablename = 'objects')
order by schemaname, tablename, policyname;

-- 3. Repeat this transaction for each person:
--    active employer assigned to the project
--    active employer not assigned to the project
--    inactive employer
--    client
--    developer
--    admin
-- Assigned active employer: company and assigned project return rows.
-- Detail, milestones, tasks, and names for another project return zero rows.
-- Every other person: all employer functions return zero rows.
-- Client, developer, and admin direct project selects still return their own existing rows.

begin;

select set_config('request.jwt.claim.sub', '<user-uuid>', true);
select set_config('request.jwt.claim.role', 'authenticated', true);
select set_config(
  'request.jwt.claims',
  json_build_object('sub', '<user-uuid>', 'role', 'authenticated')::text,
  true
);

select * from public.employer_company_profile();
select * from public.employer_project_list();
select * from public.employer_project_detail(<assigned-project-id>);
select * from public.employer_project_detail(<other-project-id>);
select * from public.employer_project_milestones(<assigned-project-id>);
select * from public.employer_project_tasks(<assigned-project-id>);
select * from public.employer_project_developer_names(<assigned-project-id>);

set local role authenticated;

select id, name, status, progress
from public.projects
where id in (<assigned-project-id>, <other-project-id>);

select id, title
from public.tasks
where project_id = <assigned-project-id>;

select description, assignee_user_id
from public.tasks
where project_id = <assigned-project-id>;

select note from public.task_updates where project_ref = <assigned-project-id>::text;
select detail from public.project_milestones where project_ref = <assigned-project-id>::text;
select body from public.project_messages where project_ref = <assigned-project-id>::text;
select notes from public.employers where user_id = auth.uid();

select name
from storage.objects
where bucket_id = 'project-files'
  and split_part(name, '/', 1) = <assigned-project-id>::text;

-- Existing grant and assignment rows. A count above zero with zero project rows is the expected employer result.
select count(*) as project_grants
from public.access_grants
where user_id = auth.uid()
  and resource = 'projects';

select count(*) as own_assignments
from public.project_assignments
where user_id = auth.uid();

rollback;
*/
