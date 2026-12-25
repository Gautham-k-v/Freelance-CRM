-- Atomic administrator project save.
-- Disposable database only: freelance_crm_concurrency_test.
-- Run this by hand as postgres after
-- supabase/local/project_client_eligibility_concurrency.sql.
-- It is not one of the 37 editor scripts and not one of the 12 migrations.
--
-- This file creates public.save_project_atomic(...).
-- The function is SECURITY DEFINER, owned by postgres, and executable by
-- authenticated only among API roles. Client association changes call the
-- approved relationship RPCs. Employer association and ordinary fields are
-- written in the same transaction.
--
-- It does not restore UPDATE on client_user_id or progress.
-- It does not change relationship RPCs, RLS policies, or table privileges.
-- It does not delete leftover employer grants.
-- It does not create a working-database rollout.
-- Do not run it against the working postgres database or a hosted project.
-- The current project editor is still incompatible until a later frontend
-- integration stops sending client_user_id through ordinary UPDATE.

BEGIN;

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

DO $guard$
BEGIN
  IF current_database() IS DISTINCT FROM 'freelance_crm_concurrency_test'
    OR current_user IS DISTINCT FROM 'postgres'
  THEN
    RAISE EXCEPTION
      'Installation refused: expected database freelance_crm_concurrency_test as postgres. current_database=%, current_user=%',
      current_database(),
      current_user;
  END IF;

  IF current_setting('transaction_read_only') IS DISTINCT FROM 'off' THEN
    RAISE EXCEPTION
      'Installation refused: the transaction is read-only. transaction_read_only=%',
      current_setting('transaction_read_only');
  END IF;
END
$guard$;

CREATE TEMP TABLE save_project_function_snapshot ON COMMIT DROP AS
SELECT
  p.oid::regprocedure AS function_identity,
  pg_catalog.pg_get_userbyid(p.proowner) AS owner,
  p.prosecdef AS security_definer,
  p.proconfig AS config,
  p.proargnames AS argument_names,
  pg_catalog.pg_get_function_result(p.oid) AS return_type,
  pg_catalog.pg_get_functiondef(p.oid) AS definition,
  pg_catalog.has_function_privilege('authenticated', p.oid, 'EXECUTE') AS authenticated_execute,
  pg_catalog.has_function_privilege('anon', p.oid, 'EXECUTE') AS anon_execute,
  pg_catalog.has_function_privilege('service_role', p.oid, 'EXECUTE') AS service_role_execute,
  pg_catalog.has_function_privilege('postgres', p.oid, 'EXECUTE') AS postgres_execute
FROM pg_catalog.pg_proc AS p
JOIN pg_catalog.pg_namespace AS n
  ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
  AND p.proname IN (
    'reassign_project_client',
    'reassign_project_client_expected',
    'clear_project_client',
    'revoke_project_access',
    'projects_guard_client_eligibility',
    'can_read_record',
    'is_admin',
    'profile_status',
    'app_role',
    'handle_new_user',
    'profiles_guard_account_access',
    'satellite_guard_profile_role',
    'profiles_guard_role_satellites',
    'access_grants_limit_recipient',
    'access_grants_require_project',
    'is_project_member',
    'projects_guard_progress',
    'apply_project_progress',
    'tasks_sync_project_progress'
  );

CREATE TEMP TABLE save_project_trigger_snapshot ON COMMIT DROP AS
SELECT
  n.nspname AS schema_name,
  c.relname AS table_name,
  t.tgname AS trigger_name,
  t.tgenabled AS enabled_status,
  pg_catalog.pg_get_triggerdef(t.oid, true) AS trigger_definition
FROM pg_catalog.pg_trigger AS t
JOIN pg_catalog.pg_class AS c
  ON c.oid = t.tgrelid
JOIN pg_catalog.pg_namespace AS n
  ON n.oid = c.relnamespace
WHERE NOT t.tgisinternal
  AND (
    (n.nspname = 'public' AND c.relname = 'projects' AND t.tgname IN (
      'projects_guard_client_eligibility',
      'projects_guard_progress',
      'projects_delete_project_grants'
    ))
    OR (n.nspname = 'public' AND c.relname = 'profiles' AND t.tgname IN (
      'profiles_guard_account_access',
      'profiles_guard_role_satellites'
    ))
    OR (n.nspname = 'public' AND c.relname = 'access_grants' AND t.tgname IN (
      'access_grants_require_project',
      'access_grants_limit_recipient'
    ))
    OR (n.nspname = 'public' AND c.relname = 'tasks' AND t.tgname IN (
      'tasks_sync_project_progress',
      'tasks_guard_developer_update'
    ))
    OR (n.nspname = 'public' AND c.relname IN ('clients', 'employees', 'employers') AND t.tgname IN (
      'clients_guard_profile_role',
      'employees_guard_profile_role',
      'employers_guard_profile_role'
    ))
    OR (n.nspname = 'auth' AND c.relname = 'users' AND t.tgname = 'on_auth_user_created')
  );

CREATE TEMP TABLE save_project_policy_snapshot ON COMMIT DROP AS
SELECT
  policy_row.schemaname,
  policy_row.tablename,
  policy_row.policyname,
  policy_row.permissive,
  policy_row.roles,
  policy_row.cmd,
  policy_row.qual,
  policy_row.with_check
FROM pg_catalog.pg_policies AS policy_row
WHERE policy_row.schemaname = 'public'
  AND policy_row.tablename IN (
    'projects',
    'profiles',
    'access_grants',
    'project_assignments',
    'tasks'
  );

CREATE TEMP TABLE save_project_privilege_snapshot ON COMMIT DROP AS
SELECT
  pg_catalog.has_table_privilege('authenticated', 'public.profiles', 'SELECT') AS profiles_authenticated_select,
  pg_catalog.has_table_privilege('authenticated', 'public.profiles', 'UPDATE') AS profiles_authenticated_update,
  pg_catalog.has_table_privilege('authenticated', 'public.projects', 'INSERT') AS projects_authenticated_insert,
  pg_catalog.has_table_privilege('authenticated', 'public.projects', 'UPDATE') AS projects_authenticated_table_update,
  pg_catalog.has_column_privilege('authenticated', 'public.projects', 'client_user_id', 'UPDATE') AS projects_authenticated_client_update,
  pg_catalog.has_column_privilege('authenticated', 'public.projects', 'progress', 'UPDATE') AS projects_authenticated_progress_update,
  pg_catalog.has_column_privilege('authenticated', 'public.projects', 'employer_user_id', 'UPDATE') AS projects_authenticated_employer_update,
  pg_catalog.has_column_privilege('authenticated', 'public.projects', 'name', 'UPDATE') AS projects_authenticated_name_update,
  pg_catalog.has_column_privilege('service_role', 'public.projects', 'client_user_id', 'UPDATE') AS projects_service_role_client_update,
  pg_catalog.has_column_privilege('service_role', 'public.projects', 'progress', 'UPDATE') AS projects_service_role_progress_update;

CREATE TEMP TABLE save_project_constraint_snapshot ON COMMIT DROP AS
SELECT
  con.conname,
  con.conrelid,
  con.contype,
  con.confrelid,
  con.confdeltype,
  con.confupdtype,
  con.convalidated,
  pg_catalog.pg_get_constraintdef(con.oid, true) AS definition
FROM pg_catalog.pg_constraint AS con
WHERE con.conrelid IN (
    pg_catalog.to_regclass('public.projects'),
    pg_catalog.to_regclass('public.access_grants'),
    pg_catalog.to_regclass('public.project_assignments'),
    pg_catalog.to_regclass('public.tasks')
  )
  AND con.conname IN (
    'projects_pkey',
    'projects_client_user_id_fkey',
    'projects_employer_user_id_fkey',
    'projects_developer_user_id_fkey',
    'projects_progress_range',
    'access_grants_profile_user_id_fkey'
  );

DO $preflight$
DECLARE
  function_oid regprocedure;
  function_owner text;
  argument_names text[];
  return_type text;
  function_body text;
  security_definer boolean;
  search_path_setting text;
  column_name text;
  column_type text;
  required_columns text[] := ARRAY[
    'id',
    'lead_id',
    'name',
    'description',
    'budget',
    'status',
    'start_date',
    'deadline',
    'assigned_to',
    'created_at',
    'updated_at',
    'client_user_id',
    'employer_user_id',
    'developer_user_id',
    'scope',
    'progress'
  ];
BEGIN
  IF pg_catalog.to_regclass('public.projects') IS NULL
    OR pg_catalog.to_regclass('public.profiles') IS NULL
    OR pg_catalog.to_regclass('public.access_grants') IS NULL
    OR pg_catalog.to_regclass('public.project_assignments') IS NULL
    OR pg_catalog.to_regclass('public.tasks') IS NULL
    OR pg_catalog.to_regclass('public.leads') IS NULL
    OR pg_catalog.to_regclass('public.employers') IS NULL
    OR pg_catalog.to_regclass('public.clients') IS NULL
  THEN
    RAISE EXCEPTION 'A required relationship table is missing. Installation was not applied.';
  END IF;

  FOREACH column_name IN ARRAY required_columns
  LOOP
    IF NOT EXISTS (
      SELECT 1
      FROM pg_catalog.pg_attribute AS a
      WHERE a.attrelid = pg_catalog.to_regclass('public.projects')
        AND a.attname = column_name
        AND a.attnum > 0
        AND NOT a.attisdropped
    ) THEN
      RAISE EXCEPTION 'public.projects.% is missing. Installation was not applied.', column_name;
    END IF;
  END LOOP;

  SELECT pg_catalog.format_type(a.atttypid, a.atttypmod)
    INTO column_type
  FROM pg_catalog.pg_attribute AS a
  WHERE a.attrelid = pg_catalog.to_regclass('public.projects')
    AND a.attname = 'id'
    AND NOT a.attisdropped;
  IF column_type IS DISTINCT FROM 'integer' THEN
    RAISE EXCEPTION 'public.projects.id is not integer. Installation was not applied.';
  END IF;

  SELECT pg_catalog.format_type(a.atttypid, a.atttypmod)
    INTO column_type
  FROM pg_catalog.pg_attribute AS a
  WHERE a.attrelid = pg_catalog.to_regclass('public.projects')
    AND a.attname = 'lead_id'
    AND NOT a.attisdropped;
  IF column_type IS DISTINCT FROM 'integer' THEN
    RAISE EXCEPTION 'public.projects.lead_id is not integer. Installation was not applied.';
  END IF;

  SELECT pg_catalog.format_type(a.atttypid, a.atttypmod)
    INTO column_type
  FROM pg_catalog.pg_attribute AS a
  WHERE a.attrelid = pg_catalog.to_regclass('public.projects')
    AND a.attname = 'budget'
    AND NOT a.attisdropped;
  IF column_type IS DISTINCT FROM 'numeric' THEN
    RAISE EXCEPTION 'public.projects.budget is not numeric. Installation was not applied.';
  END IF;

  SELECT pg_catalog.format_type(a.atttypid, a.atttypmod)
    INTO column_type
  FROM pg_catalog.pg_attribute AS a
  WHERE a.attrelid = pg_catalog.to_regclass('public.projects')
    AND a.attname = 'name'
    AND NOT a.attisdropped;
  IF column_type IS DISTINCT FROM 'text' AND column_type NOT LIKE 'character varying%' THEN
    RAISE EXCEPTION 'public.projects.name is not text or varchar. Installation was not applied.';
  END IF;

  SELECT pg_catalog.format_type(a.atttypid, a.atttypmod)
    INTO column_type
  FROM pg_catalog.pg_attribute AS a
  WHERE a.attrelid = pg_catalog.to_regclass('public.projects')
    AND a.attname = 'status'
    AND NOT a.attisdropped;
  IF column_type IS DISTINCT FROM 'text' AND column_type NOT LIKE 'character varying%' THEN
    RAISE EXCEPTION 'public.projects.status is not text or varchar. Installation was not applied.';
  END IF;

  SELECT pg_catalog.format_type(a.atttypid, a.atttypmod)
    INTO column_type
  FROM pg_catalog.pg_attribute AS a
  WHERE a.attrelid = pg_catalog.to_regclass('public.projects')
    AND a.attname = 'description'
    AND NOT a.attisdropped;
  IF column_type IS DISTINCT FROM 'text' AND column_type NOT LIKE 'character varying%' THEN
    RAISE EXCEPTION 'public.projects.description is not text or varchar. Installation was not applied.';
  END IF;

  SELECT pg_catalog.format_type(a.atttypid, a.atttypmod)
    INTO column_type
  FROM pg_catalog.pg_attribute AS a
  WHERE a.attrelid = pg_catalog.to_regclass('public.projects')
    AND a.attname = 'scope'
    AND NOT a.attisdropped;
  IF column_type IS DISTINCT FROM 'text' THEN
    RAISE EXCEPTION 'public.projects.scope is not text. Installation was not applied.';
  END IF;

  FOREACH column_name IN ARRAY ARRAY['start_date', 'deadline']
  LOOP
    SELECT pg_catalog.format_type(a.atttypid, a.atttypmod)
      INTO column_type
    FROM pg_catalog.pg_attribute AS a
    WHERE a.attrelid = pg_catalog.to_regclass('public.projects')
      AND a.attname = column_name
      AND NOT a.attisdropped;
    IF column_type IS DISTINCT FROM 'date' THEN
      RAISE EXCEPTION 'public.projects.% is not date. Installation was not applied.', column_name;
    END IF;
  END LOOP;

  FOREACH column_name IN ARRAY ARRAY['client_user_id', 'employer_user_id', 'developer_user_id']
  LOOP
    SELECT pg_catalog.format_type(a.atttypid, a.atttypmod)
      INTO column_type
    FROM pg_catalog.pg_attribute AS a
    WHERE a.attrelid = pg_catalog.to_regclass('public.projects')
      AND a.attname = column_name
      AND NOT a.attisdropped;
    IF column_type IS DISTINCT FROM 'uuid' THEN
      RAISE EXCEPTION 'public.projects.% is not uuid. Installation was not applied.', column_name;
    END IF;
  END LOOP;

  SELECT pg_catalog.format_type(a.atttypid, a.atttypmod)
    INTO column_type
  FROM pg_catalog.pg_attribute AS a
  WHERE a.attrelid = pg_catalog.to_regclass('public.projects')
    AND a.attname = 'progress'
    AND NOT a.attisdropped;
  IF column_type IS DISTINCT FROM 'integer' THEN
    RAISE EXCEPTION 'public.projects.progress is not integer. Installation was not applied.';
  END IF;

  SELECT pg_catalog.format_type(a.atttypid, a.atttypmod)
    INTO column_type
  FROM pg_catalog.pg_attribute AS a
  WHERE a.attrelid = pg_catalog.to_regclass('public.projects')
    AND a.attname = 'created_at'
    AND NOT a.attisdropped;
  IF column_type IS DISTINCT FROM 'timestamp without time zone'
    AND column_type IS DISTINCT FROM 'timestamp with time zone'
  THEN
    RAISE EXCEPTION 'public.projects.created_at is not a timestamp. Installation was not applied.';
  END IF;

  SELECT pg_catalog.format_type(a.atttypid, a.atttypmod)
    INTO column_type
  FROM pg_catalog.pg_attribute AS a
  WHERE a.attrelid = pg_catalog.to_regclass('public.leads')
    AND a.attname = 'id'
    AND NOT a.attisdropped;
  IF column_type IS DISTINCT FROM 'integer' THEN
    RAISE EXCEPTION 'public.leads.id is not integer. Installation was not applied.';
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_constraint AS con
    WHERE con.conname = 'access_grants_profile_user_id_fkey'
      AND con.conrelid = pg_catalog.to_regclass('public.access_grants')
      AND con.contype = 'f'
      AND con.confrelid = pg_catalog.to_regclass('public.profiles')
      AND con.convalidated
      AND con.confdeltype = 'c'
      AND con.confupdtype = 'a'
      AND NOT con.condeferrable
  ) THEN
    RAISE EXCEPTION 'The validated profile-grant foreign key is missing. Installation was not applied.';
  END IF;

  IF pg_catalog.has_table_privilege('authenticated', 'public.projects', 'UPDATE')
    OR pg_catalog.has_column_privilege('authenticated', 'public.projects', 'client_user_id', 'UPDATE')
    OR pg_catalog.has_column_privilege('authenticated', 'public.projects', 'progress', 'UPDATE')
    OR pg_catalog.has_column_privilege('service_role', 'public.projects', 'client_user_id', 'UPDATE')
    OR pg_catalog.has_column_privilege('service_role', 'public.projects', 'progress', 'UPDATE')
  THEN
    RAISE EXCEPTION 'A prohibited project UPDATE privilege is still present. Installation was not applied.';
  END IF;

  IF NOT pg_catalog.has_column_privilege('authenticated', 'public.projects', 'name', 'UPDATE')
    OR NOT pg_catalog.has_column_privilege('authenticated', 'public.projects', 'employer_user_id', 'UPDATE')
    OR NOT pg_catalog.has_table_privilege('authenticated', 'public.projects', 'INSERT')
  THEN
    RAISE EXCEPTION 'The hardened ordinary project UPDATE allowlist is missing. Installation was not applied.';
  END IF;

  IF pg_catalog.to_regprocedure('public.is_admin()') IS NULL
    OR pg_catalog.to_regprocedure('auth.uid()') IS NULL
    OR pg_catalog.to_regprocedure('auth.role()') IS NULL
    OR pg_catalog.to_regprocedure('public.projects_guard_progress()') IS NULL
    OR pg_catalog.to_regprocedure('public.apply_project_progress(integer)') IS NULL
  THEN
    RAISE EXCEPTION 'A required helper or progress function is missing. Installation was not applied.';
  END IF;

  function_oid := pg_catalog.to_regprocedure('public.projects_guard_client_eligibility()');
  IF function_oid IS NULL THEN
    RAISE EXCEPTION 'public.projects_guard_client_eligibility() is missing. Installation was not applied.';
  END IF;
  SELECT
    pg_catalog.pg_get_userbyid(p.proowner),
    pg_catalog.pg_get_function_result(p.oid),
    pg_catalog.pg_get_functiondef(p.oid),
    p.prosecdef,
    (
      SELECT pg_catalog.btrim(pg_catalog.split_part(config_item, '=', 2))
      FROM unnest(p.proconfig) AS config_item
      WHERE pg_catalog.split_part(config_item, '=', 1) = 'search_path'
      LIMIT 1
    )
    INTO function_owner, return_type, function_body, security_definer, search_path_setting
  FROM pg_catalog.pg_proc AS p
  WHERE p.oid = function_oid;
  IF function_owner IS DISTINCT FROM 'postgres'
    OR return_type IS DISTINCT FROM 'trigger'
    OR security_definer IS DISTINCT FROM FALSE
    OR search_path_setting IS DISTINCT FROM 'public'
    OR pg_catalog.strpos(pg_catalog.lower(function_body), 'for share') = 0
    OR pg_catalog.strpos(function_body, 'Choose a client account. Only active clients can be newly assigned to projects.') = 0
  THEN
    RAISE EXCEPTION 'projects_guard_client_eligibility() is not the approved locking definition. Installation was not applied.';
  END IF;

  function_oid := pg_catalog.to_regprocedure('public.reassign_project_client(text,uuid)');
  IF function_oid IS NULL THEN
    RAISE EXCEPTION 'public.reassign_project_client(text, uuid) is missing. Installation was not applied.';
  END IF;
  SELECT
    pg_catalog.pg_get_userbyid(p.proowner),
    p.proargnames,
    pg_catalog.pg_get_function_result(p.oid),
    pg_catalog.pg_get_functiondef(p.oid),
    p.prosecdef,
    (
      SELECT pg_catalog.btrim(pg_catalog.split_part(config_item, '=', 2))
      FROM unnest(p.proconfig) AS config_item
      WHERE pg_catalog.split_part(config_item, '=', 1) = 'search_path'
      LIMIT 1
    )
    INTO function_owner, argument_names, return_type, function_body, security_definer, search_path_setting
  FROM pg_catalog.pg_proc AS p
  WHERE p.oid = function_oid;
  IF function_owner IS DISTINCT FROM 'postgres'
    OR argument_names IS DISTINCT FROM ARRAY['target_project_id', 'target_client_id']::text[]
    OR return_type IS DISTINCT FROM 'void'
    OR security_definer IS DISTINCT FROM TRUE
    OR search_path_setting IS DISTINCT FROM 'pg_catalog, public, pg_temp'
    OR pg_catalog.strpos(pg_catalog.lower(function_body), 'for update') = 0
    OR pg_catalog.strpos(pg_catalog.lower(function_body), 'for share') = 0
    OR pg_catalog.strpos(function_body, 'previous_client < target_client_id') = 0
  THEN
    RAISE EXCEPTION 'reassign_project_client is not the approved locking definition. Installation was not applied.';
  END IF;

  function_oid := pg_catalog.to_regprocedure('public.reassign_project_client_expected(text,uuid,uuid)');
  IF function_oid IS NULL THEN
    RAISE EXCEPTION 'public.reassign_project_client_expected(text, uuid, uuid) is missing. Installation was not applied.';
  END IF;
  SELECT
    pg_catalog.pg_get_userbyid(p.proowner),
    p.proargnames,
    pg_catalog.pg_get_function_result(p.oid),
    pg_catalog.pg_get_functiondef(p.oid),
    p.prosecdef,
    (
      SELECT pg_catalog.btrim(pg_catalog.split_part(config_item, '=', 2))
      FROM unnest(p.proconfig) AS config_item
      WHERE pg_catalog.split_part(config_item, '=', 1) = 'search_path'
      LIMIT 1
    )
    INTO function_owner, argument_names, return_type, function_body, security_definer, search_path_setting
  FROM pg_catalog.pg_proc AS p
  WHERE p.oid = function_oid;
  IF function_owner IS DISTINCT FROM 'postgres'
    OR argument_names IS DISTINCT FROM ARRAY['target_project_id', 'expected_client_id', 'target_client_id']::text[]
    OR return_type IS DISTINCT FROM 'void'
    OR security_definer IS DISTINCT FROM TRUE
    OR search_path_setting IS DISTINCT FROM 'pg_catalog, public, pg_temp'
    OR pg_catalog.strpos(pg_catalog.lower(function_body), 'for update') = 0
    OR pg_catalog.strpos(function_body, 'public.reassign_project_client') = 0
    OR pg_catalog.strpos(function_body, 'The project''''s client association has changed. Refresh the project and try again.') = 0
  THEN
    RAISE EXCEPTION 'reassign_project_client_expected is not the approved guarded wrapper. Installation was not applied.';
  END IF;

  function_oid := pg_catalog.to_regprocedure('public.clear_project_client(text,uuid)');
  IF function_oid IS NULL THEN
    RAISE EXCEPTION 'public.clear_project_client(text, uuid) is missing. Installation was not applied.';
  END IF;
  SELECT
    pg_catalog.pg_get_userbyid(p.proowner),
    p.proargnames,
    pg_catalog.pg_get_function_result(p.oid),
    pg_catalog.pg_get_functiondef(p.oid),
    p.prosecdef,
    (
      SELECT pg_catalog.btrim(pg_catalog.split_part(config_item, '=', 2))
      FROM unnest(p.proconfig) AS config_item
      WHERE pg_catalog.split_part(config_item, '=', 1) = 'search_path'
      LIMIT 1
    )
    INTO function_owner, argument_names, return_type, function_body, security_definer, search_path_setting
  FROM pg_catalog.pg_proc AS p
  WHERE p.oid = function_oid;
  IF function_owner IS DISTINCT FROM 'postgres'
    OR argument_names IS DISTINCT FROM ARRAY['target_project_id', 'expected_client_id']::text[]
    OR return_type IS DISTINCT FROM 'void'
    OR security_definer IS DISTINCT FROM TRUE
    OR search_path_setting IS DISTINCT FROM 'pg_catalog, public, pg_temp'
    OR pg_catalog.strpos(pg_catalog.lower(function_body), 'for update') = 0
    OR pg_catalog.strpos(pg_catalog.lower(function_body), 'for share') = 0
    OR pg_catalog.strpos(pg_catalog.lower(function_body), 'if previous_client is null then') = 0
  THEN
    RAISE EXCEPTION 'clear_project_client is not the approved locking definition. Installation was not applied.';
  END IF;

  function_oid := pg_catalog.to_regprocedure('public.revoke_project_access(text,uuid,boolean)');
  IF function_oid IS NULL THEN
    RAISE EXCEPTION 'public.revoke_project_access(text, uuid, boolean) is missing. Installation was not applied.';
  END IF;
  SELECT
    pg_catalog.pg_get_userbyid(p.proowner),
    p.proargnames,
    pg_catalog.pg_get_function_result(p.oid),
    pg_catalog.pg_get_functiondef(p.oid),
    p.prosecdef,
    (
      SELECT pg_catalog.btrim(pg_catalog.split_part(config_item, '=', 2))
      FROM unnest(p.proconfig) AS config_item
      WHERE pg_catalog.split_part(config_item, '=', 1) = 'search_path'
      LIMIT 1
    )
    INTO function_owner, argument_names, return_type, function_body, security_definer, search_path_setting
  FROM pg_catalog.pg_proc AS p
  WHERE p.oid = function_oid;
  IF function_owner IS DISTINCT FROM 'postgres'
    OR argument_names IS DISTINCT FROM ARRAY['target_project_id', 'target_user_id', 'remove_assignment']::text[]
    OR return_type IS DISTINCT FROM 'void'
    OR security_definer IS DISTINCT FROM TRUE
    OR search_path_setting IS DISTINCT FROM 'pg_catalog, public, pg_temp'
  THEN
    RAISE EXCEPTION 'revoke_project_access failed the unchanged hardened preflight. Installation was not applied.';
  END IF;

  IF (
    SELECT count(*)
    FROM pg_catalog.pg_proc AS p
    JOIN pg_catalog.pg_namespace AS n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.proname IN (
        'reassign_project_client',
        'reassign_project_client_expected',
        'clear_project_client',
        'revoke_project_access'
      )
  ) <> 4 THEN
    RAISE EXCEPTION 'An unexpected relationship RPC overload is present. Installation was not applied.';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM pg_catalog.pg_proc AS p
    JOIN pg_catalog.pg_namespace AS n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.proname = 'save_project_atomic'
  ) THEN
    RAISE EXCEPTION 'public.save_project_atomic already exists. Installation was not applied.';
  END IF;
END
$preflight$;

CREATE FUNCTION public.save_project_atomic(
  target_project_id text,
  expected_client_id uuid,
  client_intent text,
  target_client_id uuid,
  expected_employer_id uuid,
  employer_intent text,
  target_employer_id uuid,
  project_name text,
  project_lead_id integer,
  project_budget numeric,
  project_description text,
  project_status text,
  project_start_date date,
  project_deadline date,
  project_scope text
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $function$
DECLARE
  locked_id integer;
  locked_client uuid;
  locked_employer uuid;
  locked_status text;
  trimmed_name text;
  trimmed_description text;
  trimmed_scope text;
  trimmed_status text;
  employer_role text;
  employer_status text;
  profile_to_lock uuid;
  lock_ids uuid[] := ARRAY[]::uuid[];
BEGIN
  IF auth.uid() IS NULL OR auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'Sign in before saving a project.';
  END IF;

  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'An active admin is required to save a project.';
  END IF;

  IF target_project_id IS NULL
    OR pg_catalog.btrim(target_project_id) !~ '^[0-9]{1,10}$'
    OR pg_catalog.btrim(target_project_id)::numeric > 2147483647
    OR pg_catalog.btrim(target_project_id)::integer::text IS DISTINCT FROM pg_catalog.btrim(target_project_id)
  THEN
    RAISE EXCEPTION 'That project was not found.';
  END IF;

  IF client_intent IS NULL
    OR client_intent NOT IN ('unchanged', 'assign', 'replace', 'clear')
  THEN
    RAISE EXCEPTION 'The client change is incomplete.';
  END IF;

  IF employer_intent IS NULL
    OR employer_intent NOT IN ('unchanged', 'set')
  THEN
    RAISE EXCEPTION 'The employer change is incomplete.';
  END IF;

  IF client_intent = 'assign' THEN
    IF expected_client_id IS NOT NULL OR target_client_id IS NULL THEN
      RAISE EXCEPTION 'The client change is incomplete.';
    END IF;
  ELSIF client_intent = 'replace' THEN
    IF expected_client_id IS NULL
      OR target_client_id IS NULL
      OR target_client_id IS NOT DISTINCT FROM expected_client_id
    THEN
      RAISE EXCEPTION 'The client change is incomplete.';
    END IF;
  ELSIF client_intent = 'clear' THEN
    IF expected_client_id IS NULL OR target_client_id IS NOT NULL THEN
      RAISE EXCEPTION 'The client change is incomplete.';
    END IF;
  END IF;

  trimmed_name := pg_catalog.btrim(coalesce(project_name, ''));
  IF trimmed_name = '' THEN
    RAISE EXCEPTION 'Project name is required.';
  END IF;

  IF project_lead_id IS NULL OR project_lead_id <= 0 THEN
    RAISE EXCEPTION 'Project lead is required.';
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM public.leads
    WHERE leads.id = project_lead_id
  ) THEN
    RAISE EXCEPTION 'Project lead is required.';
  END IF;

  IF project_budget IS NULL OR project_budget < 0 THEN
    RAISE EXCEPTION 'Budget is required and must be a valid number that is zero or greater.';
  END IF;

  IF project_start_date IS NOT NULL
    AND project_deadline IS NOT NULL
    AND project_deadline < project_start_date
  THEN
    RAISE EXCEPTION 'Deadline cannot be earlier than the start date.';
  END IF;

  trimmed_status := pg_catalog.btrim(coalesce(project_status, ''));
  IF trimmed_status = '' THEN
    RAISE EXCEPTION 'Choose a valid project status.';
  END IF;

  trimmed_description := nullif(pg_catalog.btrim(coalesce(project_description, '')), '');
  trimmed_scope := nullif(pg_catalog.btrim(coalesce(project_scope, '')), '');

  SELECT
    projects.id,
    projects.client_user_id,
    projects.employer_user_id,
    projects.status
    INTO
      locked_id,
      locked_client,
      locked_employer,
      locked_status
  FROM public.projects
  WHERE projects.id = pg_catalog.btrim(target_project_id)::integer
  FOR UPDATE;

  IF locked_id IS NULL THEN
    RAISE EXCEPTION 'That project was not found.';
  END IF;

  IF trimmed_status NOT IN ('pending', 'in_progress', 'completed', 'on_hold')
    AND trimmed_status IS DISTINCT FROM locked_status
  THEN
    RAISE EXCEPTION 'Choose a valid project status.';
  END IF;

  IF client_intent IN ('assign', 'replace', 'clear')
    AND locked_client IS DISTINCT FROM expected_client_id
  THEN
    RAISE EXCEPTION 'The project''s client association has changed. Refresh the project and try again.';
  END IF;

  IF employer_intent = 'set'
    AND locked_employer IS DISTINCT FROM expected_employer_id
  THEN
    RAISE EXCEPTION 'The project''s employer association has changed. Refresh the project and try again.';
  END IF;

  IF client_intent IN ('assign', 'replace') THEN
    lock_ids := lock_ids || target_client_id;
    IF expected_client_id IS NOT NULL THEN
      lock_ids := lock_ids || expected_client_id;
    END IF;
  ELSIF client_intent = 'clear' THEN
    lock_ids := lock_ids || expected_client_id;
  END IF;

  IF employer_intent = 'set'
    AND target_employer_id IS NOT NULL
    AND target_employer_id IS DISTINCT FROM locked_employer
  THEN
    lock_ids := lock_ids || target_employer_id;
  END IF;

  FOR profile_to_lock IN
    SELECT DISTINCT candidate.lock_id
    FROM unnest(lock_ids) AS candidate(lock_id)
    WHERE candidate.lock_id IS NOT NULL
    ORDER BY candidate.lock_id
  LOOP
    PERFORM 1
    FROM public.profiles
    WHERE profiles.id = profile_to_lock
    FOR SHARE;
  END LOOP;

  IF employer_intent = 'set'
    AND target_employer_id IS NOT NULL
    AND target_employer_id IS DISTINCT FROM locked_employer
  THEN
    SELECT profiles.role, profiles.status
      INTO employer_role, employer_status
    FROM public.profiles
    WHERE profiles.id = target_employer_id;

    IF employer_role IS DISTINCT FROM 'employer'
      OR employer_status IS DISTINCT FROM 'active'
    THEN
      RAISE EXCEPTION 'Choose an employer account. Only active employers can be newly assigned to projects.';
    END IF;

    PERFORM 1
    FROM public.employers
    WHERE employers.user_id = target_employer_id
    FOR SHARE;

    IF NOT EXISTS (
      SELECT 1
      FROM public.employers
      WHERE employers.user_id = target_employer_id
    ) THEN
      RAISE EXCEPTION 'Choose an employer account. Only active employers can be newly assigned to projects.';
    END IF;
  END IF;

  IF client_intent IN ('assign', 'replace') THEN
    PERFORM public.reassign_project_client_expected(
      locked_id::text,
      expected_client_id,
      target_client_id
    );
  ELSIF client_intent = 'clear' THEN
    PERFORM public.clear_project_client(locked_id::text, expected_client_id);
  END IF;

  UPDATE public.projects
  SET
    name = trimmed_name,
    lead_id = project_lead_id,
    budget = project_budget,
    description = trimmed_description,
    status = trimmed_status,
    start_date = project_start_date,
    deadline = project_deadline,
    scope = trimmed_scope,
    employer_user_id = CASE
      WHEN employer_intent = 'set' THEN target_employer_id
      ELSE locked_employer
    END
  WHERE projects.id = locked_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'The project could not be saved.';
  END IF;

  RETURN locked_id;
END;
$function$;

ALTER FUNCTION public.save_project_atomic(
  text, uuid, text, uuid, uuid, text, uuid, text, integer, numeric, text, text, date, date, text
) OWNER TO postgres;

REVOKE ALL ON FUNCTION public.save_project_atomic(
  text, uuid, text, uuid, uuid, text, uuid, text, integer, numeric, text, text, date, date, text
) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.save_project_atomic(
  text, uuid, text, uuid, uuid, text, uuid, text, integer, numeric, text, text, date, date, text
) FROM anon;
REVOKE ALL ON FUNCTION public.save_project_atomic(
  text, uuid, text, uuid, uuid, text, uuid, text, integer, numeric, text, text, date, date, text
) FROM service_role;
GRANT EXECUTE ON FUNCTION public.save_project_atomic(
  text, uuid, text, uuid, uuid, text, uuid, text, integer, numeric, text, text, date, date, text
) TO authenticated;

COMMENT ON FUNCTION public.save_project_atomic(
  text, uuid, text, uuid, uuid, text, uuid, text, integer, numeric, text, text, date, date, text
) IS
  'Active-admin atomic project save. Unchanged client or employer intents keep the locked database association. Intentional client changes compare the expected client, then call reassign_project_client_expected or clear_project_client. Intentional employer changes compare the expected employer and require an active employer account for a new association. Ordinary fields are allowlisted. The function does not write client_user_id, progress, developer_user_id, assigned_to, id, or created_at, and it does not delete leftover employer grants.';

DO $postflight$
DECLARE
  function_oid regprocedure;
  function_owner text;
  argument_names text[];
  return_type text;
  function_body text;
  security_definer boolean;
  search_path_setting text;
BEGIN
  function_oid := pg_catalog.to_regprocedure(
    'public.save_project_atomic(text,uuid,text,uuid,uuid,text,uuid,text,integer,numeric,text,text,date,date,text)'
  );
  IF function_oid IS NULL THEN
    RAISE EXCEPTION 'public.save_project_atomic was not created.';
  END IF;

  SELECT
    pg_catalog.pg_get_userbyid(p.proowner),
    p.proargnames,
    pg_catalog.pg_get_function_result(p.oid),
    pg_catalog.pg_get_functiondef(p.oid),
    p.prosecdef,
    (
      SELECT pg_catalog.btrim(pg_catalog.split_part(config_item, '=', 2))
      FROM unnest(p.proconfig) AS config_item
      WHERE pg_catalog.split_part(config_item, '=', 1) = 'search_path'
      LIMIT 1
    )
    INTO function_owner, argument_names, return_type, function_body, security_definer, search_path_setting
  FROM pg_catalog.pg_proc AS p
  WHERE p.oid = function_oid;

  IF function_owner IS DISTINCT FROM 'postgres'
    OR argument_names IS DISTINCT FROM ARRAY[
      'target_project_id',
      'expected_client_id',
      'client_intent',
      'target_client_id',
      'expected_employer_id',
      'employer_intent',
      'target_employer_id',
      'project_name',
      'project_lead_id',
      'project_budget',
      'project_description',
      'project_status',
      'project_start_date',
      'project_deadline',
      'project_scope'
    ]::text[]
    OR return_type IS DISTINCT FROM 'integer'
    OR security_definer IS DISTINCT FROM TRUE
    OR search_path_setting IS DISTINCT FROM 'pg_catalog, public, pg_temp'
  THEN
    RAISE EXCEPTION 'save_project_atomic is not the reviewed signature, owner, or security definition.';
  END IF;

  IF pg_catalog.strpos(function_body, 'auth.uid()') = 0
    OR pg_catalog.strpos(function_body, 'auth.role()') = 0
    OR pg_catalog.strpos(function_body, 'public.is_admin()') = 0
    OR pg_catalog.strpos(pg_catalog.lower(function_body), 'for update') = 0
    OR pg_catalog.strpos(pg_catalog.lower(function_body), 'for share') = 0
    OR pg_catalog.strpos(function_body, 'public.reassign_project_client_expected') = 0
    OR pg_catalog.strpos(function_body, 'public.clear_project_client') = 0
    OR pg_catalog.strpos(function_body, 'locked_client IS DISTINCT FROM expected_client_id') = 0
    OR pg_catalog.strpos(function_body, 'The project''''s client association has changed. Refresh the project and try again.') = 0
    OR pg_catalog.strpos(pg_catalog.lower(function_body), 'execute') > 0
    OR pg_catalog.strpos(pg_catalog.lower(function_body), 'revoke_project_access') > 0
    OR pg_catalog.strpos(pg_catalog.lower(function_body), 'jsonb_populate_record') > 0
    OR pg_catalog.strpos(pg_catalog.lower(function_body), 'client_user_id =') > 0
    OR pg_catalog.strpos(pg_catalog.lower(function_body), 'progress =') > 0
    OR pg_catalog.strpos(pg_catalog.lower(function_body), 'developer_user_id =') > 0
    OR pg_catalog.strpos(pg_catalog.lower(function_body), 'assigned_to =') > 0
  THEN
    RAISE EXCEPTION 'save_project_atomic is missing a required authorization, lock, intent, or allowlist check.';
  END IF;

  IF (
    SELECT count(*)
    FROM pg_catalog.pg_proc AS p
    JOIN pg_catalog.pg_namespace AS n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.proname = 'save_project_atomic'
  ) <> 1 THEN
    RAISE EXCEPTION 'An unexpected save_project_atomic overload is present.';
  END IF;

  IF NOT pg_catalog.has_function_privilege('authenticated', function_oid, 'EXECUTE')
    OR pg_catalog.has_function_privilege('anon', function_oid, 'EXECUTE')
    OR pg_catalog.has_function_privilege('service_role', function_oid, 'EXECUTE')
    OR EXISTS (
      SELECT 1
      FROM pg_catalog.pg_proc AS p
      CROSS JOIN LATERAL pg_catalog.aclexplode(
        COALESCE(p.proacl, pg_catalog.acldefault('f', p.proowner))
      ) AS acl
      WHERE p.oid = function_oid
        AND acl.grantee = 0
        AND acl.privilege_type = 'EXECUTE'
    )
  THEN
    RAISE EXCEPTION 'save_project_atomic EXECUTE is not limited to authenticated.';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM save_project_function_snapshot AS before_row
    JOIN pg_catalog.pg_proc AS p
      ON p.oid = before_row.function_identity
    WHERE before_row.owner IS DISTINCT FROM pg_catalog.pg_get_userbyid(p.proowner)
      OR before_row.security_definer IS DISTINCT FROM p.prosecdef
      OR before_row.config IS DISTINCT FROM p.proconfig
      OR before_row.definition IS DISTINCT FROM pg_catalog.pg_get_functiondef(p.oid)
      OR before_row.authenticated_execute IS DISTINCT FROM pg_catalog.has_function_privilege('authenticated', p.oid, 'EXECUTE')
      OR before_row.anon_execute IS DISTINCT FROM pg_catalog.has_function_privilege('anon', p.oid, 'EXECUTE')
      OR before_row.service_role_execute IS DISTINCT FROM pg_catalog.has_function_privilege('service_role', p.oid, 'EXECUTE')
  ) THEN
    RAISE EXCEPTION 'An unchanged relationship, eligibility, lifecycle, grant, or progress function changed.';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM save_project_trigger_snapshot AS before_row
    FULL JOIN (
      SELECT
        n.nspname AS schema_name,
        c.relname AS table_name,
        t.tgname AS trigger_name,
        t.tgenabled AS enabled_status,
        pg_catalog.pg_get_triggerdef(t.oid, true) AS trigger_definition
      FROM pg_catalog.pg_trigger AS t
      JOIN pg_catalog.pg_class AS c
        ON c.oid = t.tgrelid
      JOIN pg_catalog.pg_namespace AS n
        ON n.oid = c.relnamespace
      WHERE NOT t.tgisinternal
        AND (
          (n.nspname = 'public' AND c.relname = 'projects' AND t.tgname IN (
            'projects_guard_client_eligibility',
            'projects_guard_progress',
            'projects_delete_project_grants'
          ))
          OR (n.nspname = 'public' AND c.relname = 'profiles' AND t.tgname IN (
            'profiles_guard_account_access',
            'profiles_guard_role_satellites'
          ))
          OR (n.nspname = 'public' AND c.relname = 'access_grants' AND t.tgname IN (
            'access_grants_require_project',
            'access_grants_limit_recipient'
          ))
          OR (n.nspname = 'public' AND c.relname = 'tasks' AND t.tgname IN (
            'tasks_sync_project_progress',
            'tasks_guard_developer_update'
          ))
          OR (n.nspname = 'public' AND c.relname IN ('clients', 'employees', 'employers') AND t.tgname IN (
            'clients_guard_profile_role',
            'employees_guard_profile_role',
            'employers_guard_profile_role'
          ))
          OR (n.nspname = 'auth' AND c.relname = 'users' AND t.tgname = 'on_auth_user_created')
        )
    ) AS after_row
      ON after_row.schema_name = before_row.schema_name
     AND after_row.table_name = before_row.table_name
     AND after_row.trigger_name = before_row.trigger_name
    WHERE before_row.trigger_name IS NULL
      OR after_row.trigger_name IS NULL
      OR before_row.enabled_status IS DISTINCT FROM after_row.enabled_status
      OR before_row.trigger_definition IS DISTINCT FROM after_row.trigger_definition
  ) THEN
    RAISE EXCEPTION 'An existing eligibility, progress, grant, profile, satellite, or task trigger definition changed.';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM save_project_policy_snapshot AS before_row
    FULL JOIN (
      SELECT
        policy_row.schemaname,
        policy_row.tablename,
        policy_row.policyname,
        policy_row.permissive,
        policy_row.roles,
        policy_row.cmd,
        policy_row.qual,
        policy_row.with_check
      FROM pg_catalog.pg_policies AS policy_row
      WHERE policy_row.schemaname = 'public'
        AND policy_row.tablename IN (
          'projects',
          'profiles',
          'access_grants',
          'project_assignments',
          'tasks'
        )
    ) AS after_row
      ON after_row.schemaname = before_row.schemaname
     AND after_row.tablename = before_row.tablename
     AND after_row.policyname = before_row.policyname
    WHERE before_row.policyname IS NULL
      OR after_row.policyname IS NULL
      OR before_row.permissive IS DISTINCT FROM after_row.permissive
      OR before_row.roles IS DISTINCT FROM after_row.roles
      OR before_row.cmd IS DISTINCT FROM after_row.cmd
      OR before_row.qual IS DISTINCT FROM after_row.qual
      OR before_row.with_check IS DISTINCT FROM after_row.with_check
  ) THEN
    RAISE EXCEPTION 'A project, profile, grant, assignment, or task policy definition changed.';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM save_project_privilege_snapshot AS before_row
    WHERE before_row.profiles_authenticated_select IS DISTINCT FROM pg_catalog.has_table_privilege('authenticated', 'public.profiles', 'SELECT')
      OR before_row.profiles_authenticated_update IS DISTINCT FROM pg_catalog.has_table_privilege('authenticated', 'public.profiles', 'UPDATE')
      OR before_row.projects_authenticated_insert IS DISTINCT FROM pg_catalog.has_table_privilege('authenticated', 'public.projects', 'INSERT')
      OR before_row.projects_authenticated_table_update IS DISTINCT FROM pg_catalog.has_table_privilege('authenticated', 'public.projects', 'UPDATE')
      OR before_row.projects_authenticated_client_update IS DISTINCT FROM pg_catalog.has_column_privilege('authenticated', 'public.projects', 'client_user_id', 'UPDATE')
      OR before_row.projects_authenticated_progress_update IS DISTINCT FROM pg_catalog.has_column_privilege('authenticated', 'public.projects', 'progress', 'UPDATE')
      OR before_row.projects_authenticated_employer_update IS DISTINCT FROM pg_catalog.has_column_privilege('authenticated', 'public.projects', 'employer_user_id', 'UPDATE')
      OR before_row.projects_authenticated_name_update IS DISTINCT FROM pg_catalog.has_column_privilege('authenticated', 'public.projects', 'name', 'UPDATE')
      OR before_row.projects_service_role_client_update IS DISTINCT FROM pg_catalog.has_column_privilege('service_role', 'public.projects', 'client_user_id', 'UPDATE')
      OR before_row.projects_service_role_progress_update IS DISTINCT FROM pg_catalog.has_column_privilege('service_role', 'public.projects', 'progress', 'UPDATE')
  ) THEN
    RAISE EXCEPTION 'A preserved profile or project privilege changed.';
  END IF;

  IF pg_catalog.has_table_privilege('authenticated', 'public.projects', 'UPDATE')
    OR pg_catalog.has_column_privilege('authenticated', 'public.projects', 'client_user_id', 'UPDATE')
    OR pg_catalog.has_column_privilege('authenticated', 'public.projects', 'progress', 'UPDATE')
  THEN
    RAISE EXCEPTION 'authenticated gained a prohibited project UPDATE privilege.';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM save_project_constraint_snapshot AS before_row
    FULL JOIN (
      SELECT
        con.conname,
        con.conrelid,
        con.contype,
        con.confrelid,
        con.confdeltype,
        con.confupdtype,
        con.convalidated,
        pg_catalog.pg_get_constraintdef(con.oid, true) AS definition
      FROM pg_catalog.pg_constraint AS con
      WHERE con.conrelid IN (
          pg_catalog.to_regclass('public.projects'),
          pg_catalog.to_regclass('public.access_grants'),
          pg_catalog.to_regclass('public.project_assignments'),
          pg_catalog.to_regclass('public.tasks')
        )
        AND con.conname IN (
          'projects_pkey',
          'projects_client_user_id_fkey',
          'projects_employer_user_id_fkey',
          'projects_developer_user_id_fkey',
          'projects_progress_range',
          'access_grants_profile_user_id_fkey'
        )
    ) AS after_row
      ON after_row.conname = before_row.conname
     AND after_row.conrelid = before_row.conrelid
    WHERE before_row.conname IS NULL
      OR after_row.conname IS NULL
      OR before_row.definition IS DISTINCT FROM after_row.definition
      OR before_row.convalidated IS DISTINCT FROM after_row.convalidated
  ) THEN
    RAISE EXCEPTION 'A preserved project or grant constraint changed.';
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_constraint AS con
    WHERE con.conname = 'access_grants_profile_user_id_fkey'
      AND con.conrelid = pg_catalog.to_regclass('public.access_grants')
      AND con.convalidated
      AND con.confdeltype = 'c'
  ) THEN
    RAISE EXCEPTION 'The validated profile-grant foreign key is missing after installation.';
  END IF;
END
$postflight$;

COMMIT;
