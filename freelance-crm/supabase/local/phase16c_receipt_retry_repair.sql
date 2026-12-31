-- Phase 16C repair for already-installed receipt schemas.
-- Replaces eligibility and retry so exhausted generation can be retried
-- without creating a second open job. Safe to rerun. Does not drop receipts.

begin;

do $$
begin
  if to_regclass('public.payment_receipts') is null
    or to_regclass('public.payment_receipt_jobs') is null then
    raise exception 'Phase 16C receipt schema is not installed.';
  end if;
end $$;

create or replace function public.payment_receipt_eligible(p_verified_event_id uuid)
returns boolean
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  event_row public.payment_verified_events%rowtype;
  capture_row public.payment_captures%rowtype;
  payment_row public.invoice_payments%rowtype;
begin
  select * into event_row from public.payment_verified_events where id = p_verified_event_id;
  if not found then
    return false;
  end if;
  select * into capture_row from public.payment_captures where id = event_row.payment_capture_id;
  if not found or capture_row.recorded is not true or capture_row.invoice_payment_id is distinct from event_row.invoice_payment_id then
    return false;
  end if;
  select * into payment_row from public.invoice_payments where id = event_row.invoice_payment_id;
  if not found or payment_row.status is distinct from 'recorded' then
    return false;
  end if;
  if payment_row.invoice_id is distinct from event_row.invoice_id
    or payment_row.client_user_id is distinct from event_row.client_user_id
    or capture_row.invoice_id is distinct from event_row.invoice_id
    or capture_row.client_user_id is distinct from event_row.client_user_id then
    return false;
  end if;
  return event_row.receipt_status in ('pending_phase_16c', 'pending', 'processing', 'retryable_failed', 'terminal_failed', 'generated');
end;
$$;

create or replace function public.retry_payment_receipt(p_receipt_id uuid)
returns public.payment_receipts
language plpgsql
security definer
set search_path = public
as $$
declare
  receipt_row public.payment_receipts%rowtype;
begin
  if not public.is_admin() or public.profile_status() is distinct from 'active' then
    raise exception 'Only an active administrator can retry receipt generation.';
  end if;
  select * into receipt_row from public.payment_receipts where id = p_receipt_id for update;
  if not found then
    raise exception 'The receipt was not found.';
  end if;
  if receipt_row.receipt_status = 'generated' then
    return receipt_row;
  end if;
  if receipt_row.receipt_status not in ('retryable_failed', 'terminal_failed', 'pending') then
    raise exception 'This receipt is not eligible for retry.';
  end if;
  if not public.payment_receipt_eligible(receipt_row.payment_verified_event_id) then
    raise exception 'This payment is not eligible for a receipt.';
  end if;

  update public.payment_receipts
  set receipt_status = 'pending', last_error = null
  where id = receipt_row.id
  returning * into receipt_row;
  update public.payment_verified_events
  set receipt_status = 'pending'
  where id = receipt_row.payment_verified_event_id;

  update public.payment_receipt_jobs
  set status = 'pending',
      next_attempt_at = timezone('utc', now()),
      lease_until = null,
      last_error = null
  where id = (
    select job.id
    from public.payment_receipt_jobs job
    where job.payment_receipt_id = receipt_row.id
      and job.status in ('failed', 'exhausted', 'pending', 'running')
    order by job.created_at desc
    limit 1
  )
    and not exists (
      select 1 from public.payment_receipt_jobs open_job
      where open_job.payment_receipt_id = receipt_row.id
        and open_job.status in ('pending', 'running')
        and open_job.id is distinct from payment_receipt_jobs.id
    );

  insert into public.payment_receipt_jobs (payment_receipt_id, status, next_attempt_at)
  select receipt_row.id, 'pending', timezone('utc', now())
  where not exists (
    select 1 from public.payment_receipt_jobs job
    where job.payment_receipt_id = receipt_row.id
      and job.status in ('pending', 'running')
  );

  insert into public.payment_audit_events (actor_id, action, entity_table, entity_id, detail)
  values (auth.uid(), 'receipt_retry_requested', 'payment_receipts', receipt_row.id::text, receipt_row.receipt_number);

  return receipt_row;
end;
$$;

revoke all on function public.payment_receipt_eligible(uuid) from public, anon, authenticated;
grant execute on function public.payment_receipt_eligible(uuid) to postgres, service_role;
revoke all on function public.retry_payment_receipt(uuid) from public, anon;
grant execute on function public.retry_payment_receipt(uuid) to authenticated, postgres, service_role;

commit;
