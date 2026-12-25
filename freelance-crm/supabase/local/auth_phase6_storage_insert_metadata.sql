-- Authentication Phase 6: accept the Storage API size field used at insert time.
-- Run on working-local postgres and freelance_crm_concurrency_test only.
-- Do not run this file on hosted Supabase.
--
-- The project-files insert policy required metadata.size. The local Storage API
-- writes metadata.contentLength and metadata.mimetype when the application
-- uploads a file. Authorization checks stay the same. Size and MIME validation
-- stay required.

begin;

do $preflight$
begin
  if current_database() not in ('postgres', 'freelance_crm_concurrency_test') then
    raise exception 'Run this file only on working-local postgres or freelance_crm_concurrency_test. Current database is %.', current_database();
  end if;
  if to_regclass('storage.objects') is null then
    raise exception 'storage.objects was not found.';
  end if;
end
$preflight$;

drop policy if exists project_files_insert on storage.objects;
create policy project_files_insert on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'project-files'
    and public.app_role() is distinct from 'employer'
    and public.can_read_record('projects', split_part(name, '/', 1))
    and split_part(name, '/', 2) = auth.uid()::text
    and coalesce(
      nullif(btrim(metadata->>'size'), ''),
      nullif(btrim(metadata->>'contentLength'), ''),
      ''
    ) ~ '^[0-9]{1,8}$'
    and (
      coalesce(
        nullif(btrim(metadata->>'size'), ''),
        nullif(btrim(metadata->>'contentLength'), '')
      )
    )::bigint <= 26214400
    and lower(btrim(coalesce(metadata->>'mimetype', ''))) in (
      'application/pdf',
      'image/jpeg',
      'image/png',
      'image/webp',
      'image/gif',
      'application/msword',
      'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
      'application/vnd.ms-excel',
      'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      'application/vnd.ms-powerpoint',
      'application/vnd.openxmlformats-officedocument.presentationml.presentation',
      'application/zip',
      'application/x-zip-compressed'
    )
  );

commit;
