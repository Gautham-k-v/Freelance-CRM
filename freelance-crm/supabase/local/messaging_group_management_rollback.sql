-- Reverse Phase 14J group membership functions.
-- Apply only on a disposable database as postgres.

begin;

do $preflight$
begin
  if current_user is distinct from 'postgres' then
    raise exception 'Roll back group management as postgres.';
  end if;
  if current_database() is distinct from 'freelance_crm_concurrency_test' then
    raise exception 'Group management rollback is allowed only on freelance_crm_concurrency_test.';
  end if;
end
$preflight$;

drop function if exists public.archive_group_conversation(uuid);
drop function if exists public.set_group_member_role(uuid, uuid, text);
drop function if exists public.transfer_group_ownership(uuid, uuid);
drop function if exists public.leave_group_conversation(uuid);
drop function if exists public.remove_group_member(uuid, uuid);
drop function if exists public.add_group_members(uuid, uuid[]);
drop function if exists public.list_conversation_participants(uuid);
drop function if exists public.messaging_write_system_message(uuid, text);
drop function if exists public.messaging_group_role(uuid);

create or replace function public.can_write_conversation(p_conversation_id uuid)
returns boolean
language sql
stable
security definer
set search_path = pg_catalog, public, pg_temp
as $$
  select public.can_access_conversation(p_conversation_id)
$$;

alter function public.can_write_conversation(uuid) owner to postgres;
revoke all on function public.can_write_conversation(uuid) from public, anon;
grant execute on function public.can_write_conversation(uuid) to authenticated;

commit;
