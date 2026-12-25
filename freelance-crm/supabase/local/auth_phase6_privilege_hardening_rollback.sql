-- Rollback for supabase/local/auth_phase6_privilege_hardening.sql.
-- Restores the previous invitation claim signatures, satellite self-reads, and
-- authenticated TRUNCATE grants that existed before Phase 6.
-- Do not run this file on hosted Supabase.

begin;

grant truncate on table
  public.access_grants,
  public.employees,
  public.employers,
  public.project_assignments,
  public.project_message_reads,
  public.project_messages,
  public.project_milestones,
  public.project_updates,
  public.task_updates
to authenticated;

drop function if exists public.release_invitation_email(text, uuid);
drop function if exists public.invitation_owner_matches(text, uuid, uuid);
drop function if exists public.bind_invitation_owner(text, uuid, uuid);
drop function if exists public.claim_invitation_email(text, uuid);

create function public.claim_invitation_email(p_email text, p_actor uuid)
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

create function public.release_invitation_email(p_email text)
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

drop index if exists public.invitation_email_claims_token_key;
alter table public.invitation_email_claims drop column if exists owner_user_id;
alter table public.invitation_email_claims drop column if exists claim_token;

drop policy if exists clients_select on public.clients;
create policy clients_select on public.clients
  for select to authenticated
  using (public.is_admin() or (user_id = auth.uid()));

drop policy if exists employees_select on public.employees;
create policy employees_select on public.employees
  for select to authenticated
  using (public.is_admin() or (user_id = auth.uid()));

commit;
