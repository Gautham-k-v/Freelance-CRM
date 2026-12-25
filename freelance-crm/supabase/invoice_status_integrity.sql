-- Invoice financial status integrity.
-- Run this once in the Supabase SQL editor after invoice_management.sql and invoice_payments.sql.
-- The opening check refuses this file after invoice integrity or invoice numbering is installed.
-- Do not re-run invoice_management.sql afterward. That file replaces invoices_before_save
-- and would remove the payment checks added here.
--
-- Stored statuses stay draft, sent, paid, and void.
-- A sent invoice becomes paid only when recorded payments equal its total.
-- A paid invoice returns to sent only when recorded payments are below its total.
-- Draft and void invoices are left unchanged.
-- The backfill updates sent and paid invoices. If a stored total does not match its
-- line items, invoices_before_save rewrites the total and the deferred totals check
-- must still pass. A mismatch that cannot be reconciled raises and rolls this file back.

begin;

do $legacy_guard$
begin
  if to_regprocedure('public.invoices_before_save()') is not null
    and (
      position('The generated invoice number is not in the required format.' in pg_get_functiondef('public.invoices_before_save()'::regprocedure)) > 0
      or position('The tax rate cannot be changed after an invoice leaves draft.' in pg_get_functiondef('public.invoices_before_save()'::regprocedure)) > 0
    )
  then
    raise exception 'invoices_before_save() is already newer than this script. supabase/invoice_status_integrity.sql was not applied.';
  end if;
end
$legacy_guard$;

do $$
begin
  if to_regclass('public.invoices') is null or to_regclass('public.invoice_payments') is null then
    raise exception 'public.invoices and public.invoice_payments must already exist.';
  end if;
  if to_regprocedure('public.invoices_before_save()') is null then
    raise exception 'public.invoices_before_save() was not found. Run invoice_management.sql first.';
  end if;
end $$;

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

  if tg_op = 'UPDATE' and old.status is distinct from new.status
    and old.status in ('sent', 'paid')
    and new.status in ('sent', 'paid') then
    select coalesce(sum(amount), 0)::numeric(12,2)
    into recorded
    from public.invoice_payments
    where invoice_id = new.id
      and status = 'recorded';

    if old.status = 'sent' and new.status = 'paid' and recorded is distinct from new.total_amount then
      raise exception 'An invoice can be marked paid only when recorded payments equal the invoice total.';
    end if;
    if old.status = 'paid' and new.status = 'sent' and recorded >= new.total_amount then
      raise exception 'A paid invoice can return to sent only when recorded payments are below the invoice total.';
    end if;
  end if;

  return new;
end;
$$;

-- Runs after the payment row change so the sum includes an insert and excludes a delete.
-- Security definer lets the status write complete inside the payment transaction.
-- A direct call has no trigger operation and raises before it reads or writes anything.
create or replace function public.invoice_payments_sync_status()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  first_id uuid;
  second_id uuid;
begin
  if tg_op is null then
    raise exception 'invoice_payments_sync_status can only run as a trigger.';
  end if;

  if tg_op = 'DELETE' then
    perform public.invoice_apply_payment_status(old.invoice_id);
    return old;
  end if;

  if tg_op = 'UPDATE' and old.invoice_id is distinct from new.invoice_id then
    if old.invoice_id < new.invoice_id then
      first_id := old.invoice_id;
      second_id := new.invoice_id;
    else
      first_id := new.invoice_id;
      second_id := old.invoice_id;
    end if;
    perform public.invoice_apply_payment_status(first_id);
    perform public.invoice_apply_payment_status(second_id);
    return new;
  end if;

  perform public.invoice_apply_payment_status(new.invoice_id);
  return new;
end;
$$;

-- Not a trigger. Only invoice_payments_sync_status calls it, and only as the definer.
-- Direct execution by authenticated users is revoked below.
create or replace function public.invoice_apply_payment_status(target uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  invoice_row public.invoices%rowtype;
  item_sum numeric(12,2);
  expected_total numeric(12,2);
  recorded numeric(12,2);
  next_status text;
begin
  if target is null then
    return;
  end if;

  select *
  into invoice_row
  from public.invoices
  where id = target
  for update;

  if not found or invoice_row.status not in ('sent', 'paid') then
    return;
  end if;

  select coalesce(round(sum(line_total), 2), 0)::numeric(12,2)
  into item_sum
  from public.invoice_items
  where invoice_id = target;

  expected_total := item_sum + round(item_sum * invoice_row.tax_rate / 100, 2);

  select coalesce(sum(amount), 0)::numeric(12,2)
  into recorded
  from public.invoice_payments
  where invoice_id = target
    and status = 'recorded';

  if recorded > expected_total then
    raise exception 'Recorded payments cannot exceed the invoice total.';
  end if;

  if recorded = expected_total then
    next_status := 'paid';
  else
    next_status := 'sent';
  end if;

  if next_status is not distinct from invoice_row.status then
    return;
  end if;

  update public.invoices
  set status = next_status
  where id = target
    and status = invoice_row.status
    and status is distinct from next_status;
end;
$$;

revoke all on function public.invoice_payments_sync_status() from public, anon, authenticated, service_role;

revoke all on function public.invoice_apply_payment_status(uuid) from public, anon, authenticated, service_role;

drop trigger if exists invoice_payments_sync_status on public.invoice_payments;
create trigger invoice_payments_sync_status
  after insert or update or delete on public.invoice_payments
  for each row execute function public.invoice_payments_sync_status();

do $$
declare
  invoice_row record;
  item_sum numeric(12,2);
  expected_total numeric(12,2);
  recorded numeric(12,2);
  next_status text;
begin
  for invoice_row in
    select id, status, tax_rate
    from public.invoices
    where status in ('sent', 'paid')
    order by id
    for update
  loop
    select coalesce(round(sum(line_total), 2), 0)::numeric(12,2)
    into item_sum
    from public.invoice_items
    where invoice_id = invoice_row.id;

    expected_total := item_sum + round(item_sum * invoice_row.tax_rate / 100, 2);

    select coalesce(sum(amount), 0)::numeric(12,2)
    into recorded
    from public.invoice_payments
    where invoice_id = invoice_row.id
      and status = 'recorded';

    if recorded > expected_total then
      raise exception 'Recorded payments for invoice % exceed its total.', invoice_row.id;
    end if;

    if recorded = expected_total then
      next_status := 'paid';
    else
      next_status := 'sent';
    end if;

    if next_status is distinct from invoice_row.status then
      update public.invoices
      set status = next_status
      where id = invoice_row.id
        and status = invoice_row.status;
    end if;
  end loop;
end $$;

commit;
