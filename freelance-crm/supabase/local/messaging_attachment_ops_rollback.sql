-- Reverse Phase 14G attachment operations.
-- Apply only on a disposable database as postgres.

begin;

do $preflight$
begin
  if current_user is distinct from 'postgres' then
    raise exception 'Roll back attachment operations as postgres.';
  end if;
  if current_database() is distinct from 'freelance_crm_concurrency_test' then
    raise exception 'Attachment operation rollback is allowed only on freelance_crm_concurrency_test.';
  end if;
end
$preflight$;

drop policy if exists message_attachments_storage_update on storage.objects;
drop policy if exists message_attachments_storage_delete on storage.objects;
drop function if exists public.list_message_attachments(uuid);
drop function if exists public.cancel_message_attachment(uuid);
drop function if exists public.bind_message_attachment(uuid, text, uuid);
drop function if exists public.reject_message_attachment(uuid);
drop function if exists public.mark_message_attachment_verified(uuid);
alter table public.message_attachments drop column if exists verified_at;

commit;
