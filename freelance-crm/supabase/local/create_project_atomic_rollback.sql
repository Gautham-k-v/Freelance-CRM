-- Rollback for supabase/local/create_project_atomic.sql.
-- Drops create_project_atomic. Does not change existing projects or grants.
-- Restore INSERT privileges with
-- supabase/local/project_create_client_insert_privilege_rollback.sql
-- if that later privilege file was applied.

begin;

drop function if exists public.create_project_atomic(text, integer, numeric, text, text, date, date, text, uuid, uuid);

commit;
