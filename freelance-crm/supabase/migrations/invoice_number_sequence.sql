-- Invoice number sequence synchronization.
-- Run this after supabase/invoice_numbering_integrity.sql.
-- It does not replace invoices_before_save(), invoice guards, or payment sync.
-- It does not rewrite invoice numbers, delete invoices, or move the sequence backward.
--
-- The current insert trigger ignores a supplied number and stores
-- INV- plus the issue-date year plus the next invoice_number_seq value,
-- padded to at least four digits. The sequence is global across years.
-- A value from nextval or setval is not undone if the transaction rolls back,
-- so this file validates every number before it calls setval, and it calls
-- setval only as its last action.

begin;

do $sync$
declare
  sequence_type oid;
  sequence_increment bigint;
  sequence_minimum bigint;
  sequence_maximum bigint;
  sequence_last bigint;
  sequence_called boolean;
  next_value bigint;
  highest_suffix bigint;
  unreadable_count bigint := 0;
  invoice_number text;
  number_parts text[];
  suffix_text text;
  suffix_number numeric;
  canonical_suffix text;
begin
  if to_regclass('public.invoices') is null
    or to_regclass('public.invoice_number_seq') is null
    or to_regprocedure('public.invoices_before_save()') is null
  then
    raise exception 'invoices, invoice_number_seq, or invoices_before_save() was not found. The sequence was not changed.';
  end if;

  if not exists (
    select 1
    from pg_attribute
    where attrelid = 'public.invoices'::regclass
      and attname = 'invoice_number'
      and attnum > 0
      and not attisdropped
      and atttypid = 'text'::regtype
      and attnotnull
  ) then
    raise exception 'public.invoices.invoice_number is not required text. The sequence was not changed.';
  end if;

  if not exists (
    select 1
    from pg_constraint
    where conrelid = 'public.invoices'::regclass
      and conname = 'invoices_invoice_number_key'
      and contype = 'u'
  ) then
    raise exception 'invoices_invoice_number_key is missing. The sequence was not changed.';
  end if;

  if position('nextval' in pg_get_functiondef('public.invoices_before_save()'::regprocedure)) = 0
    or position('invoice_number_seq' in pg_get_functiondef('public.invoices_before_save()'::regprocedure)) = 0
  then
    raise exception 'invoices_before_save() does not use invoice_number_seq. The sequence was not changed.';
  end if;

  select
    pg_sequence.seqtypid,
    pg_sequence.seqincrement::bigint,
    pg_sequence.seqmin::bigint,
    pg_sequence.seqmax::bigint
    into sequence_type, sequence_increment, sequence_minimum, sequence_maximum
  from pg_catalog.pg_sequence
  where pg_sequence.seqrelid = 'public.invoice_number_seq'::regclass;

  if sequence_type is distinct from 'bigint'::regtype
    or sequence_increment is distinct from 1
  then
    raise exception 'invoice_number_seq must be a bigint sequence with increment 1. The sequence was not changed.';
  end if;

  lock table public.invoices in share row exclusive mode;

  for invoice_number in
    select invoices.invoice_number
    from public.invoices
  loop
    number_parts := regexp_match(invoice_number, '^INV-([0-9]{4})-([0-9]{4,})$');
    suffix_text := number_parts[2];
    if number_parts is null or suffix_text is null or suffix_text !~ '^[0-9]{4,}$' then
      unreadable_count := unreadable_count + 1;
      continue;
    end if;

    suffix_number := suffix_text::numeric;
    if suffix_number <> trunc(suffix_number)
      or suffix_number < 1
      or suffix_number > 9223372036854775807
    then
      unreadable_count := unreadable_count + 1;
      continue;
    end if;

    canonical_suffix := lpad(suffix_number::bigint::text, 4, '0');
    if suffix_text is distinct from canonical_suffix then
      unreadable_count := unreadable_count + 1;
      continue;
    end if;

    if highest_suffix is null or suffix_number::bigint > highest_suffix then
      highest_suffix := suffix_number::bigint;
    end if;
  end loop;

  if unreadable_count > 0 then
    raise exception
      'Invoice numbers could not be interpreted as INV-YYYY-NNNN. No invoice or sequence value was changed. unreadable_invoice_numbers=%',
      unreadable_count;
  end if;

  select sequence_row.last_value, sequence_row.is_called
    into sequence_last, sequence_called
  from public.invoice_number_seq sequence_row;

  if sequence_called and sequence_last = sequence_maximum then
    next_value := null;
  elsif sequence_called then
    next_value := sequence_last + sequence_increment;
  else
    next_value := sequence_last;
  end if;

  if highest_suffix is null then
    return;
  end if;

  if highest_suffix < sequence_minimum or highest_suffix > sequence_maximum then
    raise exception 'The highest invoice suffix is outside the sequence range. The sequence was not changed.';
  end if;

  if next_value is not null and next_value > highest_suffix then
    return;
  end if;

  if sequence_called and sequence_last > highest_suffix then
    return;
  end if;

  perform setval('public.invoice_number_seq', highest_suffix, true);
end
$sync$;

commit;
