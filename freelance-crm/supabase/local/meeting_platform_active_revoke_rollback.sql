-- Reverse Phase 14P-FINAL active meeting revocation.
-- Local rollback only. Restores the previous allowed-identity listing.

begin;

drop trigger if exists meeting_profiles_revoke_media on public.profiles;
drop trigger if exists meeting_assignment_revoke_media on public.project_assignments;
drop trigger if exists meeting_project_revoke_media on public.projects;
drop trigger if exists meeting_membership_revoke_media on public.conversation_members;

drop function if exists public.meeting_profiles_revoke_media();
drop function if exists public.meeting_assignment_revoke_media();
drop function if exists public.meeting_project_revoke_media();
drop function if exists public.meeting_membership_revoke_media();
drop function if exists public.meeting_revoke_unauthorized_participants();
drop function if exists public.meeting_revoke_user_from_open_meetings(uuid);
drop function if exists public.meeting_user_still_authorized(uuid, uuid);
drop function if exists public.meeting_users_share_direct(uuid, uuid);
drop function if exists public.meeting_user_account_active(uuid);

create or replace function public.list_allowed_meeting_identities()
returns table (
  room_name text,
  livekit_identity text
)
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
begin
  return query
  select meetings.room_name, sessions.livekit_identity
  from public.meeting_connection_sessions as sessions
  join public.meetings as meetings on meetings.id = sessions.meeting_id
  join public.meeting_participants as participants
    on participants.meeting_id = meetings.id
   and participants.user_id = sessions.user_id
  where meetings.status in ('waiting', 'active')
    and sessions.status in ('issued', 'connected')
    and participants.admission_state = 'admitted'
    and participants.removed_at is null;
end;
$$;

alter function public.list_allowed_meeting_identities() owner to postgres;
revoke all on function public.list_allowed_meeting_identities() from public, anon, authenticated;
grant execute on function public.list_allowed_meeting_identities() to service_role;

commit;
