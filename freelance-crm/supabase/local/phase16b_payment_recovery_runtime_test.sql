-- Phase 16B-D recovery checks. Ends with ROLLBACK.
-- Uses simulated provider identifiers. This is not genuine Razorpay evidence.

begin;

create temporary table phase16b_recovery_results (
  name text primary key,
  passed boolean not null,
  detail text
);

do $$
declare
  admin_id uuid;
  client_id uuid;
  fixture_invoice_id uuid;
  created public.payment_requests%rowtype;
  recorded jsonb;
  attempt jsonb;
  n integer;
  collections integer;
  receipts integer;
  notices integer;
begin
  select id into admin_id from public.profiles where role = 'admin' and status = 'active' limit 1;
  select user_id into client_id from public.clients limit 1;

  insert into public.invoices (client_user_id, due_date, tax_rate, notes)
  values (client_id, (timezone('utc', now()))::date + 7, 0, 'phase16b-recovery')
  returning id into fixture_invoice_id;
  insert into public.invoice_items (invoice_id, description, quantity, unit_price)
  values (fixture_invoice_id, 'Phase 16B recovery fixture', 1, 40.00);
  update public.invoices set status = 'sent' where id = fixture_invoice_id;

  perform set_config('request.jwt.claim.sub', admin_id::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', admin_id, 'role', 'authenticated')::text, true);
  created := public.create_payment_request(client_id, null, fixture_invoice_id, 'partial', 40.00, null, null, 'phase16b-recovery-1');

  insert into public.payment_orders (
    payment_request_id, invoice_id, receipt, razorpay_order_id, amount, amount_paise, currency, status
  ) values (
    created.id, fixture_invoice_id, 'p16brecovery0001', 'order_TESTRECOVERY1', 40.00, 4000, 'INR', 'created'
  );
  update public.payment_requests set status = 'order_created' where id = created.id;

  perform public.mark_razorpay_payment_failed('pay_TESTFAIL1', 'order_TESTRECOVERY1', 4000, 'BAD_REQUEST_ERROR', 'payment_failed');
  perform public.mark_razorpay_payment_failed('pay_TESTFAIL1', 'order_TESTRECOVERY1', 4000, 'BAD_REQUEST_ERROR', 'payment_failed');
  perform public.mark_razorpay_payment_failed('pay_TESTFAIL2', 'order_TESTRECOVERY1', 4000, 'BAD_REQUEST_ERROR', 'payment_failed');

  select count(*) into n from public.payment_attempts where payment_request_id = created.id and status = 'failed';
  insert into phase16b_recovery_results values ('failed_attempts_idempotent', n = 2, n::text);

  select status into created.status from public.payment_requests where id = created.id;
  insert into phase16b_recovery_results values ('retry_eligible', created.status = 'payment_attempted', created.status);

  select count(*) into collections from public.invoice_payments where invoice_id = fixture_invoice_id;
  insert into phase16b_recovery_results values ('failed_not_collected', collections = 0, collections::text);

  attempt := public.record_razorpay_payment_attempt('pay_TESTAUTH1', 'order_TESTRECOVERY1', 4000, 'INR', 'card', 'authorized');
  select count(*) into collections from public.invoice_payments where invoice_id = fixture_invoice_id;
  insert into phase16b_recovery_results values ('authorized_not_collected', collections = 0 and attempt->>'status' = 'authorized', collections::text);

  recorded := public.record_verified_razorpay_payment('pay_TESTCAP1', 'order_TESTRECOVERY1', 4000, 'INR', 'card', 'captured');
  recorded := public.record_verified_razorpay_payment('pay_TESTCAP1', 'order_TESTRECOVERY1', 4000, 'INR', 'card', 'captured');
  select count(*) into collections from public.invoice_payments where invoice_id = fixture_invoice_id and status = 'recorded';
  select count(*) into receipts from public.payment_verified_events where invoice_id = fixture_invoice_id;
  select count(*) into notices from public.notifications where event_type = 'payment.succeeded' and source_id = created.id::text;
  insert into phase16b_recovery_results values ('capture_after_failure_once', (recorded->>'duplicate')::boolean and collections = 1, collections::text);
  insert into phase16b_recovery_results values ('one_receipt_event', receipts = 1, receipts::text);
end $$;

select name, passed, detail from phase16b_recovery_results order by name;

do $$
begin
  if exists (select 1 from phase16b_recovery_results where not passed) then
    raise exception 'Phase 16B recovery checks failed.';
  end if;
end $$;

rollback;
