-- Phase 15A receipt-preparation checks.
-- Run as postgres on freelance_crm_concurrency_test. Ends with ROLLBACK.

begin;

do $precheck$
begin
  if current_database() is distinct from 'freelance_crm_concurrency_test' then
    raise exception 'Run this script only on freelance_crm_concurrency_test.';
  end if;
  if to_regprocedure('public.prepare_receipt_email_attachment_sized(uuid,text,text,text,integer)') is null then
    raise exception 'Phase 15A receipt preparation is missing.';
  end if;
end
$precheck$;

do $test$
declare
  v_client uuid;
  v_other uuid;
  v_notice uuid;
  v_created boolean;
  v_attachment uuid;
  v_hash text := repeat('ab', 32);
begin
  select clients.user_id into v_client
  from public.clients
  join public.profiles on profiles.id = clients.user_id
  where profiles.status = 'active'
  limit 1;
  select id into v_other from public.profiles where id is distinct from v_client limit 1;

  v_created := public.create_notification(
    v_client, null, 'payment.receipt', null, 'payments', 'phase15areceipt',
    'Phase 15A receipt fixture', 'Disposable receipt notice.', '/portal/notifications',
    'phase15a:receipt:' || v_client::text
  );
  if v_created is not true then
    raise exception 'Receipt fixture notification was not created.';
  end if;
  select id into v_notice from public.notifications where dedupe_key = 'phase15a:receipt:' || v_client::text;

  begin
    perform public.prepare_receipt_email_attachment_sized(
      v_notice, 'message-attachments', 'receipts/' || v_client::text || '/file.pdf', 'file.pdf', 120
    );
    raise exception 'A non-receipt bucket was accepted.';
  exception
    when others then
      if sqlerrm like '%non-receipt bucket was accepted%' then raise; end if;
  end;

  begin
    perform public.prepare_receipt_email_attachment_sized(
      v_notice, 'payment-receipts', 'receipts/' || v_other::text || '/file.pdf', 'file.pdf', 120
    );
    raise exception 'A cross-recipient receipt path was accepted.';
  exception
    when others then
      if sqlerrm like '%cross-recipient receipt path was accepted%' then raise; end if;
  end;

  begin
    perform public.prepare_receipt_email_attachment_sized(
      v_notice, 'payment-receipts', 'receipts/' || v_client::text || '/../file.pdf', 'file.pdf', 120
    );
    raise exception 'An unsafe receipt path was accepted.';
  exception
    when others then
      if sqlerrm like '%unsafe receipt path was accepted%' then raise; end if;
  end;

  begin
    perform public.prepare_receipt_email_attachment_sized(
      v_notice, 'payment-receipts', 'receipts/' || v_client::text || '/file.pdf', 'file.pdf', 5242881
    );
    raise exception 'An oversized receipt attachment was accepted.';
  exception
    when others then
      if sqlerrm like '%oversized receipt attachment was accepted%' then raise; end if;
  end;

  v_attachment := public.prepare_receipt_email_attachment_sized(
    v_notice, 'payment-receipts', 'receipts/' || v_client::text || '/file.pdf', 'file.pdf', 120
  );
  if v_attachment is null then
    raise exception 'A valid receipt attachment was not prepared.';
  end if;
  perform public.prepare_receipt_email_attachment_sized(
    v_notice, 'payment-receipts', 'receipts/' || v_client::text || '/file.pdf', 'file.pdf', 120
  );
  if (select count(*) from public.email_outbox_attachments where outbox_id in (
    select id from public.email_outbox where notification_id = v_notice
  )) <> 1 then
    raise exception 'Receipt attachment preparation was not idempotent.';
  end if;

  begin
    perform public.prepare_notification_receipt_link(v_notice, 'plaintext-token', timezone('utc', now()) + interval '1 day');
    raise exception 'A raw receipt token was accepted.';
  exception
    when others then
      if sqlerrm like '%raw receipt token was accepted%' then raise; end if;
  end;

  perform public.prepare_notification_receipt_link(v_notice, v_hash, timezone('utc', now()) + interval '1 day');
  if exists (select 1 from public.notification_receipt_links where token_hash = 'plaintext-token') then
    raise exception 'A raw receipt token was stored.';
  end if;
  if (select public from storage.buckets where id = 'payment-receipts') is not false then
    raise exception 'The payment-receipts bucket is public.';
  end if;

  raise notice 'phase 15A receipt preparation checks passed';
end
$test$;

rollback;
