-- Rollback for Phase 16A invoice payment idempotency.
-- Demonstrate rollback only on freelance_crm_concurrency_test.

begin;

drop index if exists public.invoice_payments_recorded_reference_uidx;
drop index if exists public.invoice_payments_idempotency_uidx;

alter table public.invoice_payments
  drop constraint if exists invoice_payments_idempotency_key_check;

alter table public.invoice_payments
  drop column if exists idempotency_key;

commit;
