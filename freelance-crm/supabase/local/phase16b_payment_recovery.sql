-- Phase 16B-D: authoritative payment recovery, failed-attempt persistence, and durable jobs.
-- Apply after supabase/local/phase16b_refunds_notifications.sql.
-- Do not run this file on hosted Supabase.

begin;

alter table public.payment_reconciliations drop constraint if exists payment_reconciliations_kind_check;
alter table public.payment_reconciliations
  add constraint payment_reconciliations_kind_check check (
    kind in (
      'lost_order_response',
      'unallocated_capture',
      'delayed_capture',
      'refund_uncertain',
      'verification_interrupted',
      'amount_mismatch'
    )
  );

create table if not exists public.payment_recovery_jobs (
  id uuid primary key default gen_random_uuid(),
  payment_request_id uuid not null,
  payment_order_id uuid,
  reason text not null,
  status text not null default 'pending',
  attempt_count integer not null default 0,
  max_attempts integer not null default 8,
  next_attempt_at timestamptz not null default timezone('utc', now()),
  last_error text,
  created_at timestamptz not null default timezone('utc', now()),
  updated_at timestamptz not null default timezone('utc', now()),
  constraint payment_recovery_jobs_payment_request_id_fkey
    foreign key (payment_request_id) references public.payment_requests (id) on delete restrict,
  constraint payment_recovery_jobs_payment_order_id_fkey
    foreign key (payment_order_id) references public.payment_orders (id) on delete restrict,
  constraint payment_recovery_jobs_reason_check check (
    reason in (
      'checkout_failure',
      'checkout_dismissed',
      'lost_callback',
      'webhook_missing',
      'authorized_uncaptured',
      'refund_pending',
      'uncertain_provider',
      'stale_open_order'
    )
  ),
  constraint payment_recovery_jobs_status_check check (
    status in ('pending', 'running', 'succeeded', 'failed', 'exhausted')
  ),
  constraint payment_recovery_jobs_attempt_count_check check (attempt_count >= 0),
  constraint payment_recovery_jobs_max_attempts_check check (max_attempts between 1 and 12),
  constraint payment_recovery_jobs_last_error_check check (
    last_error is null or char_length(last_error) between 1 and 200
  )
);

create unique index if not exists payment_recovery_jobs_open_uidx
  on public.payment_recovery_jobs (payment_request_id)
  where status in ('pending', 'running');

create index if not exists payment_recovery_jobs_due_idx
  on public.payment_recovery_jobs (next_attempt_at)
  where status = 'pending';

create table if not exists public.payment_recovery_lease (
  id integer primary key,
  locked_until timestamptz,
  owner text,
  constraint payment_recovery_lease_id_check check (id = 1)
);

insert into public.payment_recovery_lease (id, locked_until, owner)
values (1, null, null)
on conflict (id) do nothing;

drop trigger if exists payment_recovery_jobs_touch_updated_at on public.payment_recovery_jobs;
create trigger payment_recovery_jobs_touch_updated_at
  before update on public.payment_recovery_jobs
  for each row execute function public.touch_updated_at();

alter table public.payment_recovery_jobs enable row level security;
alter table public.payment_recovery_lease enable row level security;

revoke all on table public.payment_recovery_jobs from anon, public, authenticated, service_role;
revoke all on table public.payment_recovery_lease from anon, public, authenticated, service_role;
grant select on table public.payment_recovery_jobs to authenticated;
grant select, insert, update, delete on table public.payment_recovery_jobs to service_role;

drop policy if exists payment_recovery_jobs_select on public.payment_recovery_jobs;
create policy payment_recovery_jobs_select on public.payment_recovery_jobs
  for select to authenticated
  using (public.is_admin() and public.profile_status() = 'active');

create or replace function public.mark_razorpay_payment_failed(
  p_razorpay_payment_id text,
  p_razorpay_order_id text,
  p_amount_paise integer,
  p_error_code text,
  p_error_description text
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  order_row public.payment_orders%rowtype;
  existing public.payment_attempts%rowtype;
  amount_paise integer;
begin
  if p_razorpay_payment_id is null or p_razorpay_order_id is null then
    return;
  end if;

  select * into order_row
  from public.payment_orders
  where razorpay_order_id = p_razorpay_order_id
  for update;
  if not found then
    return;
  end if;

  amount_paise := coalesce(p_amount_paise, order_row.amount_paise);
  if amount_paise is distinct from order_row.amount_paise then
    insert into public.payment_reconciliations (kind, payment_request_id, payment_order_id, invoice_id, detail)
    values ('amount_mismatch', order_row.payment_request_id, order_row.id, order_row.invoice_id, p_razorpay_payment_id);
    return;
  end if;

  select * into existing
  from public.payment_attempts
  where razorpay_payment_id = p_razorpay_payment_id;
  if found and existing.status = 'captured' then
    return;
  end if;

  insert into public.payment_attempts (
    payment_order_id, payment_request_id, razorpay_payment_id, amount_paise, currency, status, error_code, error_description
  ) values (
    order_row.id,
    order_row.payment_request_id,
    p_razorpay_payment_id,
    order_row.amount_paise,
    'INR',
    'failed',
    nullif(left(coalesce(p_error_code, ''), 80), ''),
    nullif(left(coalesce(p_error_description, ''), 200), '')
  )
  on conflict (razorpay_payment_id) do update
    set status = case
          when public.payment_attempts.status = 'captured' then public.payment_attempts.status
          else 'failed'
        end,
        error_code = coalesce(excluded.error_code, public.payment_attempts.error_code),
        error_description = coalesce(excluded.error_description, public.payment_attempts.error_description),
        updated_at = timezone('utc', now())
    where public.payment_attempts.status is distinct from 'captured';

  update public.payment_orders
  set status = 'attempted'
  where id = order_row.id
    and status in ('created', 'attempted', 'uncertain');

  update public.payment_requests
  set status = 'payment_attempted'
  where id = order_row.payment_request_id
    and status in ('pending', 'order_created', 'payment_attempted', 'failed');
end;
$$;

create or replace function public.record_razorpay_payment_attempt(
  p_razorpay_payment_id text,
  p_razorpay_order_id text,
  p_amount_paise integer,
  p_currency text,
  p_method text,
  p_provider_status text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  order_row public.payment_orders%rowtype;
  existing public.payment_attempts%rowtype;
  next_status text;
begin
  if p_razorpay_payment_id is null or p_razorpay_order_id is null then
    raise exception 'The provider payment attempt could not be recorded.';
  end if;
  if p_currency is distinct from 'INR' then
    raise exception 'Only INR payments can be recorded.';
  end if;
  if p_provider_status not in ('created', 'authorized', 'failed') then
    raise exception 'Only an uncaptured provider attempt can be stored here.';
  end if;

  select * into order_row
  from public.payment_orders
  where razorpay_order_id = p_razorpay_order_id
  for update;
  if not found then
    raise exception 'The provider order is not recognized.';
  end if;
  if order_row.amount_paise is distinct from p_amount_paise then
    raise exception 'The payment amount does not match the stored order.';
  end if;

  select * into existing
  from public.payment_attempts
  where razorpay_payment_id = p_razorpay_payment_id;
  if found and existing.status = 'captured' then
    return jsonb_build_object('stored', true, 'duplicate', true, 'status', 'captured');
  end if;
  if found and existing.status = 'failed' and p_provider_status is distinct from 'failed' then
    return jsonb_build_object('stored', true, 'duplicate', true, 'status', existing.status);
  end if;

  next_status := p_provider_status;
  insert into public.payment_attempts (
    payment_order_id, payment_request_id, razorpay_payment_id, amount_paise, currency, status, method
  ) values (
    order_row.id,
    order_row.payment_request_id,
    p_razorpay_payment_id,
    order_row.amount_paise,
    'INR',
    next_status,
    nullif(btrim(coalesce(p_method, '')), '')
  )
  on conflict (razorpay_payment_id) do update
    set status = case
          when public.payment_attempts.status = 'captured' then public.payment_attempts.status
          when public.payment_attempts.status = 'failed' then public.payment_attempts.status
          else excluded.status
        end,
        method = coalesce(excluded.method, public.payment_attempts.method),
        updated_at = timezone('utc', now());

  update public.payment_orders
  set status = 'attempted'
  where id = order_row.id
    and status in ('created', 'attempted', 'uncertain');

  if next_status = 'authorized' then
    update public.payment_requests
    set status = 'payment_authorized'
    where id = order_row.payment_request_id
      and status in ('pending', 'order_created', 'payment_attempted', 'payment_authorized', 'failed');
  else
    update public.payment_requests
    set status = 'payment_attempted'
    where id = order_row.payment_request_id
      and status in ('pending', 'order_created', 'payment_attempted', 'failed');
  end if;

  return jsonb_build_object('stored', true, 'duplicate', found, 'status', next_status);
end;
$$;

create or replace function public.enqueue_payment_recovery_job(
  p_request_id uuid,
  p_reason text
)
returns public.payment_recovery_jobs
language plpgsql
security definer
set search_path = public
as $$
declare
  request_row public.payment_requests%rowtype;
  order_row public.payment_orders%rowtype;
  job_row public.payment_recovery_jobs%rowtype;
begin
  if p_reason is null then
    raise exception 'A recovery reason is required.';
  end if;

  select * into request_row from public.payment_requests where id = p_request_id;
  if not found then
    raise exception 'This payment request is unavailable.';
  end if;

  if auth.role() is distinct from 'service_role' and current_user is distinct from 'postgres' then
    if public.profile_status() is distinct from 'active' then
      raise exception 'This payment request is unavailable.';
    end if;
    if public.is_admin() is not true
      and not (public.app_role() = 'client' and request_row.client_user_id = auth.uid()) then
      raise exception 'This payment request is unavailable.';
    end if;
  end if;

  select * into job_row
  from public.payment_recovery_jobs
  where payment_request_id = request_row.id
    and status in ('pending', 'running')
  for update;
  if found then
    return job_row;
  end if;

  select * into order_row
  from public.payment_orders
  where payment_request_id = request_row.id
  order by created_at desc
  limit 1;

  insert into public.payment_recovery_jobs (
    payment_request_id, payment_order_id, reason, status, next_attempt_at
  ) values (
    request_row.id, order_row.id, p_reason, 'pending', timezone('utc', now())
  )
  returning * into job_row;
  return job_row;
end;
$$;

create or replace function public.enqueue_stale_payment_recovery_jobs()
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  inserted integer := 0;
begin
  if auth.role() is distinct from 'service_role' and current_user is distinct from 'postgres' then
    raise exception 'The payment recovery worker is limited to a trusted worker.';
  end if;

  insert into public.payment_recovery_jobs (payment_request_id, payment_order_id, reason, status, next_attempt_at)
  select request_row.id, order_row.id, 'stale_open_order', 'pending', timezone('utc', now())
  from public.payment_requests request_row
  join public.payment_orders order_row on order_row.payment_request_id = request_row.id
  where request_row.status in ('order_created', 'payment_attempted', 'payment_authorized', 'verification_pending', 'failed')
    and order_row.status in ('created', 'attempted', 'uncertain')
    and order_row.razorpay_order_id is not null
    and order_row.updated_at < timezone('utc', now()) - interval '2 minutes'
    and not exists (
      select 1
      from public.payment_recovery_jobs job
      where job.payment_request_id = request_row.id
        and job.status in ('pending', 'running')
    )
    and not exists (
      select 1
      from public.payment_recovery_jobs job
      where job.payment_request_id = request_row.id
        and job.created_at > timezone('utc', now()) - interval '10 minutes'
        and job.status in ('succeeded', 'exhausted')
    );
  get diagnostics inserted = row_count;
  return inserted;
end;
$$;

create or replace function public.try_payment_recovery_lock()
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  updated_id integer;
begin
  if auth.role() is distinct from 'service_role' and current_user is distinct from 'postgres' then
    raise exception 'The payment recovery lock is limited to a trusted worker.';
  end if;
  update public.payment_recovery_lease
    set locked_until = timezone('utc', now()) + interval '90 seconds',
        owner = 'payment-recovery'
  where payment_recovery_lease.id = 1
    and (
      payment_recovery_lease.locked_until is null
      or payment_recovery_lease.locked_until < timezone('utc', now())
    )
  returning payment_recovery_lease.id into updated_id;
  return updated_id is not null;
end;
$$;

create or replace function public.release_payment_recovery_lock()
returns boolean
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.role() is distinct from 'service_role' and current_user is distinct from 'postgres' then
    raise exception 'The payment recovery lock is limited to a trusted worker.';
  end if;
  update public.payment_recovery_lease
    set locked_until = null, owner = null
  where id = 1;
  return true;
end;
$$;

create or replace function public.claim_payment_recovery_jobs(p_limit integer default 5)
returns setof public.payment_recovery_jobs
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.role() is distinct from 'service_role' and current_user is distinct from 'postgres' then
    raise exception 'The payment recovery worker is limited to a trusted worker.';
  end if;
  return query
  with due as (
    select job.id
    from public.payment_recovery_jobs job
    where job.status = 'pending'
      and job.next_attempt_at <= timezone('utc', now())
    order by job.next_attempt_at, job.created_at
    limit greatest(1, least(coalesce(p_limit, 5), 5))
    for update skip locked
  )
  update public.payment_recovery_jobs job
  set status = 'running',
      attempt_count = job.attempt_count + 1
  from due
  where job.id = due.id
  returning job.*;
end;
$$;

create or replace function public.finish_payment_recovery_job(
  p_job_id uuid,
  p_succeeded boolean,
  p_error text default null
)
returns public.payment_recovery_jobs
language plpgsql
security definer
set search_path = public
as $$
declare
  job_row public.payment_recovery_jobs%rowtype;
  delay interval;
begin
  if auth.role() is distinct from 'service_role' and current_user is distinct from 'postgres' then
    raise exception 'The payment recovery worker is limited to a trusted worker.';
  end if;

  select * into job_row from public.payment_recovery_jobs where id = p_job_id for update;
  if not found then
    raise exception 'The recovery job was not found.';
  end if;

  if p_succeeded then
    update public.payment_recovery_jobs
    set status = 'succeeded', last_error = null
    where id = job_row.id
    returning * into job_row;
    return job_row;
  end if;

  delay := case job_row.attempt_count
    when 1 then interval '30 seconds'
    when 2 then interval '2 minutes'
    when 3 then interval '5 minutes'
    when 4 then interval '15 minutes'
    else interval '30 minutes'
  end;

  update public.payment_recovery_jobs
  set status = case when job_row.attempt_count >= job_row.max_attempts then 'exhausted' else 'pending' end,
      next_attempt_at = timezone('utc', now()) + delay,
      last_error = nullif(left(coalesce(p_error, 'recovery_failed'), 200), '')
  where id = job_row.id
  returning * into job_row;
  return job_row;
end;
$$;

revoke all on function public.mark_razorpay_payment_failed(text, text, integer, text, text) from public, anon, authenticated;
revoke all on function public.record_razorpay_payment_attempt(text, text, integer, text, text, text) from public, anon, authenticated;
revoke all on function public.enqueue_payment_recovery_job(uuid, text) from public, anon;
revoke all on function public.enqueue_stale_payment_recovery_jobs() from public, anon, authenticated;
revoke all on function public.try_payment_recovery_lock() from public, anon, authenticated;
revoke all on function public.release_payment_recovery_lock() from public, anon, authenticated;
revoke all on function public.claim_payment_recovery_jobs(integer) from public, anon, authenticated;
revoke all on function public.finish_payment_recovery_job(uuid, boolean, text) from public, anon, authenticated;

grant execute on function public.mark_razorpay_payment_failed(text, text, integer, text, text) to service_role;
grant execute on function public.record_razorpay_payment_attempt(text, text, integer, text, text, text) to service_role;
grant execute on function public.enqueue_payment_recovery_job(uuid, text) to authenticated, service_role;
grant execute on function public.enqueue_stale_payment_recovery_jobs() to service_role;
grant execute on function public.try_payment_recovery_lock() to service_role;
grant execute on function public.release_payment_recovery_lock() to service_role;
grant execute on function public.claim_payment_recovery_jobs(integer) to service_role;
grant execute on function public.finish_payment_recovery_job(uuid, boolean, text) to service_role;

commit;
