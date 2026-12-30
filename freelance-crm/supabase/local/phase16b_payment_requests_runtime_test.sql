-- Phase 16B payment-request checks. Ends with ROLLBACK.
-- Does not print emails, tokens, secrets, or original message bodies.

begin;

create temporary table phase16b_request_results (
  name text primary key,
  passed boolean not null,
  detail text
);

grant insert, select on phase16b_request_results to authenticated, anon;

create or replace function pg_temp.as_user(target uuid)
returns void
language plpgsql
as $$
begin
  perform set_config('request.jwt.claim.sub', target::text, true);
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claims', json_build_object('sub', target, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
end;
$$;

grant execute on function pg_temp.as_user(uuid) to authenticated, anon;

do $$
declare
  admin_id uuid;
  client_id uuid;
  developer_id uuid;
  fixture_invoice_id uuid;
  created public.payment_requests%rowtype;
  again public.payment_requests%rowtype;
  cancelled public.payment_requests%rowtype;
  failed boolean;
  n integer;
begin
  select id into admin_id from public.profiles where role = 'admin' and status = 'active' limit 1;
  select user_id into client_id from public.clients limit 1;
  select id into developer_id from public.profiles where role = 'developer' and status = 'active' limit 1;

  insert into public.invoices (client_user_id, due_date, tax_rate, notes)
  values (client_id, (timezone('utc', now()))::date + 7, 0, 'phase16b-request')
  returning id into fixture_invoice_id;
  insert into public.invoice_items (invoice_id, description, quantity, unit_price)
  values (fixture_invoice_id, 'Phase 16B request fixture', 1, 200.00);
  update public.invoices set status = 'sent' where id = fixture_invoice_id;

  perform pg_temp.as_user(developer_id);
  failed := false;
  begin
    perform public.create_payment_request(client_id, null, fixture_invoice_id, 'partial', 50.00, null, null, 'phase16b-dev-1');
  exception when others then
    failed := true;
  end;
  reset role;
  insert into phase16b_request_results values ('developer_denied', failed, 'developer cannot create requests');

  perform pg_temp.as_user(admin_id);
  created := public.create_payment_request(client_id, null, fixture_invoice_id, 'partial', 50.00, 'Partial collection', null, 'phase16b-admin-1');
  again := public.create_payment_request(client_id, null, fixture_invoice_id, 'partial', 50.00, 'Partial collection', null, 'phase16b-admin-1');
  insert into phase16b_request_results values ('idempotent_create', created.id = again.id, created.request_number);

  failed := false;
  begin
    perform public.create_payment_request(client_id, null, fixture_invoice_id, 'partial', 160.00, null, null, 'phase16b-admin-2');
  exception when others then
    failed := true;
  end;
  insert into phase16b_request_results values ('reservation_blocks_excess', failed, 'second request cannot exceed remaining reservable amount');

  created := public.create_payment_request(client_id, null, fixture_invoice_id, 'partial', 150.00, null, null, 'phase16b-admin-3');
  insert into phase16b_request_results values ('second_request_within_balance', created.amount = 150.00, created.request_number);

  cancelled := public.cancel_payment_request(created.id);
  insert into phase16b_request_results values ('cancel_releases_reservation', cancelled.status = 'cancelled' and cancelled.reserved_amount = 0, cancelled.status);

  failed := false;
  begin
    perform public.create_payment_request(client_id, null, fixture_invoice_id, 'partial', 0, null, null, 'phase16b-admin-4');
  exception when others then
    failed := true;
  end;
  insert into phase16b_request_results values ('zero_amount_rejected', failed, 'zero rejected');
  reset role;

  perform pg_temp.as_user(client_id);
  select count(*) into n from public.payment_requests where payment_requests.invoice_id = fixture_invoice_id;
  insert into phase16b_request_results values ('client_sees_own_requests', n >= 1, n::text);
  reset role;
end $$;

select name, passed, detail from phase16b_request_results order by name;

do $$
begin
  if exists (select 1 from phase16b_request_results where not passed) then
    raise exception 'Phase 16B payment-request checks failed.';
  end if;
end $$;

rollback;
