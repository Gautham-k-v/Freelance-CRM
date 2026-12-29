-- Phase 16A: authorized removal of private project files.
-- Apply on working-local and the disposable comparator database only.
-- Do not run this file on hosted Supabase.
-- The project-files bucket stays private. Employers remain excluded.

begin;

do $$
begin
  if to_regclass('storage.objects') is null
    or to_regprocedure('public.can_read_record(text, text)') is null
    or to_regprocedure('public.app_role()') is null
    or to_regprocedure('public.is_admin()') is null
  then
    raise exception 'Phase 16A file removal needs storage.objects and the existing project access helpers.';
  end if;
end $$;

drop policy if exists project_files_delete on storage.objects;
create policy project_files_delete on storage.objects
  for delete to authenticated
  using (
    bucket_id = 'project-files'
    and public.app_role() is distinct from 'employer'
    and public.can_read_record('projects', split_part(name, '/', 1))
    and split_part(name, '/', 3) <> ''
    and (
      public.is_admin()
      or split_part(name, '/', 2) = auth.uid()::text
    )
  );

commit;
