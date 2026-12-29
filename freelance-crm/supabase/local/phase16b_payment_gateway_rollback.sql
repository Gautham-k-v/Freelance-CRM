-- Phase 16B payment-gateway foundation rollback.
-- Demonstrate only on freelance_crm_concurrency_test.
-- Do not run this file on a database that contains legitimate payment records.

begin;

do $$
begin
  if current_database() <> 'freelance_crm_concurrency_test' then
    raise exception 'Phase 16B rollback is allowed only on freelance_crm_concurrency_test.';
  end if;
  if exists (select 1 from public.payment_captures)
    or exists (select 1 from public.payment_refunds)
    or exists (select 1 from public.invoice_payments) then
    raise exception 'Rollback refused because payment records exist. Use forward recovery instead.';
  end if;
end $$;

drop table if exists public.payment_verified_events;
drop table if exists public.payment_audit_events;
drop table if exists public.payment_reconciliations;
drop table if exists public.payment_webhook_events;
drop table if exists public.payment_refunds;
drop table if exists public.payment_captures;
drop table if exists public.payment_attempts;
drop table if exists public.payment_orders;
drop table if exists public.payment_requests;

drop function if exists public.invoice_reserved_amount(uuid);
drop function if exists public.invoice_outstanding_amount(uuid);
drop function if exists public.invoice_net_collected(uuid);
drop function if exists public.invoice_processed_refund_amount(uuid);
drop function if exists public.invoice_recorded_amount(uuid);
drop function if exists public.payment_paise_to_amount(integer);
drop function if exists public.payment_amount_to_paise(numeric);
drop function if exists public.payment_request_reserves(text);
drop sequence if exists public.payment_request_number_seq;

commit;
