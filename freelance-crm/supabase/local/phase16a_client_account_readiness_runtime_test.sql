-- Phase 16A client readiness checks. Ends with ROLLBACK.
-- Does not print emails or secrets.

begin;

create temporary table phase16a_readiness_results (
  name text primary key,
  passed boolean not null,
  detail text
);

do $$
declare
  admin_id uuid;
  client_id uuid;
  client_role text;
begin
  select id into admin_id
  from public.profiles
  where role = 'admin' and status = 'active'
  order by created_at
  limit 1;

  select id into client_id
  from public.profiles
  where role = 'client'
  order by created_at
  limit 1;

  if admin_id is null or client_id is null then
    insert into phase16a_readiness_results values ('baseline_accounts', false, 'missing admin or client');
    return;
  end if;

  perform set_config('request.jwt.claim.sub', admin_id::text, true);
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claims', json_build_object('sub', admin_id, 'role', 'authenticated')::text, true);
  set local role authenticated;

  select role into client_role
  from public.admin_list_account_readiness(array[client_id]);

  reset role;

  insert into phase16a_readiness_results
  values ('admin_reads_client_readiness', client_role = 'client', coalesce(client_role, 'missing'));
end $$;

do $$
declare
  denied boolean := false;
  client_id uuid;
begin
  select id into client_id from public.profiles where role = 'client' order by created_at limit 1;
  perform set_config('request.jwt.claim.sub', client_id::text, true);
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claims', json_build_object('sub', client_id, 'role', 'authenticated')::text, true);
  set local role authenticated;
  begin
    perform public.admin_list_account_readiness(array[client_id]);
  exception
    when others then
      denied := sqlerrm ilike '%active administrator%';
  end;
  reset role;
  insert into phase16a_readiness_results values ('client_readiness_denied', denied, 'client');
end $$;

select name, passed, detail from phase16a_readiness_results order by name;

rollback;
