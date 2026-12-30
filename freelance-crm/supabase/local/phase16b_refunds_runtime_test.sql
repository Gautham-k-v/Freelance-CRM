-- Phase 16B refund checks. Ends with ROLLBACK.
-- Simulated provider confirmation is not genuine Razorpay evidence.

begin;

create temporary table phase16b_refund_results (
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
  capture_id uuid;
  refund_row public.payment_refunds%rowtype;
  failed boolean;
begin
  select id into admin_id from public.profiles where role = 'admin' and status = 'active' limit 1;
  select user_id into client_id from public.clients limit 1;

  insert into public.invoices (client_user_id, due_date, tax_rate, notes)
  values (client_id, (timezone('utc', now()))::date + 7, 0, 'phase16b-refund')
  returning id into fixture_invoice_id;
  insert into public.invoice_items (invoice_id, description, quantity, unit_price)
  values (fixture_invoice_id, 'Phase 16B refund fixture', 1, 100.00);
  update public.invoices set status = 'sent' where id = fixture_invoice_id;

  perform set_config('request.jwt.claim.sub', admin_id::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', admin_id, 'role', 'authenticated')::text, true);
  created := public.create_payment_request(client_id, null, fixture_invoice_id, 'final_settlement', 100.00, null, null, 'phase16b-refund-1');

  insert into public.payment_orders (
    payment_request_id, invoice_id, receipt, razorpay_order_id, amount, amount_paise, currency, status
  ) values (
    created.id, fixture_invoice_id, 'p16brefundfixture0001', 'order_TESTREFUND1', 100.00, 10000, 'INR', 'created'
  );
  perform public.record_verified_razorpay_payment('pay_TESTREFUND1', 'order_TESTREFUND1', 10000, 'INR', 'upi', 'captured');
  select id into capture_id from public.payment_captures where razorpay_payment_id = 'pay_TESTREFUND1';

  refund_row := public.begin_payment_refund(capture_id, 40.00, 'phase16b-refund-key');
  perform public.complete_payment_refund(refund_row.id, 'rfnd_TESTREFUND1', 'processed');

  insert into phase16b_refund_results values (
    'original_collection_preserved',
    exists (select 1 from public.invoice_payments where invoice_id = fixture_invoice_id and status = 'recorded' and amount = 100.00),
    'original payment remains recorded'
  );
  insert into phase16b_refund_results values (
    'partial_refund_restores_balance',
    public.invoice_outstanding_amount(fixture_invoice_id) = 40.00,
    public.invoice_outstanding_amount(fixture_invoice_id)::text
  );

  failed := false;
  begin
    perform public.begin_payment_refund(capture_id, 70.00, 'phase16b-refund-excess');
  exception when others then
    failed := true;
  end;
  insert into phase16b_refund_results values ('excess_refund_rejected', failed, 'refund cannot exceed remaining refundable amount');
end $$;

select name, passed, detail from phase16b_refund_results order by name;

do $$
begin
  if exists (select 1 from phase16b_refund_results where not passed) then
    raise exception 'Phase 16B refund checks failed.';
  end if;
end $$;

rollback;
