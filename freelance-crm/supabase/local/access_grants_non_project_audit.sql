-- Read-only review of access grants that are not project grants.
-- Run this by hand in the local SQL Editor. It does not belong to the
-- restriction transaction in access_grants_recipient_limit.sql.
-- It does not insert, update, or delete any row.
-- Do not run it against the hosted project.

select
  access_grants.id,
  access_grants.user_id,
  profiles.role as recipient_role,
  access_grants.resource,
  access_grants.record_id,
  access_grants.created_at
from public.access_grants
left join public.profiles
  on profiles.id = access_grants.user_id
where access_grants.resource is distinct from 'projects'
order by access_grants.created_at desc, access_grants.id;
