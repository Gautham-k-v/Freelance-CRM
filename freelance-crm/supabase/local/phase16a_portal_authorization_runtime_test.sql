-- Phase 16A four-role authorization checks. Ends with ROLLBACK.
-- Does not print emails or secrets.

begin;

create temporary table phase16a_portal_results (
  name text primary key,
  passed boolean not null,
  detail text
);

grant insert, select on phase16a_portal_results to authenticated, anon;

create or replace function pg_temp.as_user(target uuid)
returns void
language plpgsql
as $$
begin
  perform set_config('request.jwt.claim.sub', target::text, true);
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claims', json_build_object('sub', target, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
end;
$$;

grant execute on function pg_temp.as_user(uuid) to authenticated, anon;

do $$
declare
  admin_id uuid;
  developer_id uuid;
  client_id uuid;
  employer_id uuid;
  pending_id uuid;
  n integer;
begin
  select id into admin_id from public.profiles where role = 'admin' and status = 'active' order by created_at limit 1;
  select id into developer_id from public.profiles where role = 'developer' and status = 'active' order by created_at limit 1;
  select id into client_id from public.profiles where role = 'client' and status = 'active' order by created_at limit 1;
  select id into employer_id from public.profiles where role = 'employer' and status = 'active' order by created_at limit 1;
  select id into pending_id from public.profiles where status = 'pending_approval' order by created_at limit 1;

  if admin_id is null or developer_id is null or client_id is null or employer_id is null then
    insert into phase16a_portal_results values ('baseline_roles', false, 'missing an active role account');
    return;
  end if;

  perform pg_temp.as_user(developer_id);
  select count(*) into n from public.salary_records where employee_user_id is distinct from developer_id;
  insert into phase16a_portal_results values ('developer_other_salary_hidden', n = 0, n::text);
  begin
    select count(*) into n from public.expenses;
    insert into phase16a_portal_results values ('developer_expenses_hidden', n = 0, n::text);
  exception
    when insufficient_privilege then
      insert into phase16a_portal_results values ('developer_expenses_hidden', true, 'denied');
    when others then
      insert into phase16a_portal_results values ('developer_expenses_hidden', SQLSTATE = '42501', SQLSTATE);
  end;
  reset role;

  perform pg_temp.as_user(client_id);
  begin
    select count(*) into n from public.salary_records;
    insert into phase16a_portal_results values ('client_salary_hidden', n = 0, n::text);
  exception
    when others then
      insert into phase16a_portal_results values ('client_salary_hidden', true, SQLSTATE);
  end;
  begin
    select count(*) into n from public.expenses;
    insert into phase16a_portal_results values ('client_expenses_hidden', n = 0, n::text);
  exception
    when others then
      insert into phase16a_portal_results values ('client_expenses_hidden', true, SQLSTATE);
  end;
  select count(*) into n from public.invoices where client_user_id is distinct from client_id;
  insert into phase16a_portal_results values ('client_other_invoices_hidden', n = 0, n::text);
  reset role;

  perform pg_temp.as_user(employer_id);
  begin
    select count(*) into n from public.salary_records;
    insert into phase16a_portal_results values ('employer_salary_hidden', n = 0, n::text);
  exception
    when others then
      insert into phase16a_portal_results values ('employer_salary_hidden', true, SQLSTATE);
  end;
  begin
    select count(*) into n from public.expenses;
    insert into phase16a_portal_results values ('employer_expenses_hidden', n = 0, n::text);
  exception
    when others then
      insert into phase16a_portal_results values ('employer_expenses_hidden', true, SQLSTATE);
  end;
  begin
    select count(*) into n from public.invoices;
    insert into phase16a_portal_results values ('employer_invoices_hidden', n = 0, n::text);
  exception
    when others then
      insert into phase16a_portal_results values ('employer_invoices_hidden', true, SQLSTATE);
  end;
  reset role;

  perform pg_temp.as_user(admin_id);
  select count(*) into n from public.projects;
  insert into phase16a_portal_results values ('admin_projects_readable', n >= 2, n::text);
  reset role;

  if pending_id is not null then
    perform pg_temp.as_user(pending_id);
    begin
      select count(*) into n from public.projects;
      insert into phase16a_portal_results values ('pending_projects_hidden', n = 0, n::text);
    exception
      when others then
        insert into phase16a_portal_results values ('pending_projects_hidden', true, SQLSTATE);
    end;
    reset role;
  end if;
end $$;

do $$
declare
  n integer;
begin
  set local role anon;
  begin
    select count(*) into n from public.invoices;
    insert into phase16a_portal_results values ('anon_invoices_hidden', n = 0, n::text);
  exception
    when others then
      insert into phase16a_portal_results values ('anon_invoices_hidden', true, SQLSTATE);
  end;
  begin
    select count(*) into n from public.salary_records;
    insert into phase16a_portal_results values ('anon_salary_hidden', n = 0, n::text);
  exception
    when others then
      insert into phase16a_portal_results values ('anon_salary_hidden', true, SQLSTATE);
  end;
  reset role;
end $$;

select name, passed, detail from phase16a_portal_results order by name;
select case when bool_and(passed) then 'PHASE16A PORTAL CHECKS PASSED' else 'PHASE16A PORTAL CHECKS FAILED' end as result
from phase16a_portal_results;

rollback;
