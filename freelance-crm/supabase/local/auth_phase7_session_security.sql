-- Authentication Phase 7: revoke unused API-role EXECUTE on handle_new_user,
-- and bind invitation ownership to invite issuance as well as the claim token.
-- Run on working-local postgres and freelance_crm_concurrency_test only.
-- Do not run this file on hosted Supabase.

begin;

do $preflight$
begin
  if current_database() not in ('postgres', 'freelance_crm_concurrency_test') then
    raise exception 'Run this file only on working-local postgres or freelance_crm_concurrency_test. Current database is %.', current_database();
  end if;
  if to_regprocedure('public.handle_new_user()') is null then
    raise exception 'public.handle_new_user() was not found.';
  end if;
  if to_regprocedure('public.bind_invitation_owner(text,uuid,uuid)') is null then
    raise exception 'public.bind_invitation_owner(text,uuid,uuid) was not found.';
  end if;
end
$preflight$;

revoke all on function public.handle_new_user() from public, anon, authenticated;
grant execute on function public.handle_new_user() to postgres, service_role, supabase_auth_admin;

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
  user_invited timestamptz;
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

  select lower(btrim(users.email)), users.created_at, users.invited_at
    into user_email, user_created, user_invited
  from auth.users
  where users.id = p_user;

  if user_email is distinct from normalized then
    return false;
  end if;
  if user_created is null or user_created < claimed_at - interval '5 seconds' then
    return false;
  end if;
  -- Timestamp proximity is not ownership proof. The Auth user must also have
  -- been issued an invitation at or after this claim.
  if user_invited is null or user_invited < claimed_at - interval '5 seconds' then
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

commit;
