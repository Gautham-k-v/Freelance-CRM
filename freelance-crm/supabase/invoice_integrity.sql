-- Invoice and payment integrity.
-- Run this file once in the Supabase SQL Editor after supabase/invoice_status_integrity.sql.
-- It replaces public.invoices_before_save() and public.invoice_items_guard().
-- It adds public.save_invoice_draft() and limits invoice-line writes to drafts.
-- It does not recreate invoices or payments, and it does not change stored rows.
-- It does not change payment sync, email, notification, or reminder functions.
-- Do not run supabase/invoice_management.sql again after this file.
-- That older file replaces invoices_before_save() and removes these checks.

begin;

do $legacy_guard$
begin
  if to_regprocedure('public.invoices_before_save()') is not null
    and position('The generated invoice number is not in the required format.' in pg_get_functiondef('public.invoices_before_save()'::regprocedure)) > 0
  then
    raise exception 'invoices_before_save() already assigns the invoice number. supabase/invoice_integrity.sql was not applied.';
  end if;
end
$legacy_guard$;

do $$
begin
  if to_regclass('public.invoices') is null
    or to_regclass('public.invoice_items') is null
    or to_regclass('public.invoice_payments') is null
    or to_regclass('public.projects') is null
  then
    raise exception 'Invoice integrity needs invoices, invoice items, invoice payments, and projects.';
  end if;

  if to_regprocedure('public.invoices_before_save()') is null
    or to_regprocedure('public.invoice_items_guard()') is null
    or to_regprocedure('public.invoice_payments_before_save()') is null
    or to_regprocedure('public.invoice_payments_sync_status()') is null
    or to_regprocedure('public.invoice_apply_payment_status(uuid)') is null
    or to_regprocedure('public.invoices_guard_recorded_payments()') is null
    or to_regprocedure('public.is_admin()') is null
  then
    raise exception 'Invoice integrity needs the current invoice and payment functions. Run supabase/invoice_status_integrity.sql first.';
  end if;

  if not exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'invoices'
      and column_name = 'tax_rate'
      and udt_name = 'numeric'
  ) or not exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'invoices'
      and column_name = 'total_amount'
      and udt_name = 'numeric'
  ) or not exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'invoices'
      and column_name = 'client_user_id'
      and udt_name = 'uuid'
  ) or not exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'invoices'
      and column_name = 'status'
      and udt_name = 'text'
  ) then
    raise exception 'An invoice tax, total, client, or status column was not found. Invoice integrity was not changed.';
  end if;
end $$;

-- Keeps the payment rules from invoice_status_integrity.sql.
-- A sent, paid, or void invoice cannot change its client or tax rate.
-- When a sent or paid total changes, recorded payments select sent or paid.
-- Draft and void statuses are not rewritten by that comparison.
create or replace function public.invoices_before_save()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  project_client uuid;
  item_sum numeric(12,2);
  recorded numeric(12,2);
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
        or (old.status = 'paid' and new.status in ('sent', 'void'))
      ) then
      raise exception 'That invoice status change is not allowed.';
    end if;
    if old.status in ('sent', 'paid', 'void') then
      if new.tax_rate is distinct from old.tax_rate then
        raise exception 'The tax rate cannot be changed after an invoice leaves draft.';
      end if;
      if new.client_user_id is distinct from old.client_user_id then
        raise exception 'The invoice client cannot be changed after an invoice leaves draft.';
      end if;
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

  if tg_op = 'UPDATE' and old.status in ('sent', 'paid') and new.status in ('sent', 'paid') then
    select coalesce(sum(amount), 0)::numeric(12,2)
    into recorded
    from public.invoice_payments
    where invoice_id = new.id
      and status = 'recorded';

    if recorded > new.total_amount then
      raise exception 'Recorded payments cannot exceed the invoice total.';
    end if;

    if old.status is distinct from new.status then
      if old.status = 'sent' and new.status = 'paid' and recorded is distinct from new.total_amount then
        raise exception 'An invoice can be marked paid only when recorded payments equal the invoice total.';
      end if;
      if old.status = 'paid' and new.status = 'sent' and recorded >= new.total_amount then
        raise exception 'A paid invoice can return to sent only when recorded payments are below the invoice total.';
      end if;
    elsif new.total_amount is distinct from old.total_amount
      or (old.status = 'paid' and recorded is distinct from new.total_amount) then
      if recorded = new.total_amount then
        new.status := 'paid';
      else
        new.status := 'sent';
      end if;
    end if;
  end if;

  return new;
end;
$$;

-- Sent invoices are included with paid and void. Payment rows use a different table,
-- so recording or voiding a payment does not pass through this guard.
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
    if parent_status in ('sent', 'paid', 'void') then
      raise exception 'Sent, paid, and void invoices cannot change line items.';
    end if;
  end if;

  if tg_op in ('UPDATE', 'DELETE') then
    select status into parent_status from public.invoices where id = old.invoice_id;
    if parent_status in ('sent', 'paid', 'void') then
      raise exception 'Sent, paid, and void invoices cannot change line items.';
    end if;
  end if;

  if tg_op = 'DELETE' then
    return old;
  end if;
  return new;
end;
$$;

-- Saves a draft header and its lines in one transaction.
-- A failure rolls the whole draft back. Sent, paid, and void invoices are rejected.
create or replace function public.save_invoice_draft(
  p_invoice_id uuid,
  p_client_user_id uuid,
  p_project_id integer,
  p_issue_date date,
  p_due_date date,
  p_tax_rate numeric,
  p_notes text,
  p_items jsonb
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  invoice_status text;
  item jsonb;
  pending jsonb := '[]'::jsonb;
  item_id uuid;
  item_quantity numeric(12,2);
  item_price numeric(12,2);
  item_description text;
  kept uuid[] := '{}';
  seen uuid[] := '{}';
  updated_count integer;
begin
  if auth.uid() is null or not public.is_admin() then
    raise exception 'This account cannot edit invoices.';
  end if;

  if p_invoice_id is null then
    raise exception 'This invoice is not stored.';
  end if;

  select status
  into invoice_status
  from public.invoices
  where id = p_invoice_id
  for update;

  if not found then
    raise exception 'This invoice is not stored.';
  end if;
  if invoice_status is distinct from 'draft' then
    raise exception 'Only a draft invoice can be edited.';
  end if;

  if p_client_user_id is null then
    raise exception 'Choose a client.';
  end if;
  if p_issue_date is null or p_due_date is null then
    raise exception 'Choose an issue date and a due date.';
  end if;
  if p_due_date < p_issue_date then
    raise exception 'The due date cannot be earlier than the issue date.';
  end if;
  if p_tax_rate is null or p_tax_rate < 0 or p_tax_rate > 100 or p_tax_rate <> round(p_tax_rate, 2) then
    raise exception 'Tax must be from 0 to 100, with up to 2 decimal places.';
  end if;
  if p_items is null or jsonb_typeof(p_items) is distinct from 'array' or jsonb_array_length(p_items) < 1 then
    raise exception 'Add at least one complete line.';
  end if;

  for item in select value from jsonb_array_elements(p_items)
  loop
    if jsonb_typeof(item) is distinct from 'object' then
      raise exception 'Add at least one complete line.';
    end if;

    item_description := btrim(coalesce(item->>'description', ''));
    if char_length(item_description) < 1 or char_length(item_description) > 500 then
      raise exception 'Enter a description of 1 to 500 characters.';
    end if;
    if coalesce(item->>'quantity', '') !~ '^[0-9]+(\.[0-9]{1,2})?$'
      or (item->>'quantity')::numeric <= 0
      or (item->>'quantity')::numeric > 9999999999.99
    then
      raise exception 'Quantity must be greater than zero, with up to 2 decimal places.';
    end if;
    if coalesce(item->>'unit_price', '') !~ '^[0-9]+(\.[0-9]{1,2})?$'
      or (item->>'unit_price')::numeric > 9999999999.99
    then
      raise exception 'Unit price cannot be negative. Use up to 2 decimal places.';
    end if;

    item_id := null;
    if nullif(item->>'id', '') is not null then
      if item->>'id' !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
        raise exception 'A line item does not belong to this draft.';
      end if;
      item_id := (item->>'id')::uuid;
      if item_id = any (seen) then
        raise exception 'A line item does not belong to this draft.';
      end if;
      if not exists (
        select 1
        from public.invoice_items
        where id = item_id
          and invoice_id = p_invoice_id
      ) then
        raise exception 'A line item does not belong to this draft.';
      end if;
      seen := array_append(seen, item_id);
      kept := array_append(kept, item_id);
    end if;

    pending := pending || jsonb_build_array(item);
  end loop;

  delete from public.invoice_items
  where invoice_id = p_invoice_id
    and not (id = any (kept));

  for item in select value from jsonb_array_elements(pending)
  loop
    item_description := btrim(item->>'description');
    item_quantity := (item->>'quantity')::numeric(12,2);
    item_price := (item->>'unit_price')::numeric(12,2);
    if nullif(item->>'id', '') is null then
      insert into public.invoice_items (invoice_id, description, quantity, unit_price)
      values (p_invoice_id, item_description, item_quantity, item_price);
    else
      update public.invoice_items
      set description = item_description,
          quantity = item_quantity,
          unit_price = item_price
      where id = (item->>'id')::uuid
        and invoice_id = p_invoice_id;
    end if;
  end loop;

  update public.invoices
  set client_user_id = p_client_user_id,
      project_id = p_project_id,
      issue_date = p_issue_date,
      due_date = p_due_date,
      tax_rate = p_tax_rate,
      notes = nullif(btrim(coalesce(p_notes, '')), '')
  where id = p_invoice_id
    and status = 'draft';

  get diagnostics updated_count = row_count;
  if updated_count <> 1 then
    raise exception 'Only a draft invoice can be edited.';
  end if;
end;
$$;

revoke all on function public.save_invoice_draft(uuid, uuid, integer, date, date, numeric, text, jsonb)
  from public, anon, authenticated, service_role;
grant execute on function public.save_invoice_draft(uuid, uuid, integer, date, date, numeric, text, jsonb)
  to authenticated;

-- Direct table writes follow the same draft-only line rule as the trigger.
-- Reading a sent invoice line is unchanged. Payment policies are unchanged.
drop policy if exists invoice_items_admin_insert on public.invoice_items;
create policy invoice_items_admin_insert on public.invoice_items
  for insert to authenticated
  with check (
    public.is_admin()
    and exists (
      select 1
      from public.invoices
      where invoices.id = invoice_id
        and invoices.status = 'draft'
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
        and invoices.status = 'draft'
    )
  )
  with check (
    public.is_admin()
    and exists (
      select 1
      from public.invoices
      where invoices.id = invoice_id
        and invoices.status = 'draft'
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
        and invoices.status = 'draft'
    )
  );

commit;
