-- Phase 14G private message attachments.
-- Apply after messaging_platform_queries.sql as postgres.
-- Do not run on hosted Supabase.
-- Malware scanning is not implemented.

begin;

do $preflight$
begin
  if current_user is distinct from 'postgres' then
    raise exception 'Install message attachments as postgres.';
  end if;
  if to_regclass('public.message_attachments') is null then
    raise exception 'message_attachments is missing.';
  end if;
end
$preflight$;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'message-attachments',
  'message-attachments',
  false,
  10485760,
  array['image/jpeg', 'image/png', 'image/webp', 'image/gif', 'application/pdf']
)
on conflict (id) do update
set public = false,
    file_size_limit = 10485760,
    allowed_mime_types = array['image/jpeg', 'image/png', 'image/webp', 'image/gif', 'application/pdf'];

create or replace function public.prepare_message_attachment(
  p_conversation_id uuid,
  p_display_name text,
  p_byte_size integer,
  p_detected_type text
)
returns public.message_attachments
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  clean_name text := btrim(coalesce(p_display_name, ''));
  saved public.message_attachments%rowtype;
  object_id uuid := gen_random_uuid();
begin
  if not public.consume_messaging_limit('attachment_upload', 10, 60) then
    raise exception 'Too many attachment uploads. Try again shortly.';
  end if;
  if not public.can_write_conversation(p_conversation_id) then
    raise exception 'This conversation is not available.';
  end if;
  clean_name := regexp_replace(clean_name, '[\\/]+', '', 'g');
  if char_length(clean_name) < 1 or char_length(clean_name) > 120 then
    raise exception 'The file name is not valid.';
  end if;
  if p_byte_size is null or p_byte_size < 1 or p_byte_size > 10485760 then
    raise exception 'The file size is not valid.';
  end if;
  if p_detected_type not in ('image/jpeg', 'image/png', 'image/webp', 'image/gif', 'application/pdf') then
    raise exception 'That file type is not allowed.';
  end if;

  insert into public.message_attachments (
    conversation_id, owner_id, object_name, display_name, byte_size, detected_type
  )
  values (
    p_conversation_id,
    auth.uid(),
    p_conversation_id::text || '/' || object_id::text,
    clean_name,
    p_byte_size,
    p_detected_type
  )
  returning * into saved;

  return saved;
end;
$$;

drop policy if exists message_attachments_storage_select on storage.objects;
create policy message_attachments_storage_select on storage.objects
  for select to authenticated
  using (
    bucket_id = 'message-attachments'
    and exists (
      select 1
      from public.message_attachments as attachments
      where attachments.object_name = storage.objects.name
        and attachments.deleted_at is null
        and public.can_access_conversation(attachments.conversation_id)
    )
  );

drop policy if exists message_attachments_storage_insert on storage.objects;
create policy message_attachments_storage_insert on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'message-attachments'
    and exists (
      select 1
      from public.message_attachments as attachments
      where attachments.object_name = storage.objects.name
        and attachments.owner_id = auth.uid()
        and attachments.deleted_at is null
        and public.can_write_conversation(attachments.conversation_id)
    )
  );

alter function public.prepare_message_attachment(uuid, text, integer, text) owner to postgres;
revoke all on function public.prepare_message_attachment(uuid, text, integer, text) from public, anon;
grant execute on function public.prepare_message_attachment(uuid, text, integer, text) to authenticated;

commit;
