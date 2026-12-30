-- Phase 16B recording checks. Ends with ROLLBACK.
-- Uses simulated provider identifiers. This is not genuine Razorpay evidence.

begin;

create temporary table phase16b_recording_results (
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
  again jsonb;
  n integer;
begin
  select id into admin_id from public.profiles where role = 'admin' and status = 'active' limit 1;
  select user_id into client_id from public.clients limit 1;

  insert into public.invoices (client_user_id, due_date, tax_rate, notes)
  values (client_id, (timezone('utc', now()))::date + 7, 0, 'phase16b-record')
  returning id into fixture_invoice_id;
  insert into public.invoice_items (invoice_id, description, quantity, unit_price)
  values (fixture_invoice_id, 'Phase 16B recording fixture', 1, 90.00);
  update public.invoices set status = 'sent' where id = fixture_invoice_id;

  perform set_config('request.jwt.claim.sub', admin_id::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', admin_id, 'role', 'authenticated')::text, true);
  created := public.create_payment_request(client_id, null, fixture_invoice_id, 'partial', 40.00, null, null, 'phase16b-record-1');

  insert into public.payment_orders (
    payment_request_id, invoice_id, receipt, razorpay_order_id, amount, amount_paise, currency, status
  ) values (
    created.id, fixture_invoice_id, 'p16brecordfixture0001', 'order_TESTRECORD1', 40.00, 4000, 'INR', 'created'
  );

  recorded := public.record_verified_razorpay_payment('pay_TESTRECORD1', 'order_TESTRECORD1', 4000, 'INR', 'upi', 'captured');
  again := public.record_verified_razorpay_payment('pay_TESTRECORD1', 'order_TESTRECORD1', 4000, 'INR', 'upi', 'captured');
  select count(*) into n from public.invoice_payments where invoice_id = fixture_invoice_id and status = 'recorded';

  insert into phase16b_recording_results values ('recorded_once', (recorded->>'recorded')::boolean and n = 1, n::text);
  insert into phase16b_recording_results values ('duplicate_safe', (again->>'duplicate')::boolean, again->>'duplicate');
  insert into phase16b_recording_results values (
    'invoice_partial',
    public.invoice_outstanding_amount(fixture_invoice_id) = 50.00,
    public.invoice_outstanding_amount(fixture_invoice_id)::text
  );
  insert into phase16b_recording_results values (
    'verified_event',
    exists (select 1 from public.payment_verified_events where invoice_id = fixture_invoice_id and receipt_status = 'pending_phase_16c'),
    'phase 16c event stored'
  );
end $$;

select name, passed, detail from phase16b_recording_results order by name;

do $$
begin
  if exists (select 1 from phase16b_recording_results where not passed) then
    raise exception 'Phase 16B recording checks failed.';
  end if;
end $$;

rollback;
