-- Phase 16C receipt authorization checks. Ends with ROLLBACK.
-- Does not print emails, secrets, or storage URLs.

begin;

create temporary table phase16c_security_results (
  name text primary key,
  passed boolean not null,
  detail text
);

grant insert, select on phase16c_security_results to authenticated, anon;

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
  other_client_id uuid;
  developer_id uuid;
  employer_id uuid;
  pending_id uuid;
  own_receipt uuid;
  other_receipt uuid;
  n integer;
  failed boolean;
  payload jsonb;
begin
  select id into admin_id from public.profiles where role = 'admin' and status = 'active' order by created_at desc limit 1;
  select id into developer_id from public.profiles where role = 'developer' and status = 'active' limit 1;
  select id into employer_id from public.profiles where role = 'employer' and status = 'active' limit 1;
  select id into pending_id from public.profiles where status = 'pending_approval' limit 1;
  select client_user_id, id into client_id, own_receipt
  from public.payment_receipts
  where receipt_status = 'generated'
  order by created_at desc
  limit 1;
  select id into other_receipt
  from public.payment_receipts
  where client_user_id is distinct from client_id
    and receipt_status = 'generated'
  limit 1;
  select id into other_client_id
  from public.profiles
  where role = 'client' and status = 'active' and id is distinct from client_id
  limit 1;

  if admin_id is null or client_id is null or own_receipt is null or other_receipt is null then
    insert into phase16c_security_results values ('fixture_ready', false, 'missing generated receipts or roles');
    return;
  end if;
  insert into phase16c_security_results values ('fixture_ready', true, 'ready');

  perform pg_temp.as_user(admin_id);
  select count(*) into n from public.payment_receipts;
  insert into phase16c_security_results values ('admin_can_read_receipts', n >= 2, n::text);
  payload := public.authorize_payment_receipt_download(own_receipt);
  insert into phase16c_security_results values ('admin_can_authorize_download', payload->>'storage_path' is not null, 'authorized');
  reset role;

  perform pg_temp.as_user(client_id);
  select count(*) into n from public.payment_receipts where client_user_id is distinct from client_id;
  insert into phase16c_security_results values ('client_other_receipts_hidden', n = 0, n::text);
  select count(*) into n from public.payment_receipts where id = own_receipt;
  insert into phase16c_security_results values ('client_own_receipt_visible', n = 1, n::text);
  payload := public.authorize_payment_receipt_download(own_receipt);
  insert into phase16c_security_results values ('client_can_authorize_own_download', payload->>'receipt_id' = own_receipt::text, 'authorized');
  failed := false;
  begin
    perform public.authorize_payment_receipt_download(other_receipt);
  exception when others then
    failed := true;
  end;
  insert into phase16c_security_results values ('client_cannot_authorize_other_download', failed, 'denied');
  failed := false;
  begin
    perform public.retry_payment_receipt(own_receipt);
  exception when others then
    failed := true;
  end;
  insert into phase16c_security_results values ('client_cannot_retry', failed, 'denied');
  failed := false;
  begin
    insert into public.payment_receipts (receipt_number, payment_verified_event_id, payment_capture_id, invoice_payment_id, invoice_id, client_user_id, amount, amount_paise, invoice_total, previous_collected_amount, remaining_balance, payment_date, client_name, business_name)
    values ('RCT-2099-9999', own_receipt, own_receipt, own_receipt, own_receipt, client_id, 1, 100, 1, 0, 0, current_date, 'x', 'x');
  exception when others then
    failed := true;
  end;
  insert into phase16c_security_results values ('client_cannot_insert_receipt', failed, 'denied');
  reset role;

  if other_client_id is not null then
    perform pg_temp.as_user(other_client_id);
    select count(*) into n from public.payment_receipts where id = own_receipt;
    insert into phase16c_security_results values ('cross_client_receipt_hidden', n = 0, n::text);
    reset role;
  end if;

  perform pg_temp.as_user(developer_id);
  select count(*) into n from public.payment_receipts;
  insert into phase16c_security_results values ('developer_receipts_hidden', n = 0, n::text);
  failed := false;
  begin
    perform public.authorize_payment_receipt_download(own_receipt);
  exception when others then
    failed := true;
  end;
  insert into phase16c_security_results values ('developer_download_denied', failed, 'denied');
  reset role;

  perform pg_temp.as_user(employer_id);
  select count(*) into n from public.payment_receipts;
  insert into phase16c_security_results values ('employer_receipts_hidden', n = 0, n::text);
  reset role;

  reset role;
  perform set_config('request.jwt.claim.sub', '', true);
  perform set_config('request.jwt.claims', '', true);
  update public.profiles set status = 'inactive' where id = client_id;
  perform pg_temp.as_user(client_id);
  select count(*) into n from public.payment_receipts;
  insert into phase16c_security_results values ('inactive_receipts_hidden', n = 0, n::text);
  failed := false;
  begin
    perform public.authorize_payment_receipt_download(own_receipt);
  exception when others then
    failed := true;
  end;
  insert into phase16c_security_results values ('inactive_download_denied', failed, 'denied');
  reset role;
  perform set_config('request.jwt.claim.sub', '', true);
  perform set_config('request.jwt.claims', '', true);
  update public.profiles set status = 'active' where id = client_id;

  perform pg_temp.as_user(pending_id);
  select count(*) into n from public.payment_receipts;
  insert into phase16c_security_results values ('pending_receipts_hidden', n = 0, n::text);
  failed := false;
  begin
    perform public.authorize_payment_receipt_download(own_receipt);
  exception when others then
    failed := true;
  end;
  insert into phase16c_security_results values ('pending_download_denied', failed, 'denied');
  reset role;

  execute 'set local role anon';
  failed := false;
  begin
    select count(*) into n from public.payment_receipts;
    failed := n = 0;
  exception when others then
    failed := true;
  end;
  insert into phase16c_security_results values ('anon_receipts_denied', failed, 'denied');
  reset role;

  perform pg_temp.as_user(admin_id);
  failed := false;
  begin
    perform public.get_email_outbox_receipt_attachment(own_receipt);
  exception when others then
    failed := true;
  end;
  insert into phase16c_security_results values ('admin_cannot_read_attachment_rpc', failed, 'denied');
  reset role;
end;
$$;

select name, passed, detail from phase16c_security_results order by name;

do $$
begin
  if exists (select 1 from phase16c_security_results where not passed) then
    raise exception 'Phase 16C security checks failed.';
  end if;
end $$;

rollback;
