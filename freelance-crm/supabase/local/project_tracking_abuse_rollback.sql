-- Rollback for Phase 13B tracking abuse protection.
-- Apply only on a disposable database. Limiter rows are removed.

begin;

drop function if exists public.consume_project_tracking_limit(text, text, integer, integer);
drop table if exists public.project_tracking_rate_limits;

commit;
