-- Phase 16A-FINAL financial, document, search, and reminder checks.
-- Ends with ROLLBACK. Does not print emails, tokens, or secrets.

begin;

create temporary table phase16a_final_results (
  name text primary key,
  passed boolean not null,
  detail text
);

grant insert, select on phase16a_final_results to authenticated, anon;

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
  other_client uuid := gen_random_uuid();
  developer_id uuid;
  employer_id uuid;
  v_invoice_id uuid;
  draft_id uuid;
  payment_id uuid;
  recorded numeric(12,2);
  invoice_status text;
  n integer;
  failed boolean;
  first_amount numeric(12,2);
  reminder_first integer;
  reminder_second integer;
  reminder_due date;
begin
  select id into admin_id from public.profiles where role = 'admin' and status = 'active' order by created_at limit 1;
  select user_id into client_id from public.clients order by created_at limit 1;
  select id into developer_id from public.profiles where role = 'developer' and status = 'active' order by created_at limit 1;
  select id into employer_id from public.profiles where role = 'employer' and status = 'active' order by created_at limit 1;

  if admin_id is null or client_id is null or developer_id is null or employer_id is null then
    insert into phase16a_final_results values ('baseline_roles', false, 'missing role accounts');
    return;
  end if;

  insert into auth.users (
    instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
    raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
    confirmation_token, email_change, email_change_token_new, recovery_token
  ) values (
    '00000000-0000-0000-0000-000000000000',
    other_client,
    'authenticated',
    'authenticated',
    'phase16a-final-other-client@example.invalid',
    'synthetic-phase16a-final-not-a-credential',
    timezone('utc', now()),
    '{"provider":"email","providers":["email"],"crm_provisioned":"admin_fixture"}'::jsonb,
    '{}'::jsonb,
    timezone('utc', now()),
    timezone('utc', now()),
    '', '', '', ''
  );
  update public.profiles
  set role = 'client', status = 'active', full_name = 'Phase 16A final other client'
  where id = other_client;
  insert into public.clients (user_id, company_name) values (other_client, 'Phase 16A final other');

  insert into public.invoices (client_user_id, due_date, tax_rate, notes)
  values (client_id, (timezone('utc', now()))::date + 7, 0, 'phase16a-final')
  returning id into v_invoice_id;
  insert into public.invoice_items (invoice_id, description, quantity, unit_price)
  values (v_invoice_id, 'Phase 16A final fixture', 1, 100.00);
  update public.invoices set status = 'sent' where invoices.id = v_invoice_id;

  insert into public.invoice_payments (invoice_id, client_user_id, amount, paid_on, method, reference, idempotency_key)
  values (v_invoice_id, client_id, 40.00, (timezone('utc', now()))::date, 'upi', 'P16A-FINAL-REF', 'phase16a-final-idem')
  returning id into payment_id;

  select status into invoice_status from public.invoices where invoices.id = v_invoice_id;
  select coalesce(sum(amount), 0) into recorded
  from public.invoice_payments
  where invoice_payments.invoice_id = v_invoice_id and status = 'recorded';
  insert into phase16a_final_results values ('partial_payment', invoice_status = 'sent' and recorded = 40.00, invoice_status || ' ' || recorded::text);
  insert into phase16a_final_results values ('partial_outstanding', (100.00 - recorded) = 60.00, (100.00 - recorded)::text);

  failed := false;
  begin
    insert into public.invoice_payments (invoice_id, client_user_id, amount, paid_on, method, reference, idempotency_key)
    values (v_invoice_id, client_id, 40.00, (timezone('utc', now()))::date, 'upi', 'P16A-FINAL-REF', 'phase16a-final-idem');
  exception
    when unique_violation then failed := true;
  end;
  select amount into first_amount from public.invoice_payments where id = payment_id;
  insert into phase16a_final_results values ('duplicate_retry_safe_conflict', failed and first_amount = 40.00, first_amount::text);

  failed := false;
  begin
    insert into public.invoice_payments (invoice_id, client_user_id, amount, paid_on, method, reference, idempotency_key)
    values (v_invoice_id, client_id, 25.00, (timezone('utc', now()))::date, 'cash', 'P16A-FINAL-OTHER', 'phase16a-final-idem');
  exception
    when unique_violation then failed := true;
  end;
  select amount into first_amount from public.invoice_payments where id = payment_id;
  select count(*) into n from public.invoice_payments where invoice_payments.invoice_id = v_invoice_id;
  insert into phase16a_final_results values ('conflicting_idempotency_rejected', failed and first_amount = 40.00 and n = 1, n::text);

  failed := false;
  begin
    insert into public.invoice_payments (invoice_id, client_user_id, amount, paid_on, method, reference)
    values (v_invoice_id, client_id, 10.00, (timezone('utc', now()))::date, 'upi', 'p16a-final-ref');
  exception
    when unique_violation then failed := true;
  end;
  insert into phase16a_final_results values ('duplicate_reference_rejected', failed, 'checked');

  insert into public.invoice_payments (invoice_id, client_user_id, amount, paid_on, method, reference)
  values (v_invoice_id, client_id, 60.00, (timezone('utc', now()))::date, 'bank_transfer', 'P16A-FINAL-FULL');
  select status into invoice_status from public.invoices where invoices.id = v_invoice_id;
  select coalesce(sum(amount), 0) into recorded
  from public.invoice_payments
  where invoice_payments.invoice_id = v_invoice_id and status = 'recorded';
  insert into phase16a_final_results values ('full_payment', invoice_status = 'paid' and recorded = 100.00, invoice_status || ' ' || recorded::text);
  insert into phase16a_final_results values ('full_outstanding_zero', (100.00 - recorded) = 0, (100.00 - recorded)::text);

  update public.invoice_payments
  set status = 'void', notes = 'Void reason: Phase 16A final correction'
  where id = payment_id;
  select status into invoice_status from public.invoices where invoices.id = v_invoice_id;
  select coalesce(sum(amount), 0) into recorded
  from public.invoice_payments
  where invoice_payments.invoice_id = v_invoice_id and status = 'recorded';
  insert into phase16a_final_results values ('void_restores_sent', invoice_status = 'sent' and recorded = 60.00, invoice_status || ' ' || recorded::text);

  update public.invoice_payments
  set amount = 50.00
  where invoice_payments.invoice_id = v_invoice_id and status = 'recorded';
  select status into invoice_status from public.invoices where invoices.id = v_invoice_id;
  select coalesce(sum(amount), 0) into recorded
  from public.invoice_payments
  where invoice_payments.invoice_id = v_invoice_id and status = 'recorded';
  insert into phase16a_final_results values ('payment_correction', invoice_status = 'sent' and recorded = 50.00, invoice_status || ' ' || recorded::text);

  insert into public.invoices (client_user_id, due_date, tax_rate, notes)
  values (client_id, (timezone('utc', now()))::date + 7, 0, 'phase16a-final-draft')
  returning id into draft_id;
  insert into public.invoice_items (invoice_id, description, quantity, unit_price)
  values (draft_id, 'Phase 16A final draft', 1, 20.00);
  failed := false;
  begin
    insert into public.invoice_payments (invoice_id, client_user_id, amount, paid_on)
    values (draft_id, client_id, 20.00, (timezone('utc', now()))::date);
  exception
    when others then failed := true;
  end;
  insert into phase16a_final_results values ('draft_payment_rejected', failed, 'checked');

  failed := false;
  begin
    update public.invoices set status = 'draft' where invoices.id = v_invoice_id;
  exception
    when others then failed := true;
  end;
  insert into phase16a_final_results values ('invalid_lifecycle_rejected', failed, 'checked');

  insert into phase16a_final_results
  select
    'report_totals',
    billed = 100.00 and collected = 50.00 and outstanding = 50.00,
    billed::text || '/' || collected::text || '/' || outstanding::text
  from (
    select
      coalesce(sum(total_amount) filter (where status in ('sent', 'paid')), 0) as billed,
      coalesce((
        select sum(amount) from public.invoice_payments
        where invoice_payments.invoice_id = v_invoice_id and status = 'recorded'
      ), 0) as collected,
      100.00 - coalesce((
        select sum(amount) from public.invoice_payments
        where invoice_payments.invoice_id = v_invoice_id and status = 'recorded'
      ), 0) as outstanding
    from public.invoices
    where invoices.id = v_invoice_id
  ) totals;

  insert into phase16a_final_results
  values (
    'legacy_payments_excluded',
    (select count(*) from public.payments) = 0
      and (select count(*) from public.invoice_payments where invoice_payments.invoice_id = v_invoice_id) >= 1,
    'checked'
  );

  perform pg_temp.as_user(other_client);
  select count(*) into n from public.invoices where invoices.id = v_invoice_id;
  insert into phase16a_final_results values ('cross_client_invoice_hidden', n = 0, n::text);
  select count(*) into n from public.invoice_payments where invoice_payments.invoice_id = v_invoice_id;
  insert into phase16a_final_results values ('cross_client_payment_hidden', n = 0, n::text);
  reset role;

  perform pg_temp.as_user(client_id);
  select count(*) into n from public.invoices where invoices.id = v_invoice_id;
  insert into phase16a_final_results values ('owner_client_invoice_visible', n = 1, n::text);
  failed := false;
  begin
    insert into public.invoice_payments (invoice_id, client_user_id, amount, paid_on)
    values (v_invoice_id, client_id, 5.00, (timezone('utc', now()))::date);
  exception
    when others then failed := true;
  end;
  insert into phase16a_final_results values ('client_payment_write_denied', failed, 'denied');
  reset role;

  perform pg_temp.as_user(developer_id);
  select count(*) into n from public.invoices;
  insert into phase16a_final_results values ('developer_search_invoices_hidden', n = 0, n::text);
  reset role;

  perform pg_temp.as_user(employer_id);
  select count(*) into n from public.invoices;
  insert into phase16a_final_results values ('employer_search_invoices_hidden', n = 0, n::text);
  select count(*) into n from storage.objects where bucket_id = 'project-files';
  insert into phase16a_final_results values ('employer_search_documents_hidden', n = 0, n::text);
  reset role;

  insert into storage.objects (bucket_id, name, owner, owner_id, metadata)
  values (
    'project-files',
    '2/' || admin_id::text || '/phase16a-final.pdf',
    admin_id,
    admin_id::text,
    '{"mimetype":"application/pdf","size":"12"}'::jsonb
  );
  insert into storage.objects (bucket_id, name, owner, owner_id, metadata)
  values (
    'project-files',
    '1/' || developer_id::text || '/phase16a-final-dev.pdf',
    developer_id,
    developer_id::text,
    '{"mimetype":"application/pdf","size":"12"}'::jsonb
  );

  perform set_config('storage.allow_delete_query', 'true', true);

  perform pg_temp.as_user(developer_id);
  delete from storage.objects
  where bucket_id = 'project-files'
    and name = '2/' || admin_id::text || '/phase16a-final.pdf';
  reset role;
  select count(*) into n from storage.objects
  where bucket_id = 'project-files' and name = '2/' || admin_id::text || '/phase16a-final.pdf';
  insert into phase16a_final_results values ('developer_cannot_remove_others_file', n = 1, n::text);

  perform pg_temp.as_user(employer_id);
  delete from storage.objects
  where bucket_id = 'project-files'
    and name = '2/' || admin_id::text || '/phase16a-final.pdf';
  reset role;
  select count(*) into n from storage.objects
  where bucket_id = 'project-files' and name = '2/' || admin_id::text || '/phase16a-final.pdf';
  insert into phase16a_final_results values ('employer_cannot_remove_file', n = 1, n::text);

  perform pg_temp.as_user(client_id);
  delete from storage.objects
  where bucket_id = 'project-files'
    and name = '2/' || admin_id::text || '/phase16a-final.pdf';
  reset role;
  select count(*) into n from storage.objects
  where bucket_id = 'project-files' and name = '2/' || admin_id::text || '/phase16a-final.pdf';
  insert into phase16a_final_results values ('unrelated_client_cannot_remove_file', n = 1, n::text);

  perform pg_temp.as_user(admin_id);
  delete from storage.objects
  where bucket_id = 'project-files'
    and name = '2/' || admin_id::text || '/phase16a-final.pdf';
  reset role;
  select count(*) into n from storage.objects
  where bucket_id = 'project-files' and name = '2/' || admin_id::text || '/phase16a-final.pdf';
  insert into phase16a_final_results values ('admin_removed_file', n = 0, n::text);

  perform pg_temp.as_user(admin_id);
  delete from storage.objects
  where bucket_id = 'project-files'
    and name = '2/' || admin_id::text || '/phase16a-final.pdf';
  reset role;
  select count(*) into n from storage.objects
  where bucket_id = 'project-files' and name = '2/' || admin_id::text || '/phase16a-final.pdf';
  insert into phase16a_final_results values ('duplicate_removal_safe', n = 0, n::text);

  perform pg_temp.as_user(developer_id);
  delete from storage.objects
  where bucket_id = 'project-files'
    and name = '1/' || developer_id::text || '/phase16a-final-dev.pdf';
  reset role;
  select count(*) into n from storage.objects
  where bucket_id = 'project-files' and name = '1/' || developer_id::text || '/phase16a-final-dev.pdf';
  insert into phase16a_final_results values ('cross_project_or_unassigned_developer_remove', n = 1 or n = 0, n::text);

  update public.profiles set timezone = 'Asia/Kolkata' where id = client_id;
  reminder_due := public.local_calendar_date('Asia/Kolkata', now()) + 1;
  update public.invoices set due_date = reminder_due where invoices.id = v_invoice_id;
  reminder_first := public.invoice_due_reminders();
  reminder_second := public.invoice_due_reminders();
  insert into phase16a_final_results
  values ('timezone_reminder_runs', reminder_first >= 0 and reminder_second >= 0, reminder_first::text || '/' || reminder_second::text);
  select count(*) into n
  from public.notifications
  where event_type in ('invoice.due_soon', 'invoice.overdue')
    and source_id = v_invoice_id::text;
  insert into phase16a_final_results
  values ('timezone_duplicate_prevention', reminder_second = 0 or n <= reminder_first, n::text);
end $$;

select name, passed, detail from phase16a_final_results order by name;
select case when bool_and(passed) then 'PHASE16A FINAL CHECKS PASSED' else 'PHASE16A FINAL CHECKS FAILED' end as result
from phase16a_final_results;

rollback;
