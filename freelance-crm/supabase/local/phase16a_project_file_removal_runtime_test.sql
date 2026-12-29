-- Phase 16A project file removal policy checks. Ends with ROLLBACK.

begin;

create temporary table phase16a_file_results (
  name text primary key,
  passed boolean not null,
  detail text
);

insert into phase16a_file_results
select
  'delete_policy_present',
  exists (
    select 1
    from pg_policies
    where schemaname = 'storage'
      and tablename = 'objects'
      and policyname = 'project_files_delete'
      and cmd = 'DELETE'
  ),
  'project_files_delete';

insert into phase16a_file_results
select
  'bucket_stays_private',
  exists (
    select 1
    from storage.buckets
    where id = 'project-files'
      and public is false
  ),
  'project-files';

insert into phase16a_file_results
select
  'no_anon_delete_policy',
  not exists (
    select 1
    from pg_policies
    where schemaname = 'storage'
      and tablename = 'objects'
      and policyname = 'project_files_delete'
      and roles::text ilike '%anon%'
  ),
  'authenticated only';

select name, passed, detail from phase16a_file_results order by name;

rollback;
