-- Invoice payment records for the Freelance CRM.
-- Run this entire file once in the Supabase SQL Editor after public.invoices exists.
--
-- This file creates public.invoice_payments only.
-- It does not create, alter, rename, or rewrite public.payments.
-- The existing project milestone payments stay in public.payments.
-- It does not insert sample payments.
-- It does not change an invoice total, tax amount, or status.
-- It does not disable Row Level Security.
-- It does not grant anonymous access or extra service_role privileges.
-- It does not grant truncate.
--
-- Run this file once. If public.invoice_payments already exists, the opening
-- check raises an exception and the transaction rolls back, so a second run
-- changes nothing. The create statements are not idempotent.
--
-- The closing check compares a fingerprint of public.payments taken at the
-- start of this transaction. If that table's rows or columns changed, this
-- transaction rolls back.

begin;

do $$
declare
  payments_fingerprint text;
begin
  if to_regclass('public.invoices') is null then
    raise exception 'public.invoices was not found. Run supabase/invoice_management.sql first.';
  end if;
  if to_regclass('public.clients') is null then
    raise exception 'public.clients was not found. This file does not create it.';
  end if;
  if to_regclass('public.payments') is null then
    raise exception 'public.payments was not found. This file does not create or change milestone payments.';
  end if;
  if to_regclass('public.invoice_payments') is not null then
    raise exception 'public.invoice_payments already exists. This file is meant to run once and did not change anything.';
  end if;

  if to_regprocedure('public.is_admin()') is null
    or to_regprocedure('public.app_role()') is null
    or to_regprocedure('public.profile_status()') is null
    or to_regprocedure('public.touch_updated_at()') is null then
    raise exception 'The existing admin, role, profile status, or timestamp helper was not found. This file does not create those functions.';
  end if;

  if not exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'invoices'
      and column_name = 'id'
      and udt_name = 'uuid'
      and is_nullable = 'NO'
  ) or not exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'invoices'
      and column_name = 'client_user_id'
      and udt_name = 'uuid'
      and is_nullable = 'NO'
  ) or not exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'invoices'
      and column_name = 'total_amount'
      and udt_name = 'numeric'
      and is_nullable = 'NO'
  ) or not exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'invoices'
      and column_name = 'status'
      and udt_name = 'text'
      and is_nullable = 'NO'
  ) then
    raise exception 'public.invoices does not have the expected id, client, total, and status columns.';
  end if;

  if not exists (
    select 1
    from pg_attribute
    where attrelid = 'public.clients'::regclass
      and attname = 'user_id'
      and attnum > 0
      and not attisdropped
      and attnotnull
      and atttypid = 'uuid'::regtype
  ) then
    raise exception 'public.clients.user_id is not a required uuid. This file does not change clients.';
  end if;

  if not exists (
    select 1
    from pg_index index_row
    join pg_attribute attribute
      on attribute.attrelid = index_row.indrelid
     and attribute.attnum = any (index_row.indkey)
    where index_row.indrelid = 'public.clients'::regclass
      and index_row.indisunique
      and index_row.indnkeyatts = 1
      and attribute.attname = 'user_id'
  ) then
    raise exception 'public.clients.user_id is not unique. This file does not change clients.';
  end if;

  select md5(coalesce((
    select string_agg(
      a.attnum::text || ':' || a.attname || ':' || a.atttypid::text || ':' || a.atttypmod::text || ':' || a.attnotnull::text,
      ',' order by a.attnum
    )
    from pg_attribute a
    where a.attrelid = 'public.payments'::regclass
      and a.attnum > 0
      and not a.attisdropped
  ), ''))
    || ':'
    || md5(coalesce((
      select string_agg(
        id::text || '|' || project_id::text || '|' || amount::text || '|' || milestone || '|' || status
          || '|' || coalesce(due_date::text, '')
          || '|' || coalesce(paid_at::text, '')
          || '|' || coalesce(payment_method, '')
          || '|' || created_at::text || '|' || updated_at::text,
        ',' order by id
      )
      from public.payments
    ), ''))
  into payments_fingerprint;

  perform set_config('invoice_payments.payments_fingerprint', payments_fingerprint, true);
end $$;

-- Validates a payment without writing to the invoice.
-- A recorded payment must match the invoice client, belong to a sent or paid
-- invoice, and keep the recorded sum at or below the invoice total.
-- Void and delete do not change the invoice. The invoice row is locked before
-- the sum so two concurrent saves cannot both pass the same remaining balance.
create or replace function public.invoice_payments_before_save()
returns trigger
language plpgsql
set search_path = public
as $$
declare
  invoice_row public.invoices%rowtype;
  recorded numeric(12,2);
begin
  if tg_op is null then
    raise exception 'invoice_payments_before_save can only run as a trigger.';
  end if;

  if tg_op = 'UPDATE' then
    new.id := old.id;
    new.created_at := old.created_at;
    new.created_by := old.created_by;
  else
    new.created_by := auth.uid();
  end if;

  new.reference := nullif(btrim(coalesce(new.reference, '')), '');
  new.notes := nullif(btrim(coalesce(new.notes, '')), '');
  if new.method is not null then
    new.method := nullif(btrim(new.method), '');
  end if;

  -- Lock the invoice, and the previous invoice when a payment moves, in id
  -- order. The lock is the concurrency guard for the recorded-payment sum.
  -- The row is read again after the locks so a missing invoice is not confused
  -- with the result of the last lock statement.
  if tg_op = 'UPDATE' and old.invoice_id is distinct from new.invoice_id then
    if old.invoice_id < new.invoice_id then
      perform 1 from public.invoices where id = old.invoice_id for update;
      perform 1 from public.invoices where id = new.invoice_id for update;
    else
      perform 1 from public.invoices where id = new.invoice_id for update;
      perform 1 from public.invoices where id = old.invoice_id for update;
    end if;
  else
    perform 1 from public.invoices where id = new.invoice_id for update;
  end if;

  select *
  into invoice_row
  from public.invoices
  where id = new.invoice_id;

  if not found then
    raise exception 'The payment must belong to an invoice.';
  end if;

  if new.client_user_id is distinct from invoice_row.client_user_id then
    raise exception 'The payment client must match the invoice client.';
  end if;

  if tg_op = 'INSERT' and invoice_row.status not in ('sent', 'paid') then
    raise exception 'A payment can only be added to a sent or paid invoice.';
  end if;

  if new.status = 'recorded' and invoice_row.status not in ('sent', 'paid') then
    raise exception 'A recorded payment can only be saved for a sent or paid invoice.';
  end if;

  if new.status = 'recorded' then
    select coalesce(sum(amount), 0)::numeric(12,2)
    into recorded
    from public.invoice_payments
    where invoice_id = invoice_row.id
      and status = 'recorded'
      and id is distinct from new.id;

    recorded := recorded + new.amount;
    if recorded > invoice_row.total_amount then
      raise exception 'Recorded payments cannot exceed the invoice total.';
    end if;
  end if;

  return new;
end;
$$;

-- Rejects an invoice update whose recalculated total is below the recorded
-- payments. This trigger must be named so it runs after invoices_before_save,
-- which replaces total_amount, and before invoices_touch_updated_at.
-- PostgreSQL runs same-timing triggers in name order.
-- This function does not change the invoice total, tax, or status, and it
-- does not write a payment.
create or replace function public.invoices_guard_recorded_payments()
returns trigger
language plpgsql
set search_path = public
as $$
declare
  recorded numeric(12,2);
begin
  if tg_op is null then
    raise exception 'invoices_guard_recorded_payments can only run as a trigger.';
  end if;

  if tg_op <> 'UPDATE' or new.total_amount >= old.total_amount then
    return new;
  end if;

  select coalesce(sum(amount), 0)::numeric(12,2)
  into recorded
  from public.invoice_payments
  where invoice_id = new.id
    and status = 'recorded';

  if recorded > new.total_amount then
    raise exception 'The invoice total cannot be reduced below the recorded payments.';
  end if;

  return new;
end;
$$;

revoke all on function public.invoice_payments_before_save() from public, anon, service_role;
revoke all on function public.invoices_guard_recorded_payments() from public, anon, service_role;
grant execute on function public.invoice_payments_before_save() to authenticated;
grant execute on function public.invoices_guard_recorded_payments() to authenticated;

create table public.invoice_payments (
  id uuid primary key default gen_random_uuid(),
  invoice_id uuid not null,
  client_user_id uuid not null,
  amount numeric(12,2) not null,
  paid_on date not null,
  method text,
  reference text,
  notes text,
  status text not null default 'recorded',
  created_by uuid,
  created_at timestamptz not null default timezone('utc', now()),
  updated_at timestamptz not null default timezone('utc', now()),
  constraint invoice_payments_invoice_id_fkey
    foreign key (invoice_id) references public.invoices (id) on delete restrict,
  constraint invoice_payments_client_user_id_fkey
    foreign key (client_user_id) references public.clients (user_id) on delete restrict,
  constraint invoice_payments_created_by_fkey
    foreign key (created_by) references auth.users (id) on delete set null,
  constraint invoice_payments_amount_positive check (amount > 0),
  constraint invoice_payments_status_check check (status in ('recorded', 'void')),
  constraint invoice_payments_method_check check (
    method is null or method in ('bank_transfer', 'upi', 'cash', 'card', 'cheque', 'other')
  ),
  constraint invoice_payments_reference_check check (
    reference is null or char_length(reference) between 1 and 80
  ),
  constraint invoice_payments_notes_check check (
    notes is null or char_length(notes) between 1 and 1000
  )
);

comment on table public.invoice_payments is
  'Payments recorded against invoices. This is not public.payments. Void rows stay for history and are excluded from the paid amount. The paid amount and outstanding balance are calculated from these rows and are not stored here.';

comment on column public.invoice_payments.amount is
  'Positive payment amount in the same numeric scale as invoices.total_amount. It does not change the invoice total.';

comment on column public.invoice_payments.status is
  'recorded counts toward the paid amount. void remains stored and does not count. Neither value changes invoices.status.';

comment on constraint invoice_payments_amount_positive on public.invoice_payments is
  'A payment amount must be greater than zero.';

comment on constraint invoice_payments_invoice_id_fkey on public.invoice_payments is
  'Deleting an invoice cannot delete its payment records.';

create index invoice_payments_invoice_id_idx
  on public.invoice_payments (invoice_id);

create index invoice_payments_client_user_id_idx
  on public.invoice_payments (client_user_id);

create index invoice_payments_invoice_status_idx
  on public.invoice_payments (invoice_id, status);

drop trigger if exists invoice_payments_before_save on public.invoice_payments;
create trigger invoice_payments_before_save
  before insert or update on public.invoice_payments
  for each row execute function public.invoice_payments_before_save();

drop trigger if exists invoice_payments_touch_updated_at on public.invoice_payments;
create trigger invoice_payments_touch_updated_at
  before update on public.invoice_payments
  for each row execute function public.touch_updated_at();

-- Name order places this after invoices_before_save and before invoices_touch_updated_at.
drop trigger if exists invoices_guard_recorded_payments on public.invoices;
create trigger invoices_guard_recorded_payments
  before update on public.invoices
  for each row execute function public.invoices_guard_recorded_payments();

alter table public.invoice_payments enable row level security;

revoke all on public.invoice_payments from anon, public, authenticated, service_role;
grant select, insert, update, delete on public.invoice_payments to authenticated;

-- Clients follow the same visibility rule as invoices_select: an active client
-- can read a payment only for their own sent, paid, or void invoice.
-- Developers and employers have no policy and no access_grants path.
drop policy if exists invoice_payments_select on public.invoice_payments;
create policy invoice_payments_select on public.invoice_payments
  for select to authenticated
  using (
    public.is_admin()
    or exists (
      select 1
      from public.invoices
      where invoices.id = invoice_payments.invoice_id
        and invoices.client_user_id = auth.uid()
        and invoices.client_user_id = invoice_payments.client_user_id
        and invoices.status in ('sent', 'paid', 'void')
        and public.app_role() = 'client'
        and public.profile_status() = 'active'
    )
  );

drop policy if exists invoice_payments_admin_insert on public.invoice_payments;
create policy invoice_payments_admin_insert on public.invoice_payments
  for insert to authenticated
  with check (public.is_admin());

drop policy if exists invoice_payments_admin_update on public.invoice_payments;
create policy invoice_payments_admin_update on public.invoice_payments
  for update to authenticated
  using (public.is_admin())
  with check (public.is_admin());

drop policy if exists invoice_payments_admin_delete on public.invoice_payments;
create policy invoice_payments_admin_delete on public.invoice_payments
  for delete to authenticated
  using (public.is_admin());

comment on policy invoice_payments_select on public.invoice_payments is
  'Admins can read every invoice payment. An active client can read payments for their own visible invoices. Other roles cannot.';

comment on policy invoice_payments_admin_insert on public.invoice_payments is
  'Only an admin can create an invoice payment. The before-save trigger still enforces the client, invoice status, and overpayment rules.';

comment on policy invoice_payments_admin_update on public.invoice_payments is
  'Only an admin can edit an invoice payment. Editing or voiding a payment does not change the invoice.';

comment on policy invoice_payments_admin_delete on public.invoice_payments is
  'Only an admin can delete an invoice payment. Deletion does not change the invoice status or total.';

do $$
declare
  current_fingerprint text;
begin
  select md5(coalesce((
    select string_agg(
      a.attnum::text || ':' || a.attname || ':' || a.atttypid::text || ':' || a.atttypmod::text || ':' || a.attnotnull::text,
      ',' order by a.attnum
    )
    from pg_attribute a
    where a.attrelid = 'public.payments'::regclass
      and a.attnum > 0
      and not a.attisdropped
  ), ''))
    || ':'
    || md5(coalesce((
      select string_agg(
        id::text || '|' || project_id::text || '|' || amount::text || '|' || milestone || '|' || status
          || '|' || coalesce(due_date::text, '')
          || '|' || coalesce(paid_at::text, '')
          || '|' || coalesce(payment_method, '')
          || '|' || created_at::text || '|' || updated_at::text,
        ',' order by id
      )
      from public.payments
    ), ''))
  into current_fingerprint;

  if current_fingerprint is distinct from current_setting('invoice_payments.payments_fingerprint', true) then
    raise exception 'public.payments changed during this migration. The transaction was rolled back.';
  end if;
end $$;

commit;
