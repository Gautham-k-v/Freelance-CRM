-- Authentication Phase 4: invitation confirmation is not password setup.
-- Run on working-local and the disposable comparator database only.
-- Do not run this file on hosted Supabase.
--
-- GoTrue writes a password hash when an invitation link is accepted.
-- That hash is not the invitee choosing a password. Activation must wait
-- until the confirmed user later changes the password.

begin;

create table if not exists public.invite_password_ready (
  user_id uuid primary key references auth.users(id) on delete cascade,
  ready_at timestamptz not null default now()
);

alter table public.invite_password_ready enable row level security;
revoke all on table public.invite_password_ready from public, anon, authenticated, service_role;

create or replace function public.mark_invite_password_ready()
returns trigger
language plpgsql
security definer
set search_path = public
as $function$
begin
  if new.encrypted_password is null or new.encrypted_password = '' then
    delete from public.invite_password_ready where user_id = new.id;
    return new;
  end if;

  if tg_op = 'INSERT' then
    if new.email_confirmed_at is not null then
      insert into public.invite_password_ready (user_id)
      values (new.id)
      on conflict (user_id) do nothing;
    end if;
    return new;
  end if;

  -- Invitation acceptance confirms the email and writes a hash together.
  -- That first confirmed hash is not the invitee choosing a password.
  if old.email_confirmed_at is null then
    return new;
  end if;

  if old.encrypted_password is distinct from new.encrypted_password then
    insert into public.invite_password_ready (user_id)
    values (new.id)
    on conflict (user_id) do update set ready_at = now();
  end if;

  return new;
end;
$function$;

alter function public.mark_invite_password_ready() owner to postgres;
revoke all on function public.mark_invite_password_ready() from public, anon, authenticated, service_role;

drop trigger if exists mark_invite_password_ready on auth.users;
create trigger mark_invite_password_ready
after insert or update of encrypted_password, email_confirmed_at
on auth.users
for each row
execute function public.mark_invite_password_ready();

insert into public.invite_password_ready (user_id)
select users.id
from auth.users
where users.email_confirmed_at is not null
  and users.encrypted_password is not null
  and users.encrypted_password <> ''
  and (
    users.invited_at is null
    or users.updated_at > users.email_confirmed_at + interval '2 seconds'
  )
on conflict (user_id) do nothing;

create or replace function public.profile_password_is_ready(target uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $function$
  select exists (
    select 1
    from auth.users
    join public.invite_password_ready
      on invite_password_ready.user_id = users.id
    where users.id = target
      and users.email_confirmed_at is not null
      and users.encrypted_password is not null
      and users.encrypted_password <> ''
  );
$function$;

alter function public.profile_password_is_ready(uuid) owner to postgres;

revoke all on function public.profile_password_is_ready(uuid) from public;
revoke all on function public.profile_password_is_ready(uuid) from anon;
revoke all on function public.profile_password_is_ready(uuid) from authenticated;
revoke all on function public.profile_password_is_ready(uuid) from service_role;

comment on function public.profile_password_is_ready(uuid) is
  'Internal boolean: the Auth user has a confirmed email and a password chosen after confirmation. An invitation-accept hash alone is not ready.';

commit;
