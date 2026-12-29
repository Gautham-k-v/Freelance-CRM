-- Phase 16B: Razorpay payment-gateway foundation.
-- Apply on working-local and the disposable comparator database only.
-- Do not run this file on hosted Supabase.
--
-- This file creates normalized gateway tables. It does not create Razorpay
-- orders, record collections, or change salary_records or public.payments.
-- Client collections remain in public.invoice_payments.
--
-- Run this file once. If public.payment_requests already exists, the opening
-- check raises and the transaction rolls back.

begin;

do $$
begin
  if to_regclass('public.invoices') is null then
    raise exception 'Phase 16B needs public.invoices.';
  end if;
  if to_regclass('public.invoice_payments') is null then
    raise exception 'Phase 16B needs public.invoice_payments.';
  end if;
  if to_regclass('public.clients') is null then
    raise exception 'Phase 16B needs public.clients.';
  end if;
  if to_regclass('public.projects') is null then
    raise exception 'Phase 16B needs public.projects.';
  end if;
  if to_regprocedure('public.is_admin()') is null
    or to_regprocedure('public.app_role()') is null
    or to_regprocedure('public.profile_status()') is null
    or to_regprocedure('public.touch_updated_at()') is null then
    raise exception 'Phase 16B needs the existing admin, role, profile status, and timestamp helpers.';
  end if;
  if to_regclass('public.payment_requests') is not null then
    raise exception 'public.payment_requests already exists. This file is meant to run once and did not change anything.';
  end if;
end $$;

create sequence public.payment_request_number_seq;

create or replace function public.payment_amount_to_paise(amount numeric)
returns integer
language plpgsql
immutable
set search_path = public
as $$
declare
  paise numeric;
begin
  if amount is null then
    raise exception 'A payment amount is required.';
  end if;
  if amount <= 0 then
    raise exception 'A payment amount must be greater than zero.';
  end if;
  paise := amount * 100;
  if paise <> trunc(paise) then
    raise exception 'A payment amount cannot use more than 2 decimal places.';
  end if;
  if paise < 100 then
    raise exception 'The minimum Razorpay INR amount is 1.00.';
  end if;
  if paise > 999999999900 then
    raise exception 'The payment amount is too large.';
  end if;
  return paise::integer;
end;
$$;

create or replace function public.payment_paise_to_amount(paise integer)
returns numeric(12,2)
language plpgsql
immutable
set search_path = public
as $$
begin
  if paise is null or paise <= 0 then
    raise exception 'A payment amount in paise must be greater than zero.';
  end if;
  return round(paise::numeric / 100, 2);
end;
$$;

create or replace function public.payment_request_reserves(status text)
returns boolean
language sql
immutable
set search_path = public
as $$
  select status in (
    'pending',
    'order_created',
    'payment_attempted',
    'payment_authorized',
    'verification_pending',
    'captured'
  );
$$;

create table public.payment_requests (
  id uuid primary key default gen_random_uuid(),
  request_number text not null,
  client_user_id uuid not null,
  project_id integer,
  invoice_id uuid not null,
  purpose text not null,
  amount numeric(12,2) not null,
  amount_paise integer not null,
  currency text not null default 'INR',
  description text,
  due_date date,
  status text not null default 'pending',
  reserved_amount numeric(12,2) not null,
  created_by uuid,
  cancelled_by uuid,
  cancelled_at timestamptz,
  idempotency_key text not null,
  created_at timestamptz not null default timezone('utc', now()),
  updated_at timestamptz not null default timezone('utc', now()),
  constraint payment_requests_request_number_key unique (request_number),
  constraint payment_requests_idempotency_key_key unique (idempotency_key),
  constraint payment_requests_client_user_id_fkey
    foreign key (client_user_id) references public.clients (user_id) on delete restrict,
  constraint payment_requests_project_id_fkey
    foreign key (project_id) references public.projects (id) on delete restrict,
  constraint payment_requests_invoice_id_fkey
    foreign key (invoice_id) references public.invoices (id) on delete restrict,
  constraint payment_requests_created_by_fkey
    foreign key (created_by) references auth.users (id) on delete set null,
  constraint payment_requests_cancelled_by_fkey
    foreign key (cancelled_by) references auth.users (id) on delete set null,
  constraint payment_requests_purpose_check check (
    purpose in ('advance', 'milestone', 'partial', 'final_settlement')
  ),
  constraint payment_requests_amount_check check (amount > 0),
  constraint payment_requests_amount_paise_check check (amount_paise >= 100),
  constraint payment_requests_currency_check check (currency = 'INR'),
  constraint payment_requests_reserved_check check (reserved_amount >= 0),
  constraint payment_requests_description_check check (
    description is null or char_length(description) between 1 and 500
  ),
  constraint payment_requests_idempotency_check check (
    char_length(btrim(idempotency_key)) between 8 and 80
  ),
  constraint payment_requests_status_check check (
    status in (
      'pending',
      'order_created',
      'payment_attempted',
      'payment_authorized',
      'verification_pending',
      'captured',
      'recorded',
      'failed',
      'cancelled',
      'reconciliation_required',
      'refund_pending',
      'partially_refunded',
      'fully_refunded'
    )
  )
);

create table public.payment_orders (
  id uuid primary key default gen_random_uuid(),
  payment_request_id uuid not null,
  invoice_id uuid not null,
  receipt text not null,
  razorpay_order_id text,
  amount numeric(12,2) not null,
  amount_paise integer not null,
  currency text not null default 'INR',
  status text not null default 'creating',
  created_at timestamptz not null default timezone('utc', now()),
  updated_at timestamptz not null default timezone('utc', now()),
  constraint payment_orders_receipt_key unique (receipt),
  constraint payment_orders_razorpay_order_id_key unique (razorpay_order_id),
  constraint payment_orders_payment_request_id_fkey
    foreign key (payment_request_id) references public.payment_requests (id) on delete restrict,
  constraint payment_orders_invoice_id_fkey
    foreign key (invoice_id) references public.invoices (id) on delete restrict,
  constraint payment_orders_receipt_check check (char_length(receipt) between 8 and 40),
  constraint payment_orders_amount_check check (amount > 0),
  constraint payment_orders_amount_paise_check check (amount_paise >= 100),
  constraint payment_orders_currency_check check (currency = 'INR'),
  constraint payment_orders_status_check check (
    status in ('creating', 'created', 'attempted', 'paid', 'uncertain', 'failed')
  )
);

create unique index payment_orders_one_active_uidx
  on public.payment_orders (payment_request_id)
  where status in ('creating', 'created', 'attempted', 'uncertain');

create table public.payment_attempts (
  id uuid primary key default gen_random_uuid(),
  payment_order_id uuid not null,
  payment_request_id uuid not null,
  razorpay_payment_id text not null,
  amount_paise integer not null,
  currency text not null default 'INR',
  status text not null,
  method text,
  error_code text,
  error_description text,
  created_at timestamptz not null default timezone('utc', now()),
  updated_at timestamptz not null default timezone('utc', now()),
  constraint payment_attempts_razorpay_payment_id_key unique (razorpay_payment_id),
  constraint payment_attempts_payment_order_id_fkey
    foreign key (payment_order_id) references public.payment_orders (id) on delete restrict,
  constraint payment_attempts_payment_request_id_fkey
    foreign key (payment_request_id) references public.payment_requests (id) on delete restrict,
  constraint payment_attempts_amount_paise_check check (amount_paise >= 100),
  constraint payment_attempts_currency_check check (currency = 'INR'),
  constraint payment_attempts_status_check check (
    status in ('created', 'authorized', 'captured', 'refunded', 'failed')
  ),
  constraint payment_attempts_method_check check (
    method is null or char_length(method) between 1 and 40
  )
);

create table public.payment_captures (
  id uuid primary key default gen_random_uuid(),
  payment_request_id uuid not null,
  payment_order_id uuid not null,
  invoice_id uuid not null,
  client_user_id uuid not null,
  razorpay_payment_id text not null,
  razorpay_order_id text not null,
  amount numeric(12,2) not null,
  amount_paise integer not null,
  currency text not null default 'INR',
  invoice_payment_id uuid,
  recorded boolean not null default false,
  reconciliation_required boolean not null default false,
  captured_at timestamptz not null default timezone('utc', now()),
  created_at timestamptz not null default timezone('utc', now()),
  constraint payment_captures_razorpay_payment_id_key unique (razorpay_payment_id),
  constraint payment_captures_payment_request_id_fkey
    foreign key (payment_request_id) references public.payment_requests (id) on delete restrict,
  constraint payment_captures_payment_order_id_fkey
    foreign key (payment_order_id) references public.payment_orders (id) on delete restrict,
  constraint payment_captures_invoice_id_fkey
    foreign key (invoice_id) references public.invoices (id) on delete restrict,
  constraint payment_captures_client_user_id_fkey
    foreign key (client_user_id) references public.clients (user_id) on delete restrict,
  constraint payment_captures_invoice_payment_id_fkey
    foreign key (invoice_payment_id) references public.invoice_payments (id) on delete restrict,
  constraint payment_captures_amount_check check (amount > 0),
  constraint payment_captures_amount_paise_check check (amount_paise >= 100),
  constraint payment_captures_currency_check check (currency = 'INR')
);

create table public.payment_refunds (
  id uuid primary key default gen_random_uuid(),
  payment_capture_id uuid not null,
  invoice_id uuid not null,
  invoice_payment_id uuid,
  razorpay_refund_id text,
  amount numeric(12,2) not null,
  amount_paise integer not null,
  status text not null default 'pending',
  idempotency_key text not null,
  created_by uuid,
  created_at timestamptz not null default timezone('utc', now()),
  updated_at timestamptz not null default timezone('utc', now()),
  constraint payment_refunds_idempotency_key_key unique (idempotency_key),
  constraint payment_refunds_razorpay_refund_id_key unique (razorpay_refund_id),
  constraint payment_refunds_payment_capture_id_fkey
    foreign key (payment_capture_id) references public.payment_captures (id) on delete restrict,
  constraint payment_refunds_invoice_id_fkey
    foreign key (invoice_id) references public.invoices (id) on delete restrict,
  constraint payment_refunds_invoice_payment_id_fkey
    foreign key (invoice_payment_id) references public.invoice_payments (id) on delete restrict,
  constraint payment_refunds_created_by_fkey
    foreign key (created_by) references auth.users (id) on delete set null,
  constraint payment_refunds_amount_check check (amount > 0),
  constraint payment_refunds_amount_paise_check check (amount_paise >= 100),
  constraint payment_refunds_idempotency_check check (
    char_length(btrim(idempotency_key)) between 10 and 80
  ),
  constraint payment_refunds_status_check check (
    status in ('pending', 'processed', 'failed')
  )
);

create table public.payment_webhook_events (
  id uuid primary key default gen_random_uuid(),
  provider_event_id text not null,
  event_type text not null,
  razorpay_payment_id text,
  razorpay_order_id text,
  payload_digest text not null,
  processing_status text not null default 'received',
  processed_at timestamptz,
  created_at timestamptz not null default timezone('utc', now()),
  constraint payment_webhook_events_provider_event_id_key unique (provider_event_id),
  constraint payment_webhook_events_digest_check check (char_length(payload_digest) = 64),
  constraint payment_webhook_events_status_check check (
    processing_status in ('received', 'processed', 'ignored', 'failed')
  )
);

create table public.payment_reconciliations (
  id uuid primary key default gen_random_uuid(),
  kind text not null,
  payment_request_id uuid,
  payment_order_id uuid,
  payment_capture_id uuid,
  invoice_id uuid,
  status text not null default 'open',
  detail text,
  created_at timestamptz not null default timezone('utc', now()),
  resolved_at timestamptz,
  resolved_by uuid,
  constraint payment_reconciliations_payment_request_id_fkey
    foreign key (payment_request_id) references public.payment_requests (id) on delete restrict,
  constraint payment_reconciliations_payment_order_id_fkey
    foreign key (payment_order_id) references public.payment_orders (id) on delete restrict,
  constraint payment_reconciliations_payment_capture_id_fkey
    foreign key (payment_capture_id) references public.payment_captures (id) on delete restrict,
  constraint payment_reconciliations_invoice_id_fkey
    foreign key (invoice_id) references public.invoices (id) on delete restrict,
  constraint payment_reconciliations_resolved_by_fkey
    foreign key (resolved_by) references auth.users (id) on delete set null,
  constraint payment_reconciliations_kind_check check (
    kind in (
      'lost_order_response',
      'unallocated_capture',
      'delayed_capture',
      'refund_uncertain',
      'verification_interrupted'
    )
  ),
  constraint payment_reconciliations_status_check check (status in ('open', 'resolved')),
  constraint payment_reconciliations_detail_check check (
    detail is null or char_length(detail) between 1 and 500
  )
);

create table public.payment_verified_events (
  id uuid primary key default gen_random_uuid(),
  payment_capture_id uuid not null,
  invoice_payment_id uuid not null,
  invoice_id uuid not null,
  client_user_id uuid not null,
  amount numeric(12,2) not null,
  remaining_balance numeric(12,2) not null,
  receipt_status text not null default 'pending_phase_16c',
  created_at timestamptz not null default timezone('utc', now()),
  constraint payment_verified_events_payment_capture_id_key unique (payment_capture_id),
  constraint payment_verified_events_invoice_payment_id_key unique (invoice_payment_id),
  constraint payment_verified_events_payment_capture_id_fkey
    foreign key (payment_capture_id) references public.payment_captures (id) on delete restrict,
  constraint payment_verified_events_invoice_payment_id_fkey
    foreign key (invoice_payment_id) references public.invoice_payments (id) on delete restrict,
  constraint payment_verified_events_invoice_id_fkey
    foreign key (invoice_id) references public.invoices (id) on delete restrict,
  constraint payment_verified_events_client_user_id_fkey
    foreign key (client_user_id) references public.clients (user_id) on delete restrict,
  constraint payment_verified_events_amount_check check (amount > 0),
  constraint payment_verified_events_balance_check check (remaining_balance >= 0),
  constraint payment_verified_events_receipt_status_check check (
    receipt_status = 'pending_phase_16c'
  )
);

create table public.payment_audit_events (
  id uuid primary key default gen_random_uuid(),
  actor_id uuid,
  action text not null,
  entity_table text not null,
  entity_id text not null,
  detail text,
  created_at timestamptz not null default timezone('utc', now()),
  constraint payment_audit_events_actor_id_fkey
    foreign key (actor_id) references auth.users (id) on delete set null,
  constraint payment_audit_events_action_check check (char_length(action) between 1 and 80),
  constraint payment_audit_events_detail_check check (
    detail is null or char_length(detail) between 1 and 500
  )
);

create or replace function public.invoice_recorded_amount(target uuid)
returns numeric(12,2)
language sql
stable
set search_path = public
as $$
  select coalesce(sum(amount), 0)::numeric(12,2)
  from public.invoice_payments
  where invoice_id = target
    and status = 'recorded';
$$;

create or replace function public.invoice_processed_refund_amount(target uuid)
returns numeric(12,2)
language sql
stable
set search_path = public
as $$
  select coalesce(sum(amount), 0)::numeric(12,2)
  from public.payment_refunds
  where invoice_id = target
    and status = 'processed';
$$;

create or replace function public.invoice_net_collected(target uuid)
returns numeric(12,2)
language sql
stable
set search_path = public
as $$
  select greatest(public.invoice_recorded_amount(target) - public.invoice_processed_refund_amount(target), 0)::numeric(12,2);
$$;

create or replace function public.invoice_outstanding_amount(target uuid)
returns numeric(12,2)
language plpgsql
stable
set search_path = public
as $$
declare
  total numeric(12,2);
begin
  select total_amount into total from public.invoices where id = target;
  if total is null then
    return null;
  end if;
  return greatest(total - public.invoice_net_collected(target), 0)::numeric(12,2);
end;
$$;

create or replace function public.invoice_reserved_amount(target uuid)
returns numeric(12,2)
language sql
stable
set search_path = public
as $$
  select coalesce(sum(reserved_amount), 0)::numeric(12,2)
  from public.payment_requests
  where invoice_id = target
    and public.payment_request_reserves(status);
$$;

create index payment_requests_invoice_id_idx on public.payment_requests (invoice_id);
create index payment_requests_client_user_id_idx on public.payment_requests (client_user_id);
create index payment_requests_status_idx on public.payment_requests (status);
create index payment_orders_request_id_idx on public.payment_orders (payment_request_id);
create index payment_attempts_request_id_idx on public.payment_attempts (payment_request_id);
create index payment_captures_invoice_id_idx on public.payment_captures (invoice_id);
create index payment_refunds_invoice_id_idx on public.payment_refunds (invoice_id);
create index payment_webhook_events_order_idx on public.payment_webhook_events (razorpay_order_id);
create index payment_reconciliations_status_idx on public.payment_reconciliations (status);
create index payment_audit_events_entity_idx on public.payment_audit_events (entity_table, entity_id);

create trigger payment_requests_touch_updated_at
  before update on public.payment_requests
  for each row execute function public.touch_updated_at();
create trigger payment_orders_touch_updated_at
  before update on public.payment_orders
  for each row execute function public.touch_updated_at();
create trigger payment_attempts_touch_updated_at
  before update on public.payment_attempts
  for each row execute function public.touch_updated_at();
create trigger payment_refunds_touch_updated_at
  before update on public.payment_refunds
  for each row execute function public.touch_updated_at();

alter table public.payment_requests enable row level security;
alter table public.payment_orders enable row level security;
alter table public.payment_attempts enable row level security;
alter table public.payment_captures enable row level security;
alter table public.payment_refunds enable row level security;
alter table public.payment_webhook_events enable row level security;
alter table public.payment_reconciliations enable row level security;
alter table public.payment_verified_events enable row level security;
alter table public.payment_audit_events enable row level security;

revoke all on public.payment_requests from anon, public, authenticated, service_role;
revoke all on public.payment_orders from anon, public, authenticated, service_role;
revoke all on public.payment_attempts from anon, public, authenticated, service_role;
revoke all on public.payment_captures from anon, public, authenticated, service_role;
revoke all on public.payment_refunds from anon, public, authenticated, service_role;
revoke all on public.payment_webhook_events from anon, public, authenticated, service_role;
revoke all on public.payment_reconciliations from anon, public, authenticated, service_role;
revoke all on public.payment_verified_events from anon, public, authenticated, service_role;
revoke all on public.payment_audit_events from anon, public, authenticated, service_role;

grant select on public.payment_requests to authenticated;
grant select on public.payment_orders to authenticated;
grant select on public.payment_attempts to authenticated;
grant select on public.payment_captures to authenticated;
grant select on public.payment_refunds to authenticated;
grant select on public.payment_reconciliations to authenticated;
grant select on public.payment_verified_events to authenticated;
grant select on public.payment_audit_events to authenticated;
grant select on public.payment_webhook_events to authenticated;

grant select, insert, update, delete on public.payment_requests to service_role;
grant select, insert, update, delete on public.payment_orders to service_role;
grant select, insert, update, delete on public.payment_attempts to service_role;
grant select, insert, update, delete on public.payment_captures to service_role;
grant select, insert, update, delete on public.payment_refunds to service_role;
grant select, insert, update, delete on public.payment_webhook_events to service_role;
grant select, insert, update, delete on public.payment_reconciliations to service_role;
grant select, insert, update, delete on public.payment_verified_events to service_role;
grant select, insert, update, delete on public.payment_audit_events to service_role;

create policy payment_requests_select on public.payment_requests
  for select to authenticated
  using (
    public.is_admin()
    or (
      client_user_id = auth.uid()
      and public.app_role() = 'client'
      and public.profile_status() = 'active'
    )
  );

create policy payment_orders_select on public.payment_orders
  for select to authenticated
  using (
    public.is_admin()
    or exists (
      select 1
      from public.payment_requests
      where payment_requests.id = payment_orders.payment_request_id
        and payment_requests.client_user_id = auth.uid()
        and public.app_role() = 'client'
        and public.profile_status() = 'active'
    )
  );

create policy payment_attempts_select on public.payment_attempts
  for select to authenticated
  using (
    public.is_admin()
    or exists (
      select 1
      from public.payment_requests
      where payment_requests.id = payment_attempts.payment_request_id
        and payment_requests.client_user_id = auth.uid()
        and public.app_role() = 'client'
        and public.profile_status() = 'active'
    )
  );

create policy payment_captures_select on public.payment_captures
  for select to authenticated
  using (
    public.is_admin()
    or (
      client_user_id = auth.uid()
      and public.app_role() = 'client'
      and public.profile_status() = 'active'
    )
  );

create policy payment_refunds_select on public.payment_refunds
  for select to authenticated
  using (
    public.is_admin()
    or exists (
      select 1
      from public.payment_captures
      where payment_captures.id = payment_refunds.payment_capture_id
        and payment_captures.client_user_id = auth.uid()
        and public.app_role() = 'client'
        and public.profile_status() = 'active'
    )
  );

create policy payment_reconciliations_select on public.payment_reconciliations
  for select to authenticated
  using (public.is_admin());

create policy payment_verified_events_select on public.payment_verified_events
  for select to authenticated
  using (
    public.is_admin()
    or (
      client_user_id = auth.uid()
      and public.app_role() = 'client'
      and public.profile_status() = 'active'
    )
  );

create policy payment_audit_events_select on public.payment_audit_events
  for select to authenticated
  using (public.is_admin());

create policy payment_webhook_events_select on public.payment_webhook_events
  for select to authenticated
  using (public.is_admin());

revoke all on function public.payment_amount_to_paise(numeric) from public, anon;
revoke all on function public.payment_paise_to_amount(integer) from public, anon;
revoke all on function public.invoice_recorded_amount(uuid) from public, anon;
revoke all on function public.invoice_processed_refund_amount(uuid) from public, anon;
revoke all on function public.invoice_net_collected(uuid) from public, anon;
revoke all on function public.invoice_outstanding_amount(uuid) from public, anon;
revoke all on function public.invoice_reserved_amount(uuid) from public, anon;
revoke all on function public.payment_request_reserves(text) from public, anon;

grant execute on function public.payment_amount_to_paise(numeric) to authenticated, service_role;
grant execute on function public.payment_paise_to_amount(integer) to authenticated, service_role;
grant execute on function public.invoice_recorded_amount(uuid) to authenticated, service_role;
grant execute on function public.invoice_processed_refund_amount(uuid) to authenticated, service_role;
grant execute on function public.invoice_net_collected(uuid) to authenticated, service_role;
grant execute on function public.invoice_outstanding_amount(uuid) to authenticated, service_role;
grant execute on function public.invoice_reserved_amount(uuid) to authenticated, service_role;
grant execute on function public.payment_request_reserves(text) to authenticated, service_role;

comment on table public.payment_requests is
  'Administrator payment requests. This is not a Razorpay order, captured payment, or invoice collection.';
comment on table public.payment_orders is
  'Razorpay orders created for a payment request.';
comment on table public.payment_attempts is
  'Provider payment attempts, including failures. Card numbers and UPI PINs are not stored.';
comment on table public.payment_captures is
  'Verified captured Razorpay payments. A capture is not a CRM collection until invoice_payments is written.';
comment on table public.payment_refunds is
  'Refund adjustments. Original invoice_payments rows stay recorded.';
comment on table public.payment_verified_events is
  'Durable verified-payment events for Phase 16C. Receipt PDFs are not generated in Phase 16B.';
comment on table public.payment_webhook_events is
  'Durable Razorpay webhook processing. Full provider payloads are not stored.';

commit;
