-- SEC-07 project file storage limits.
-- Run this after supabase/employer_portal_security.sql.
-- The project-files bucket stays private.
-- Storage list results in src/lib/projectFilesApi.js read metadata.size and metadata.mimetype.
-- This file limits those fields and the bucket. It does not add an update or delete policy.
-- It does not change project_files_select, can_read_record(), or project membership.
-- Do not run it against production from this change.

begin;

do $preflight$
declare
  size_type text;
  mime_type text;
  metadata_type text;
  public_type text;
begin
  if to_regclass('storage.buckets') is null or to_regclass('storage.objects') is null then
    raise exception 'storage.buckets or storage.objects was not found.';
  end if;

  if to_regprocedure('public.can_read_record(text, text)') is null
    or to_regprocedure('public.app_role()') is null
    or to_regprocedure('auth.uid()') is null
  then
    raise exception 'can_read_record(text, text), app_role(), or auth.uid() was not found.';
  end if;

  select columns.udt_name
    into size_type
  from information_schema.columns
  where columns.table_schema = 'storage'
    and columns.table_name = 'buckets'
    and columns.column_name = 'file_size_limit';

  select columns.udt_name
    into mime_type
  from information_schema.columns
  where columns.table_schema = 'storage'
    and columns.table_name = 'buckets'
    and columns.column_name = 'allowed_mime_types';

  select columns.udt_name
    into public_type
  from information_schema.columns
  where columns.table_schema = 'storage'
    and columns.table_name = 'buckets'
    and columns.column_name = 'public';

  select columns.udt_name
    into metadata_type
  from information_schema.columns
  where columns.table_schema = 'storage'
    and columns.table_name = 'objects'
    and columns.column_name = 'metadata';

  if size_type is distinct from 'int8'
    or mime_type is distinct from '_text'
    or public_type is distinct from 'bool'
    or metadata_type is distinct from 'jsonb'
  then
    raise exception
      'Storage schema types were file_size_limit %, allowed_mime_types %, public %, metadata %. Expected bigint, text[], boolean, and jsonb.',
      coalesce(size_type, 'missing'),
      coalesce(mime_type, 'missing'),
      coalesce(public_type, 'missing'),
      coalesce(metadata_type, 'missing');
  end if;

  if not exists (select 1 from storage.buckets where id = 'project-files') then
    raise exception 'The project-files bucket was not found. Run supabase/auth_access.sql first.';
  end if;
end
$preflight$;

do $bucket$
begin
  update storage.buckets
  set
    public = false,
    file_size_limit = 26214400,
    allowed_mime_types = array[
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
    ]::text[]
  where id = 'project-files';

  if not found then
    raise exception 'The project-files bucket was not updated.';
  end if;
end
$bucket$;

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
