-- Disposable rollback for Phase 10A Auth-guard safety tests.
-- Leaves native email signup closed. Do not run this file on hosted Supabase.

begin;

drop trigger if exists guard_auth_user_provisioning on auth.users;

create or replace function public.guard_auth_user_provisioning()
returns trigger
language plpgsql
security definer
set search_path = public
as $function$
declare
  current_user_row auth.users%rowtype;
begin
  if session_user in ('postgres', 'supabase_admin') then
    return new;
  end if;

  select *
  into current_user_row
  from auth.users
  where id = new.id;

  if not found then
    return new;
  end if;

  if current_user_row.invited_at is not null then
    return new;
  end if;

  if coalesce(current_user_row.raw_app_meta_data ->> 'crm_provisioned', '') <> '' then
    return new;
  end if;

  raise exception 'Native email registration is closed.';
end;
$function$;

alter function public.guard_auth_user_provisioning() owner to postgres;
revoke all on function public.guard_auth_user_provisioning() from public, anon, authenticated, service_role;
grant execute on function public.guard_auth_user_provisioning() to postgres, supabase_auth_admin;

create constraint trigger guard_auth_user_provisioning
after insert on auth.users
deferrable initially deferred
for each row
execute function public.guard_auth_user_provisioning();

drop function if exists public.hook_guard_auth_user_created(jsonb);
drop function if exists public.google_registration_intent_is_open();
drop table if exists public.google_registration_intents;

commit;
