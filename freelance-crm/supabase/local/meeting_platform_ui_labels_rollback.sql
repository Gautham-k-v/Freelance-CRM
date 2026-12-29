-- Reverse Phase 14P-UI participant label helper.
-- Local rollback only.

begin;

do $preflight$
begin
  if current_user is distinct from 'postgres' then
    raise exception 'Roll back meeting UI labels as postgres.';
  end if;
end
$preflight$;

drop function if exists public.list_meeting_participant_labels(uuid);

commit;
