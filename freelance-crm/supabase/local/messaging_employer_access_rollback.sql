-- Reverse Phase 14F employer project-chat access.
-- Apply only on a disposable database as postgres.
-- Restores the Phase 14B conversation access rule that excludes employers.

begin;

do $preflight$
begin
  if current_user is distinct from 'postgres' then
    raise exception 'Roll back employer messaging access as postgres.';
  end if;
  if current_database() is distinct from 'freelance_crm_concurrency_test' then
    raise exception 'Employer messaging rollback is allowed only on freelance_crm_concurrency_test.';
  end if;
end
$preflight$;

create or replace function public.can_access_conversation(p_conversation_id uuid)
returns boolean
language plpgsql
stable
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  conversation_row public.conversations%rowtype;
begin
  if not public.messaging_account_ready() or p_conversation_id is null then
    return false;
  end if;

  select * into conversation_row
  from public.conversations
  where conversations.id = p_conversation_id;

  if not found then
    return false;
  end if;

  if conversation_row.kind = 'project' then
    if public.app_role() = 'employer' then
      return false;
    end if;
    return public.is_admin()
      or public.can_read_record('projects', conversation_row.project_id::text);
  end if;

  if conversation_row.kind = 'direct' then
    return exists (
      select 1
      from public.conversation_members as members
      join public.conversation_members as other
        on other.conversation_id = members.conversation_id
       and other.user_id <> members.user_id
       and other.left_at is null
      where members.conversation_id = p_conversation_id
        and members.user_id = auth.uid()
        and members.left_at is null
        and public.messaging_direct_allowed(other.user_id)
    );
  end if;

  return exists (
    select 1
    from public.conversation_members as members
    where members.conversation_id = p_conversation_id
      and members.user_id = auth.uid()
      and members.left_at is null
  );
end;
$$;

alter function public.can_access_conversation(uuid) owner to postgres;
revoke all on function public.can_access_conversation(uuid) from public, anon;
grant execute on function public.can_access_conversation(uuid) to authenticated;

commit;
