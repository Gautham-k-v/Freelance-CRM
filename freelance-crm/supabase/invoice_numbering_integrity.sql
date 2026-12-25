-- Invoice numbering integrity.
-- Run this file once in the Supabase SQL Editor after supabase/invoice_integrity.sql.
-- It replaces public.invoices_before_save() only.
-- On insert, the supplied invoice number is ignored and the sequence assigns INV-YYYY-NNNN.
-- The generated value is checked before the row is stored.
-- Existing invoice numbers are not read for correction and are not rewritten.
-- The sequence is not reset. This file does not call setval().
-- It does not change invoice payments, save_invoice_draft(), policies, or the existing trigger.
-- Do not run supabase/invoice_management.sql, invoice_status_integrity.sql, or invoice_integrity.sql again after this file.
-- Those older files replace invoices_before_save() and can remove this numbering rule or the Phase 9.1 checks.

begin;

do $$
begin
  if to_regclass('public.invoices') is null
    or to_regclass('public.invoice_number_seq') is null
    or to_regprocedure('public.invoices_before_save()') is null
  then
    raise exception 'Invoice numbering integrity needs the invoices table, invoice_number_seq, and invoices_before_save().';
  end if;
end $$;

-- Copied from the Phase 9.1 invoices_before_save() body.
-- The insert branch always assigns the next sequence number and checks that new value.
-- Update immutability, status transitions, tax and client locks, and payment totals are unchanged.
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
  issue_year text;
  assigned_number text;
begin
  if tg_op is null then
    raise exception 'invoices_before_save can only run as a trigger.';
  end if;

  if tg_op = 'INSERT' and new.status is distinct from 'draft' then
    raise exception 'A new invoice must start as draft.';
  end if;

  if tg_op = 'INSERT' then
    issue_year := to_char(coalesce(new.issue_date, (timezone('utc', now()))::date), 'YYYY');
    assigned_number := 'INV-'
      || issue_year
      || '-'
      || lpad(nextval('public.invoice_number_seq')::text, 4, '0');
    if assigned_number !~ ('^INV-' || issue_year || '-[0-9]{4,}$') then
      raise exception 'The generated invoice number is not in the required format.';
    end if;
    new.invoice_number := assigned_number;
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

commit;
