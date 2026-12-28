-- Phase 14P-I in-app meeting notifications.
-- Apply after meeting_platform_access.sql as postgres.
-- Notification bodies do not include tokens or private agendas.

begin;

do $preflight$
begin
  if current_user is distinct from 'postgres' then
    raise exception 'Install meeting notifications as postgres.';
  end if;
  if to_regprocedure('public.create_notification(uuid,uuid,text,integer,text,text,text,text,text,text)') is null then
    raise exception 'create_notification is missing.';
  end if;
end
$preflight$;

create or replace function public.notify_meeting_call()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  recipient_role text;
  link text := '/messages';
begin
  select role into recipient_role from public.profiles where id = new.callee_id;
  if recipient_role = 'client' then
    link := '/portal/messages';
  elsif recipient_role = 'developer' then
    link := '/work/messages';
  elsif recipient_role = 'employer' then
    link := '/company/messages';
  end if;

  if new.status = 'ringing' then
    perform public.create_notification(
      new.callee_id,
      new.caller_id,
      'meeting.call.incoming',
      null,
      'call_sessions',
      replace(new.id::text, '-', ''),
      'Incoming call',
      'Open Messages to answer or decline.',
      link,
      'meeting.call.incoming:' || new.id::text
    );
  elsif new.status = 'missed' then
    perform public.create_notification(
      new.callee_id,
      new.caller_id,
      'meeting.call.missed',
      null,
      'call_sessions',
      replace(new.id::text, '-', ''),
      'Missed call',
      'A call was missed.',
      link,
      'meeting.call.missed:' || new.id::text
    );
  end if;
  return new;
end;
$$;

drop trigger if exists call_sessions_notify on public.call_sessions;
create trigger call_sessions_notify
after insert or update of status on public.call_sessions
for each row execute function public.notify_meeting_call();

alter function public.notify_meeting_call() owner to postgres;
revoke all on function public.notify_meeting_call() from public, anon, authenticated;

commit;
