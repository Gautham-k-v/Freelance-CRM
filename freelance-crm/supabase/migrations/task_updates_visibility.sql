-- SEC-03 task note visibility.
-- Run this after supabase/employer_portal_security.sql.
-- It replaces only public.task_updates_select.
-- It does not change tasks_select, the task write policies, task_updates_insert,
-- or project_updates_select.
-- It does not insert, update, or delete rows.
-- Do not run it against production from this change.

begin;

do $preflight$
begin
  if to_regclass('public.task_updates') is null then
    raise exception 'public.task_updates was not found. Run supabase/auth_access.sql first.';
  end if;

  if not exists (
    select 1
    from pg_class relation
    join pg_namespace namespace on namespace.oid = relation.relnamespace
    where namespace.nspname = 'public'
      and relation.relname = 'task_updates'
      and relation.relrowsecurity
  ) then
    raise exception 'Row level security is not enabled on public.task_updates.';
  end if;

  if to_regprocedure('public.is_admin()') is null
    or to_regprocedure('public.app_role()') is null
    or to_regprocedure('public.profile_status()') is null
  then
    raise exception 'is_admin(), app_role(), or profile_status() was not found.';
  end if;
end
$preflight$;

drop policy if exists task_updates_select on public.task_updates;

create policy task_updates_select on public.task_updates
  for select to authenticated
  using (
    public.is_admin()
    or (
      public.app_role() = 'developer'
      and public.profile_status() = 'active'
      and user_id = auth.uid()
    )
  );

commit;
