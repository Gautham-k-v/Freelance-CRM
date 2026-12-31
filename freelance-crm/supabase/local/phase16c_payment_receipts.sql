-- Phase 16C: automatic payment receipt identity, snapshots, and durable jobs.
-- Apply after supabase/local/phase16b_payment_recovery.sql.
-- Do not run this file on hosted Supabase.
--
-- Client collections remain in public.invoice_payments.
-- payment_verified_events remains the durable Phase 16C input.
-- This file does not generate PDFs.

begin;

do $$
begin
  if to_regclass('public.payment_verified_events') is null
    or to_regclass('public.payment_captures') is null
    or to_regclass('public.invoice_payments') is null
    or to_regclass('public.payment_recovery_jobs') is null then
    raise exception 'Phase 16C needs the Phase 16B payment gateway and recovery schema.';
  end if;
  if to_regclass('public.payment_receipts') is not null then
    raise exception 'public.payment_receipts already exists. This file is meant to run once and did not change anything.';
  end if;
end $$;

alter table public.workspace_settings
  add column if not exists business_name text,
  add column if not exists business_email text,
  add column if not exists business_phone text,
  add column if not exists business_address text,
  add column if not exists business_logo_path text;

alter table public.workspace_settings
  drop constraint if exists workspace_settings_business_name_check,
  drop constraint if exists workspace_settings_business_email_check,
  drop constraint if exists workspace_settings_business_phone_check,
  drop constraint if exists workspace_settings_business_address_check,
  drop constraint if exists workspace_settings_business_logo_path_check;

alter table public.workspace_settings
  add constraint workspace_settings_business_name_check
    check (business_name is null or char_length(btrim(business_name)) between 1 and 120),
  add constraint workspace_settings_business_email_check
    check (business_email is null or char_length(btrim(business_email)) between 3 and 120),
  add constraint workspace_settings_business_phone_check
    check (business_phone is null or char_length(btrim(business_phone)) between 3 and 40),
  add constraint workspace_settings_business_address_check
    check (business_address is null or char_length(btrim(business_address)) between 1 and 300),
  add constraint workspace_settings_business_logo_path_check
    check (business_logo_path is null or char_length(btrim(business_logo_path)) between 1 and 200);

alter table public.payment_verified_events
  drop constraint if exists payment_verified_events_receipt_status_check;
alter table public.payment_verified_events
  add constraint payment_verified_events_receipt_status_check check (
    receipt_status in (
      'pending_phase_16c',
      'pending',
      'processing',
      'generated',
      'retryable_failed',
      'terminal_failed'
    )
  );

create sequence public.payment_receipt_number_seq;

create table public.payment_receipts (
  id uuid primary key default gen_random_uuid(),
  receipt_number text not null,
  payment_verified_event_id uuid not null,
  payment_capture_id uuid not null,
  invoice_payment_id uuid not null,
  invoice_id uuid not null,
  client_user_id uuid not null,
  payment_request_id uuid,
  receipt_status text not null default 'pending',
  currency text not null default 'INR',
  amount numeric(12,2) not null,
  amount_paise integer not null,
  invoice_total numeric(12,2) not null,
  previous_collected_amount numeric(12,2) not null,
  remaining_balance numeric(12,2) not null,
  payment_date date not null,
  payment_method text,
  razorpay_payment_id text,
  invoice_number text,
  request_number text,
  project_name text,
  client_name text not null,
  client_company text,
  client_address text,
  client_email text,
  business_name text not null,
  business_email text,
  business_phone text,
  business_address text,
  business_logo_path text,
  storage_bucket text,
  storage_path text,
  file_sha256 text,
  file_byte_size integer,
  generation_attempts integer not null default 0,
  last_error text,
  generated_at timestamptz,
  notification_id uuid,
  created_at timestamptz not null default timezone('utc', now()),
  updated_at timestamptz not null default timezone('utc', now()),
  constraint payment_receipts_receipt_number_key unique (receipt_number),
  constraint payment_receipts_verified_event_key unique (payment_verified_event_id),
  constraint payment_receipts_invoice_payment_key unique (invoice_payment_id),
  constraint payment_receipts_capture_key unique (payment_capture_id),
  constraint payment_receipts_verified_event_fkey
    foreign key (payment_verified_event_id) references public.payment_verified_events (id) on delete restrict,
  constraint payment_receipts_capture_fkey
    foreign key (payment_capture_id) references public.payment_captures (id) on delete restrict,
  constraint payment_receipts_invoice_payment_fkey
    foreign key (invoice_payment_id) references public.invoice_payments (id) on delete restrict,
  constraint payment_receipts_invoice_fkey
    foreign key (invoice_id) references public.invoices (id) on delete restrict,
  constraint payment_receipts_client_fkey
    foreign key (client_user_id) references public.clients (user_id) on delete restrict,
  constraint payment_receipts_request_fkey
    foreign key (payment_request_id) references public.payment_requests (id) on delete restrict,
  constraint payment_receipts_status_check check (
    receipt_status in ('pending', 'processing', 'generated', 'retryable_failed', 'terminal_failed')
  ),
  constraint payment_receipts_currency_check check (currency = 'INR'),
  constraint payment_receipts_amount_check check (amount > 0),
  constraint payment_receipts_amount_paise_check check (amount_paise >= 100),
  constraint payment_receipts_balance_check check (
    invoice_total >= 0 and previous_collected_amount >= 0 and remaining_balance >= 0
  ),
  constraint payment_receipts_number_check check (receipt_number ~ '^RCT-[0-9]{4}-[0-9]{4,}$'),
  constraint payment_receipts_attempts_check check (generation_attempts >= 0),
  constraint payment_receipts_error_check check (
    last_error is null or char_length(last_error) between 1 and 200
  ),
  constraint payment_receipts_storage_check check (
    storage_path is null
    or (
      storage_bucket = 'payment-receipts'
      and storage_path ~ '^receipts/[0-9a-f-]{36}/RCT-[0-9]{4}-[0-9]{4,}\.pdf$'
      and storage_path !~ '\.\.'
    )
  ),
  constraint payment_receipts_hash_check check (
    file_sha256 is null or file_sha256 ~ '^[a-f0-9]{64}$'
  ),
  constraint payment_receipts_size_check check (
    file_byte_size is null or (file_byte_size >= 1 and file_byte_size <= 5242880)
  )
);

create table public.payment_receipt_jobs (
  id uuid primary key default gen_random_uuid(),
  payment_receipt_id uuid not null,
  status text not null default 'pending',
  attempt_count integer not null default 0,
  max_attempts integer not null default 8,
  next_attempt_at timestamptz not null default timezone('utc', now()),
  lease_until timestamptz,
  last_error text,
  created_at timestamptz not null default timezone('utc', now()),
  updated_at timestamptz not null default timezone('utc', now()),
  constraint payment_receipt_jobs_receipt_fkey
    foreign key (payment_receipt_id) references public.payment_receipts (id) on delete restrict,
  constraint payment_receipt_jobs_status_check check (
    status in ('pending', 'running', 'succeeded', 'failed', 'exhausted')
  ),
  constraint payment_receipt_jobs_attempt_count_check check (attempt_count >= 0),
  constraint payment_receipt_jobs_max_attempts_check check (max_attempts between 1 and 12),
  constraint payment_receipt_jobs_error_check check (
    last_error is null or char_length(last_error) between 1 and 200
  )
);

create unique index payment_receipt_jobs_open_uidx
  on public.payment_receipt_jobs (payment_receipt_id)
  where status in ('pending', 'running');

create index payment_receipt_jobs_due_idx
  on public.payment_receipt_jobs (next_attempt_at)
  where status = 'pending';

create table public.payment_receipt_lease (
  id integer primary key,
  locked_until timestamptz,
  owner text,
  constraint payment_receipt_lease_id_check check (id = 1)
);

insert into public.payment_receipt_lease (id, locked_until, owner)
values (1, null, null);

create trigger payment_receipts_touch_updated_at
  before update on public.payment_receipts
  for each row execute function public.touch_updated_at();

create trigger payment_receipt_jobs_touch_updated_at
  before update on public.payment_receipt_jobs
  for each row execute function public.touch_updated_at();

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

create or replace function public.ensure_payment_receipt(p_verified_event_id uuid)
returns public.payment_receipts
language plpgsql
security definer
set search_path = public
as $$
declare
  event_row public.payment_verified_events%rowtype;
  capture_row public.payment_captures%rowtype;
  payment_row public.invoice_payments%rowtype;
  invoice_row public.invoices%rowtype;
  request_row public.payment_requests%rowtype;
  receipt_row public.payment_receipts%rowtype;
  settings_row public.workspace_settings%rowtype;
  client_name text;
  client_company text;
  client_address text;
  client_email text;
  assigned_number text;
  issue_year text;
begin
  if auth.role() is distinct from 'service_role' and current_user is distinct from 'postgres' then
    raise exception 'Receipt identity can be created only by a trusted worker.';
  end if;

  select * into receipt_row
  from public.payment_receipts
  where payment_verified_event_id = p_verified_event_id;
  if found then
    return receipt_row;
  end if;

  if not public.payment_receipt_eligible(p_verified_event_id) then
    raise exception 'This payment is not eligible for a receipt.';
  end if;

  select * into event_row from public.payment_verified_events where id = p_verified_event_id for update;
  select * into capture_row from public.payment_captures where id = event_row.payment_capture_id;
  select * into payment_row from public.invoice_payments where id = event_row.invoice_payment_id;
  select * into invoice_row from public.invoices where id = event_row.invoice_id;
  select * into request_row from public.payment_requests where id = capture_row.payment_request_id;
  select * into settings_row from public.workspace_settings where id = 1;

  select
    left(coalesce(nullif(btrim(profiles.full_name), ''), nullif(btrim(clients.company_name), ''), 'Client'), 120),
    nullif(btrim(clients.company_name), ''),
    nullif(btrim(clients.address), ''),
    nullif(btrim(profiles.email), '')
  into client_name, client_company, client_address, client_email
  from public.clients
  join public.profiles on profiles.id = clients.user_id
  where clients.user_id = event_row.client_user_id;

  issue_year := to_char(timezone('utc', now()), 'YYYY');
  assigned_number := 'RCT-' || issue_year || '-' || lpad(nextval('public.payment_receipt_number_seq')::text, 4, '0');

  insert into public.payment_receipts (
    receipt_number, payment_verified_event_id, payment_capture_id, invoice_payment_id, invoice_id,
    client_user_id, payment_request_id, receipt_status, currency, amount, amount_paise, invoice_total,
    previous_collected_amount, remaining_balance, payment_date, payment_method, razorpay_payment_id,
    invoice_number, request_number, project_name, client_name, client_company, client_address, client_email,
    business_name, business_email, business_phone, business_address, business_logo_path
  ) values (
    assigned_number,
    event_row.id,
    capture_row.id,
    payment_row.id,
    invoice_row.id,
    event_row.client_user_id,
    capture_row.payment_request_id,
    'pending',
    'INR',
    event_row.amount,
    capture_row.amount_paise,
    invoice_row.total_amount,
    greatest(invoice_row.total_amount - event_row.remaining_balance - event_row.amount, 0)::numeric(12,2),
    event_row.remaining_balance,
    payment_row.paid_on,
    nullif(left(coalesce(payment_row.method, ''), 40), ''),
    capture_row.razorpay_payment_id,
    invoice_row.invoice_number,
    request_row.request_number,
    (select left(projects.name, 120) from public.projects where projects.id = request_row.project_id),
    client_name,
    client_company,
    client_address,
    client_email,
    left(coalesce(nullif(btrim(settings_row.business_name), ''), 'Freelance CRM'), 120),
    nullif(btrim(settings_row.business_email), ''),
    nullif(btrim(settings_row.business_phone), ''),
    nullif(btrim(settings_row.business_address), ''),
    nullif(btrim(settings_row.business_logo_path), '')
  )
  on conflict (payment_verified_event_id) do nothing
  returning * into receipt_row;

  if receipt_row.id is null then
    select * into receipt_row
    from public.payment_receipts
    where payment_verified_event_id = p_verified_event_id;
  end if;

  insert into public.payment_receipt_jobs (payment_receipt_id, status, next_attempt_at)
  select receipt_row.id, 'pending', timezone('utc', now())
  where not exists (
    select 1 from public.payment_receipt_jobs job
    where job.payment_receipt_id = receipt_row.id
      and job.status in ('pending', 'running')
  );

  insert into public.payment_audit_events (actor_id, action, entity_table, entity_id, detail)
  values (event_row.client_user_id, 'receipt_identity_created', 'payment_receipts', receipt_row.id::text, receipt_row.receipt_number);

  return receipt_row;
end;
$$;

create or replace function public.payment_verified_events_enqueue_receipt()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  perform public.ensure_payment_receipt(new.id);
  return new;
exception when others then
  return new;
end;
$$;

drop trigger if exists payment_verified_events_enqueue_receipt on public.payment_verified_events;
create trigger payment_verified_events_enqueue_receipt
  after insert on public.payment_verified_events
  for each row execute function public.payment_verified_events_enqueue_receipt();

create or replace function public.enqueue_pending_payment_receipts()
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  created integer := 0;
  event_id uuid;
begin
  if auth.role() is distinct from 'service_role' and current_user is distinct from 'postgres' then
    raise exception 'The payment receipt worker is limited to a trusted worker.';
  end if;
  for event_id in
    select event_row.id
    from public.payment_verified_events event_row
    where event_row.receipt_status in ('pending_phase_16c', 'pending', 'retryable_failed')
      and public.payment_receipt_eligible(event_row.id)
      and not exists (
        select 1 from public.payment_receipts receipt
        where receipt.payment_verified_event_id = event_row.id
      )
  loop
    perform public.ensure_payment_receipt(event_id);
    created := created + 1;
  end loop;
  return created;
end;
$$;

create or replace function public.try_payment_receipt_lock()
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  updated_id integer;
begin
  if auth.role() is distinct from 'service_role' and current_user is distinct from 'postgres' then
    raise exception 'The payment receipt lock is limited to a trusted worker.';
  end if;
  update public.payment_receipt_lease
    set locked_until = timezone('utc', now()) + interval '90 seconds',
        owner = 'payment-receipt'
  where payment_receipt_lease.id = 1
    and (
      payment_receipt_lease.locked_until is null
      or payment_receipt_lease.locked_until < timezone('utc', now())
    )
  returning payment_receipt_lease.id into updated_id;
  return updated_id is not null;
end;
$$;

create or replace function public.release_payment_receipt_lock()
returns boolean
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.role() is distinct from 'service_role' and current_user is distinct from 'postgres' then
    raise exception 'The payment receipt lock is limited to a trusted worker.';
  end if;
  update public.payment_receipt_lease
    set locked_until = null, owner = null
  where id = 1;
  return true;
end;
$$;

create or replace function public.recover_stale_payment_receipt_jobs()
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  recovered integer := 0;
begin
  if auth.role() is distinct from 'service_role' and current_user is distinct from 'postgres' then
    raise exception 'The payment receipt worker is limited to a trusted worker.';
  end if;
  update public.payment_receipt_jobs
  set status = 'pending',
      lease_until = null,
      next_attempt_at = timezone('utc', now())
  where status = 'running'
    and lease_until is not null
    and lease_until < timezone('utc', now());
  get diagnostics recovered = row_count;

  update public.payment_receipts receipt
  set receipt_status = 'retryable_failed',
      last_error = 'generation_interrupted'
  where receipt.receipt_status = 'processing'
    and exists (
      select 1 from public.payment_receipt_jobs job
      where job.payment_receipt_id = receipt.id
        and job.status = 'pending'
    );
  return recovered;
end;
$$;

create or replace function public.claim_payment_receipt_jobs(p_limit integer default 3)
returns setof public.payment_receipts
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.role() is distinct from 'service_role' and current_user is distinct from 'postgres' then
    raise exception 'The payment receipt worker is limited to a trusted worker.';
  end if;

  perform public.enqueue_pending_payment_receipts();
  perform public.recover_stale_payment_receipt_jobs();

  return query
  with due as (
    select job.id, job.payment_receipt_id
    from public.payment_receipt_jobs job
    where job.status = 'pending'
      and job.next_attempt_at <= timezone('utc', now())
    order by job.next_attempt_at, job.created_at
    limit greatest(1, least(coalesce(p_limit, 3), 5))
    for update skip locked
  ), claimed as (
    update public.payment_receipt_jobs job
    set status = 'running',
        attempt_count = job.attempt_count + 1,
        lease_until = timezone('utc', now()) + interval '90 seconds'
    from due
    where job.id = due.id
    returning job.payment_receipt_id, job.attempt_count
  )
  update public.payment_receipts receipt
  set receipt_status = 'processing',
      generation_attempts = claimed.attempt_count,
      last_error = null
  from claimed
  where receipt.id = claimed.payment_receipt_id
  returning receipt.*;
end;
$$;

create or replace function public.finish_payment_receipt(
  p_receipt_id uuid,
  p_storage_path text,
  p_file_sha256 text,
  p_file_byte_size integer
)
returns public.payment_receipts
language plpgsql
security definer
set search_path = public
as $$
declare
  receipt_row public.payment_receipts%rowtype;
  notice_created boolean;
  notice_id uuid;
begin
  if auth.role() is distinct from 'service_role' and current_user is distinct from 'postgres' then
    raise exception 'The payment receipt worker is limited to a trusted worker.';
  end if;

  select * into receipt_row from public.payment_receipts where id = p_receipt_id for update;
  if not found then
    raise exception 'The receipt was not found.';
  end if;
  if receipt_row.receipt_status = 'generated' then
    return receipt_row;
  end if;
  if p_storage_path is distinct from ('receipts/' || receipt_row.client_user_id::text || '/' || receipt_row.receipt_number || '.pdf') then
    raise exception 'The receipt storage path is not valid.';
  end if;
  if p_file_sha256 is null or p_file_sha256 !~ '^[a-f0-9]{64}$' then
    raise exception 'A receipt file hash is required.';
  end if;
  if p_file_byte_size is null or p_file_byte_size < 1 or p_file_byte_size > 5242880 then
    raise exception 'The receipt file size is not valid.';
  end if;

  update public.payment_receipts
  set receipt_status = 'generated',
      storage_bucket = 'payment-receipts',
      storage_path = p_storage_path,
      file_sha256 = p_file_sha256,
      file_byte_size = p_file_byte_size,
      generated_at = timezone('utc', now()),
      last_error = null
  where id = receipt_row.id
  returning * into receipt_row;

  update public.payment_verified_events
  set receipt_status = 'generated'
  where id = receipt_row.payment_verified_event_id;

  update public.payment_receipt_jobs
  set status = 'succeeded', lease_until = null, last_error = null
  where payment_receipt_id = receipt_row.id
    and status in ('pending', 'running');

  notice_created := public.create_notification(
    receipt_row.client_user_id,
    receipt_row.client_user_id,
    'payment.receipt',
    null,
    'payment_receipts',
    receipt_row.id::text,
    'Payment receipt ready',
    'Your payment receipt is ready to download.',
    '/portal/receipts',
    'payment.receipt:' || receipt_row.id::text
  );

  select notifications.id into notice_id
  from public.notifications
  where notifications.dedupe_key = 'payment.receipt:' || receipt_row.id::text;

  if notice_id is not null then
    update public.payment_receipts
    set notification_id = notice_id
    where id = receipt_row.id
    returning * into receipt_row;
    begin
      perform public.prepare_receipt_email_attachment(
        notice_id,
        'payment-receipts',
        receipt_row.storage_path,
        receipt_row.receipt_number || '.pdf'
      );
    exception when others then
      null;
    end;
  end if;

  insert into public.payment_audit_events (actor_id, action, entity_table, entity_id, detail)
  values (receipt_row.client_user_id, 'receipt_generated', 'payment_receipts', receipt_row.id::text, receipt_row.receipt_number);

  return receipt_row;
end;
$$;

create or replace function public.fail_payment_receipt(p_receipt_id uuid, p_error text)
returns public.payment_receipts
language plpgsql
security definer
set search_path = public
as $$
declare
  receipt_row public.payment_receipts%rowtype;
  job_row public.payment_receipt_jobs%rowtype;
  delay interval;
  sanitized text;
begin
  if auth.role() is distinct from 'service_role' and current_user is distinct from 'postgres' then
    raise exception 'The payment receipt worker is limited to a trusted worker.';
  end if;

  select * into receipt_row from public.payment_receipts where id = p_receipt_id for update;
  if not found then
    raise exception 'The receipt was not found.';
  end if;
  if receipt_row.receipt_status = 'generated' then
    return receipt_row;
  end if;

  select * into job_row
  from public.payment_receipt_jobs
  where payment_receipt_id = receipt_row.id
  order by created_at desc
  limit 1
  for update;

  sanitized := nullif(left(regexp_replace(coalesce(p_error, 'generation_failed'), '[[:cntrl:]]', ' ', 'g'), 200), '');
  delay := case coalesce(job_row.attempt_count, receipt_row.generation_attempts)
    when 1 then interval '30 seconds'
    when 2 then interval '2 minutes'
    when 3 then interval '5 minutes'
    when 4 then interval '15 minutes'
    else interval '30 minutes'
  end;

  if coalesce(job_row.attempt_count, receipt_row.generation_attempts) >= coalesce(job_row.max_attempts, 8) then
    update public.payment_receipts
    set receipt_status = 'terminal_failed', last_error = sanitized
    where id = receipt_row.id
    returning * into receipt_row;
    update public.payment_verified_events
    set receipt_status = 'terminal_failed'
    where id = receipt_row.payment_verified_event_id;
    update public.payment_receipt_jobs
    set status = 'exhausted', lease_until = null, last_error = sanitized
    where id = job_row.id;
  else
    update public.payment_receipts
    set receipt_status = 'retryable_failed', last_error = sanitized
    where id = receipt_row.id
    returning * into receipt_row;
    update public.payment_verified_events
    set receipt_status = 'retryable_failed'
    where id = receipt_row.payment_verified_event_id;
    update public.payment_receipt_jobs
    set status = 'pending',
        lease_until = null,
        next_attempt_at = timezone('utc', now()) + delay,
        last_error = sanitized
    where id = job_row.id;
  end if;

  return receipt_row;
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

create or replace function public.authorize_payment_receipt_download(p_receipt_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  receipt_row public.payment_receipts%rowtype;
begin
  if auth.uid() is null or public.profile_status() is distinct from 'active' then
    raise exception 'An active account is required to download a receipt.';
  end if;
  select * into receipt_row from public.payment_receipts where id = p_receipt_id;
  if not found then
    raise exception 'The receipt was not found.';
  end if;
  if not (
    public.is_admin()
    or (
      receipt_row.client_user_id = auth.uid()
      and public.app_role() = 'client'
    )
  ) then
    raise exception 'This account cannot download that receipt.';
  end if;
  if receipt_row.receipt_status is distinct from 'generated' or receipt_row.storage_path is null then
    raise exception 'The receipt is not ready to download.';
  end if;
  return jsonb_build_object(
    'receipt_id', receipt_row.id,
    'receipt_number', receipt_row.receipt_number,
    'filename', receipt_row.receipt_number || '.pdf',
    'storage_bucket', receipt_row.storage_bucket,
    'storage_path', receipt_row.storage_path,
    'file_sha256', receipt_row.file_sha256,
    'file_byte_size', receipt_row.file_byte_size
  );
end;
$$;

alter table public.payment_receipts enable row level security;
alter table public.payment_receipt_jobs enable row level security;
alter table public.payment_receipt_lease enable row level security;

revoke all on public.payment_receipts from anon, public, authenticated, service_role;
revoke all on public.payment_receipt_jobs from anon, public, authenticated, service_role;
revoke all on public.payment_receipt_lease from anon, public, authenticated, service_role;

grant select on public.payment_receipts to authenticated;
grant select on public.payment_receipt_jobs to authenticated;
grant select, insert, update, delete on public.payment_receipts to service_role;
grant select, insert, update, delete on public.payment_receipt_jobs to service_role;

create policy payment_receipts_select on public.payment_receipts
  for select to authenticated
  using (
    public.is_admin()
    or (
      client_user_id = auth.uid()
      and public.app_role() = 'client'
      and public.profile_status() = 'active'
    )
  );

create policy payment_receipt_jobs_select on public.payment_receipt_jobs
  for select to authenticated
  using (public.is_admin() and public.profile_status() = 'active');

revoke all on function public.payment_receipt_eligible(uuid) from public, anon, authenticated;
revoke all on function public.ensure_payment_receipt(uuid) from public, anon, authenticated;
revoke all on function public.enqueue_pending_payment_receipts() from public, anon, authenticated;
revoke all on function public.try_payment_receipt_lock() from public, anon, authenticated;
revoke all on function public.release_payment_receipt_lock() from public, anon, authenticated;
revoke all on function public.recover_stale_payment_receipt_jobs() from public, anon, authenticated;
revoke all on function public.claim_payment_receipt_jobs(integer) from public, anon, authenticated;
revoke all on function public.finish_payment_receipt(uuid, text, text, integer) from public, anon, authenticated;
revoke all on function public.fail_payment_receipt(uuid, text) from public, anon, authenticated;
revoke all on function public.retry_payment_receipt(uuid) from public, anon;
revoke all on function public.authorize_payment_receipt_download(uuid) from public, anon;

grant execute on function public.payment_receipt_eligible(uuid) to postgres, service_role;
grant execute on function public.ensure_payment_receipt(uuid) to postgres, service_role;
grant execute on function public.enqueue_pending_payment_receipts() to postgres, service_role;
grant execute on function public.try_payment_receipt_lock() to postgres, service_role;
grant execute on function public.release_payment_receipt_lock() to postgres, service_role;
grant execute on function public.recover_stale_payment_receipt_jobs() to postgres, service_role;
grant execute on function public.claim_payment_receipt_jobs(integer) to postgres, service_role;
grant execute on function public.finish_payment_receipt(uuid, text, text, integer) to postgres, service_role;
grant execute on function public.fail_payment_receipt(uuid, text) to postgres, service_role;
grant execute on function public.retry_payment_receipt(uuid) to authenticated, postgres, service_role;
grant execute on function public.authorize_payment_receipt_download(uuid) to authenticated, postgres, service_role;

comment on table public.payment_receipts is
  'Immutable payment receipt snapshots. One receipt per recorded collection. PDFs stay in private payment-receipts storage.';

commit;
