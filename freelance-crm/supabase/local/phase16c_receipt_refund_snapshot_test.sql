-- Phase 16C refund preservation, immutable snapshots, and receipt recovery.
-- Ends with ROLLBACK. Simulated provider identifiers are not genuine Razorpay evidence.

begin;

create temporary table phase16c_refund_results (
  name text primary key,
  passed boolean not null,
  detail text
);

create or replace function pg_temp.as_admin(target uuid)
returns void
language plpgsql
as $$
begin
  perform set_config('request.jwt.claim.sub', target::text, true);
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claims', json_build_object('sub', target, 'role', 'authenticated')::text, true);
end;
$$;

do $$
declare
  admin_id uuid;
  client_id uuid;
  fixture_invoice_id uuid;
  first_request public.payment_requests%rowtype;
  second_request public.payment_requests%rowtype;
  first_event uuid;
  second_event uuid;
  first_receipt public.payment_receipts%rowtype;
  second_receipt public.payment_receipts%rowtype;
  first_capture uuid;
  refund_row public.payment_refunds%rowtype;
  pending_refund public.payment_refunds%rowtype;
  failed_refund public.payment_refunds%rowtype;
  snapshot_hash text := repeat('a', 64);
  later_hash text;
  n integer;
  failed boolean;
  original_name text;
  original_business text;
  original_notes text;
begin
  select id into admin_id from public.profiles where role = 'admin' and status = 'active' limit 1;
  select user_id into client_id from public.clients limit 1;
  select full_name into original_name from public.profiles where id = client_id;
  select business_name into original_business from public.workspace_settings limit 1;

  insert into public.invoices (client_user_id, due_date, tax_rate, notes)
  values (client_id, (timezone('utc', now()))::date + 7, 0, 'phase16c-refund-snapshot')
  returning id into fixture_invoice_id;
  insert into public.invoice_items (invoice_id, description, quantity, unit_price)
  values (fixture_invoice_id, 'Phase 16C refund snapshot fixture', 1, 100.00);
  update public.invoices set status = 'sent' where id = fixture_invoice_id;
  select notes into original_notes from public.invoices where id = fixture_invoice_id;

  perform pg_temp.as_admin(admin_id);
  first_request := public.create_payment_request(client_id, null, fixture_invoice_id, 'partial', 40.00, null, null, 'phase16c-refund-1');
  insert into public.payment_orders (
    payment_request_id, invoice_id, receipt, razorpay_order_id, amount, amount_paise, currency, status
  ) values (
    first_request.id, fixture_invoice_id, 'p16crefundfixture0001', 'order_TEST16CREF1', 40.00, 4000, 'INR', 'created'
  );
  perform public.record_verified_razorpay_payment('pay_TEST16CREF1', 'order_TEST16CREF1', 4000, 'INR', 'upi', 'captured');
  select id into first_event from public.payment_verified_events where invoice_id = fixture_invoice_id;
  first_receipt := public.ensure_payment_receipt(first_event);
  select id into first_capture from public.payment_captures where razorpay_payment_id = 'pay_TEST16CREF1';

  -- Refund before generation must not change receipt identity or snapshot.
  refund_row := public.begin_payment_refund(first_capture, 10.00, 'phase16c-refund-before');
  perform public.complete_payment_refund(refund_row.id, 'rfnd_TEST16CREFBEFORE', 'processed');
  select * into first_receipt from public.payment_receipts where id = first_receipt.id;
  insert into phase16c_refund_results values (
    'refund_before_generation_keeps_identity',
    first_receipt.receipt_number is not null and first_receipt.amount = 40.00 and first_receipt.remaining_balance = 60.00,
    first_receipt.receipt_number
  );

  first_receipt := public.finish_payment_receipt(
    first_receipt.id,
    'receipts/' || first_receipt.client_user_id::text || '/' || first_receipt.receipt_number || '.pdf',
    snapshot_hash,
    1200
  );

  -- Partial refund after generation.
  refund_row := public.begin_payment_refund(first_capture, 5.00, 'phase16c-refund-partial');
  perform public.complete_payment_refund(refund_row.id, 'rfnd_TEST16CREFPART', 'processed');
  select file_sha256, remaining_balance, receipt_number into later_hash, first_receipt.remaining_balance, first_receipt.receipt_number
  from public.payment_receipts where id = first_receipt.id;
  insert into phase16c_refund_results values (
    'partial_refund_preserves_pdf_hash',
    later_hash = snapshot_hash and first_receipt.remaining_balance = 60.00,
    later_hash
  );
  insert into phase16c_refund_results values (
    'partial_refund_updates_invoice_balance',
    public.invoice_outstanding_amount(fixture_invoice_id) = 75.00,
    public.invoice_outstanding_amount(fixture_invoice_id)::text
  );

  -- Duplicate refund completion is idempotent.
  perform public.complete_payment_refund(refund_row.id, 'rfnd_TEST16CREFPART', 'processed');
  select count(*) into n from public.payment_refunds where payment_capture_id = first_capture and status = 'processed';
  insert into phase16c_refund_results values ('duplicate_refund_one_processed_row_set', n = 2, n::text);

  -- Pending refund does not reduce collected balance.
  pending_refund := public.begin_payment_refund(first_capture, 5.00, 'phase16c-refund-pending');
  insert into phase16c_refund_results values (
    'pending_refund_does_not_reduce_balance',
    public.invoice_outstanding_amount(fixture_invoice_id) = 75.00,
    public.invoice_outstanding_amount(fixture_invoice_id)::text
  );

  -- Failed refund does not reduce collected balance.
  failed_refund := public.begin_payment_refund(first_capture, 5.00, 'phase16c-refund-failed');
  perform public.complete_payment_refund(failed_refund.id, 'rfnd_TEST16CREFFAIL', 'failed');
  insert into phase16c_refund_results values (
    'failed_refund_does_not_reduce_balance',
    public.invoice_outstanding_amount(fixture_invoice_id) = 75.00
      and exists (select 1 from public.payment_refunds where id = failed_refund.id and status = 'failed'),
    public.invoice_outstanding_amount(fixture_invoice_id)::text
  );
  perform public.complete_payment_refund(pending_refund.id, 'rfnd_TEST16CREFPEND', 'failed');

  -- Multiple partial refunds, then remaining refundable amount.
  refund_row := public.begin_payment_refund(first_capture, 10.00, 'phase16c-refund-multi');
  perform public.complete_payment_refund(refund_row.id, 'rfnd_TEST16CREFMULTI', 'processed');
  insert into phase16c_refund_results values (
    'multiple_partial_refunds_preserve_receipt',
    (select receipt_number from public.payment_receipts where id = first_receipt.id) = first_receipt.receipt_number
      and (select file_sha256 from public.payment_receipts where id = first_receipt.id) = snapshot_hash
      and (select remaining_balance from public.payment_receipts where id = first_receipt.id) = 60.00,
    public.invoice_outstanding_amount(fixture_invoice_id)::text
  );

  -- Second payment after first receipt: first snapshot stays historical.
  -- Net collected at this point is 15.00 after processed refunds of 25.00.
  second_request := public.create_payment_request(client_id, null, fixture_invoice_id, 'partial', 20.00, null, null, 'phase16c-refund-2');
  insert into public.payment_orders (
    payment_request_id, invoice_id, receipt, razorpay_order_id, amount, amount_paise, currency, status
  ) values (
    second_request.id, fixture_invoice_id, 'p16crefundfixture0002', 'order_TEST16CREF2', 20.00, 2000, 'INR', 'created'
  );
  perform public.record_verified_razorpay_payment('pay_TEST16CREF2', 'order_TEST16CREF2', 2000, 'INR', 'card', 'captured');
  select id into second_event from public.payment_verified_events ve
  where ve.invoice_id = fixture_invoice_id and ve.id <> first_event;
  second_receipt := public.ensure_payment_receipt(second_event);
  insert into phase16c_refund_results values (
    'second_payment_does_not_rewrite_first_snapshot',
    (select remaining_balance from public.payment_receipts where id = first_receipt.id) = 60.00
      and second_receipt.previous_collected_amount = 15.00
      and second_receipt.remaining_balance = 65.00,
    second_receipt.remaining_balance::text
  );

  -- Profile, settings, and invoice metadata changes do not rewrite stored receipt identity.
  update public.profiles set full_name = 'Changed Client Name' where id = client_id;
  update public.workspace_settings set business_name = 'Changed Business';
  update public.invoices set notes = 'changed-invoice-notes' where id = fixture_invoice_id;
  insert into phase16c_refund_results values (
    'later_identity_changes_do_not_rewrite_receipt',
    (select client_name from public.payment_receipts where id = first_receipt.id) is distinct from 'Changed Client Name'
      and (select invoice_total from public.payment_receipts where id = first_receipt.id) = 100.00
      and (select file_sha256 from public.payment_receipts where id = first_receipt.id) = snapshot_hash,
    (select client_name from public.payment_receipts where id = first_receipt.id)
  );

  -- Full refund of remaining first capture amount.
  refund_row := public.begin_payment_refund(first_capture, 15.00, 'phase16c-refund-full');
  perform public.complete_payment_refund(refund_row.id, 'rfnd_TEST16CREFFULL', 'processed');
  insert into phase16c_refund_results values (
    'full_refund_preserves_original_receipt',
    (select receipt_number from public.payment_receipts where id = first_receipt.id) = first_receipt.receipt_number
      and (select amount from public.payment_receipts where id = first_receipt.id) = 40.00
      and (select file_sha256 from public.payment_receipts where id = first_receipt.id) = snapshot_hash,
    (select status from public.payment_requests where id = first_request.id)
  );

  select count(*) into n from public.notifications where dedupe_key = 'payment.receipt:' || first_receipt.id::text;
  insert into phase16c_refund_results values ('one_receipt_notification', n = 1, n::text);
  select count(*) into n from public.invoice_payments where invoice_id = fixture_invoice_id and status = 'recorded';
  insert into phase16c_refund_results values ('two_collections_only', n = 2, n::text);
  select count(*) into n from public.payment_receipts where invoice_id = fixture_invoice_id;
  insert into phase16c_refund_results values ('two_receipts_only', n = 2, n::text);

  -- Restore mutated names inside the transaction; ROLLBACK also restores them.
  update public.profiles set full_name = original_name where id = client_id;
  update public.workspace_settings set business_name = original_business;
  update public.invoices set notes = original_notes where id = fixture_invoice_id;
end $$;

do $$
declare
  admin_id uuid;
  client_id uuid;
  fixture_invoice_id uuid;
  created public.payment_requests%rowtype;
  event_id uuid;
  receipt_row public.payment_receipts%rowtype;
  failed boolean;
  n integer;
begin
  select id into admin_id from public.profiles where role = 'admin' and status = 'active' limit 1;
  select user_id into client_id from public.clients limit 1;

  insert into public.invoices (client_user_id, due_date, tax_rate, notes)
  values (client_id, (timezone('utc', now()))::date + 7, 0, 'phase16c-recovery')
  returning id into fixture_invoice_id;
  insert into public.invoice_items (invoice_id, description, quantity, unit_price)
  values (fixture_invoice_id, 'Phase 16C recovery fixture', 1, 50.00);
  update public.invoices set status = 'sent' where id = fixture_invoice_id;

  perform pg_temp.as_admin(admin_id);
  created := public.create_payment_request(client_id, null, fixture_invoice_id, 'final_settlement', 50.00, null, null, 'phase16c-recovery-1');
  insert into public.payment_orders (
    payment_request_id, invoice_id, receipt, razorpay_order_id, amount, amount_paise, currency, status
  ) values (
    created.id, fixture_invoice_id, 'p16crecoveryfixture01', 'order_TEST16CREC1', 50.00, 5000, 'INR', 'created'
  );
  perform public.record_verified_razorpay_payment('pay_TEST16CREC1', 'order_TEST16CREC1', 5000, 'INR', 'upi', 'captured');
  select id into event_id from public.payment_verified_events where invoice_id = fixture_invoice_id;
  receipt_row := public.ensure_payment_receipt(event_id);

  insert into phase16c_refund_results values (
    'payment_recorded_before_generation',
    exists (select 1 from public.invoice_payments where invoice_id = fixture_invoice_id and status = 'recorded' and amount = 50.00)
      and receipt_row.receipt_status in ('pending', 'pending_phase_16c'),
    receipt_row.receipt_status
  );

  update public.payment_receipt_jobs
  set status = 'running',
      attempt_count = attempt_count + 1,
      lease_until = timezone('utc', now()) - interval '1 minute'
  where payment_receipt_id = receipt_row.id;
  update public.payment_receipts
  set receipt_status = 'processing'
  where id = receipt_row.id;
  perform public.recover_stale_payment_receipt_jobs();
  insert into phase16c_refund_results values (
    'stale_lease_recovered',
    exists (select 1 from public.payment_receipt_jobs where payment_receipt_id = receipt_row.id and status = 'pending'),
    (select status from public.payment_receipt_jobs where payment_receipt_id = receipt_row.id)
  );

  perform public.fail_payment_receipt(receipt_row.id, 'simulated_generation_failure');
  insert into phase16c_refund_results values (
    'generation_failure_keeps_payment',
    exists (select 1 from public.invoice_payments where invoice_id = fixture_invoice_id and amount = 50.00)
      and (select receipt_status from public.payment_receipts where id = receipt_row.id) = 'retryable_failed',
    (select receipt_status from public.payment_receipts where id = receipt_row.id)
  );

  update public.payment_receipt_jobs
  set attempt_count = 8, status = 'running'
  where payment_receipt_id = receipt_row.id;
  perform public.fail_payment_receipt(receipt_row.id, 'simulated_retry_exhaustion');
  insert into phase16c_refund_results values (
    'retry_exhaustion_terminal',
    (select receipt_status from public.payment_receipts where id = receipt_row.id) = 'terminal_failed',
    (select receipt_status from public.payment_receipts where id = receipt_row.id)
  );

  perform pg_temp.as_admin(admin_id);
  receipt_row := public.retry_payment_receipt(receipt_row.id);
  insert into phase16c_refund_results values (
    'admin_retry_reuses_number',
    receipt_row.receipt_number is not null
      and (select count(*) from public.payment_receipts where invoice_id = fixture_invoice_id) = 1
      and (select count(*) from public.payment_receipt_jobs where payment_receipt_id = receipt_row.id and status in ('pending', 'running')) = 1,
    receipt_row.receipt_number
  );

  failed := false;
  begin
    perform set_config('request.jwt.claim.sub', client_id::text, true);
    perform set_config('request.jwt.claims', json_build_object('sub', client_id, 'role', 'authenticated')::text, true);
    perform public.retry_payment_receipt(receipt_row.id);
  exception when others then
    failed := true;
  end;
  insert into phase16c_refund_results values ('client_retry_denied', failed, 'checked');

  -- Duplicate verified recording must not create a second collection or receipt.
  perform public.record_verified_razorpay_payment('pay_TEST16CREC1', 'order_TEST16CREC1', 5000, 'INR', 'upi', 'captured');
  select count(*) into n from public.invoice_payments where invoice_id = fixture_invoice_id;
  insert into phase16c_refund_results values ('duplicate_event_one_collection', n = 1, n::text);
  select count(*) into n from public.payment_receipts where invoice_id = fixture_invoice_id;
  insert into phase16c_refund_results values ('duplicate_event_one_receipt', n = 1, n::text);
end $$;

select name, passed, detail from phase16c_refund_results order by name;

do $$
begin
  if exists (select 1 from phase16c_refund_results where not passed) then
    raise exception 'Phase 16C refund and snapshot checks failed.';
  end if;
end $$;

rollback;
