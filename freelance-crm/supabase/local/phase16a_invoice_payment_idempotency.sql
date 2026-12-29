-- Phase 16A: prevent duplicate invoice payment recording.
-- Apply on working-local and the disposable comparator database only.
-- Do not run this file on hosted Supabase.
--
-- A recorded payment reference is unique per invoice.
-- An optional idempotency key makes a retried insert return the same conflict
-- instead of creating a second collection. Salary records and legacy
-- public.payments are unchanged.

begin;

do $$
begin
  if to_regclass('public.invoice_payments') is null then
    raise exception 'Phase 16A payment idempotency needs public.invoice_payments.';
  end if;
end $$;

alter table public.invoice_payments
  add column if not exists idempotency_key text;

alter table public.invoice_payments
  drop constraint if exists invoice_payments_idempotency_key_check;

alter table public.invoice_payments
  add constraint invoice_payments_idempotency_key_check
  check (
    idempotency_key is null
    or char_length(btrim(idempotency_key)) between 8 and 80
  );

create unique index if not exists invoice_payments_idempotency_uidx
  on public.invoice_payments (invoice_id, idempotency_key)
  where idempotency_key is not null;

create unique index if not exists invoice_payments_recorded_reference_uidx
  on public.invoice_payments (invoice_id, lower(reference))
  where reference is not null and status = 'recorded';

commit;
