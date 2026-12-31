-- Phase 16C receipt identity concurrency checks. Ends with ROLLBACK.
-- Simulated provider identifiers are not genuine Razorpay evidence.

begin;

create temporary table phase16c_concurrency_results (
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
  event_id uuid;
  first_receipt public.payment_receipts%rowtype;
  second_receipt public.payment_receipts%rowtype;
  n integer;
begin
  select id into admin_id from public.profiles where role = 'admin' and status = 'active' order by created_at desc limit 1;
  select user_id into client_id from public.clients order by user_id desc limit 1;

  insert into public.invoices (client_user_id, due_date, tax_rate, notes)
  values (client_id, (timezone('utc', now()))::date + 7, 0, 'phase16c-concurrency')
  returning id into fixture_invoice_id;
  insert into public.invoice_items (invoice_id, description, quantity, unit_price)
  values (fixture_invoice_id, 'Phase 16C concurrency fixture', 1, 90.00);
  update public.invoices set status = 'sent' where id = fixture_invoice_id;

  perform set_config('request.jwt.claim.sub', admin_id::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', admin_id, 'role', 'authenticated')::text, true);
  created := public.create_payment_request(client_id, null, fixture_invoice_id, 'partial', 30.00, null, null, 'phase16c-concurrency-1');
  insert into public.payment_orders (
    payment_request_id, invoice_id, receipt, razorpay_order_id, amount, amount_paise, currency, status
  ) values (
    created.id, fixture_invoice_id, 'p16cconcurrency0001', 'order_TESTCONC1', 30.00, 3000, 'INR', 'created'
  );
  recorded := public.record_verified_razorpay_payment('pay_TESTCONC1', 'order_TESTCONC1', 3000, 'INR', 'upi', 'captured');
  recorded := public.record_verified_razorpay_payment('pay_TESTCONC1', 'order_TESTCONC1', 3000, 'INR', 'upi', 'captured');

  select id into event_id from public.payment_verified_events where invoice_payment_id = (recorded->>'invoice_payment_id')::uuid;
  first_receipt := public.ensure_payment_receipt(event_id);
  second_receipt := public.ensure_payment_receipt(event_id);
  select count(*) into n from public.payment_receipts where invoice_payment_id = first_receipt.invoice_payment_id;
  insert into phase16c_concurrency_results values ('duplicate_record_one_receipt', n = 1, n::text);
  insert into phase16c_concurrency_results values ('retry_reuses_number', first_receipt.receipt_number = second_receipt.receipt_number, second_receipt.receipt_number);
  select count(*) into n from public.invoice_payments where invoice_id = fixture_invoice_id;
  insert into phase16c_concurrency_results values ('duplicate_callback_one_collection', n = 1, n::text);
  select count(*) into n from public.payment_receipt_jobs where payment_receipt_id = first_receipt.id;
  insert into phase16c_concurrency_results values ('one_generation_job', n = 1, n::text);
end;
$$;

select name, passed, detail from phase16c_concurrency_results order by name;

do $$
begin
  if exists (select 1 from phase16c_concurrency_results where not passed) then
    raise exception 'Phase 16C concurrency checks failed.';
  end if;
end $$;

rollback;
