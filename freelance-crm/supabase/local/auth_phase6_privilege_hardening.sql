-- Authentication Phase 6: revoke TRUNCATE from untrusted roles, bind invitation
-- cleanup to a request-specific claim token, and require active status for
-- satellite self-reads.
-- Run on working-local postgres and freelance_crm_concurrency_test only.
-- Do not run this file on hosted Supabase.

begin;

do $preflight$
begin
  if current_database() not in ('postgres', 'freelance_crm_concurrency_test') then
    raise exception 'Run this file only on working-local postgres or freelance_crm_concurrency_test. Current database is %.', current_database();
  end if;
end
$preflight$;

-- TRUNCATE is not subject to row-level security.
revoke truncate on table
  public.access_grants,
  public.employees,
  public.employers,
  public.project_assignments,
  public.project_message_reads,
  public.project_messages,
  public.project_milestones,
  public.project_updates,
  public.task_updates
from public, anon, authenticated;

alter table public.invitation_email_claims
  add column if not exists claim_token uuid not null default gen_random_uuid();
alter table public.invitation_email_claims
  add column if not exists owner_user_id uuid;

create unique index if not exists invitation_email_claims_token_key
  on public.invitation_email_claims (claim_token);

drop function if exists public.claim_invitation_email(text, uuid);
create function public.claim_invitation_email(p_email text, p_actor uuid)
returns uuid
language plpgsql
security definer
set search_path = public
as $function$
declare
  normalized text;
  issued uuid;
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'Invitation claims are reserved for the invitation service.';
  end if;

  normalized := lower(btrim(coalesce(p_email, '')));
  if normalized = '' or p_actor is null then
    raise exception 'The invitation claim is not valid.';
  end if;

  delete from public.invitation_email_claims
  where invitation_email_claims.email = normalized
    and invitation_email_claims.claimed_at < now() - interval '2 minutes';

  insert into public.invitation_email_claims (email, actor_id, claim_token)
  values (normalized, p_actor, gen_random_uuid())
  on conflict (email) do nothing
  returning invitation_email_claims.claim_token into issued;

  return issued;
end;
$function$;

alter function public.claim_invitation_email(text, uuid) owner to postgres;
revoke all on function public.claim_invitation_email(text, uuid) from public, anon, authenticated;
grant execute on function public.claim_invitation_email(text, uuid) to postgres, service_role;

create or replace function public.bind_invitation_owner(p_email text, p_token uuid, p_user uuid)
returns boolean
language plpgsql
security definer
set search_path = public
as $function$
declare
  normalized text;
  claimed_at timestamptz;
  user_email text;
  user_created timestamptz;
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'Invitation claims are reserved for the invitation service.';
  end if;

  normalized := lower(btrim(coalesce(p_email, '')));
  if normalized = '' or p_token is null or p_user is null then
    return false;
  end if;

  select invitation_email_claims.claimed_at
    into claimed_at
  from public.invitation_email_claims
  where invitation_email_claims.email = normalized
    and invitation_email_claims.claim_token = p_token;

  if claimed_at is null then
    return false;
  end if;

  select lower(btrim(users.email)), users.created_at
    into user_email, user_created
  from auth.users
  where users.id = p_user;

  if user_email is distinct from normalized then
    return false;
  end if;
  if user_created is null or user_created < claimed_at - interval '5 seconds' then
    return false;
  end if;

  update public.invitation_email_claims
  set owner_user_id = p_user
  where invitation_email_claims.email = normalized
    and invitation_email_claims.claim_token = p_token
    and (
      invitation_email_claims.owner_user_id is null
      or invitation_email_claims.owner_user_id = p_user
    );

  return found;
end;
$function$;

alter function public.bind_invitation_owner(text, uuid, uuid) owner to postgres;
revoke all on function public.bind_invitation_owner(text, uuid, uuid) from public, anon, authenticated;
grant execute on function public.bind_invitation_owner(text, uuid, uuid) to postgres, service_role;

create or replace function public.invitation_owner_matches(p_email text, p_token uuid, p_user uuid)
returns boolean
language plpgsql
security definer
set search_path = public
as $function$
declare
  normalized text;
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'Invitation claims are reserved for the invitation service.';
  end if;

  normalized := lower(btrim(coalesce(p_email, '')));
  return exists (
    select 1
    from public.invitation_email_claims
    where invitation_email_claims.email = normalized
      and invitation_email_claims.claim_token = p_token
      and invitation_email_claims.owner_user_id = p_user
  );
end;
$function$;

alter function public.invitation_owner_matches(text, uuid, uuid) owner to postgres;
revoke all on function public.invitation_owner_matches(text, uuid, uuid) from public, anon, authenticated;
grant execute on function public.invitation_owner_matches(text, uuid, uuid) to postgres, service_role;

drop function if exists public.release_invitation_email(text);
create function public.release_invitation_email(p_email text, p_token uuid)
returns void
language plpgsql
security definer
set search_path = public
as $function$
declare
  normalized text;
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'Invitation claims are reserved for the invitation service.';
  end if;

  normalized := lower(btrim(coalesce(p_email, '')));
  if normalized = '' or p_token is null then
    return;
  end if;

  delete from public.invitation_email_claims
  where invitation_email_claims.email = normalized
    and invitation_email_claims.claim_token = p_token;
end;
$function$;

alter function public.release_invitation_email(text, uuid) owner to postgres;
revoke all on function public.release_invitation_email(text, uuid) from public, anon, authenticated;
grant execute on function public.release_invitation_email(text, uuid) to postgres, service_role;

drop policy if exists clients_select on public.clients;
create policy clients_select on public.clients
  for select to authenticated
  using (
    public.is_admin()
    or (
      user_id = auth.uid()
      and public.profile_status() = 'active'
    )
  );

drop policy if exists employees_select on public.employees;
create policy employees_select on public.employees
  for select to authenticated
  using (
    public.is_admin()
    or (
      user_id = auth.uid()
      and public.profile_status() = 'active'
    )
  );

commit;
