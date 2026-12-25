-- Rollback for supabase/local/auth_phase7_session_security.sql.
-- Restores the Phase 6 invitation bind checks and the previous
-- handle_new_user EXECUTE grants. Do not run this file on hosted Supabase.

begin;

grant execute on function public.handle_new_user() to public, anon, authenticated, postgres, service_role, supabase_auth_admin;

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

commit;
