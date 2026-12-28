-- Reverse Phase 14G attachment bucket and preparation.
-- Apply only on a disposable database as postgres.
-- Attachment metadata rows are removed later by the schema rollback.

begin;

do $preflight$
begin
  if current_user is distinct from 'postgres' then
    raise exception 'Roll back message attachments as postgres.';
  end if;
  if current_database() is distinct from 'freelance_crm_concurrency_test' then
    raise exception 'Attachment rollback is allowed only on freelance_crm_concurrency_test.';
  end if;
end
$preflight$;

drop policy if exists message_attachments_storage_update on storage.objects;
drop policy if exists message_attachments_storage_delete on storage.objects;
drop policy if exists message_attachments_storage_insert on storage.objects;
drop policy if exists message_attachments_storage_select on storage.objects;
drop function if exists public.prepare_message_attachment(uuid, text, integer, text);
-- Leave the private bucket in place. Direct storage table deletes are blocked.
-- Remove leftover objects through the Storage API before any later bucket removal.

commit;
