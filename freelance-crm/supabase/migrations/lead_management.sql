-- Lead status check and updated_at trigger.
-- Run this on the local database after public.leads exists and auth_access.sql
-- has installed crm_admin_write and crm_member_select.
-- It does not change lead ids, assigned_to, or projects.lead_id.
-- It does not change RLS policies or grants.
-- It does not update, delete, or rewrite existing lead rows.
-- Do not run it against the hosted project from this change.

begin;

do $preflight$
declare
  invalid_statuses text;
  has_null_status boolean;
  status_rule text;
begin
  if to_regclass('public.leads') is null then
    raise exception 'public.leads was not found. This migration does not create the leads table.';
  end if;

  if not exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'leads'
      and column_name = 'status'
  ) then
    raise exception 'public.leads.status was not found. The status check was not added.';
  end if;

  if not exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'leads'
      and column_name = 'updated_at'
      and data_type = 'timestamp without time zone'
  ) then
    raise exception 'public.leads.updated_at must be timestamp without time zone. The trigger was not added.';
  end if;

  if not exists (
    select 1
    from pg_class relation
    join pg_namespace namespace on namespace.oid = relation.relnamespace
    where namespace.nspname = 'public'
      and relation.relname = 'leads'
      and relation.relrowsecurity
  ) then
    raise exception 'Row level security is not enabled on public.leads. Policies were not changed.';
  end if;

  if not exists (
    select 1
    from pg_policies
    where schemaname = 'public'
      and tablename = 'leads'
      and policyname = 'crm_admin_write'
      and cmd = 'ALL'
      and qual ilike '%is_admin()%'
      and with_check ilike '%is_admin()%'
  ) or not exists (
    select 1
    from pg_policies
    where schemaname = 'public'
      and tablename = 'leads'
      and policyname = 'crm_member_select'
      and cmd = 'SELECT'
  ) then
    raise exception 'crm_admin_write or crm_member_select is missing on public.leads. Run supabase/auth_access.sql first. Policies were not changed.';
  end if;

  select string_agg(distinct status, ', ' order by status)
  into invalid_statuses
  from public.leads
  where status is not null
    and status not in ('new', 'contacted', 'qualified', 'proposal', 'won', 'lost');

  select exists (
    select 1
    from public.leads
    where status is null
  )
  into has_null_status;

  if invalid_statuses is not null or has_null_status then
    raise exception
      'public.leads has a status outside new, contacted, qualified, proposal, won, and lost (%). Those rows were not changed or deleted. Correct them before adding leads_status_check.',
      case
        when has_null_status and invalid_statuses is not null then 'NULL, ' || invalid_statuses
        when has_null_status then 'NULL'
        else invalid_statuses
      end;
  end if;

  select pg_get_constraintdef(oid)
  into status_rule
  from pg_constraint
  where conrelid = 'public.leads'::regclass
    and conname = 'leads_status_check';

  if status_rule is not null
    and (
      status_rule not ilike '%new%'
      or status_rule not ilike '%contacted%'
      or status_rule not ilike '%qualified%'
      or status_rule not ilike '%proposal%'
      or status_rule not ilike '%won%'
      or status_rule not ilike '%lost%'
    )
  then
    raise exception 'leads_status_check already exists with a different rule. It was not replaced.';
  end if;
end
$preflight$;

do $constraint$
begin
  if not exists (
    select 1
    from pg_constraint
    where conrelid = 'public.leads'::regclass
      and conname = 'leads_status_check'
  ) then
    alter table public.leads
      add constraint leads_status_check
      check (status in ('new', 'contacted', 'qualified', 'proposal', 'won', 'lost'));
  end if;
end
$constraint$;

create or replace function public.leads_touch_updated_at()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  new.updated_at = current_timestamp;
  return new;
end;
$$;

revoke all on function public.leads_touch_updated_at() from public;
revoke all on function public.leads_touch_updated_at() from anon;
revoke all on function public.leads_touch_updated_at() from authenticated;
revoke all on function public.leads_touch_updated_at() from service_role;

drop trigger if exists leads_touch_updated_at on public.leads;
create trigger leads_touch_updated_at
  before update on public.leads
  for each row execute function public.leads_touch_updated_at();

commit;
