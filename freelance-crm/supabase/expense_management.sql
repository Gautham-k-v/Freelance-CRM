-- Studio expenses for the Freelance CRM.
-- Run this entire file once in the Supabase SQL Editor.
--
-- This file creates public.expenses only.
-- It does not create, alter, rename, or rewrite any other table.
-- It does not add expenses to access_grants or can_read_record.
-- It does not insert sample expenses.
-- It does not disable Row Level Security.
-- It does not grant anonymous access or extra service_role privileges.
-- It does not grant truncate.
--
-- Run this file once. If public.expenses already exists, the opening
-- check raises an exception and the transaction rolls back, so a second run
-- changes nothing. The create statements are not idempotent.

begin;

do $$
begin
  if to_regclass('public.expenses') is not null then
    raise exception 'public.expenses already exists. This file is meant to run once and did not change anything.';
  end if;

  if to_regprocedure('public.is_admin()') is null
    or to_regprocedure('public.app_role()') is null
    or to_regprocedure('public.touch_updated_at()') is null then
    raise exception 'The existing admin, role, or timestamp helper was not found. This file does not create those functions.';
  end if;
end $$;

-- Trims text, assigns the signed-in user, and keeps identity columns fixed.
-- An admin policy still decides who may write. This trigger does not grant access.
create or replace function public.expenses_before_save()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if tg_op is null then
    raise exception 'expenses_before_save can only run as a trigger.';
  end if;

  if tg_op = 'UPDATE' then
    new.id := old.id;
    new.created_at := old.created_at;
    new.created_by := old.created_by;
  else
    new.created_by := auth.uid();
    new.created_at := timezone('utc', now());
    new.updated_at := new.created_at;
  end if;

  new.title := btrim(coalesce(new.title, ''));
  new.description := nullif(btrim(coalesce(new.description, '')), '');
  if new.payment_method is not null then
    new.payment_method := nullif(btrim(new.payment_method), '');
  end if;
  if new.category is not null then
    new.category := btrim(new.category);
  end if;

  return new;
end;
$$;

revoke all on function public.expenses_before_save() from public, anon, service_role;
grant execute on function public.expenses_before_save() to authenticated;

create table public.expenses (
  id uuid primary key default gen_random_uuid(),
  title text not null,
  description text,
  amount numeric(12,2) not null,
  category text not null,
  expense_date date not null,
  payment_method text,
  created_by uuid,
  created_at timestamptz not null default timezone('utc', now()),
  updated_at timestamptz not null default timezone('utc', now()),
  constraint expenses_created_by_fkey
    foreign key (created_by) references auth.users (id) on delete set null,
  constraint expenses_title_check check (char_length(btrim(title)) between 1 and 160),
  constraint expenses_description_check check (
    description is null or char_length(description) between 1 and 1000
  ),
  constraint expenses_amount_positive check (amount > 0),
  constraint expenses_category_check check (
    category in ('software', 'equipment', 'travel', 'contractor', 'office', 'marketing', 'other')
  ),
  constraint expenses_payment_method_check check (
    payment_method is null or payment_method in ('bank_transfer', 'upi', 'cash', 'card', 'cheque', 'other')
  )
);

comment on table public.expenses is
  'Studio expenses. This is not public.payments and not an invoice payment. Only an admin can read or change these rows.';

comment on column public.expenses.amount is
  'Positive expense amount in the same numeric scale as invoices.total_amount. The application displays it in rupees.';

comment on column public.expenses.category is
  'One of software, equipment, travel, contractor, office, marketing, or other.';

comment on column public.expenses.created_by is
  'The signed-in user recorded by expenses_before_save. It is cleared if that auth user is deleted, and it cannot be changed on update.';

comment on constraint expenses_amount_positive on public.expenses is
  'An expense amount must be greater than zero.';

create index expenses_expense_date_idx
  on public.expenses (expense_date);

create index expenses_category_idx
  on public.expenses (category);

drop trigger if exists expenses_before_save on public.expenses;
create trigger expenses_before_save
  before insert or update on public.expenses
  for each row execute function public.expenses_before_save();

drop trigger if exists expenses_touch_updated_at on public.expenses;
create trigger expenses_touch_updated_at
  before update on public.expenses
  for each row execute function public.touch_updated_at();

alter table public.expenses enable row level security;

revoke all on public.expenses from anon, public, authenticated, service_role;
grant select, insert, update, delete on public.expenses to authenticated;

-- No policy matches a client, developer, or employer. There is no access_grants path.
drop policy if exists expenses_select on public.expenses;
create policy expenses_select on public.expenses
  for select to authenticated
  using (public.is_admin());

drop policy if exists expenses_insert on public.expenses;
create policy expenses_insert on public.expenses
  for insert to authenticated
  with check (public.is_admin());

drop policy if exists expenses_update on public.expenses;
create policy expenses_update on public.expenses
  for update to authenticated
  using (public.is_admin())
  with check (public.is_admin());

drop policy if exists expenses_delete on public.expenses;
create policy expenses_delete on public.expenses
  for delete to authenticated
  using (public.is_admin());

comment on policy expenses_select on public.expenses is
  'Only an admin can read expenses. Clients, developers, and employers have no policy.';

comment on policy expenses_insert on public.expenses is
  'Only an admin can create an expense. The before-save trigger records the signed-in user.';

comment on policy expenses_update on public.expenses is
  'Only an admin can edit an expense. The before-save trigger keeps the id, created time, and creator.';

comment on policy expenses_delete on public.expenses is
  'Only an admin can delete an expense.';

commit;
