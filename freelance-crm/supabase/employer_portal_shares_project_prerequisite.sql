-- Install public.shares_project(uuid) for the employer portal security migration.
-- Run this file once in the Supabase SQL Editor before supabase/employer_portal_security.sql.
-- It creates or replaces only that function and its execute privileges.
-- It does not create or replace policies, tables, triggers, or any other function.
-- It does not insert, update, or delete rows.
-- If a check fails, the transaction stops and nothing in this file is kept.

begin;

do $$
begin
  if to_regprocedure('auth.uid()') is null
    or to_regprocedure('public.is_admin()') is null
  then
    raise exception 'shares_project(uuid) needs auth.uid() and public.is_admin(). Nothing was changed.';
  end if;

  if to_regclass('public.access_grants') is null then
    raise exception 'public.access_grants was not found. Nothing was changed.';
  end if;
end $$;

create or replace function public.shares_project(other_user uuid)
returns boolean
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  allowed boolean;
begin
  if other_user is null then
    return false;
  end if;
  if other_user = auth.uid() or public.is_admin() then
    return true;
  end if;

  select exists (
    select 1
    from public.access_grants mine
    join public.access_grants theirs
      on theirs.resource = mine.resource
     and theirs.record_id = mine.record_id
    where mine.user_id = auth.uid()
      and theirs.user_id = other_user
      and mine.resource = 'projects'
  ) into allowed;

  if allowed then
    return true;
  end if;

  if to_regclass('public.projects') is null then
    return false;
  end if;

  begin
    execute $sql$
      select exists (
        select 1
        from public.projects
        where (client_user_id = auth.uid() or developer_user_id = auth.uid())
          and (client_user_id = $1 or developer_user_id = $1)
      )
    $sql$
    into allowed
    using other_user;
  exception
    when undefined_column or undefined_table then
      return false;
  end;

  return coalesce(allowed, false);
end;
$$;

revoke all on function public.shares_project(uuid) from public, anon;
grant execute on function public.shares_project(uuid) to authenticated;

commit;
