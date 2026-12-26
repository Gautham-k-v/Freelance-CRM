-- Phase 11B disposable runtime checks. All fixtures roll back.
-- Do not run against hosted Supabase. Existing working-local accounts are not updated.

begin;

create temporary table phase11_ids (
  admin_id uuid not null,
  inactive_admin_id uuid not null,
  developer_id uuid not null,
  employer_id uuid not null,
  client_id uuid not null,
  google_dev_id uuid not null,
  email_dev_id uuid not null,
  incomplete_id uuid not null,
  invited_id uuid not null
) on commit drop;

insert into phase11_ids values (
  '11111111-1111-4111-8111-111111111101',
  '11111111-1111-4111-8111-111111111102',
  '11111111-1111-4111-8111-111111111103',
  '11111111-1111-4111-8111-111111111104',
  '11111111-1111-4111-8111-111111111105',
  '11111111-1111-4111-8111-111111111106',
  '11111111-1111-4111-8111-111111111107',
  '11111111-1111-4111-8111-111111111108',
  '11111111-1111-4111-8111-111111111109'
);

insert into auth.users (
  instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
  raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
  confirmation_token, email_change, email_change_token_new, recovery_token
)
select
  '00000000-0000-0000-0000-000000000000'::uuid,
  person.id,
  'authenticated',
  'authenticated',
  'phase11b-' || person.label || '@example.invalid',
  case when person.password_ready then crypt('Phase11bTest1', gen_salt('bf')) else '' end,
  timezone('utc', now()),
  '{"provider":"email","providers":["email"]}'::jsonb,
  '{}'::jsonb,
  timezone('utc', now()),
  timezone('utc', now()),
  '', '', '', ''
from phase11_ids ids
cross join lateral (
  values
    (ids.admin_id, 'admin', true),
    (ids.inactive_admin_id, 'inactive-admin', true),
    (ids.developer_id, 'developer', true),
    (ids.employer_id, 'employer', true),
    (ids.client_id, 'client', true),
    (ids.google_dev_id, 'google-dev', false),
    (ids.email_dev_id, 'email-dev', true),
    (ids.incomplete_id, 'incomplete', false),
    (ids.invited_id, 'invited', true)
) as person(id, label, password_ready);

insert into public.profiles (id, email, full_name, role, status, account_origin)
select
  users.id,
  users.email,
  'Phase 11B ' || users.email,
  case
    when users.id in (ids.admin_id, ids.inactive_admin_id) then 'admin'
    when users.id in (ids.developer_id, ids.google_dev_id, ids.email_dev_id, ids.incomplete_id, ids.invited_id) then 'developer'
    when users.id = ids.employer_id then 'employer'
    else 'client'
  end,
  case
    when users.id = ids.admin_id then 'active'
    when users.id = ids.inactive_admin_id then 'inactive'
    when users.id in (ids.developer_id, ids.employer_id, ids.client_id) then 'active'
    else 'pending_approval'
  end,
  case
    when users.id in (ids.google_dev_id, ids.email_dev_id, ids.incomplete_id) then 'public'
    else null
  end
from auth.users
cross join phase11_ids ids
where users.email like 'phase11b-%@example.invalid'
on conflict (id) do update
set email = excluded.email,
    full_name = excluded.full_name,
    role = excluded.role,
    status = excluded.status,
    account_origin = excluded.account_origin;

insert into public.employees (user_id, employee_code)
select ids.google_dev_id, 'P11G-' || left(replace(ids.google_dev_id::text, '-', ''), 8) from phase11_ids ids
union all
select ids.email_dev_id, 'P11E-' || left(replace(ids.email_dev_id::text, '-', ''), 8) from phase11_ids ids
union all
select ids.incomplete_id, 'P11I-' || left(replace(ids.incomplete_id::text, '-', ''), 8) from phase11_ids ids
union all
select ids.invited_id, 'P11V-' || left(replace(ids.invited_id::text, '-', ''), 8) from phase11_ids ids
union all
select ids.developer_id, 'P11D-' || left(replace(ids.developer_id::text, '-', ''), 8) from phase11_ids ids;

insert into public.employers (user_id, company_name)
select ids.employer_id, 'Phase 11B employer' from phase11_ids ids;

insert into public.clients (user_id, company_name)
select ids.client_id, 'Phase 11B client' from phase11_ids ids;

insert into auth.identities (
  id, user_id, identity_data, provider, provider_id, last_sign_in_at, created_at, updated_at
)
select
  gen_random_uuid(),
  ids.google_dev_id,
  jsonb_build_object('sub', 'phase11b-google', 'email', 'phase11b-google-dev@example.invalid', 'email_verified', true),
  'google',
  'phase11b-google',
  timezone('utc', now()),
  timezone('utc', now()),
  timezone('utc', now())
from phase11_ids ids;

insert into public.registration_setup_state (user_id, email_verified_at, password_ready_at, google_ready_at)
select ids.google_dev_id, timezone('utc', now()), null, timezone('utc', now()) from phase11_ids ids
union all
select ids.email_dev_id, timezone('utc', now()), timezone('utc', now()), null from phase11_ids ids
union all
select ids.incomplete_id, timezone('utc', now()), null, null from phase11_ids ids;

create temporary table phase11_results (
  name text primary key,
  ok boolean not null,
  detail text
) on commit drop;
grant all on phase11_results to authenticated, anon;
grant all on phase11_ids to authenticated, anon;

-- Administrator readiness access
select set_config('request.jwt.claim.sub', (select admin_id::text from phase11_ids), true);
select set_config('request.jwt.claim.role', 'authenticated', true);
select set_config('request.jwt.claims', json_build_object('sub', (select admin_id from phase11_ids), 'role', 'authenticated')::text, true);
set local role authenticated;

insert into phase11_results
select
  'admin_readiness_access',
  count(*) = 5
    and bool_or(user_id = (select google_dev_id from phase11_ids) and google_ready and approval_eligible)
    and bool_or(user_id = (select email_dev_id from phase11_ids) and password_ready and approval_eligible)
    and bool_or(user_id = (select incomplete_id from phase11_ids) and not approval_eligible and ineligible_reason is not null),
  'rows=' || count(*)::text
from public.admin_list_account_readiness(array[
  (select google_dev_id from phase11_ids),
  (select email_dev_id from phase11_ids),
  (select incomplete_id from phase11_ids),
  (select invited_id from phase11_ids),
  (select developer_id from phase11_ids)
]);

reset role;

-- Unauthorized readiness denial
do $$
declare
  denied boolean := false;
begin
  perform set_config('request.jwt.claim.sub', (select developer_id::text from phase11_ids), true);
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claims', json_build_object('sub', (select developer_id from phase11_ids), 'role', 'authenticated')::text, true);
  set local role authenticated;
  begin
    perform public.admin_list_account_readiness(null);
  exception
    when others then
      denied := sqlerrm ilike '%active administrator%';
  end;
  reset role;
  insert into phase11_results values ('developer_readiness_denied', denied, 'developer');
end $$;

do $$
declare
  denied boolean := false;
begin
  perform set_config('request.jwt.claim.sub', (select inactive_admin_id::text from phase11_ids), true);
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claims', json_build_object('sub', (select inactive_admin_id from phase11_ids), 'role', 'authenticated')::text, true);
  set local role authenticated;
  begin
    perform public.admin_list_account_readiness(null);
  exception
    when others then
      denied := sqlerrm ilike '%active administrator%';
  end;
  reset role;
  insert into phase11_results values ('inactive_admin_readiness_denied', denied, 'inactive admin');
end $$;

do $$
declare
  denied boolean := false;
begin
  perform set_config('request.jwt.claim.sub', '', true);
  perform set_config('request.jwt.claim.role', 'anon', true);
  perform set_config('request.jwt.claims', '{"role":"anon"}', true);
  set local role anon;
  begin
    perform public.admin_list_account_readiness(null);
  exception
    when others then
      denied := true;
  end;
  reset role;
  insert into phase11_results values ('anon_readiness_denied', denied, 'anon');
end $$;

-- Incomplete credential approval denial
do $$
declare
  denied boolean := false;
begin
  perform set_config('request.jwt.claim.sub', (select admin_id::text from phase11_ids), true);
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claims', json_build_object('sub', (select admin_id from phase11_ids), 'role', 'authenticated')::text, true);
  set local role authenticated;
  begin
    perform public.admin_apply_account_status(
      (select incomplete_id from phase11_ids),
      'pending_approval',
      'active',
      null
    );
  exception
    when others then
      denied := sqlerrm ilike '%credential%' or sqlerrm ilike '%email verification%';
  end;
  reset role;
  insert into phase11_results
  select
    'incomplete_approval_denied',
    denied and status = 'pending_approval',
    status
  from public.profiles
  where id = (select incomplete_id from phase11_ids);
end $$;

-- Successful Google approval writes audit and notification atomically
select set_config('request.jwt.claim.sub', (select admin_id::text from phase11_ids), true);
select set_config('request.jwt.claim.role', 'authenticated', true);
select set_config('request.jwt.claims', json_build_object('sub', (select admin_id from phase11_ids), 'role', 'authenticated')::text, true);
set local role authenticated;

insert into phase11_results
select
  'google_approval_succeeds',
  (public.admin_apply_account_status((select google_dev_id from phase11_ids), 'pending_approval', 'active', null) ->> 'ok') = 'true',
  'google approve';

reset role;

insert into phase11_results
select
  'audit_recorded',
  count(*) = 1
    and bool_and(actor_user_id = (select admin_id from phase11_ids))
    and bool_and(previous_status = 'pending_approval')
    and bool_and(new_status = 'active'),
  'audit=' || count(*)::text
from public.account_lifecycle_audit
where target_user_id = (select google_dev_id from phase11_ids);

insert into phase11_results
select
  'approval_notification_recorded',
  count(*) = 1 and bool_and(event_type = 'account.approved'),
  'notices=' || count(*)::text
from public.notifications
where recipient_user_id = (select google_dev_id from phase11_ids)
  and event_type = 'account.approved';

insert into phase11_results
select
  'approval_email_not_queued',
  not exists (
    select 1
    from public.notification_email_status status
    join public.notifications notice on notice.id = status.notification_id
    where notice.recipient_user_id = (select google_dev_id from phase11_ids)
      and notice.event_type = 'account.approved'
      and status.enqueue_result = 'queued'
  ),
  'no approval email queue';

-- Stale status update
select set_config('request.jwt.claim.sub', (select admin_id::text from phase11_ids), true);
select set_config('request.jwt.claim.role', 'authenticated', true);
select set_config('request.jwt.claims', json_build_object('sub', (select admin_id from phase11_ids), 'role', 'authenticated')::text, true);
set local role authenticated;

insert into phase11_results
select
  'stale_status_rejected',
  public.admin_apply_account_status((select google_dev_id from phase11_ids), 'pending_approval', 'rejected', 'stale') ->> 'code' = 'conflict',
  'stale';

reset role;

insert into phase11_results
select
  'stale_did_not_duplicate_audit',
  count(*) = 1,
  'audit=' || count(*)::text
from public.account_lifecycle_audit
where target_user_id = (select google_dev_id from phase11_ids);

-- Rejection notification and reason
select set_config('request.jwt.claim.sub', (select admin_id::text from phase11_ids), true);
select set_config('request.jwt.claim.role', 'authenticated', true);
select set_config('request.jwt.claims', json_build_object('sub', (select admin_id from phase11_ids), 'role', 'authenticated')::text, true);
set local role authenticated;

insert into phase11_results
select
  'email_account_rejected',
  (public.admin_apply_account_status((select email_dev_id from phase11_ids), 'pending_approval', 'rejected', 'Incomplete portfolio') ->> 'ok') = 'true',
  'reject';

reset role;

insert into phase11_results
select
  'rejection_audit_reason',
  reason = 'Incomplete portfolio' and new_status = 'rejected',
  coalesce(reason, '')
from public.account_lifecycle_audit
where target_user_id = (select email_dev_id from phase11_ids);

insert into phase11_results
select
  'rejection_notification_recorded',
  count(*) = 1,
  'notices=' || count(*)::text
from public.notifications
where recipient_user_id = (select email_dev_id from phase11_ids)
  and event_type = 'account.rejected';

-- Self-approval denial
do $$
declare
  denied boolean := false;
begin
  perform set_config('request.jwt.claim.sub', (select admin_id::text from phase11_ids), true);
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claims', json_build_object('sub', (select admin_id from phase11_ids), 'role', 'authenticated')::text, true);
  set local role authenticated;
  begin
    perform public.admin_apply_account_status((select admin_id from phase11_ids), 'active', 'inactive', null);
  exception
    when others then
      denied := sqlerrm ilike '%own role or status%';
  end;
  reset role;
  insert into phase11_results values ('self_status_denied', denied, 'self');
end $$;

-- Audit tampering denial
do $$
declare
  denied_insert boolean := false;
  denied_update boolean := false;
  denied_delete boolean := false;
begin
  perform set_config('request.jwt.claim.sub', (select admin_id::text from phase11_ids), true);
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claims', json_build_object('sub', (select admin_id from phase11_ids), 'role', 'authenticated')::text, true);
  set local role authenticated;
  begin
    insert into public.account_lifecycle_audit (target_user_id, previous_status, new_status)
    values ((select google_dev_id from phase11_ids), 'pending_approval', 'rejected');
  exception
    when others then denied_insert := true;
  end;
  begin
    update public.account_lifecycle_audit set reason = 'forged' where target_user_id = (select google_dev_id from phase11_ids);
  exception
    when others then denied_update := true;
  end;
  begin
    delete from public.account_lifecycle_audit where target_user_id = (select google_dev_id from phase11_ids);
  exception
    when others then denied_delete := true;
  end;
  reset role;
  insert into phase11_results values (
    'audit_tampering_denied',
    denied_insert and denied_update and denied_delete
      and (select count(*) from public.account_lifecycle_audit where target_user_id = (select google_dev_id from phase11_ids)) = 1,
    'tamper'
  );
end $$;

-- Authenticated administrators cannot bypass compare-and-swap with a direct status write
do $$
declare
  denied boolean := false;
  before_status text;
  after_status text;
begin
  select status into before_status from public.profiles where id = (select incomplete_id from phase11_ids);
  perform set_config('request.jwt.claim.sub', (select admin_id::text from phase11_ids), true);
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claims', json_build_object('sub', (select admin_id from phase11_ids), 'role', 'authenticated')::text, true);
  set local role authenticated;
  begin
    update public.profiles
    set status = 'rejected'
    where id = (select incomplete_id from phase11_ids);
  exception
    when others then
      denied := sqlerrm ilike '%administrator approval contract%';
  end;
  reset role;
  select status into after_status from public.profiles where id = (select incomplete_id from phase11_ids);
  insert into phase11_results values (
    'direct_status_write_denied',
    denied and before_status = 'pending_approval' and after_status = 'pending_approval',
    'denied=' || denied::text || ' status=' || coalesce(after_status, '')
  );
end $$;

-- Developer cannot read audit history
select set_config('request.jwt.claim.sub', (select developer_id::text from phase11_ids), true);
select set_config('request.jwt.claim.role', 'authenticated', true);
select set_config('request.jwt.claims', json_build_object('sub', (select developer_id from phase11_ids), 'role', 'authenticated')::text, true);
set local role authenticated;
insert into phase11_results
select 'developer_audit_hidden', count(*) = 0, 'rows=' || count(*)::text
from public.account_lifecycle_audit;
reset role;

-- Direct setup-state access remains closed
do $$
declare
  denied boolean := false;
begin
  perform set_config('request.jwt.claim.sub', (select admin_id::text from phase11_ids), true);
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claims', json_build_object('sub', (select admin_id from phase11_ids), 'role', 'authenticated')::text, true);
  set local role authenticated;
  begin
    perform 1 from public.registration_setup_state limit 1;
  exception
    when others then denied := true;
  end;
  reset role;
  insert into phase11_results values ('setup_state_closed', denied, 'setup state');
end $$;

-- Rejected recipient can read only the decision notice
select set_config('request.jwt.claim.sub', (select email_dev_id::text from phase11_ids), true);
select set_config('request.jwt.claim.role', 'authenticated', true);
select set_config('request.jwt.claims', json_build_object('sub', (select email_dev_id from phase11_ids), 'role', 'authenticated')::text, true);
set local role authenticated;
insert into phase11_results
select
  'rejected_can_read_decision_notice',
  count(*) = 1 and bool_and(event_type = 'account.rejected'),
  'rows=' || count(*)::text
from public.notifications;
reset role;

-- Notification dedupe: repeating the same audit key does not create a second row
insert into public.notifications (
  recipient_user_id, actor_user_id, event_type, source_table, source_id, title, body, link_path, dedupe_key
)
select
  recipient_user_id, actor_user_id, event_type, source_table, source_id, title, body, link_path, dedupe_key
from public.notifications
where recipient_user_id = (select email_dev_id from phase11_ids)
  and event_type = 'account.rejected'
on conflict (dedupe_key) do nothing;

insert into phase11_results
select
  'notification_deduped',
  count(*) = 1,
  'rows=' || count(*)::text
from public.notifications
where recipient_user_id = (select email_dev_id from phase11_ids)
  and event_type = 'account.rejected';

-- Existing accounts unchanged inside this transaction except fixtures
insert into phase11_results
select
  'existing_pending_developers_untouched',
  count(*) = 2,
  'pending_public_devs=' || count(*)::text
from public.profiles
where role = 'developer'
  and status = 'pending_approval'
  and account_origin = 'public'
  and email not like 'phase11b-%@example.invalid';

select name, ok, detail from phase11_results order by name;

do $$
declare
  failed integer;
begin
  select count(*) into failed from phase11_results where not ok;
  if failed > 0 then
    raise exception 'Phase 11B runtime checks failed: %', failed;
  end if;
end $$;

rollback;
