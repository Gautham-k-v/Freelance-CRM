-- Phase 16A: include client accounts in administrator readiness review.
-- Apply on working-local and the disposable comparator database only.
-- Do not run this file on hosted Supabase.
--
-- Developer and employer readiness rules stay the same. Client accounts use
-- the same credential and public-registration checks.

begin;

do $$
begin
  if to_regprocedure('public.account_approval_ineligible_reason(uuid)') is null
    or to_regprocedure('public.admin_list_account_readiness(uuid[])') is null
    or to_regprocedure('public.is_admin()') is null
    or to_regprocedure('public.profile_credential_is_ready(uuid)') is null
  then
    raise exception 'Phase 16A client readiness needs the Phase 11B approval functions.';
  end if;
end $$;

create or replace function public.account_approval_ineligible_reason(target uuid)
returns text
language plpgsql
stable
security definer
set search_path = public
as $function$
declare
  account public.profiles%rowtype;
  setup public.registration_setup_state%rowtype;
begin
  select * into account from public.profiles where id = target;
  if not found then
    return 'That account was not found.';
  end if;
  if account.role is distinct from 'developer'
    and account.role is distinct from 'employer'
    and account.role is distinct from 'client'
  then
    return 'Only client, developer, and employer accounts can be approved here.';
  end if;
  if account.status is distinct from 'pending_approval' then
    return 'That account is not waiting for approval.';
  end if;
  if not public.profile_credential_is_ready(target) then
    return 'A password or verified Google credential must be ready before this account can become active.';
  end if;
  if account.account_origin = 'public' then
    select * into setup from public.registration_setup_state where user_id = target;
    if not found or setup.email_verified_at is null then
      return 'Public registration must finish email verification before approval.';
    end if;
    if setup.password_ready_at is null and setup.google_ready_at is null then
      return 'Public registration must finish credential setup before approval.';
    end if;
  end if;
  return null;
end;
$function$;

alter function public.account_approval_ineligible_reason(uuid) owner to postgres;
revoke all on function public.account_approval_ineligible_reason(uuid) from public, anon, authenticated, service_role;

create or replace function public.admin_list_account_readiness(p_user_ids uuid[] default null)
returns table (
  user_id uuid,
  role text,
  status text,
  account_origin text,
  email_verified boolean,
  password_ready boolean,
  google_ready boolean,
  approval_eligible boolean,
  registered_at timestamptz,
  ineligible_reason text
)
language plpgsql
stable
security definer
set search_path = public
as $function$
begin
  if auth.uid() is null or public.is_admin() is not true then
    raise exception 'An active administrator is required.';
  end if;

  if p_user_ids is not null and coalesce(array_length(p_user_ids, 1), 0) > 200 then
    raise exception 'Review at most 200 accounts at a time.';
  end if;

  return query
  select
    profiles.id,
    profiles.role,
    profiles.status,
    profiles.account_origin,
    (
      setup.email_verified_at is not null
      or users.email_confirmed_at is not null
    ) as email_verified,
    public.profile_password_is_ready(profiles.id) as password_ready,
    public.profile_google_credential_is_ready(profiles.id) as google_ready,
    public.account_approval_ineligible_reason(profiles.id) is null as approval_eligible,
    coalesce(users.created_at, profiles.created_at) as registered_at,
    public.account_approval_ineligible_reason(profiles.id) as ineligible_reason
  from public.profiles
  join auth.users on users.id = profiles.id
  left join public.registration_setup_state setup on setup.user_id = profiles.id
  where profiles.role in ('client', 'developer', 'employer')
    and (p_user_ids is null or profiles.id = any(p_user_ids))
  order by profiles.created_at desc
  limit 200;
end;
$function$;

alter function public.admin_list_account_readiness(uuid[]) owner to postgres;
revoke all on function public.admin_list_account_readiness(uuid[]) from public, anon, service_role;
grant execute on function public.admin_list_account_readiness(uuid[]) to authenticated;

commit;
