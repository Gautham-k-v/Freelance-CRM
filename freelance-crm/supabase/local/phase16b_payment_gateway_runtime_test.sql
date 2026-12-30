-- Phase 16B foundation checks. Ends with ROLLBACK.
-- Does not print emails, tokens, secrets, or original message bodies.

begin;

create temporary table phase16b_foundation_results (
  name text primary key,
  passed boolean not null,
  detail text
);

do $$
declare
  failed boolean;
  n integer;
begin
  insert into phase16b_foundation_results values
    ('tables',
     to_regclass('public.payment_requests') is not null
       and to_regclass('public.payment_orders') is not null
       and to_regclass('public.payment_attempts') is not null
       and to_regclass('public.payment_captures') is not null
       and to_regclass('public.payment_refunds') is not null
       and to_regclass('public.payment_webhook_events') is not null
       and to_regclass('public.payment_reconciliations') is not null
       and to_regclass('public.payment_verified_events') is not null
       and to_regclass('public.payment_audit_events') is not null,
     'gateway tables exist');

  insert into phase16b_foundation_results values
    ('invoice_payments_preserved',
     to_regclass('public.invoice_payments') is not null
       and to_regclass('public.salary_records') is not null
       and to_regclass('public.payments') is not null,
     'existing financial tables remain');

  begin
    perform public.payment_amount_to_paise(0);
    failed := false;
  exception when others then
    failed := true;
  end;
  insert into phase16b_foundation_results values ('reject_zero', failed, 'zero amount rejected');

  begin
    perform public.payment_amount_to_paise(-1);
    failed := false;
  exception when others then
    failed := true;
  end;
  insert into phase16b_foundation_results values ('reject_negative', failed, 'negative amount rejected');

  begin
    perform public.payment_amount_to_paise(1.001);
    failed := false;
  exception when others then
    failed := true;
  end;
  insert into phase16b_foundation_results values ('reject_precision', failed, 'sub-paise amount rejected');

  insert into phase16b_foundation_results values
    ('paise_conversion',
     public.payment_amount_to_paise(12.34) = 1234
       and public.payment_paise_to_amount(1234) = 12.34,
     'rupees convert to paise exactly');

  insert into phase16b_foundation_results values
    ('rls_enabled',
     (select relrowsecurity from pg_class where oid = 'public.payment_requests'::regclass)
       and (select relrowsecurity from pg_class where oid = 'public.payment_webhook_events'::regclass),
     'row level security enabled');

  select count(*) into n
  from pg_policies
  where tablename = 'payment_requests'
    and policyname = 'payment_requests_select';
  insert into phase16b_foundation_results values ('request_select_policy', n = 1, 'request select policy exists');

  insert into phase16b_foundation_results values
    ('no_authenticated_insert',
     not has_table_privilege('authenticated', 'public.payment_requests', 'insert'),
     'authenticated cannot insert payment requests directly');
end $$;

select name, passed, detail
from phase16b_foundation_results
order by name;

do $$
begin
  if exists (select 1 from phase16b_foundation_results where not passed) then
    raise exception 'Phase 16B foundation checks failed.';
  end if;
end $$;

rollback;
