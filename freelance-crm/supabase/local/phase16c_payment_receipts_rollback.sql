-- Phase 16C receipt rollback.
-- Demonstrate only on freelance_crm_concurrency_test.
-- Do not run this file on working-local or a database that must retain generated receipts.

begin;

do $$
begin
  if current_database() <> 'freelance_crm_concurrency_test' then
    raise exception 'Phase 16C rollback is allowed only on freelance_crm_concurrency_test.';
  end if;
  if exists (select 1 from public.payment_receipts where receipt_status = 'generated') then
    raise exception 'Rollback refused because generated receipts exist. Use forward recovery instead.';
  end if;
end $$;

drop trigger if exists payment_verified_events_enqueue_receipt on public.payment_verified_events;
drop function if exists public.payment_verified_events_enqueue_receipt();
drop function if exists public.authorize_payment_receipt_download(uuid);
drop function if exists public.retry_payment_receipt(uuid);
drop function if exists public.fail_payment_receipt(uuid, text);
drop function if exists public.finish_payment_receipt(uuid, text, text, integer);
drop function if exists public.claim_payment_receipt_jobs(integer);
drop function if exists public.recover_stale_payment_receipt_jobs();
drop function if exists public.release_payment_receipt_lock();
drop function if exists public.try_payment_receipt_lock();
drop function if exists public.enqueue_pending_payment_receipts();
drop function if exists public.ensure_payment_receipt(uuid);
drop function if exists public.payment_receipt_eligible(uuid);

drop table if exists public.payment_receipt_jobs;
drop table if exists public.payment_receipt_lease;
drop table if exists public.payment_receipts;
drop sequence if exists public.payment_receipt_number_seq;

update public.payment_verified_events
set receipt_status = 'pending_phase_16c'
where receipt_status is distinct from 'pending_phase_16c';

alter table public.payment_verified_events
  drop constraint if exists payment_verified_events_receipt_status_check;
alter table public.payment_verified_events
  add constraint payment_verified_events_receipt_status_check check (
    receipt_status = 'pending_phase_16c'
  );

alter table public.workspace_settings
  drop constraint if exists workspace_settings_business_name_check,
  drop constraint if exists workspace_settings_business_email_check,
  drop constraint if exists workspace_settings_business_phone_check,
  drop constraint if exists workspace_settings_business_address_check,
  drop constraint if exists workspace_settings_business_logo_path_check;

alter table public.workspace_settings
  drop column if exists business_name,
  drop column if exists business_email,
  drop column if exists business_phone,
  drop column if exists business_address,
  drop column if exists business_logo_path;

commit;
