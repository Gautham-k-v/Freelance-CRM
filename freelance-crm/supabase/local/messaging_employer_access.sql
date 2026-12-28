-- Phase 14F employer project-chat access.
-- Apply after messaging_platform_access.sql as postgres.
-- Employers may read and write only project conversations for projects they own.
-- Direct and group access still requires explicit membership.

begin;

do $preflight$
begin
  if current_user is distinct from 'postgres' then
    raise exception 'Install employer messaging access as postgres.';
  end if;
  if to_regprocedure('public.can_access_conversation(uuid)') is null then
    raise exception 'Messaging access functions are missing.';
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
    if public.is_admin() then
      return true;
    end if;
    if public.app_role() = 'employer' then
      return exists (
        select 1
        from public.projects
        where projects.id = conversation_row.project_id
          and projects.employer_user_id = auth.uid()
      );
    end if;
    return public.can_read_record('projects', conversation_row.project_id::text);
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
