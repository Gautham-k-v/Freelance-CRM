-- Salary ledger for the Freelance CRM.
-- Run this entire file once in the Supabase SQL Editor after supabase/developer_management.sql.
--
-- This file creates public.salary_records only.
-- It does not create, alter, rename, or rewrite employees, invoices, invoice_payments,
-- expenses, payments, profiles, projects, or access_grants.
-- It does not read or copy employees.pay_rate.
-- It does not change employees.pay_type.
-- It does not call can_read_record() or add a salary resource to access_grants.
-- It does not change employer portal functions.
-- It does not insert sample salary records.
-- It does not disable Row Level Security.
-- It does not grant anonymous access, delete access, or extra service_role privileges.
-- It does not grant truncate.
--
-- Run this file once. If public.salary_records already exists, the opening
-- check raises an exception and the transaction rolls back, so a second run
-- changes nothing. The create statements are not idempotent.

begin;

do $$
begin
  if to_regclass('public.salary_records') is not null then
    raise exception 'public.salary_records already exists. This file is meant to run once and did not change anything.';
  end if;

  if to_regclass('public.employees') is null then
    raise exception 'public.employees was not found. Run supabase/developer_management.sql first. This file does not create employees.';
  end if;

  if to_regclass('auth.users') is null then
    raise exception 'auth.users was not found. This file does not create it.';
  end if;

  if to_regprocedure('public.is_admin()') is null
    or to_regprocedure('public.app_role()') is null
    or to_regprocedure('public.touch_updated_at()') is null then
    raise exception 'The existing admin, role, or timestamp helper was not found. This file does not create those functions.';
  end if;

  if to_regprocedure('public.salary_records_before_save()') is not null then
    raise exception 'public.salary_records_before_save() already exists. This file does not replace it.';
  end if;

  if exists (
    select 1
    from pg_policies
    where schemaname = 'public'
      and tablename = 'salary_records'
      and policyname in (
        'salary_records_select',
        'salary_records_insert',
        'salary_records_update',
        'salary_records_delete'
      )
  ) then
    raise exception 'public.salary_records already has a salary policy. This file does not replace it.';
  end if;

  if not exists (select 1 from pg_roles where rolname = 'authenticated')
    or not exists (select 1 from pg_roles where rolname = 'anon') then
    raise exception 'The authenticated or anon role was not found. This file does not create roles.';
  end if;

  if not exists (
    select 1
    from pg_proc
    where proname = 'touch_updated_at'
      and pronamespace = 'public'::regnamespace
      and pg_get_function_identity_arguments(oid) = ''
      and prorettype = 'trigger'::regtype
      and prosecdef = false
  ) then
    raise exception 'public.touch_updated_at() is not the existing non-definer trigger function. This file does not replace it.';
  end if;

  if not exists (
    select 1
    from pg_proc
    where proname = 'is_admin'
      and pronamespace = 'public'::regnamespace
      and pg_get_function_identity_arguments(oid) = ''
      and prorettype = 'bool'::regtype
  ) or not exists (
    select 1
    from pg_proc
    where proname = 'app_role'
      and pronamespace = 'public'::regnamespace
      and pg_get_function_identity_arguments(oid) = ''
      and prorettype = 'text'::regtype
  ) then
    raise exception 'public.is_admin() or public.app_role() does not have the expected result type. This file does not replace those functions.';
  end if;

  if not exists (
    select 1
    from pg_attribute
    where attrelid = 'public.employees'::regclass
      and attname = 'user_id'
      and attnum > 0
      and not attisdropped
      and attnotnull
      and atttypid = 'uuid'::regtype
  ) then
    raise exception 'public.employees.user_id is not a required uuid. This file does not change employees.';
  end if;

  if not exists (
    select 1
    from pg_index index_row
    join pg_attribute attribute
      on attribute.attrelid = index_row.indrelid
     and attribute.attnum = (string_to_array(index_row.indkey::text, ' '))[1]::smallint
     and attribute.attname = 'user_id'
     and attribute.attnum > 0
     and not attribute.attisdropped
    where index_row.indrelid = 'public.employees'::regclass
      and index_row.indisunique
      and index_row.indisvalid
      and index_row.indisready
      and index_row.indpred is null
      and index_row.indnkeyatts = 1
  ) then
    raise exception 'public.employees.user_id is not backed by a valid, ready, non-partial unique index on that column alone. This file does not change employees.';
  end if;
end $$;

-- Trims notes, assigns the signed-in creator, and keeps paid history fixed.
-- This function is not security definer. auth.uid() is already schema-qualified,
-- and the row policies decide who may read or write. The function does not read
-- employees.pay_rate, access_grants, or any other table.
create function public.salary_records_before_save()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if tg_op is null then
    raise exception 'salary_records_before_save can only run as a trigger.';
  end if;

  if tg_op = 'UPDATE' then
    new.id := old.id;
    new.created_at := old.created_at;
    new.created_by := old.created_by;
  else
    new.created_by := auth.uid();
    new.created_at := now();
    new.updated_at := new.created_at;
  end if;

  new.notes := nullif(btrim(coalesce(new.notes, '')), '');
  new.pay_type := btrim(coalesce(new.pay_type, ''));
  new.status := btrim(coalesce(new.status, ''));
  if new.payment_method is not null then
    new.payment_method := nullif(btrim(new.payment_method), '');
  end if;

  if tg_op = 'UPDATE' and old.status = 'paid' then
    if new.status = 'cancelled' then
      raise exception 'A paid salary record cannot be cancelled.';
    end if;

    if new.employee_user_id is distinct from old.employee_user_id
      or new.pay_type is distinct from old.pay_type
      or new.period_start is distinct from old.period_start
      or new.period_end is distinct from old.period_end
      or new.gross_amount is distinct from old.gross_amount
      or new.bonus is distinct from old.bonus
      or new.deduction is distinct from old.deduction
      or new.status is distinct from old.status
      or new.paid_on is distinct from old.paid_on
      or new.payment_method is distinct from old.payment_method
    then
      raise exception 'A paid salary record can only be changed in its notes.';
    end if;
  end if;

  if new.pay_type = 'monthly'
    and (
      new.period_start is null
      or new.period_end is null
      or extract(day from new.period_start) <> 1
      or extract(day from (new.period_end + 1)) <> 1
      or extract(year from new.period_start) is distinct from extract(year from new.period_end)
      or extract(month from new.period_start) is distinct from extract(month from new.period_end)
    )
  then
    raise exception 'A monthly salary record must start on the first day of a month and end on the last day of that same month.';
  end if;

  return new;
end;
$$;

-- Trigger execution does not need the caller's EXECUTE privilege.
-- The function stays unavailable to authenticated, anon, and service_role.
revoke all on function public.salary_records_before_save() from public, anon, authenticated, service_role;

create table public.salary_records (
  id uuid primary key default gen_random_uuid(),
  employee_user_id uuid not null,
  pay_type text not null,
  period_start date not null,
  period_end date not null,
  gross_amount numeric(12,2) not null,
  bonus numeric(12,2) not null default 0,
  deduction numeric(12,2) not null default 0,
  net_amount numeric(12,2) generated always as ((gross_amount + bonus - deduction)::numeric(12,2)) stored,
  status text not null default 'pending',
  paid_on date,
  payment_method text,
  notes text,
  created_by uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint salary_records_employee_user_id_fkey
    foreign key (employee_user_id) references public.employees (user_id) on delete restrict,
  constraint salary_records_created_by_fkey
    foreign key (created_by) references auth.users (id) on delete set null,
  constraint salary_records_pay_type_check check (
    pay_type in ('monthly', 'hourly', 'per_project')
  ),
  constraint salary_records_period_order_check check (period_end >= period_start),
  constraint salary_records_monthly_period_check check (
    pay_type <> 'monthly'
    or (
      extract(day from period_start) = 1
      and extract(day from (period_end + 1)) = 1
      and extract(year from period_start) = extract(year from period_end)
      and extract(month from period_start) = extract(month from period_end)
    )
  ),
  constraint salary_records_gross_amount_check check (gross_amount >= 0),
  constraint salary_records_bonus_check check (bonus >= 0),
  constraint salary_records_deduction_check check (deduction >= 0),
  constraint salary_records_net_amount_check check (net_amount >= 0),
  constraint salary_records_status_check check (
    status in ('pending', 'scheduled', 'paid', 'cancelled')
  ),
  constraint salary_records_payment_state_check check (
    (
      status = 'paid'
      and paid_on is not null
      and payment_method is not null
    )
    or (
      status <> 'paid'
      and paid_on is null
      and payment_method is null
    )
  ),
  constraint salary_records_payment_method_check check (
    payment_method is null
    or payment_method in ('bank_transfer', 'upi', 'cash', 'card', 'cheque', 'other')
  ),
  constraint salary_records_notes_check check (
    notes is null or char_length(notes) between 1 and 1000
  )
);

comment on table public.salary_records is
  'Employee salary history. This is not public.payments, public.invoice_payments, or public.expenses. Amounts are entered on the record. employees.pay_rate is not copied and is not used to calculate them.';

comment on column public.salary_records.employee_user_id is
  'The employee profile this payment belongs to. Deleting that employee is blocked while a salary row exists.';

comment on column public.salary_records.pay_type is
  'The compensation type for this record: monthly, hourly, or per_project. It stays as entered if employees.pay_type changes later.';

comment on column public.salary_records.gross_amount is
  'Manually entered base amount in the same numeric scale as invoices.total_amount. The application displays it in rupees. It is not calculated from employees.pay_rate.';

comment on column public.salary_records.net_amount is
  'Stored generated value: gross_amount + bonus - deduction. A write cannot supply this column.';

comment on column public.salary_records.status is
  'pending, scheduled, paid, or cancelled. Cancelled rows stay as history. Paid rows cannot be cancelled or deleted.';

comment on column public.salary_records.created_by is
  'The signed-in user recorded by salary_records_before_save. It is cleared if that auth user is deleted, and it cannot be changed on update.';

comment on constraint salary_records_monthly_period_check on public.salary_records is
  'A monthly record starts on the first day of a month and ends on the last day of that same month. Hourly and per-project records may use other ranges.';

comment on constraint salary_records_payment_state_check on public.salary_records is
  'Paid records require a payment date and method. Every other status keeps both empty.';

comment on constraint salary_records_net_amount_check on public.salary_records is
  'The deduction cannot be larger than the gross amount plus the bonus.';

create unique index salary_records_active_period_idx
  on public.salary_records (employee_user_id, period_start, period_end)
  where status <> 'cancelled';

create index salary_records_employee_user_id_idx
  on public.salary_records (employee_user_id);

create index salary_records_status_idx
  on public.salary_records (status);

comment on index public.salary_records_active_period_idx is
  'One active salary record for an employee and the exact period. Cancelled rows are excluded, so a cancelled record can be replaced. Different date ranges may still overlap.';

drop trigger if exists salary_records_before_save on public.salary_records;
create trigger salary_records_before_save
  before insert or update on public.salary_records
  for each row execute function public.salary_records_before_save();

-- Name order places this after salary_records_before_save.
drop trigger if exists salary_records_touch_updated_at on public.salary_records;
create trigger salary_records_touch_updated_at
  before update on public.salary_records
  for each row execute function public.touch_updated_at();

alter table public.salary_records enable row level security;

revoke all on public.salary_records from anon, public, authenticated, service_role;
grant select, insert, update on public.salary_records to authenticated;

-- Developers read only their own rows. Clients, employers, and access_grants have no path.
drop policy if exists salary_records_select on public.salary_records;
create policy salary_records_select on public.salary_records
  for select to authenticated
  using (
    public.is_admin()
    or (
      employee_user_id = auth.uid()
      and public.app_role() = 'developer'
    )
  );

drop policy if exists salary_records_insert on public.salary_records;
create policy salary_records_insert on public.salary_records
  for insert to authenticated
  with check (public.is_admin());

drop policy if exists salary_records_update on public.salary_records;
create policy salary_records_update on public.salary_records
  for update to authenticated
  using (public.is_admin())
  with check (public.is_admin());

comment on policy salary_records_select on public.salary_records is
  'An admin can read every salary record. A developer can read only rows for their own user id. Clients, employers, and access grants cannot.';

comment on policy salary_records_insert on public.salary_records is
  'Only an admin can create a salary record. The before-save trigger records the signed-in user.';

comment on policy salary_records_update on public.salary_records is
  'Only an admin can edit a salary record. A paid record accepts a notes change and rejects every other change.';

do $$
begin
  if has_table_privilege('anon', 'public.salary_records', 'SELECT')
    or has_table_privilege('authenticated', 'public.salary_records', 'DELETE')
    or has_table_privilege('authenticated', 'public.salary_records', 'TRUNCATE') then
    raise exception 'salary_records grants are broader than select, insert, and update for authenticated.';
  end if;

  if not has_table_privilege('authenticated', 'public.salary_records', 'SELECT')
    or not has_table_privilege('authenticated', 'public.salary_records', 'INSERT')
    or not has_table_privilege('authenticated', 'public.salary_records', 'UPDATE') then
    raise exception 'salary_records is missing select, insert, or update for authenticated.';
  end if;

  if exists (
    select 1
    from pg_policies
    where schemaname = 'public'
      and tablename = 'salary_records'
      and cmd = 'DELETE'
  ) then
    raise exception 'salary_records must not have a delete policy.';
  end if;

  if (
    select count(*)
    from pg_policies
    where schemaname = 'public'
      and tablename = 'salary_records'
      and policyname in ('salary_records_select', 'salary_records_insert', 'salary_records_update')
  ) <> 3 then
    raise exception 'salary_records is missing a select, insert, or update policy.';
  end if;

  if not exists (
    select 1
    from pg_index index_row
    join pg_class index_class on index_class.oid = index_row.indexrelid
    join pg_namespace index_namespace on index_namespace.oid = index_class.relnamespace
    where index_namespace.nspname = 'public'
      and index_class.relname = 'salary_records_active_period_idx'
      and index_row.indrelid = 'public.salary_records'::regclass
      and index_row.indisunique
      and index_row.indisvalid
      and index_row.indisready
      and index_row.indnkeyatts = 3
      and index_row.indpred is not null
      and pg_get_expr(index_row.indpred, index_row.indrelid) in (
        '(status <> ''cancelled''::text)',
        'status <> ''cancelled''::text'
      )
      and (
        select array_agg(attribute.attname::text order by keys.ordinality)
        from unnest((string_to_array(index_row.indkey::text, ' '))[1:index_row.indnkeyatts]) with ordinality as keys(attnum_text, ordinality)
        join pg_attribute attribute
          on attribute.attrelid = index_row.indrelid
         and attribute.attnum = keys.attnum_text::smallint
         and attribute.attnum > 0
         and not attribute.attisdropped
      ) = array['employee_user_id', 'period_start', 'period_end']::text[]
  ) then
    raise exception 'The active salary period unique index was not created.';
  end if;
end $$;

commit;
