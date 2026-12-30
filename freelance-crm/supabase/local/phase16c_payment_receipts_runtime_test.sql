-- Phase 16C receipt identity checks. Ends with ROLLBACK.
-- Uses simulated provider identifiers. This is not genuine Razorpay evidence.

begin;

create temporary table phase16c_receipt_results (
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
  receipt_row public.payment_receipts%rowtype;
  again public.payment_receipts%rowtype;
  n integer;
  failed boolean;
begin
  select id into admin_id from public.profiles where role = 'admin' and status = 'active' limit 1;
  select user_id into client_id from public.clients limit 1;

  insert into public.invoices (client_user_id, due_date, tax_rate, notes)
  values (client_id, (timezone('utc', now()))::date + 7, 0, 'phase16c-receipt')
  returning id into fixture_invoice_id;
  insert into public.invoice_items (invoice_id, description, quantity, unit_price)
  values (fixture_invoice_id, 'Phase 16C receipt fixture', 1, 90.00);
  update public.invoices set status = 'sent' where id = fixture_invoice_id;

  perform set_config('request.jwt.claim.sub', admin_id::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', admin_id, 'role', 'authenticated')::text, true);
  created := public.create_payment_request(client_id, null, fixture_invoice_id, 'partial', 40.00, null, null, 'phase16c-receipt-1');

  insert into public.payment_orders (
    payment_request_id, invoice_id, receipt, razorpay_order_id, amount, amount_paise, currency, status
  ) values (
    created.id, fixture_invoice_id, 'p16creceiptfixture0001', 'order_TESTRECEIPT1', 40.00, 4000, 'INR', 'created'
  );

  recorded := public.record_verified_razorpay_payment('pay_TESTRECEIPT1', 'order_TESTRECEIPT1', 4000, 'INR', 'upi', 'captured');
  select id into event_id from public.payment_verified_events where invoice_id = fixture_invoice_id;
  receipt_row := public.ensure_payment_receipt(event_id);
  again := public.ensure_payment_receipt(event_id);
  select count(*) into n from public.payment_receipts where invoice_payment_id = receipt_row.invoice_payment_id;

  insert into phase16c_receipt_results values ('recorded', (recorded->>'recorded')::boolean, recorded->>'recorded');
  insert into phase16c_receipt_results values ('eligible', public.payment_receipt_eligible(event_id), event_id::text);
  insert into phase16c_receipt_results values ('one_receipt', n = 1, n::text);
  insert into phase16c_receipt_results values ('retry_same_identity', again.id = receipt_row.id and again.receipt_number = receipt_row.receipt_number, again.receipt_number);
  insert into phase16c_receipt_results values ('number_format', receipt_row.receipt_number ~ '^RCT-[0-9]{4}-[0-9]{4,}$', receipt_row.receipt_number);
  insert into phase16c_receipt_results values ('snapshot_amount', receipt_row.amount = 40.00 and receipt_row.remaining_balance = 50.00, receipt_row.remaining_balance::text);
  insert into phase16c_receipt_results values ('snapshot_previous', receipt_row.previous_collected_amount = 0.00, receipt_row.previous_collected_amount::text);
  insert into phase16c_receipt_results values (
    'job_created',
    exists (select 1 from public.payment_receipt_jobs where payment_receipt_id = receipt_row.id),
    receipt_row.receipt_status
  );

  failed := false;
  begin
    perform public.ensure_payment_receipt(gen_random_uuid());
  exception when others then
    failed := true;
  end;
  insert into phase16c_receipt_results values ('missing_event_rejected', failed, 'checked');
end $$;

select name, passed, detail from phase16c_receipt_results order by name;

do $$
begin
  if exists (select 1 from phase16c_receipt_results where not passed) then
    raise exception 'Phase 16C receipt checks failed.';
  end if;
end $$;

rollback;
