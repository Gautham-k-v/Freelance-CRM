-- Authentication Phase 4: serialize invitation ownership by normalized email.
-- Run on working-local and the disposable comparator database only.
-- Do not run this file on hosted Supabase.
--
-- The existing-email profile check is not concurrency protection.
-- generateLink can return an Auth user that this request did not create.
-- Cleanup must delete only a user created and owned by the current request.

begin;

create table if not exists public.invitation_email_claims (
  email text primary key,
  claimed_at timestamptz not null default now(),
  actor_id uuid not null,
  constraint invitation_email_claims_email_check check (email = lower(btrim(email)) and email <> '')
);

alter table public.invitation_email_claims enable row level security;
revoke all on table public.invitation_email_claims from public, anon, authenticated, service_role;

create or replace function public.auth_login_exists(p_email text)
returns boolean
language sql
stable
security definer
set search_path = public
as $function$
  select exists (
    select 1
    from auth.users
    where lower(btrim(users.email)) = lower(btrim(p_email))
  );
$function$;

alter function public.auth_login_exists(text) owner to postgres;
revoke all on function public.auth_login_exists(text) from public, anon, authenticated;
grant execute on function public.auth_login_exists(text) to postgres, service_role;

create or replace function public.claim_invitation_email(p_email text, p_actor uuid)
returns boolean
language plpgsql
security definer
set search_path = public
as $function$
declare
  normalized text;
  inserted text;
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

  insert into public.invitation_email_claims (email, actor_id)
  values (normalized, p_actor)
  on conflict (email) do nothing
  returning invitation_email_claims.email into inserted;

  return inserted is not null;
end;
$function$;

alter function public.claim_invitation_email(text, uuid) owner to postgres;
revoke all on function public.claim_invitation_email(text, uuid) from public, anon, authenticated;
grant execute on function public.claim_invitation_email(text, uuid) to postgres, service_role;

create or replace function public.release_invitation_email(p_email text)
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
  if normalized = '' then
    return;
  end if;

  delete from public.invitation_email_claims
  where invitation_email_claims.email = normalized;
end;
$function$;

alter function public.release_invitation_email(text) owner to postgres;
revoke all on function public.release_invitation_email(text) from public, anon, authenticated;
grant execute on function public.release_invitation_email(text) to postgres, service_role;

commit;
