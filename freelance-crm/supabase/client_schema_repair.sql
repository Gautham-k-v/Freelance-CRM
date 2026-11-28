-- Repair the shape of public.clients.
-- Run this entire file once in the Supabase SQL Editor.
-- It is safe to run again after it succeeds.
-- It does not delete, merge, or reassign client rows.
-- It does not change a client id, user_id, company field, or an existing created_at value.
-- When updated_at is added for the first time, existing rows receive the current UTC time
-- in that new column only. No other stored value is rewritten.
-- It does not change profiles, projects, roles, can_read_record, or other tables.
-- It does not drop or recreate row-security policies, and it does not add a delete policy.
--
-- The checks run first. If a null user_id, a duplicate user_id, or a null created_at
-- is already stored, this file raises an exception and the transaction rolls back.
-- Nothing is changed in that case. Fix those rows by hand, then run the file again.

begin;

do $$
declare
  null_user_count bigint;
  null_user_ids text;
  duplicate_count bigint;
  duplicate_values text;
  null_created_count bigint;
  null_created_ids text;
  null_updated_count bigint;
begin
  if to_regclass('public.clients') is null then
    raise exception 'public.clients was not found. This file only repairs that table.';
  end if;

  if to_regprocedure('public.touch_updated_at()') is null then
    raise exception 'public.touch_updated_at() was not found. This file does not create it, because profiles, employees, and employers use the same function.';
  end if;

  if not exists (
    select 1
    from pg_constraint
    where conname = 'clients_user_id_fkey'
      and conrelid = 'public.clients'::regclass
  ) then
    raise exception 'The foreign key clients_user_id_fkey is missing. This file does not create or replace the link to profiles.';
  end if;

  -- A null user_id cannot be made required without choosing a profile for that row.
  select count(*) into null_user_count
  from public.clients
  where user_id is null;

  select string_agg(id::text, ', ' order by id::text)
  into null_user_ids
  from (
    select id
    from public.clients
    where user_id is null
    order by id
    limit 20
  ) null_users;

  if null_user_count > 0 then
    raise exception
      'Migration stopped. % client row(s) have a null user_id. No rows were changed. Review these client ids: %',
      null_user_count,
      null_user_ids;
  end if;

  -- A repeated user_id cannot be made unique without merging or deleting a row.
  select count(*) into duplicate_count
  from (
    select user_id
    from public.clients
    where user_id is not null
    group by user_id
    having count(*) > 1
  ) duplicates;

  select string_agg(user_id::text || ' (' || row_count::text || ' rows)', ', ' order by user_id::text)
  into duplicate_values
  from (
    select user_id, count(*) as row_count
    from public.clients
    where user_id is not null
    group by user_id
    having count(*) > 1
    order by user_id
    limit 20
  ) duplicates;

  if duplicate_count > 0 then
    raise exception
      'Migration stopped. % profile id(s) are stored on more than one client row. No rows were changed. Duplicate profile ids: %',
      duplicate_count,
      duplicate_values;
  end if;

  -- A null created_at cannot be made required without inventing a timestamp.
  select count(*) into null_created_count
  from public.clients
  where created_at is null;

  select string_agg(id::text, ', ' order by id::text)
  into null_created_ids
  from (
    select id
    from public.clients
    where created_at is null
    order by id
    limit 20
  ) null_created;

  if null_created_count > 0 then
    raise exception
      'Migration stopped. % client row(s) have a null created_at. No rows were changed. This file does not invent timestamps. Review these client ids: %',
      null_created_count,
      null_created_ids;
  end if;

  -- An existing updated_at column with nulls is left alone. This file does not backfill it.
  if exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'clients'
      and column_name = 'updated_at'
  ) then
    select count(*) into null_updated_count
    from public.clients
    where updated_at is null;

    if null_updated_count > 0 then
      raise exception
        'Migration stopped. % client row(s) already have a null updated_at. No rows were changed. This file does not fill those timestamps.',
        null_updated_count;
    end if;
  end if;
end $$;

alter table public.clients
  add column if not exists updated_at timestamptz not null default timezone('utc', now());

alter table public.clients
  alter column updated_at set default timezone('utc', now());

alter table public.clients
  alter column updated_at set not null;

alter table public.clients
  alter column created_at set default timezone('utc', now());

alter table public.clients
  alter column created_at set not null;

alter table public.clients
  alter column user_id set not null;

do $$
begin
  if not exists (
    select 1
    from pg_constraint
    where conname = 'clients_user_id_key'
      and conrelid = 'public.clients'::regclass
  ) then
    alter table public.clients
      add constraint clients_user_id_key unique (user_id);
  end if;
end $$;

-- Recreate only the clients trigger. The shared touch_updated_at() function stays as it is.
drop trigger if exists clients_touch_updated_at on public.clients;

create trigger clients_touch_updated_at
  before update on public.clients
  for each row execute function public.touch_updated_at();

-- Keep row security on. This does not drop or recreate the existing policies.
alter table public.clients enable row level security;

revoke all on table public.clients from anon;
revoke all on table public.clients from authenticated;
grant select, insert, update on table public.clients to authenticated;

commit;
