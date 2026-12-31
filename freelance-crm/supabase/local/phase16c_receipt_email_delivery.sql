-- Phase 16C: authorize the trusted email worker to read prepared receipt attachments.
-- Apply after supabase/local/phase16c_payment_receipts.sql.
-- Do not run this file on hosted Supabase.

begin;

do $$
begin
  if to_regclass('public.email_outbox_attachments') is null
    or to_regclass('public.payment_receipts') is null then
    raise exception 'Phase 16C receipt email delivery needs Phase 15 attachments and Phase 16C receipts.';
  end if;
end $$;

create or replace function public.get_email_outbox_receipt_attachment(p_outbox_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  attachment_row public.email_outbox_attachments%rowtype;
  template text;
begin
  if auth.role() is distinct from 'service_role' and current_user is distinct from 'postgres' then
    raise exception 'Receipt attachments can be read only by a trusted worker.';
  end if;

  select email_outbox.template_key into template
  from public.email_outbox
  where email_outbox.id = p_outbox_id;
  if template is distinct from 'payment.receipt' then
    return null;
  end if;

  select * into attachment_row
  from public.email_outbox_attachments
  where email_outbox_attachments.outbox_id = p_outbox_id
  order by email_outbox_attachments.created_at
  limit 1;
  if not found then
    return null;
  end if;
  if attachment_row.storage_bucket is distinct from 'payment-receipts'
    or attachment_row.content_type is distinct from 'application/pdf'
    or attachment_row.storage_path !~ '^receipts/[0-9a-f-]{36}/[A-Za-z0-9._-]+\.pdf$'
    or attachment_row.filename !~ '^[A-Za-z0-9._-]+\.pdf$'
    or attachment_row.byte_size is null
    or attachment_row.byte_size < 1
    or attachment_row.byte_size > 5242880 then
    raise exception 'The receipt attachment is not valid.';
  end if;

  return jsonb_build_object(
    'storage_bucket', attachment_row.storage_bucket,
    'storage_path', attachment_row.storage_path,
    'filename', attachment_row.filename,
    'content_type', attachment_row.content_type,
    'byte_size', attachment_row.byte_size
  );
end;
$$;

revoke all on function public.get_email_outbox_receipt_attachment(uuid) from public, anon, authenticated;
grant execute on function public.get_email_outbox_receipt_attachment(uuid) to postgres, service_role;

commit;
