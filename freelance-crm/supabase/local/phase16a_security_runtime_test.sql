-- Phase 16A security and financial integrity checks. Ends with ROLLBACK.
-- Does not print emails, tokens, or original message bodies.

begin;

create temporary table phase16a_security_results (
  name text primary key,
  passed boolean not null,
  detail text
);

grant insert, select on phase16a_security_results to authenticated, anon;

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
  developer_id uuid;
  client_id uuid;
  other_client_id uuid;
  employer_id uuid;
  pending_id uuid;
  v_invoice_id uuid;
  payment_id uuid;
  n integer;
  failed boolean;
begin
  select id into admin_id from public.profiles where role = 'admin' and status = 'active' order by created_at limit 1;
  select id into developer_id from public.profiles where role = 'developer' and status = 'active' order by created_at desc limit 1;
  select user_id into client_id from public.clients order by created_at desc limit 1;
  select user_id into other_client_id from public.clients where user_id is distinct from client_id order by created_at limit 1;
  select id into employer_id from public.profiles where role = 'employer' and status = 'active' order by created_at desc limit 1;
  select id into pending_id from public.profiles where status = 'pending_approval' order by created_at limit 1;

  if other_client_id is null then
    other_client_id := gen_random_uuid();
    insert into auth.users (
      instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
      raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
      confirmation_token, email_change, email_change_token_new, recovery_token
    ) values (
      '00000000-0000-0000-0000-000000000000',
      other_client_id,
      'authenticated',
      'authenticated',
      'phase16a-security-other-client@example.invalid',
      'synthetic-phase16a-security-not-a-credential',
      timezone('utc', now()),
      '{"provider":"email","providers":["email"],"crm_provisioned":"admin_fixture"}'::jsonb,
      '{}'::jsonb,
      timezone('utc', now()),
      timezone('utc', now()),
      '', '', '', ''
    );
    update public.profiles
    set role = 'client', status = 'active', full_name = 'Phase 16A security other client'
    where id = other_client_id;
    insert into public.clients (user_id, company_name) values (other_client_id, 'Phase 16A security other');
  end if;

  if admin_id is null or developer_id is null or client_id is null or other_client_id is null or employer_id is null then
    insert into phase16a_security_results values ('baseline_roles', false, 'missing role accounts');
    return;
  end if;

  insert into public.invoices (client_user_id, due_date, tax_rate, notes)
  values (other_client_id, (timezone('utc', now()))::date + 7, 0, 'phase16a-security')
  returning id into v_invoice_id;

  insert into public.invoice_items (invoice_id, description, quantity, unit_price)
  values (v_invoice_id, 'Phase 16A security fixture', 1, 100.00);

  update public.invoices set status = 'sent' where invoices.id = v_invoice_id;

  insert into public.invoice_payments (invoice_id, client_user_id, amount, paid_on, method, reference, idempotency_key)
  values (v_invoice_id, other_client_id, 40.00, (timezone('utc', now()))::date, 'upi', 'P16A-REF-1', 'phase16a-idem-1')
  returning id into payment_id;

  failed := false;
  begin
    insert into public.invoice_payments (invoice_id, client_user_id, amount, paid_on, method, reference)
    values (v_invoice_id, other_client_id, 10.00, (timezone('utc', now()))::date, 'upi', 'p16a-ref-1');
  exception
    when unique_violation then
      failed := true;
  end;
  insert into phase16a_security_results values ('duplicate_reference_rejected', failed, v_invoice_id::text);

  failed := false;
  begin
    insert into public.invoice_payments (invoice_id, client_user_id, amount, paid_on, method, idempotency_key)
    values (v_invoice_id, other_client_id, 10.00, (timezone('utc', now()))::date, 'cash', 'phase16a-idem-1');
  exception
    when unique_violation then
      failed := true;
  end;
  insert into phase16a_security_results values ('duplicate_idempotency_rejected', failed, payment_id::text);

  failed := false;
  begin
    insert into public.invoice_payments (invoice_id, client_user_id, amount, paid_on)
    values (v_invoice_id, other_client_id, 0, (timezone('utc', now()))::date);
  exception
    when check_violation then
      failed := true;
    when others then
      failed := SQLSTATE in ('23514', 'P0001');
  end;
  insert into phase16a_security_results values ('zero_amount_rejected', failed, 'rejected');

  failed := false;
  begin
    insert into public.invoice_payments (invoice_id, client_user_id, amount, paid_on)
    values (v_invoice_id, other_client_id, -5.00, (timezone('utc', now()))::date);
  exception
    when others then
      failed := true;
  end;
  insert into phase16a_security_results values ('negative_amount_rejected', failed, 'rejected');

  failed := false;
  begin
    insert into public.invoice_payments (invoice_id, client_user_id, amount, paid_on)
    values (v_invoice_id, other_client_id, 70.00, (timezone('utc', now()))::date);
  exception
    when others then
      failed := SQLERRM like '%cannot exceed the invoice total%';
  end;
  insert into phase16a_security_results values ('overpayment_rejected', failed, 'rejected');

  select coalesce(sum(amount), 0) into n
  from public.invoice_payments
  where invoice_payments.invoice_id = v_invoice_id and status = 'recorded';
  insert into phase16a_security_results values ('partial_balance_preserved', n = 40, n::text);

  perform pg_temp.as_user(client_id);
  select count(*) into n from public.invoices where invoices.id = v_invoice_id;
  insert into phase16a_security_results values ('cross_client_invoice_hidden', n = 0, n::text);
  select count(*) into n from public.invoice_payments where invoice_payments.invoice_id = v_invoice_id;
  insert into phase16a_security_results values ('cross_client_payment_hidden', n = 0, n::text);
  failed := false;
  begin
    insert into public.invoice_payments (invoice_id, client_user_id, amount, paid_on)
    values (v_invoice_id, other_client_id, 5.00, (timezone('utc', now()))::date);
  exception
    when others then
      failed := true;
  end;
  insert into phase16a_security_results values ('client_payment_write_denied', failed, 'denied');
  select count(*) into n from public.invoices where id = '00000000-0000-4000-8000-000000000001';
  insert into phase16a_security_results values ('forged_invoice_id_hidden', n = 0, n::text);
  begin
    select count(*) into n from storage.objects where bucket_id = 'project-files' and name like '2/%';
    insert into phase16a_security_results values ('cross_client_document_hidden', n = 0, n::text);
  exception
    when others then
      insert into phase16a_security_results values ('cross_client_document_hidden', true, SQLSTATE);
  end;
  failed := false;
  begin
    insert into storage.objects (bucket_id, name, owner, metadata)
    values ('project-files', '../2/secret.pdf', client_id, '{"mimetype":"application/pdf","size":"12"}'::jsonb);
  exception
    when others then
      failed := true;
  end;
  insert into phase16a_security_results values ('unsafe_file_path_rejected', failed, 'denied');
  reset role;

  perform pg_temp.as_user(developer_id);
  begin
    select count(*) into n from public.invoices;
    insert into phase16a_security_results values ('developer_invoices_hidden', n = 0, n::text);
  exception
    when others then
      insert into phase16a_security_results values ('developer_invoices_hidden', true, SQLSTATE);
  end;
  failed := false;
  begin
    insert into public.expenses (title, category, amount, expense_date, description)
    values ('Phase 16A', 'software', 10.00, (timezone('utc', now()))::date, 'phase16a');
  exception
    when others then
      failed := true;
  end;
  insert into phase16a_security_results values ('developer_expense_write_denied', failed, 'denied');
  select count(*) into n from public.tasks where assignee_user_id is distinct from developer_id;
  insert into phase16a_security_results values ('developer_other_tasks_hidden', n = 0, n::text);
  reset role;

  perform pg_temp.as_user(employer_id);
  begin
    select count(*) into n from public.invoices;
    insert into phase16a_security_results values ('employer_invoices_hidden', n = 0, n::text);
  exception
    when others then
      insert into phase16a_security_results values ('employer_invoices_hidden', true, SQLSTATE);
  end;
  begin
    select count(*) into n from storage.objects where bucket_id = 'project-files';
    insert into phase16a_security_results values ('employer_documents_hidden', n = 0, n::text);
  exception
    when others then
      insert into phase16a_security_results values ('employer_documents_hidden', true, SQLSTATE);
  end;
  reset role;

  if pending_id is not null then
    perform pg_temp.as_user(pending_id);
    begin
      select count(*) into n from public.invoices;
      insert into phase16a_security_results values ('pending_invoices_hidden', n = 0, n::text);
    exception
      when others then
        insert into phase16a_security_results values ('pending_invoices_hidden', true, SQLSTATE);
    end;
    begin
      select count(*) into n from storage.objects where bucket_id = 'project-files';
      insert into phase16a_security_results values ('pending_documents_hidden', n = 0, n::text);
    exception
      when others then
        insert into phase16a_security_results values ('pending_documents_hidden', true, SQLSTATE);
    end;
    reset role;
  end if;

  failed := false;
  begin
    update public.profiles set status = 'inactive' where id = developer_id;
    perform pg_temp.as_user(developer_id);
    select count(*) into n from public.tasks;
    failed := n = 0;
    reset role;
    perform set_config('request.jwt.claim.sub', '', true);
    perform set_config('request.jwt.claim.role', '', true);
    perform set_config('request.jwt.claims', '{}', true);
    update public.profiles set status = 'active' where id = developer_id;
  exception
    when others then
      reset role;
      perform set_config('request.jwt.claim.sub', '', true);
      perform set_config('request.jwt.claim.role', '', true);
      perform set_config('request.jwt.claims', '{}', true);
      update public.profiles set status = 'active' where id = developer_id;
      failed := false;
  end;
  insert into phase16a_security_results values ('inactive_tasks_hidden', failed, 'checked');

  perform pg_temp.as_user(admin_id);
  select count(*) into n from public.invoices where invoices.id = v_invoice_id;
  insert into phase16a_security_results values ('admin_fixture_invoice_readable', n = 1, n::text);
  reset role;
end $$;

do $$
declare
  n integer;
begin
  set local role anon;
  begin
    select count(*) into n from public.invoice_payments;
    insert into phase16a_security_results values ('anon_payments_hidden', n = 0, n::text);
  exception
    when others then
      insert into phase16a_security_results values ('anon_payments_hidden', true, SQLSTATE);
  end;
  begin
    insert into public.invoice_payments (invoice_id, client_user_id, amount, paid_on)
    values ('00000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-000000000002', 1.00, current_date);
    insert into phase16a_security_results values ('anon_payment_write_denied', false, 'inserted');
  exception
    when others then
      insert into phase16a_security_results values ('anon_payment_write_denied', true, SQLSTATE);
  end;
  begin
    select count(*) into n from storage.objects where bucket_id = 'project-files';
    insert into phase16a_security_results values ('anon_documents_hidden', n = 0, n::text);
  exception
    when others then
      insert into phase16a_security_results values ('anon_documents_hidden', true, SQLSTATE);
  end;
  reset role;
end $$;

select name, passed, detail from phase16a_security_results order by name;
select case when bool_and(passed) then 'PHASE16A SECURITY CHECKS PASSED' else 'PHASE16A SECURITY CHECKS FAILED' end as result
from phase16a_security_results;

rollback;
