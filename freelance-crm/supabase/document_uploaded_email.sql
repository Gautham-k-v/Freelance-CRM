-- Client notice after a project file is stored.
-- Run this file once in the Supabase SQL Editor after supabase/email_outbox.sql.
-- It adds public.project_files_notify_uploaded and one insert trigger on storage.objects.
-- It does not change storage policies, project policies, the email outbox, or the email worker.
-- It does not grant execute on public.create_notification.
-- It does not insert sample rows.

begin;

do $$
begin
  if to_regclass('storage.objects') is null
    or to_regclass('public.projects') is null
    or to_regclass('public.profiles') is null
    or to_regclass('public.notifications') is null
    or to_regclass('auth.users') is null
  then
    raise exception 'Document upload email needs storage objects, projects, profiles, notifications, and auth users.';
  end if;

  if to_regprocedure('public.create_notification(uuid,uuid,text,integer,text,text,text,text,text,text)') is null
    or to_regprocedure('public.enqueue_notification_email(uuid)') is null
  then
    raise exception 'create_notification or enqueue_notification_email was not found. Run supabase/email_outbox.sql first.';
  end if;

  if not exists (
    select 1
    from pg_attribute
    where attrelid = 'storage.objects'::regclass
      and attname = 'id'
      and attnum > 0
      and not attisdropped
  ) or not exists (
    select 1
    from pg_attribute
    where attrelid = 'storage.objects'::regclass
      and attname = 'bucket_id'
      and attnum > 0
      and not attisdropped
  ) or not exists (
    select 1
    from pg_attribute
    where attrelid = 'storage.objects'::regclass
      and attname = 'name'
      and attnum > 0
      and not attisdropped
  ) or not exists (
    select 1
    from pg_attribute
    where attrelid = 'storage.objects'::regclass
      and attname = 'created_at'
      and attnum > 0
      and not attisdropped
  ) then
    raise exception 'A storage object id, bucket, name, or upload time column was not found. Document upload email was not created.';
  end if;

  if not exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'projects'
      and column_name = 'client_user_id'
      and udt_name = 'uuid'
  ) or not exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'projects'
      and column_name = 'name'
      and udt_name in ('text', 'varchar')
  ) or not exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'profiles'
      and column_name = 'role'
      and udt_name = 'text'
  ) or not exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'profiles'
      and column_name = 'status'
      and udt_name = 'text'
  ) then
    raise exception 'A project client, project name, profile role, or profile status column was not found. Document upload email was not created.';
  end if;
end $$;

-- Files are stored in the private project-files bucket. A successful upload inserts one storage.objects row.
-- The path is project id, uploader id, then file name. Delete and update do not call this function.
create or replace function public.project_files_notify_uploaded()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  project_text text;
  uploader_text text;
  file_text text;
  project_key integer;
  object_text text;
  client_id uuid;
  actor_id uuid;
  project_label text;
  uploader_label text;
  file_label text;
  uploaded_on text;
  link_path text;
  notice_body text;
begin
  if tg_op is distinct from 'INSERT' then
    return null;
  end if;

  if new.bucket_id is distinct from 'project-files' or new.name is null then
    return null;
  end if;

  project_text := split_part(new.name, '/', 1);
  uploader_text := split_part(new.name, '/', 2);
  file_text := split_part(new.name, '/', 3);

  if split_part(new.name, '/', 4) <> ''
    or project_text !~ '^[0-9]{1,10}$'
    or project_text::numeric > 2147483647
    or uploader_text !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    or file_text = ''
    or file_text = '.emptyFolderPlaceholder'
  then
    return null;
  end if;

  project_key := project_text::integer;
  object_text := new.id::text;
  if object_text !~ '^[A-Za-z0-9_-]{1,80}$' then
    return null;
  end if;

  select
    projects.client_user_id,
    nullif(btrim(regexp_replace(coalesce(projects.name, ''), '[[:cntrl:]]', ' ', 'g')), '')
    into client_id, project_label
  from public.projects
  where projects.id = project_key;

  if client_id is null then
    return null;
  end if;

  if not exists (
    select 1
    from public.profiles
    where profiles.id = client_id
      and profiles.role = 'client'
      and profiles.status = 'active'
  ) then
    return null;
  end if;

  if exists (
    select 1
    from auth.users
    where users.id = uploader_text::uuid
  ) then
    actor_id := uploader_text::uuid;
  end if;

  select nullif(btrim(regexp_replace(coalesce(profiles.full_name, ''), '[[:cntrl:]]', ' ', 'g')), '')
    into uploader_label
  from public.profiles
  where profiles.id = actor_id;

  file_label := regexp_replace(file_text, '^[0-9]{10,}-', '');
  file_label := nullif(btrim(regexp_replace(file_label, '[[:cntrl:]]', ' ', 'g')), '');
  file_label := left(coalesce(file_label, 'Untitled file'), 300);
  uploader_label := left(coalesce(uploader_label, 'Not available'), 160);
  project_label := left(coalesce(project_label, 'Not specified'), 160);
  uploaded_on := to_char(coalesce(new.created_at, timezone('utc', now())) at time zone 'utc', 'YYYY-MM-DD HH24:MI') || ' UTC';
  link_path := '/portal/documents?project=' || project_key::text;
  notice_body := left(
    'A document was uploaded to your project.'
      || E'\n\n'
      || 'Document: ' || file_label || E'\n'
      || 'Project: ' || project_label || E'\n'
      || 'Uploaded by: ' || uploader_label || E'\n'
      || 'Uploaded: ' || uploaded_on
      || E'\n\nOpen the documents: ' || link_path,
    2000
  );

  begin
    perform public.create_notification(
      client_id,
      actor_id,
      'document.uploaded',
      project_key,
      'objects',
      object_text,
      'Document uploaded',
      notice_body,
      link_path,
      'document_uploaded:' || object_text || ':' || client_id::text
    );
  exception
    when others then
      raise warning 'The project file was stored, and its notification was not created. SQLSTATE %', sqlstate;
  end;

  return null;
exception
  when others then
    raise warning 'The project file was stored, and its notification was not created. SQLSTATE %', sqlstate;
    return null;
end;
$$;

revoke all on function public.project_files_notify_uploaded() from public, anon, authenticated, service_role;

drop trigger if exists project_files_notify_uploaded on storage.objects;
create trigger project_files_notify_uploaded
  after insert on storage.objects
  for each row
  when (new.bucket_id = 'project-files')
  execute function public.project_files_notify_uploaded();

commit;
