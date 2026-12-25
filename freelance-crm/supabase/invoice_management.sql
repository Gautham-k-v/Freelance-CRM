-- Invoice records for the Freelance CRM.
-- Run this entire file once in the Supabase SQL Editor after profiles, clients, and projects exist.
-- The opening check refuses this file after a later invoice function is installed.
-- It creates public.invoices and public.invoice_items only.
-- It does not change payments, projects, tasks, clients, profiles, or existing functions.
-- It does not change can_read_record or any policy on an existing table.
-- It does not disable Row Level Security.
-- It does not grant anonymous access.
-- It does not insert sample invoices or invoice items.
--
-- The checks run first. If a required table or function is missing, or an invoices
-- table already exists with a different shape, this file raises an exception and
-- the transaction rolls back. Nothing is changed in that case.

begin;

do $legacy_guard$
declare
  save_fn regprocedure;
  save_def text;
  items_fn regprocedure;
begin
  save_fn := to_regprocedure('public.invoices_before_save()');
  if save_fn is not null then
    save_def := pg_get_functiondef(save_fn);
    if position('The generated invoice number is not in the required format.' in save_def) > 0
      or position('The tax rate cannot be changed after an invoice leaves draft.' in save_def) > 0
    then
      raise exception 'invoices_before_save() is already newer than this script. supabase/invoice_management.sql was not applied.';
    end if;
  end if;

  items_fn := to_regprocedure('public.invoice_items_guard()');
  if items_fn is not null then
    if position('Sent, paid, and void invoices cannot change line items.' in pg_get_functiondef(items_fn)) > 0 then
      raise exception 'invoice_items_guard() already protects sent invoices. supabase/invoice_management.sql was not applied.';
    end if;
  end if;
end
$legacy_guard$;

do $$
declare
  expected_invoice_columns text[] := array[
    'client_user_id',
    'created_at',
    'due_date',
    'id',
    'invoice_number',
    'issue_date',
    'notes',
    'project_id',
    'status',
    'subtotal',
    'tax_amount',
    'tax_rate',
    'total_amount',
    'updated_at'
  ];
  expected_item_columns text[] := array[
    'created_at',
    'description',
    'id',
    'invoice_id',
    'line_total',
    'quantity',
    'unit_price',
    'updated_at'
  ];
  actual_columns text[];
begin
  if to_regclass('public.profiles') is null then
    raise exception 'public.profiles was not found. An invoice client must point at an existing profile.';
  end if;
  if to_regclass('public.clients') is null then
    raise exception 'public.clients was not found. An invoice must belong to an existing client.';
  end if;
  if to_regclass('public.projects') is null then
    raise exception 'public.projects was not found. An optional project link needs the existing projects table.';
  end if;
  if to_regprocedure('public.touch_updated_at()') is null then
    raise exception 'public.touch_updated_at() was not found. This file does not create it.';
  end if;
  if to_regprocedure('public.is_admin()') is null
    or to_regprocedure('public.app_role()') is null
    or to_regprocedure('public.profile_status()') is null then
    raise exception 'The existing admin, role, or profile status helper was not found. This file does not create those functions.';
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
    raise exception 'public.clients.user_id is not a required uuid. This file does not change the clients table.';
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
    raise exception 'public.clients.user_id is not unique. This file does not change the clients table.';
  end if;

  if not exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'projects'
      and column_name = 'id'
      and udt_name = 'int4'
  ) then
    raise exception 'public.projects.id is not an integer. This file does not change the projects table.';
  end if;

  if not exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'projects'
      and column_name = 'client_user_id'
      and udt_name = 'uuid'
  ) then
    raise exception 'public.projects.client_user_id is not a uuid. This file does not change the projects table.';
  end if;

  if (to_regclass('public.invoices') is null) <> (to_regclass('public.invoice_items') is null) then
    raise exception 'public.invoices and public.invoice_items must already exist together, or not exist at all. This file does not alter one table by itself.';
  end if;

  if to_regclass('public.invoices') is not null then
    select coalesce(array_agg(columns.column_name order by columns.column_name), '{}')
    into actual_columns
    from information_schema.columns as columns
    where columns.table_schema = 'public'
      and columns.table_name = 'invoices';

    if actual_columns <> expected_invoice_columns then
      raise exception 'public.invoices has an unexpected set of columns. This file does not alter an existing invoices table.';
    end if;

    if not exists (
      select 1 from information_schema.columns
      where table_schema = 'public' and table_name = 'invoices'
        and column_name in ('id', 'client_user_id') and udt_name = 'uuid' and is_nullable = 'NO'
      having count(*) = 2
    ) or not exists (
      select 1 from information_schema.columns
      where table_schema = 'public' and table_name = 'invoices'
        and column_name = 'project_id' and udt_name = 'int4' and is_nullable = 'YES'
    ) or not exists (
      select 1 from information_schema.columns
      where table_schema = 'public' and table_name = 'invoices'
        and column_name in ('invoice_number', 'status') and udt_name = 'text' and is_nullable = 'NO'
      having count(*) = 2
    ) or not exists (
      select 1 from information_schema.columns
      where table_schema = 'public' and table_name = 'invoices'
        and column_name = 'notes' and udt_name = 'text' and is_nullable = 'YES'
    ) or not exists (
      select 1 from information_schema.columns
      where table_schema = 'public' and table_name = 'invoices'
        and column_name in ('issue_date', 'due_date') and udt_name = 'date' and is_nullable = 'NO'
      having count(*) = 2
    ) or not exists (
      select 1 from information_schema.columns
      where table_schema = 'public' and table_name = 'invoices'
        and column_name in ('created_at', 'updated_at') and udt_name = 'timestamptz' and is_nullable = 'NO'
      having count(*) = 2
    ) or not exists (
      select 1 from information_schema.columns
      where table_schema = 'public' and table_name = 'invoices'
        and column_name in ('subtotal', 'tax_amount', 'total_amount')
        and udt_name = 'numeric' and numeric_precision = 12 and numeric_scale = 2 and is_nullable = 'NO'
      having count(*) = 3
    ) or not exists (
      select 1 from information_schema.columns
      where table_schema = 'public' and table_name = 'invoices'
        and column_name = 'tax_rate'
        and udt_name = 'numeric' and numeric_precision = 5 and numeric_scale = 2 and is_nullable = 'NO'
    ) then
      raise exception 'public.invoices has an unexpected column type. This file does not alter an existing invoices table.';
    end if;

    if not exists (
      select 1 from pg_constraint
      where conrelid = 'public.invoices'::regclass and conname = 'invoices_pkey' and contype = 'p'
    ) or not exists (
      select 1 from pg_constraint
      where conrelid = 'public.invoices'::regclass and conname = 'invoices_client_user_id_fkey' and confdeltype = 'r'
    ) or not exists (
      select 1 from pg_constraint
      where conrelid = 'public.invoices'::regclass and conname = 'invoices_project_id_fkey' and confdeltype = 'n'
    ) or not exists (
      select 1 from pg_constraint
      where conrelid = 'public.invoices'::regclass and conname = 'invoices_invoice_number_key' and contype = 'u'
    ) or not exists (
      select 1 from pg_constraint
      where conrelid = 'public.invoices'::regclass
        and conname in (
          'invoices_due_after_issue',
          'invoices_amounts_nonnegative',
          'invoices_tax_rate_range',
          'invoices_tax_equation',
          'invoices_total_equation',
          'invoices_status_check'
        )
      having count(*) = 6
    ) then
      raise exception 'public.invoices is missing an expected key or check. This file does not alter an existing invoices table.';
    end if;
  end if;

  if to_regclass('public.invoice_items') is not null then
    select coalesce(array_agg(columns.column_name order by columns.column_name), '{}')
    into actual_columns
    from information_schema.columns as columns
    where columns.table_schema = 'public'
      and columns.table_name = 'invoice_items';

    if actual_columns <> expected_item_columns then
      raise exception 'public.invoice_items has an unexpected set of columns. This file does not alter an existing invoice_items table.';
    end if;

    if not exists (
      select 1 from information_schema.columns
      where table_schema = 'public' and table_name = 'invoice_items'
        and column_name in ('id', 'invoice_id') and udt_name = 'uuid' and is_nullable = 'NO'
      having count(*) = 2
    ) or not exists (
      select 1 from information_schema.columns
      where table_schema = 'public' and table_name = 'invoice_items'
        and column_name = 'description' and udt_name = 'text' and is_nullable = 'NO'
    ) or not exists (
      select 1 from information_schema.columns
      where table_schema = 'public' and table_name = 'invoice_items'
        and column_name in ('quantity', 'unit_price', 'line_total')
        and udt_name = 'numeric' and numeric_precision = 12 and numeric_scale = 2 and is_nullable = 'NO'
      having count(*) = 3
    ) or not exists (
      select 1 from information_schema.columns
      where table_schema = 'public' and table_name = 'invoice_items'
        and column_name = 'line_total' and is_generated = 'ALWAYS'
    ) or not exists (
      select 1 from information_schema.columns
      where table_schema = 'public' and table_name = 'invoice_items'
        and column_name in ('created_at', 'updated_at') and udt_name = 'timestamptz' and is_nullable = 'NO'
      having count(*) = 2
    ) then
      raise exception 'public.invoice_items has an unexpected column type. This file does not alter an existing invoice_items table.';
    end if;

    if not exists (
      select 1 from pg_constraint
      where conrelid = 'public.invoice_items'::regclass and conname = 'invoice_items_pkey' and contype = 'p'
    ) or not exists (
      select 1 from pg_constraint
      where conrelid = 'public.invoice_items'::regclass and conname = 'invoice_items_invoice_id_fkey' and confdeltype = 'c'
    ) or not exists (
      select 1 from pg_constraint
      where conrelid = 'public.invoice_items'::regclass
        and conname in (
          'invoice_items_description_check',
          'invoice_items_quantity_check',
          'invoice_items_unit_price_check'
        )
      having count(*) = 3
    ) then
      raise exception 'public.invoice_items is missing an expected key or check. This file does not alter an existing invoice_items table.';
    end if;
  end if;
end $$;

create sequence if not exists public.invoice_number_seq;

create table if not exists public.invoices (
  id uuid primary key default gen_random_uuid(),
  invoice_number text not null,
  client_user_id uuid not null,
  project_id integer,
  issue_date date not null default (timezone('utc', now()))::date,
  due_date date not null,
  subtotal numeric(12,2) not null default 0,
  tax_rate numeric(5,2) not null default 0,
  tax_amount numeric(12,2) not null default 0,
  total_amount numeric(12,2) not null default 0,
  status text not null default 'draft',
  notes text,
  created_at timestamptz not null default timezone('utc', now()),
  updated_at timestamptz not null default timezone('utc', now()),
  constraint invoices_invoice_number_key unique (invoice_number),
  constraint invoices_client_user_id_fkey foreign key (client_user_id) references public.clients (user_id) on delete restrict,
  constraint invoices_project_id_fkey foreign key (project_id) references public.projects (id) on delete set null,
  constraint invoices_due_after_issue check (due_date >= issue_date),
  constraint invoices_amounts_nonnegative check (subtotal >= 0 and tax_amount >= 0 and total_amount >= 0),
  constraint invoices_tax_rate_range check (tax_rate >= 0 and tax_rate <= 100),
  constraint invoices_tax_equation check (tax_amount = round(subtotal * tax_rate / 100, 2)),
  constraint invoices_total_equation check (total_amount = subtotal + tax_amount),
  constraint invoices_status_check check (status in ('draft', 'sent', 'paid', 'void'))
);

create table if not exists public.invoice_items (
  id uuid primary key default gen_random_uuid(),
  invoice_id uuid not null,
  description text not null,
  quantity numeric(12,2) not null,
  unit_price numeric(12,2) not null,
  line_total numeric(12,2) generated always as ((round(quantity * unit_price, 2))::numeric(12,2)) stored,
  created_at timestamptz not null default timezone('utc', now()),
  updated_at timestamptz not null default timezone('utc', now()),
  constraint invoice_items_invoice_id_fkey foreign key (invoice_id) references public.invoices (id) on delete cascade,
  constraint invoice_items_description_check check (char_length(btrim(description)) between 1 and 500),
  constraint invoice_items_quantity_check check (quantity > 0),
  constraint invoice_items_unit_price_check check (unit_price >= 0)
);

create index if not exists invoices_client_user_id_idx on public.invoices (client_user_id);
create index if not exists invoices_project_id_idx on public.invoices (project_id);
create index if not exists invoices_status_idx on public.invoices (status);
create index if not exists invoice_items_invoice_id_idx on public.invoice_items (invoice_id);

-- Assigns INV-YYYY-0001 from the sequence when the number is omitted.
-- nextval is atomic, so concurrent inserts receive different numbers.
-- The unique invoice_number constraint rejects any remaining collision.
create or replace function public.invoices_before_save()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  project_client uuid;
  item_sum numeric(12,2);
begin
  if tg_op is null then
    raise exception 'invoices_before_save can only run as a trigger.';
  end if;

  if tg_op = 'INSERT' and new.status is distinct from 'draft' then
    raise exception 'A new invoice must start as draft.';
  end if;

  if tg_op = 'INSERT' and (new.invoice_number is null or btrim(new.invoice_number) = '') then
    new.invoice_number := 'INV-'
      || to_char(coalesce(new.issue_date, (timezone('utc', now()))::date), 'YYYY')
      || '-'
      || lpad(nextval('public.invoice_number_seq')::text, 4, '0');
  end if;

  if tg_op = 'UPDATE' then
    new.id := old.id;
    new.created_at := old.created_at;
    if new.invoice_number is distinct from old.invoice_number then
      raise exception 'The invoice number cannot be changed.';
    end if;
    if new.status is distinct from old.status
      and not (
        (old.status = 'draft' and new.status in ('sent', 'void'))
        or (old.status = 'sent' and new.status in ('paid', 'void'))
        or (old.status = 'paid' and new.status = 'void')
      ) then
      raise exception 'That invoice status change is not allowed.';
    end if;
  end if;

  if new.project_id is not null then
    select client_user_id
    into project_client
    from public.projects
    where id = new.project_id;

    if project_client is null or project_client is distinct from new.client_user_id then
      raise exception 'The project must belong to the selected invoice client.';
    end if;
  end if;

  select coalesce(round(sum(line_total), 2), 0)::numeric(12,2)
  into item_sum
  from public.invoice_items
  where invoice_id = new.id;

  new.subtotal := item_sum;
  new.tax_amount := round(new.subtotal * new.tax_rate / 100, 2)::numeric(12,2);
  new.total_amount := new.subtotal + new.tax_amount;
  return new;
end;
$$;

create or replace function public.invoices_guard_delete()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if tg_op is null then
    raise exception 'invoices_guard_delete can only run as a trigger.';
  end if;
  if old.status <> 'draft' then
    raise exception 'Only a draft invoice can be deleted.';
  end if;

  -- The item refresh trigger must not update an invoice that this statement is deleting.
  perform set_config(
    'invoice.deleting_ids',
    coalesce(current_setting('invoice.deleting_ids', true), '') || old.id::text || ',',
    true
  );
  return old;
end;
$$;

create or replace function public.invoice_items_guard()
returns trigger
language plpgsql
set search_path = public
as $$
declare
  parent_status text;
begin
  if tg_op is null then
    raise exception 'invoice_items_guard can only run as a trigger.';
  end if;

  if tg_op in ('INSERT', 'UPDATE') then
    select status into parent_status from public.invoices where id = new.invoice_id;
    if parent_status is null then
      raise exception 'The invoice line must belong to an invoice.';
    end if;
    if parent_status in ('paid', 'void') then
      raise exception 'Paid and void invoices cannot change line items.';
    end if;
  end if;

  if tg_op in ('UPDATE', 'DELETE') then
    select status into parent_status from public.invoices where id = old.invoice_id;
    if parent_status in ('paid', 'void') then
      raise exception 'Paid and void invoices cannot change line items.';
    end if;
  end if;

  if tg_op = 'DELETE' then
    return old;
  end if;
  return new;
end;
$$;

create or replace function public.invoice_items_refresh_totals()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  target uuid;
  deleting_ids text := coalesce(current_setting('invoice.deleting_ids', true), '');
begin
  if tg_op is null then
    raise exception 'invoice_items_refresh_totals can only run as a trigger.';
  end if;

  target := case when tg_op = 'DELETE' then old.invoice_id else new.invoice_id end;
  if position(',' || target::text || ',' in ',' || deleting_ids) = 0 then
    update public.invoices
    set updated_at = updated_at
    where id = target;
  end if;

  if tg_op = 'UPDATE' and old.invoice_id is distinct from new.invoice_id and position(',' || old.invoice_id::text || ',' in ',' || deleting_ids) = 0 then
    update public.invoices
    set updated_at = updated_at
    where id = old.invoice_id;
  end if;

  if tg_op = 'DELETE' then
    return old;
  end if;
  return new;
end;
$$;

create or replace function public.invoices_assert_totals()
returns trigger
language plpgsql
set search_path = public
as $$
declare
  target uuid;
  header public.invoices%rowtype;
  item_sum numeric(12,2);
  expected_tax numeric(12,2);
begin
  if tg_table_name = 'invoices' then
    target := coalesce(new.id, old.id);
  else
    target := coalesce(new.invoice_id, old.invoice_id);
  end if;

  select *
  into header
  from public.invoices
  where id = target;

  if not found then
    return null;
  end if;

  select coalesce(round(sum(line_total), 2), 0)::numeric(12,2)
  into item_sum
  from public.invoice_items
  where invoice_id = target;

  expected_tax := round(header.subtotal * header.tax_rate / 100, 2)::numeric(12,2);

  if header.subtotal is distinct from item_sum
    or header.tax_amount is distinct from expected_tax
    or header.total_amount is distinct from header.subtotal + header.tax_amount then
    raise exception 'The invoice totals do not match its line items and tax rate.';
  end if;

  return null;
end;
$$;

revoke all on function public.invoices_before_save() from public, anon;
revoke all on function public.invoices_guard_delete() from public, anon;
revoke all on function public.invoice_items_guard() from public, anon;
revoke all on function public.invoice_items_refresh_totals() from public, anon;
revoke all on function public.invoices_assert_totals() from public, anon;
grant execute on function public.invoices_before_save() to authenticated;
grant execute on function public.invoices_guard_delete() to authenticated;
grant execute on function public.invoice_items_guard() to authenticated;
grant execute on function public.invoice_items_refresh_totals() to authenticated;
grant execute on function public.invoices_assert_totals() to authenticated;

revoke all on sequence public.invoice_number_seq from public, anon, authenticated, service_role;

drop trigger if exists invoices_before_save on public.invoices;
create trigger invoices_before_save
  before insert or update on public.invoices
  for each row execute function public.invoices_before_save();

drop trigger if exists invoices_touch_updated_at on public.invoices;
create trigger invoices_touch_updated_at
  before update on public.invoices
  for each row execute function public.touch_updated_at();

drop trigger if exists invoices_guard_delete on public.invoices;
create trigger invoices_guard_delete
  before delete on public.invoices
  for each row execute function public.invoices_guard_delete();

drop trigger if exists invoice_items_guard on public.invoice_items;
create trigger invoice_items_guard
  before insert or update or delete on public.invoice_items
  for each row execute function public.invoice_items_guard();

drop trigger if exists invoice_items_touch_updated_at on public.invoice_items;
create trigger invoice_items_touch_updated_at
  before update on public.invoice_items
  for each row execute function public.touch_updated_at();

drop trigger if exists invoice_items_refresh_totals on public.invoice_items;
create trigger invoice_items_refresh_totals
  after insert or update or delete on public.invoice_items
  for each row execute function public.invoice_items_refresh_totals();

drop trigger if exists invoices_totals_match on public.invoices;
create constraint trigger invoices_totals_match
  after insert or update on public.invoices
  deferrable initially deferred
  for each row execute function public.invoices_assert_totals();

drop trigger if exists invoice_items_totals_match on public.invoice_items;
create constraint trigger invoice_items_totals_match
  after insert or update or delete on public.invoice_items
  deferrable initially deferred
  for each row execute function public.invoices_assert_totals();

alter table public.invoices enable row level security;
alter table public.invoice_items enable row level security;

revoke all on public.invoices from anon, public, authenticated, service_role;
revoke all on public.invoice_items from anon, public, authenticated, service_role;
grant select, insert, update, delete on public.invoices to authenticated;
grant select, insert, update, delete on public.invoice_items to authenticated;

drop policy if exists invoices_select on public.invoices;
create policy invoices_select on public.invoices
  for select to authenticated
  using (
    public.is_admin()
    or (
      public.app_role() = 'client'
      and public.profile_status() = 'active'
      and client_user_id = auth.uid()
      and status in ('sent', 'paid', 'void')
    )
  );

drop policy if exists invoices_admin_insert on public.invoices;
create policy invoices_admin_insert on public.invoices
  for insert to authenticated
  with check (public.is_admin());

drop policy if exists invoices_admin_update on public.invoices;
create policy invoices_admin_update on public.invoices
  for update to authenticated
  using (public.is_admin())
  with check (public.is_admin());

drop policy if exists invoices_admin_delete on public.invoices;
create policy invoices_admin_delete on public.invoices
  for delete to authenticated
  using (public.is_admin() and status = 'draft');

drop policy if exists invoice_items_select on public.invoice_items;
create policy invoice_items_select on public.invoice_items
  for select to authenticated
  using (
    public.is_admin()
    or exists (
      select 1
      from public.invoices
      where invoices.id = invoice_items.invoice_id
        and invoices.client_user_id = auth.uid()
        and invoices.status in ('sent', 'paid', 'void')
        and public.app_role() = 'client'
        and public.profile_status() = 'active'
    )
  );

drop policy if exists invoice_items_admin_insert on public.invoice_items;
create policy invoice_items_admin_insert on public.invoice_items
  for insert to authenticated
  with check (
    public.is_admin()
    and exists (
      select 1
      from public.invoices
      where invoices.id = invoice_id
        and invoices.status in ('draft', 'sent')
    )
  );

drop policy if exists invoice_items_admin_update on public.invoice_items;
create policy invoice_items_admin_update on public.invoice_items
  for update to authenticated
  using (
    public.is_admin()
    and exists (
      select 1
      from public.invoices
      where invoices.id = invoice_id
        and invoices.status in ('draft', 'sent')
    )
  )
  with check (
    public.is_admin()
    and exists (
      select 1
      from public.invoices
      where invoices.id = invoice_id
        and invoices.status in ('draft', 'sent')
    )
  );

drop policy if exists invoice_items_admin_delete on public.invoice_items;
create policy invoice_items_admin_delete on public.invoice_items
  for delete to authenticated
  using (
    public.is_admin()
    and exists (
      select 1
      from public.invoices
      where invoices.id = invoice_id
        and invoices.status in ('draft', 'sent')
    )
  );

commit;
