-- Phase 16B order-begin checks. Ends with ROLLBACK.
-- Does not call Razorpay and does not print secrets.

begin;

create temporary table phase16b_order_results (
  name text primary key,
  passed boolean not null,
  detail text
);

grant insert, select on phase16b_order_results to authenticated, anon;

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
  begun jsonb;
  again jsonb;
  failed boolean;
begin
  select id into admin_id from public.profiles where role = 'admin' and status = 'active' limit 1;
  select user_id into client_id from public.clients limit 1;
  select id into developer_id from public.profiles where role = 'developer' and status = 'active' limit 1;

  insert into public.invoices (client_user_id, due_date, tax_rate, notes)
  values (client_id, (timezone('utc', now()))::date + 7, 0, 'phase16b-order')
  returning id into fixture_invoice_id;
  insert into public.invoice_items (invoice_id, description, quantity, unit_price)
  values (fixture_invoice_id, 'Phase 16B order fixture', 1, 80.00);
  update public.invoices set status = 'sent' where id = fixture_invoice_id;

  perform pg_temp.as_user(admin_id);
  created := public.create_payment_request(client_id, null, fixture_invoice_id, 'partial', 40.00, null, null, 'phase16b-order-1');
  reset role;

  perform pg_temp.as_user(developer_id);
  failed := false;
  begin
    perform public.begin_client_payment_order(created.id);
  exception when others then
    failed := true;
  end;
  reset role;
  insert into phase16b_order_results values ('developer_denied', failed, 'developer cannot begin orders');

  perform pg_temp.as_user(client_id);
  begun := public.begin_client_payment_order(created.id);
  again := public.begin_client_payment_order(created.id);
  insert into phase16b_order_results values (
    'reuse_active_order',
    begun->>'local_order_id' = again->>'local_order_id' and (begun->>'amount_paise')::integer = 4000,
    begun->>'receipt'
  );
  reset role;
end $$;

select name, passed, detail from phase16b_order_results order by name;

do $$
begin
  if exists (select 1 from phase16b_order_results where not passed) then
    raise exception 'Phase 16B order checks failed.';
  end if;
end $$;

rollback;
