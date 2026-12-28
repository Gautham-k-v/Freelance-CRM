-- Phase 14G attachment bind, list, cancel, and verification state.
-- Apply after messaging_attachments.sql as postgres.
-- Malware scanning is not implemented.
-- Do not run this file on hosted Supabase.

begin;

do $preflight$
begin
  if current_user is distinct from 'postgres' then
    raise exception 'Install attachment operations as postgres.';
  end if;
  if to_regprocedure('public.prepare_message_attachment(uuid,text,integer,text)') is null then
    raise exception 'Attachment preparation is missing.';
  end if;
end
$preflight$;

alter table public.message_attachments
  add column if not exists verified_at timestamptz;

create or replace function public.mark_message_attachment_verified(p_attachment_id uuid)
returns public.message_attachments
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  saved public.message_attachments%rowtype;
begin
  if session_user is distinct from 'postgres' and coalesce(auth.role(), '') is distinct from 'service_role' then
    raise exception 'Attachment verification is not available.';
  end if;

  update public.message_attachments
  set verified_at = timezone('utc', now())
  where id = p_attachment_id
    and deleted_at is null
    and verified_at is null
  returning * into saved;

  if saved.id is null then
    raise exception 'The attachment could not be verified.';
  end if;
  return saved;
end;
$$;

create or replace function public.reject_message_attachment(p_attachment_id uuid)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
begin
  if session_user is distinct from 'postgres' and coalesce(auth.role(), '') is distinct from 'service_role' then
    raise exception 'Attachment verification is not available.';
  end if;

  update public.message_attachments
  set deleted_at = timezone('utc', now())
  where id = p_attachment_id
    and deleted_at is null;
end;
$$;

create or replace function public.bind_message_attachment(
  p_attachment_id uuid,
  p_source text,
  p_message_id uuid
)
returns public.message_attachments
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  saved public.message_attachments%rowtype;
  attachment public.message_attachments%rowtype;
begin
  select * into attachment
  from public.message_attachments
  where id = p_attachment_id
    and owner_id = auth.uid()
    and deleted_at is null
    and verified_at is not null
    and project_message_id is null
    and conversation_message_id is null;

  if attachment.id is null or not public.can_write_conversation(attachment.conversation_id) then
    raise exception 'The attachment is not available.';
  end if;

  if p_source = 'project' then
    if not exists (
      select 1
      from public.project_messages as messages
      where messages.id = p_message_id
        and messages.conversation_id = attachment.conversation_id
        and messages.author_id = auth.uid()
        and messages.deleted_at is null
    ) then
      raise exception 'The attachment message is not available.';
    end if;

    update public.message_attachments
    set project_message_id = p_message_id
    where id = p_attachment_id
    returning * into saved;
    return saved;
  end if;

  if not exists (
    select 1
    from public.conversation_messages as messages
    where messages.id = p_message_id
      and messages.conversation_id = attachment.conversation_id
      and messages.author_id = auth.uid()
      and messages.deleted_at is null
      and messages.message_kind = 'user'
  ) then
    raise exception 'The attachment message is not available.';
  end if;

  update public.message_attachments
  set conversation_message_id = p_message_id
  where id = p_attachment_id
  returning * into saved;
  return saved;
end;
$$;

create or replace function public.cancel_message_attachment(p_attachment_id uuid)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
begin
  update public.message_attachments
  set deleted_at = timezone('utc', now())
  where id = p_attachment_id
    and owner_id = auth.uid()
    and deleted_at is null
    and project_message_id is null
    and conversation_message_id is null;

  if not found then
    raise exception 'The attachment could not be cancelled.';
  end if;
end;
$$;

create or replace function public.list_message_attachments(p_conversation_id uuid)
returns table (
  id uuid,
  project_message_id uuid,
  conversation_message_id uuid,
  display_name text,
  byte_size integer,
  detected_type text,
  object_name text,
  created_at timestamptz
)
language plpgsql
stable
security definer
set search_path = pg_catalog, public, pg_temp
as $$
begin
  if not public.can_access_conversation(p_conversation_id) then
    raise exception 'This conversation is not available.';
  end if;

  return query
  select
    attachments.id,
    attachments.project_message_id,
    attachments.conversation_message_id,
    attachments.display_name,
    attachments.byte_size,
    attachments.detected_type,
    attachments.object_name,
    attachments.created_at
  from public.message_attachments as attachments
  where attachments.conversation_id = p_conversation_id
    and attachments.deleted_at is null
    and attachments.verified_at is not null
    and (
      attachments.project_message_id is not null
      or attachments.conversation_message_id is not null
    )
    and (
      attachments.project_message_id is null
      or exists (
        select 1
        from public.project_messages as messages
        where messages.id = attachments.project_message_id
          and messages.deleted_at is null
      )
    )
    and (
      attachments.conversation_message_id is null
      or exists (
        select 1
        from public.conversation_messages as messages
        where messages.id = attachments.conversation_message_id
          and messages.deleted_at is null
          and messages.created_at >= public.messaging_history_visible_from(p_conversation_id)
      )
    );
end;
$$;

drop policy if exists message_attachments_storage_update on storage.objects;
create policy message_attachments_storage_update on storage.objects
  for update to authenticated
  using (false)
  with check (false);

drop policy if exists message_attachments_storage_delete on storage.objects;
create policy message_attachments_storage_delete on storage.objects
  for delete to authenticated
  using (
    bucket_id = 'message-attachments'
    and exists (
      select 1
      from public.message_attachments as attachments
      where attachments.object_name = storage.objects.name
        and attachments.owner_id = auth.uid()
        and attachments.project_message_id is null
        and attachments.conversation_message_id is null
    )
  );

alter function public.mark_message_attachment_verified(uuid) owner to postgres;
alter function public.reject_message_attachment(uuid) owner to postgres;
alter function public.bind_message_attachment(uuid, text, uuid) owner to postgres;
alter function public.cancel_message_attachment(uuid) owner to postgres;
alter function public.list_message_attachments(uuid) owner to postgres;

revoke all on function public.mark_message_attachment_verified(uuid) from public, anon, authenticated;
revoke all on function public.reject_message_attachment(uuid) from public, anon, authenticated;
revoke all on function public.bind_message_attachment(uuid, text, uuid) from public, anon;
revoke all on function public.cancel_message_attachment(uuid) from public, anon;
revoke all on function public.list_message_attachments(uuid) from public, anon;

grant execute on function public.mark_message_attachment_verified(uuid) to service_role;
grant execute on function public.reject_message_attachment(uuid) to service_role;
grant execute on function public.bind_message_attachment(uuid, text, uuid) to authenticated;
grant execute on function public.cancel_message_attachment(uuid) to authenticated;
grant execute on function public.list_message_attachments(uuid) to authenticated;

commit;
