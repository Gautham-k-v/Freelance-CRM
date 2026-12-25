-- Workspace tax defaults for new invoices.
-- Run this file once in the Supabase SQL Editor.
-- It creates one public.workspace_settings row.
-- It does not read or update invoices, payments, profiles, or email functions.
-- It does not grant insert or delete to authenticated users.

begin;

do $$
begin
  if to_regprocedure('public.is_admin()') is null then
    raise exception 'public.is_admin() was not found. Workspace tax settings were not created.';
  end if;
end $$;

create table if not exists public.workspace_settings (
  id smallint primary key default 1,
  default_tax_rate numeric(5,2) not null default 0,
  tax_label text not null default 'Tax',
  constraint workspace_settings_singleton check (id = 1),
  constraint workspace_settings_tax_rate_range check (default_tax_rate >= 0 and default_tax_rate <= 100),
  constraint workspace_settings_tax_rate_scale check (default_tax_rate = round(default_tax_rate, 2)),
  constraint workspace_settings_tax_label_check check (
    char_length(btrim(tax_label)) between 1 and 40
    and tax_label = btrim(tax_label)
  )
);

insert into public.workspace_settings (id, default_tax_rate, tax_label)
values (1, 0, 'Tax')
on conflict (id) do nothing;

alter table public.workspace_settings enable row level security;

revoke all on public.workspace_settings from anon, public, authenticated, service_role;
grant select (id, default_tax_rate, tax_label) on public.workspace_settings to authenticated;
grant update (default_tax_rate, tax_label) on public.workspace_settings to authenticated;

drop policy if exists workspace_settings_admin_select on public.workspace_settings;
create policy workspace_settings_admin_select on public.workspace_settings
  for select to authenticated
  using (public.is_admin());

drop policy if exists workspace_settings_admin_update on public.workspace_settings;
create policy workspace_settings_admin_update on public.workspace_settings
  for update to authenticated
  using (public.is_admin())
  with check (public.is_admin());

commit;
