-- Authentication Phase 11B: administrator readiness review, compare-and-swap
-- status changes, lifecycle audit, and in-app approval notifications.
-- Apply on working-local and the disposable comparator database only.
-- Do not run this file on hosted Supabase.
--
-- Existing profiles_guard_account_access(), credential readiness functions,
-- invitation activation, and registration flows stay in place.

begin;

do $$
begin
  if to_regclass('public.profiles') is null
    or to_regclass('public.notifications') is null
    or to_regclass('public.registration_setup_state') is null
    or to_regprocedure('public.is_admin()') is null
    or to_regprocedure('public.profile_credential_is_ready(uuid)') is null
    or to_regprocedure('public.profile_password_is_ready(uuid)') is null
    or to_regprocedure('public.profile_google_credential_is_ready(uuid)') is null
    or to_regprocedure('public.profiles_guard_account_access()') is null
  then
    raise exception 'Phase 11B needs profiles, notifications, registration setup state, and the existing readiness and account-guard functions.';
  end if;
end $$;

create table if not exists public.account_lifecycle_audit (
  id uuid primary key default gen_random_uuid(),
  target_user_id uuid not null references public.profiles(id) on delete restrict,
  actor_user_id uuid references public.profiles(id) on delete set null,
  previous_status text not null,
  new_status text not null,
  account_role text,
  reason text,
  created_at timestamptz not null default timezone('utc', now()),
  constraint account_lifecycle_audit_status_check check (
    previous_status in ('pending_verification', 'pending_approval', 'active', 'rejected', 'inactive')
    and new_status in ('pending_verification', 'pending_approval', 'active', 'rejected', 'inactive')
    and previous_status is distinct from new_status
  ),
  constraint account_lifecycle_audit_reason_check check (
    reason is null or char_length(btrim(reason)) between 1 and 500
  )
);

create index if not exists account_lifecycle_audit_target_idx
  on public.account_lifecycle_audit (target_user_id, created_at desc);

create index if not exists account_lifecycle_audit_created_idx
  on public.account_lifecycle_audit (created_at desc);

alter table public.account_lifecycle_audit enable row level security;

revoke all on table public.account_lifecycle_audit from public, anon, authenticated, service_role;
grant select on table public.account_lifecycle_audit to authenticated;
grant select, insert on table public.account_lifecycle_audit to postgres;

drop policy if exists account_lifecycle_audit_admin_select on public.account_lifecycle_audit;
create policy account_lifecycle_audit_admin_select on public.account_lifecycle_audit
  for select to authenticated
  using (public.is_admin());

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
  if account.role is distinct from 'developer' and account.role is distinct from 'employer' then
    return 'Only developer and employer accounts can be approved here.';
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
  where profiles.role in ('developer', 'employer')
    and (p_user_ids is null or profiles.id = any(p_user_ids))
  order by profiles.created_at desc
  limit 200;
end;
$function$;

alter function public.admin_list_account_readiness(uuid[]) owner to postgres;
revoke all on function public.admin_list_account_readiness(uuid[]) from public, anon, service_role;
grant execute on function public.admin_list_account_readiness(uuid[]) to authenticated;

create or replace function public.admin_apply_account_status(
  p_user_id uuid,
  p_expected_status text,
  p_new_status text,
  p_reason text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $function$
declare
  account public.profiles%rowtype;
  clean_reason text := nullif(btrim(coalesce(p_reason, '')), '');
  updated_count integer;
begin
  if auth.uid() is null or public.is_admin() is not true then
    raise exception 'An active administrator is required.';
  end if;
  if p_user_id is null or p_expected_status is null or p_new_status is null then
    raise exception 'The account status change is incomplete.';
  end if;
  if p_user_id = auth.uid() then
    raise exception 'You cannot change your own role or status.';
  end if;
  if clean_reason is not null and char_length(clean_reason) > 500 then
    raise exception 'The status reason is too long.';
  end if;

  select *
  into account
  from public.profiles
  where id = p_user_id
  for update;

  if not found then
    return jsonb_build_object(
      'ok', false,
      'code', 'missing',
      'message', 'That account was not found.'
    );
  end if;

  if account.status is distinct from p_expected_status then
    return jsonb_build_object(
      'ok', false,
      'code', 'conflict',
      'message', 'The account status has changed. Reload and try again.'
    );
  end if;

  perform set_config('crm.account_status_reason', coalesce(clean_reason, ''), true);
  perform set_config('crm.account_status_cas', 'on', true);

  update public.profiles
  set status = p_new_status
  where id = p_user_id
    and status = p_expected_status;

  get diagnostics updated_count = row_count;
  if updated_count <> 1 then
    return jsonb_build_object(
      'ok', false,
      'code', 'conflict',
      'message', 'The account status has changed. Reload and try again.'
    );
  end if;

  return jsonb_build_object('ok', true, 'code', 'updated');
end;
$function$;

alter function public.admin_apply_account_status(uuid, text, text, text) owner to postgres;
revoke all on function public.admin_apply_account_status(uuid, text, text, text) from public, anon, service_role;
grant execute on function public.admin_apply_account_status(uuid, text, text, text) to authenticated;

create or replace function public.record_account_lifecycle_change()
returns trigger
language plpgsql
security definer
set search_path = public
as $function$
declare
  audit_id uuid;
  clean_reason text := nullif(btrim(coalesce(current_setting('crm.account_status_reason', true), '')), '');
  event_name text;
  notice_title text;
  notice_body text;
  notice_link text;
begin
  if tg_op is distinct from 'UPDATE' then
    raise exception 'record_account_lifecycle_change can only run as a trigger.';
  end if;
  if new.status is not distinct from old.status then
    return new;
  end if;

  insert into public.account_lifecycle_audit (
    target_user_id,
    actor_user_id,
    previous_status,
    new_status,
    account_role,
    reason
  )
  values (
    new.id,
    auth.uid(),
    old.status,
    new.status,
    new.role,
    clean_reason
  )
  returning id into audit_id;

  if auth.uid() is not null
    and public.is_admin()
    and new.id is distinct from auth.uid()
    and new.role in ('developer', 'employer', 'client')
    and (
      (old.status = 'pending_approval' and new.status = 'active')
      or new.status = 'rejected'
    )
  then
    if new.status = 'active' then
      event_name := 'account.approved';
      notice_title := 'Account approved';
      notice_body := 'An administrator approved this account.';
      notice_link := '/login';
    else
      event_name := 'account.rejected';
      notice_title := 'Account not approved';
      notice_body := coalesce(clean_reason, 'An administrator declined this account.');
      notice_link := '/login';
    end if;

    insert into public.notifications (
      recipient_user_id,
      actor_user_id,
      event_type,
      source_table,
      source_id,
      title,
      body,
      link_path,
      dedupe_key
    )
    values (
      new.id,
      auth.uid(),
      event_name,
      'account_lifecycle_audit',
      replace(audit_id::text, '-', ''),
      notice_title,
      notice_body,
      notice_link,
      event_name || ':' || replace(new.id::text, '-', '') || ':' || replace(audit_id::text, '-', '')
    )
    on conflict (dedupe_key) do nothing;
  end if;

  return new;
end;
$function$;

alter function public.record_account_lifecycle_change() owner to postgres;
revoke all on function public.record_account_lifecycle_change() from public, anon, authenticated, service_role;

-- Failed registration rollback must remove the new account. Audit rows stay
-- immutable for completed accounts; this helper only clears unfinished public
-- registration records so Auth deletion is not blocked by ON DELETE RESTRICT.
create or replace function public.cleanup_unfinished_registration_records(p_user_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $function$
declare
  account public.profiles%rowtype;
  setup public.registration_setup_state%rowtype;
begin
  if p_user_id is null then
    raise exception 'The unfinished registration could not be cleaned up.';
  end if;

  select * into account from public.profiles where id = p_user_id;
  if found then
    if account.role = 'admin' then
      raise exception 'Administrator records cannot be removed here.';
    end if;
    if account.status = 'pending_verification' then
      null;
    elsif account.status = 'pending_approval'
      and account.account_origin = 'public'
    then
      select * into setup from public.registration_setup_state where user_id = p_user_id;
      if found and (setup.password_ready_at is not null or setup.google_ready_at is not null) then
        raise exception 'Completed registration records cannot be removed here.';
      end if;
    else
      raise exception 'Only unfinished registration records can be removed.';
    end if;
  end if;

  delete from public.notifications
  where recipient_user_id = p_user_id
     or actor_user_id = p_user_id;
  delete from public.account_lifecycle_audit
  where target_user_id = p_user_id
     or actor_user_id = p_user_id;
end;
$function$;

alter function public.cleanup_unfinished_registration_records(uuid) owner to postgres;
revoke all on function public.cleanup_unfinished_registration_records(uuid) from public, anon, authenticated;
grant execute on function public.cleanup_unfinished_registration_records(uuid) to service_role;

-- Browser sessions run as authenticated. Status changes from that role must
-- go through admin_apply_account_status(), which runs as postgres.
create or replace function public.profiles_guard_status_cas()
returns trigger
language plpgsql
set search_path = public
as $function$
begin
  if new.status is distinct from old.status
    and current_user = 'authenticated'
  then
    raise exception 'Account status changes must use the administrator approval contract.';
  end if;
  return new;
end;
$function$;

alter function public.profiles_guard_status_cas() owner to postgres;
revoke all on function public.profiles_guard_status_cas() from public, anon, authenticated, service_role;

drop trigger if exists profiles_guard_status_cas on public.profiles;
create trigger profiles_guard_status_cas
before update of status on public.profiles
for each row
execute function public.profiles_guard_status_cas();

drop trigger if exists record_account_lifecycle_change on public.profiles;
create trigger record_account_lifecycle_change
after update of status on public.profiles
for each row
execute function public.record_account_lifecycle_change();

-- Recipients may read their own approval or rejection notice even when the
-- workspace is still closed. Other alerts stay limited to active accounts.
-- These inserts do not call create_notification(), so no email is queued.
drop policy if exists notifications_select on public.notifications;
create policy notifications_select on public.notifications
  for select to authenticated
  using (
    recipient_user_id = auth.uid()
    and (
      (
        public.app_role() in ('admin', 'client', 'developer')
        and public.profile_status() = 'active'
      )
      or event_type in ('account.approved', 'account.rejected')
    )
  );

drop policy if exists notifications_mark_read on public.notifications;
create policy notifications_mark_read on public.notifications
  for update to authenticated
  using (
    recipient_user_id = auth.uid()
    and read_at is null
    and (
      (
        public.app_role() in ('admin', 'client', 'developer')
        and public.profile_status() = 'active'
      )
      or event_type in ('account.approved', 'account.rejected')
    )
  )
  with check (
    recipient_user_id = auth.uid()
    and read_at is not null
    and (
      (
        public.app_role() in ('admin', 'client', 'developer')
        and public.profile_status() = 'active'
      )
      or event_type in ('account.approved', 'account.rejected')
    )
  );

commit;
