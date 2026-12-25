-- Project client write security hardening.
-- Disposable database only: freelance_crm_concurrency_test.
-- Run this by hand as postgres after the existing local relationship,
-- eligibility, and access-grant scripts.
-- It is not one of the 37 editor scripts and not one of the 12 migrations.
--
-- This file converts the four relationship RPCs to SECURITY DEFINER and
-- replaces table-level UPDATE on public.projects with a column allowlist that
-- excludes client_user_id and progress.
-- reassign_project_client() and clear_project_client() lock involved profiles
-- FOR SHARE after the project lock. Re-running this file keeps that locking.
-- It does not change RLS policies, can_read_record, the eligibility trigger, or
-- profile-deletion foreign-key behavior.
-- Profile deletion cleanup is a separate unresolved phase and is not installed
-- by this file.
-- It does not create save_project.
-- Do not run it against the working postgres database or a hosted project.

BEGIN;

DO $guard$
BEGIN
  IF current_database() IS DISTINCT FROM 'freelance_crm_concurrency_test'
    OR current_user IS DISTINCT FROM 'postgres'
  THEN
    RAISE EXCEPTION
      'Hardening refused: expected database freelance_crm_concurrency_test as postgres. current_database=%, current_user=%',
      current_database(),
      current_user;
  END IF;
END
$guard$;

CREATE TEMP TABLE hardening_rls_snapshot ON COMMIT DROP AS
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
  AND policy_row.tablename = 'projects';

CREATE TEMP TABLE hardening_trigger_snapshot ON COMMIT DROP AS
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
    OR (n.nspname = 'public' AND c.relname = 'tasks' AND t.tgname = 'tasks_sync_project_progress')
  );

DO $preflight$
DECLARE
  projects_oid oid;
  table_owner text;
  rls_enabled boolean;
  rls_forced boolean;
  function_oid regprocedure;
  function_owner text;
  argument_names text[];
  return_type text;
  function_body text;
  security_definer boolean;
  search_path_setting text;
  trigger_enabled "char";
  trigger_def text;
  delete_action "char";
  column_name text;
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
  IF pg_catalog.to_regnamespace('public') IS NULL
    OR pg_catalog.to_regnamespace('auth') IS NULL
    OR pg_catalog.to_regnamespace('pg_catalog') IS NULL
  THEN
    RAISE EXCEPTION 'A required schema is missing. Hardening was not applied.';
  END IF;

  IF pg_catalog.to_regclass('public.projects') IS NULL
    OR pg_catalog.to_regclass('public.profiles') IS NULL
    OR pg_catalog.to_regclass('public.access_grants') IS NULL
    OR pg_catalog.to_regclass('public.project_assignments') IS NULL
    OR pg_catalog.to_regclass('public.tasks') IS NULL
    OR pg_catalog.to_regclass('auth.users') IS NULL
  THEN
    RAISE EXCEPTION 'A required relationship table is missing. Hardening was not applied.';
  END IF;

  IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'anon')
    OR NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'authenticated')
    OR NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'service_role')
    OR NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'postgres')
  THEN
    RAISE EXCEPTION 'A required database role is missing. Hardening was not applied.';
  END IF;

  projects_oid := pg_catalog.to_regclass('public.projects');

  SELECT
    pg_catalog.pg_get_userbyid(c.relowner),
    c.relrowsecurity,
    c.relforcerowsecurity
  INTO table_owner, rls_enabled, rls_forced
  FROM pg_catalog.pg_class AS c
  WHERE c.oid = projects_oid;

  IF table_owner IS DISTINCT FROM 'postgres' THEN
    RAISE EXCEPTION 'public.projects is not owned by postgres. Hardening was not applied.';
  END IF;

  IF rls_enabled IS NOT TRUE THEN
    RAISE EXCEPTION 'Row Level Security is not enabled on public.projects. Hardening was not applied.';
  END IF;

  IF rls_forced IS NULL THEN
    RAISE EXCEPTION 'FORCE ROW LEVEL SECURITY could not be read for public.projects. Hardening was not applied.';
  END IF;

  IF NOT pg_catalog.has_table_privilege('postgres', 'public.projects', 'UPDATE')
    OR NOT pg_catalog.has_table_privilege('postgres', 'public.projects', 'TRIGGER')
    OR NOT pg_catalog.has_table_privilege('postgres', 'public.access_grants', 'DELETE')
    OR NOT pg_catalog.has_table_privilege('postgres', 'public.access_grants', 'INSERT')
  THEN
    RAISE EXCEPTION 'postgres lacks a table privilege required by the definer functions. Hardening was not applied.';
  END IF;

  FOREACH column_name IN ARRAY required_columns
  LOOP
    IF NOT EXISTS (
      SELECT 1
      FROM pg_catalog.pg_attribute AS a
      WHERE a.attrelid = projects_oid
        AND a.attname = column_name
        AND a.attnum > 0
        AND NOT a.attisdropped
    ) THEN
      RAISE EXCEPTION 'public.projects.% is missing. Hardening was not applied.', column_name;
    END IF;
  END LOOP;

  IF pg_catalog.to_regprocedure('public.is_admin()') IS NULL
    OR pg_catalog.to_regprocedure('auth.uid()') IS NULL
    OR pg_catalog.to_regprocedure('auth.role()') IS NULL
    OR pg_catalog.to_regprocedure('public.projects_guard_client_eligibility()') IS NULL
    OR pg_catalog.to_regprocedure('public.projects_guard_progress()') IS NULL
    OR pg_catalog.to_regprocedure('public.apply_project_progress(integer)') IS NULL
    OR pg_catalog.to_regprocedure('public.tasks_sync_project_progress()') IS NULL
  THEN
    RAISE EXCEPTION 'A required helper or trigger function is missing. Hardening was not applied.';
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_proc AS p
    WHERE p.oid = pg_catalog.to_regprocedure('public.apply_project_progress(integer)')
      AND p.prosecdef
  ) OR NOT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_proc AS p
    WHERE p.oid = pg_catalog.to_regprocedure('public.tasks_sync_project_progress()')
      AND p.prosecdef
  ) THEN
    RAISE EXCEPTION 'Task-progress functions are not SECURITY DEFINER. Hardening was not applied.';
  END IF;

  IF (SELECT count(*) FROM hardening_rls_snapshot) < 2
    OR NOT EXISTS (
      SELECT 1 FROM hardening_rls_snapshot WHERE policyname = 'crm_admin_write'
    )
    OR NOT EXISTS (
      SELECT 1 FROM hardening_rls_snapshot WHERE policyname = 'crm_member_select'
    )
  THEN
    RAISE EXCEPTION 'The project RLS snapshot is incomplete. Hardening was not applied.';
  END IF;

  IF (SELECT count(*) FROM hardening_trigger_snapshot) < 8 THEN
    RAISE EXCEPTION 'An unrelated trigger required for the unchanged-definition check is missing. Hardening was not applied.';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_policies
    WHERE schemaname = 'public' AND tablename = 'projects' AND policyname = 'crm_admin_write'
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_policies
    WHERE schemaname = 'public' AND tablename = 'projects' AND policyname = 'crm_member_select'
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_policies
    WHERE schemaname = 'public' AND tablename = 'access_grants' AND policyname = 'grants_admin_write'
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_policies
    WHERE schemaname = 'public' AND tablename = 'project_assignments' AND policyname = 'project_assignments_admin_delete'
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_policies
    WHERE schemaname = 'public' AND tablename = 'profiles' AND policyname = 'profiles_select'
  ) THEN
    RAISE EXCEPTION 'A required row policy is missing. Hardening was not applied.';
  END IF;

  function_oid := pg_catalog.to_regprocedure('public.reassign_project_client(text,uuid)');
  IF function_oid IS NULL THEN
    RAISE EXCEPTION 'public.reassign_project_client(text, uuid) is missing. Hardening was not applied.';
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
    OR pg_catalog.strpos(function_body, 'auth.uid()') = 0
    OR pg_catalog.strpos(function_body, 'public.is_admin()') = 0
    OR pg_catalog.strpos(pg_catalog.lower(function_body), 'for update') = 0
    OR NOT (
      (security_definer IS FALSE AND search_path_setting IS NOT DISTINCT FROM 'public')
      OR (security_definer IS TRUE AND search_path_setting IS NOT DISTINCT FROM 'pg_catalog, public, pg_temp')
    )
  THEN
    RAISE EXCEPTION 'reassign_project_client failed the signature or authorization preflight. Hardening was not applied.';
  END IF;

  function_oid := pg_catalog.to_regprocedure('public.reassign_project_client_expected(text,uuid,uuid)');
  IF function_oid IS NULL THEN
    RAISE EXCEPTION 'public.reassign_project_client_expected(text, uuid, uuid) is missing. Hardening was not applied.';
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
    OR pg_catalog.strpos(function_body, 'auth.uid()') = 0
    OR pg_catalog.strpos(function_body, 'public.is_admin()') = 0
    OR pg_catalog.strpos(pg_catalog.lower(function_body), 'for update') = 0
    OR pg_catalog.strpos(function_body, 'public.reassign_project_client') = 0
    OR NOT (
      (security_definer IS FALSE AND search_path_setting IS NOT DISTINCT FROM 'public')
      OR (security_definer IS TRUE AND search_path_setting IS NOT DISTINCT FROM 'pg_catalog, public, pg_temp')
    )
  THEN
    RAISE EXCEPTION 'reassign_project_client_expected failed the signature or authorization preflight. Hardening was not applied.';
  END IF;

  function_oid := pg_catalog.to_regprocedure('public.clear_project_client(text,uuid)');
  IF function_oid IS NULL THEN
    RAISE EXCEPTION 'public.clear_project_client(text, uuid) is missing. Hardening was not applied.';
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
    OR pg_catalog.strpos(function_body, 'auth.uid()') = 0
    OR pg_catalog.strpos(function_body, 'public.is_admin()') = 0
    OR pg_catalog.strpos(pg_catalog.lower(function_body), 'for update') = 0
    OR NOT (
      (security_definer IS FALSE AND search_path_setting IS NOT DISTINCT FROM 'public')
      OR (security_definer IS TRUE AND search_path_setting IS NOT DISTINCT FROM 'pg_catalog, public, pg_temp')
    )
  THEN
    RAISE EXCEPTION 'clear_project_client failed the signature or authorization preflight. Hardening was not applied.';
  END IF;

  function_oid := pg_catalog.to_regprocedure('public.revoke_project_access(text,uuid,boolean)');
  IF function_oid IS NULL THEN
    RAISE EXCEPTION 'public.revoke_project_access(text, uuid, boolean) is missing. Hardening was not applied.';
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
    OR pg_catalog.strpos(function_body, 'auth.uid()') = 0
    OR pg_catalog.strpos(pg_catalog.lower(function_body), 'for update') = 0
    OR (
      pg_catalog.strpos(function_body, 'public.is_admin()') = 0
      AND pg_catalog.strpos(function_body, 'profiles.role = ''admin''') = 0
    )
    OR NOT (
      (security_definer IS FALSE AND search_path_setting IS NOT DISTINCT FROM 'public')
      OR (security_definer IS TRUE AND search_path_setting IS NOT DISTINCT FROM 'pg_catalog, public, pg_temp')
    )
  THEN
    RAISE EXCEPTION 'revoke_project_access failed the signature or authorization preflight. Hardening was not applied.';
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
    RAISE EXCEPTION 'An unexpected relationship RPC overload is present. Hardening was not applied.';
  END IF;

  SELECT t.tgenabled, pg_catalog.pg_get_triggerdef(t.oid, true)
    INTO trigger_enabled, trigger_def
  FROM pg_catalog.pg_trigger AS t
  WHERE t.tgrelid = projects_oid
    AND t.tgname = 'projects_guard_client_eligibility'
    AND NOT t.tgisinternal;
  IF trigger_enabled IS NULL OR trigger_enabled = 'D' OR trigger_def IS NULL THEN
    RAISE EXCEPTION 'projects_guard_client_eligibility is missing or disabled. Hardening was not applied.';
  END IF;
  IF pg_catalog.strpos(pg_catalog.lower(trigger_def), 'before insert or update of client_user_id') = 0
    AND pg_catalog.strpos(pg_catalog.lower(trigger_def), 'before insert or update of client_user_id on') = 0
  THEN
    IF pg_catalog.strpos(pg_catalog.lower(trigger_def), 'client_user_id') = 0
      OR pg_catalog.strpos(pg_catalog.lower(trigger_def), 'projects_guard_client_eligibility') = 0
    THEN
      RAISE EXCEPTION 'projects_guard_client_eligibility trigger definition is not the expected client eligibility trigger. Hardening was not applied.';
    END IF;
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_trigger AS t
    WHERE t.tgrelid = projects_oid
      AND t.tgname = 'projects_guard_progress'
      AND NOT t.tgisinternal
      AND t.tgenabled <> 'D'
  ) THEN
    RAISE EXCEPTION 'projects_guard_progress is missing or disabled. Hardening was not applied.';
  END IF;

  SELECT c.confdeltype
    INTO delete_action
  FROM pg_catalog.pg_constraint AS c
  WHERE c.conname = 'projects_client_user_id_fkey'
    AND c.conrelid = projects_oid;
  IF delete_action IS DISTINCT FROM 'n' THEN
    RAISE EXCEPTION 'projects_client_user_id_fkey is not ON DELETE SET NULL. Hardening was not applied.';
  END IF;

  SELECT c.confdeltype
    INTO delete_action
  FROM pg_catalog.pg_constraint AS c
  WHERE c.conname = 'projects_developer_user_id_fkey'
    AND c.conrelid = projects_oid;
  IF delete_action IS DISTINCT FROM 'n' THEN
    RAISE EXCEPTION 'projects_developer_user_id_fkey is not ON DELETE SET NULL. Hardening was not applied.';
  END IF;

  SELECT c.confdeltype
    INTO delete_action
  FROM pg_catalog.pg_constraint AS c
  WHERE c.conname = 'projects_employer_user_id_fkey'
    AND c.conrelid = projects_oid;
  IF delete_action IS DISTINCT FROM 'n' THEN
    RAISE EXCEPTION 'projects_employer_user_id_fkey is not ON DELETE SET NULL. Hardening was not applied.';
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_constraint AS c
    WHERE c.conrelid = pg_catalog.to_regclass('public.project_assignments')
      AND c.contype = 'f'
      AND c.confrelid = pg_catalog.to_regclass('public.profiles')
      AND c.confdeltype = 'c'
  ) THEN
    RAISE EXCEPTION 'project_assignments is missing the profiles ON DELETE CASCADE foreign key. Hardening was not applied.';
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_constraint AS c
    WHERE c.conrelid = pg_catalog.to_regclass('public.tasks')
      AND c.contype = 'f'
      AND c.confrelid = pg_catalog.to_regclass('public.profiles')
      AND c.confdeltype = 'n'
  ) THEN
    RAISE EXCEPTION 'tasks is missing the profiles ON DELETE SET NULL foreign key. Hardening was not applied.';
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_constraint AS c
    WHERE c.conrelid = pg_catalog.to_regclass('public.access_grants')
      AND c.contype = 'f'
      AND c.confrelid = pg_catalog.to_regclass('auth.users')
      AND c.confdeltype = 'c'
  ) THEN
    RAISE EXCEPTION 'access_grants is missing the auth.users ON DELETE CASCADE foreign key. Hardening was not applied.';
  END IF;

  IF pg_catalog.has_schema_privilege('anon', 'public', 'CREATE')
    OR pg_catalog.has_schema_privilege('authenticated', 'public', 'CREATE')
    OR pg_catalog.has_schema_privilege('service_role', 'public', 'CREATE')
  THEN
    RAISE EXCEPTION 'An untrusted role can CREATE in schema public. Hardening was not applied.';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM pg_catalog.pg_namespace AS n
    CROSS JOIN LATERAL pg_catalog.aclexplode(
      COALESCE(n.nspacl, pg_catalog.acldefault('n', n.nspowner))
    ) AS acl
    WHERE n.nspname = 'public'
      AND acl.grantee = 0
      AND acl.privilege_type = 'CREATE'
  ) THEN
    RAISE EXCEPTION 'PUBLIC can CREATE in schema public. Hardening was not applied.';
  END IF;
END
$preflight$;

CREATE OR REPLACE FUNCTION public.reassign_project_client(
  target_project_id text,
  target_client_id uuid
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $function$
DECLARE
  locked_id integer;
  previous_client uuid;
  previous_developer uuid;
  previous_role text;
  client_role text;
  client_status text;
  canonical_id text;
  grant_exists boolean;
BEGIN
  IF auth.uid() IS NULL OR auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'Sign in before reassigning a project client.';
  END IF;

  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'An active admin is required to reassign a project client.';
  END IF;

  IF target_client_id IS NULL
    OR target_project_id IS NULL
    OR pg_catalog.btrim(target_project_id) !~ '^[0-9]{1,10}$'
    OR pg_catalog.btrim(target_project_id)::numeric > 2147483647
    OR pg_catalog.btrim(target_project_id)::integer::text IS DISTINCT FROM pg_catalog.btrim(target_project_id)
  THEN
    RAISE EXCEPTION 'That project was not found.';
  END IF;

  SELECT projects.id, projects.client_user_id, projects.developer_user_id
    INTO locked_id, previous_client, previous_developer
  FROM public.projects
  WHERE projects.id = pg_catalog.btrim(target_project_id)::integer
  FOR UPDATE;

  IF locked_id IS NULL THEN
    RAISE EXCEPTION 'That project was not found.';
  END IF;

  canonical_id := locked_id::text;

  IF previous_client IS NOT NULL
    AND previous_client IS DISTINCT FROM target_client_id
    AND previous_client < target_client_id
  THEN
    PERFORM 1
    FROM public.profiles
    WHERE profiles.id = previous_client
    FOR SHARE;

    PERFORM 1
    FROM public.profiles
    WHERE profiles.id = target_client_id
    FOR SHARE;
  ELSIF previous_client IS NOT NULL
    AND previous_client IS DISTINCT FROM target_client_id
  THEN
    PERFORM 1
    FROM public.profiles
    WHERE profiles.id = target_client_id
    FOR SHARE;

    PERFORM 1
    FROM public.profiles
    WHERE profiles.id = previous_client
    FOR SHARE;
  ELSE
    PERFORM 1
    FROM public.profiles
    WHERE profiles.id = target_client_id
    FOR SHARE;
  END IF;

  SELECT profiles.role, profiles.status
    INTO client_role, client_status
  FROM public.profiles
  WHERE profiles.id = target_client_id;

  IF previous_client IS NOT DISTINCT FROM target_client_id THEN
    IF client_role IS DISTINCT FROM 'client'
      OR client_status IS NULL
      OR client_status NOT IN (
        'pending_verification',
        'pending_approval',
        'active',
        'rejected',
        'inactive'
      )
    THEN
      RAISE EXCEPTION 'Choose a client account.';
    END IF;
  ELSE
    IF client_role IS DISTINCT FROM 'client' THEN
      RAISE EXCEPTION 'Choose a client account.';
    END IF;

    IF client_status IS DISTINCT FROM 'active' THEN
      RAISE EXCEPTION 'Choose a client account. Only active clients can be newly assigned to projects.';
    END IF;
  END IF;

  IF previous_client IS NOT NULL AND previous_client IS DISTINCT FROM target_client_id THEN
    DELETE FROM public.access_grants
    WHERE access_grants.user_id = previous_client
      AND access_grants.resource = 'projects'
      AND pg_catalog.btrim(access_grants.record_id) = canonical_id;

    SELECT profiles.role
      INTO previous_role
    FROM public.profiles
    WHERE profiles.id = previous_client;

    IF previous_role = 'client' THEN
      DELETE FROM public.project_assignments
      WHERE project_assignments.user_id = previous_client
        AND project_assignments.project_id = locked_id;
    END IF;
  END IF;

  SELECT EXISTS (
    SELECT 1
    FROM public.access_grants
    WHERE access_grants.user_id = target_client_id
      AND access_grants.resource = 'projects'
      AND pg_catalog.btrim(access_grants.record_id) = canonical_id
  )
    INTO grant_exists;

  IF previous_client IS NOT DISTINCT FROM target_client_id THEN
    IF NOT grant_exists
      AND client_role = 'client'
      AND client_status = 'active'
    THEN
      INSERT INTO public.access_grants (user_id, resource, record_id)
      VALUES (target_client_id, 'projects', canonical_id);
    END IF;
  ELSIF NOT grant_exists THEN
    INSERT INTO public.access_grants (user_id, resource, record_id)
    VALUES (target_client_id, 'projects', canonical_id);
  END IF;

  UPDATE public.projects
  SET
    client_user_id = target_client_id,
    developer_user_id = CASE
      WHEN previous_client IS NOT NULL
        AND previous_client IS DISTINCT FROM target_client_id
        AND previous_developer IS NOT DISTINCT FROM previous_client
      THEN NULL
      ELSE previous_developer
    END
  WHERE projects.id = locked_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'The project client could not be saved.';
  END IF;
END;
$function$;

ALTER FUNCTION public.reassign_project_client(text, uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.reassign_project_client(text, uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.reassign_project_client(text, uuid) FROM anon;
REVOKE ALL ON FUNCTION public.reassign_project_client(text, uuid) FROM service_role;
GRANT EXECUTE ON FUNCTION public.reassign_project_client(text, uuid) TO authenticated;

COMMENT ON FUNCTION public.reassign_project_client(text, uuid) IS
  'Moves one project client in a single transaction. Locks the project, then the involved profiles FOR SHARE in ascending UUID order. Deletes the previous client project grant, deletes that user''s assignment only when the locked role is client, and clears developer_user_id only when it is the previous client. A same-client request keeps a historical association and restores a missing grant only for an active client.';

CREATE OR REPLACE FUNCTION public.reassign_project_client_expected(
  target_project_id text,
  expected_client_id uuid,
  target_client_id uuid
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $function$
DECLARE
  locked_id integer;
  locked_client uuid;
BEGIN
  IF auth.uid() IS NULL OR auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'Sign in before reassigning a project client.';
  END IF;

  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'An active admin is required to reassign a project client.';
  END IF;

  IF target_client_id IS NULL THEN
    RAISE EXCEPTION 'A client is required to reassign a project. Use clear_project_client to remove the association.';
  END IF;

  IF target_project_id IS NULL
    OR pg_catalog.btrim(target_project_id) !~ '^[0-9]{1,10}$'
    OR pg_catalog.btrim(target_project_id)::numeric > 2147483647
    OR pg_catalog.btrim(target_project_id)::integer::text IS DISTINCT FROM pg_catalog.btrim(target_project_id)
  THEN
    RAISE EXCEPTION 'That project was not found.';
  END IF;

  SELECT projects.id, projects.client_user_id
    INTO locked_id, locked_client
  FROM public.projects
  WHERE projects.id = pg_catalog.btrim(target_project_id)::integer
  FOR UPDATE;

  IF locked_id IS NULL THEN
    RAISE EXCEPTION 'That project was not found.';
  END IF;

  IF locked_client IS DISTINCT FROM expected_client_id THEN
    RAISE EXCEPTION 'The project''s client association has changed. Refresh the project and try again.';
  END IF;

  PERFORM public.reassign_project_client(locked_id::text, target_client_id);
END;
$function$;

ALTER FUNCTION public.reassign_project_client_expected(text, uuid, uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.reassign_project_client_expected(text, uuid, uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.reassign_project_client_expected(text, uuid, uuid) FROM anon;
REVOKE ALL ON FUNCTION public.reassign_project_client_expected(text, uuid, uuid) FROM service_role;
GRANT EXECUTE ON FUNCTION public.reassign_project_client_expected(text, uuid, uuid) TO authenticated;

COMMENT ON FUNCTION public.reassign_project_client_expected(text, uuid, uuid) IS
  'Reassigns one project client when the locked client matches the expected id. A mismatch raises before any change. A match calls reassign_project_client in the same transaction.';

CREATE OR REPLACE FUNCTION public.clear_project_client(
  target_project_id text,
  expected_client_id uuid
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $function$
DECLARE
  locked_id integer;
  previous_client uuid;
  previous_developer uuid;
  previous_role text;
  canonical_id text;
BEGIN
  IF auth.uid() IS NULL OR auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'Sign in before clearing a project client.';
  END IF;

  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'An active admin is required to clear a project client.';
  END IF;

  IF target_project_id IS NULL
    OR pg_catalog.btrim(target_project_id) !~ '^[0-9]{1,10}$'
    OR pg_catalog.btrim(target_project_id)::numeric > 2147483647
    OR pg_catalog.btrim(target_project_id)::integer::text IS DISTINCT FROM pg_catalog.btrim(target_project_id)
  THEN
    RAISE EXCEPTION 'That project was not found.';
  END IF;

  SELECT projects.id, projects.client_user_id, projects.developer_user_id
    INTO locked_id, previous_client, previous_developer
  FROM public.projects
  WHERE projects.id = pg_catalog.btrim(target_project_id)::integer
  FOR UPDATE;

  IF locked_id IS NULL THEN
    RAISE EXCEPTION 'That project was not found.';
  END IF;

  IF previous_client IS NULL THEN
    RETURN;
  END IF;

  IF expected_client_id IS DISTINCT FROM previous_client THEN
    RAISE EXCEPTION 'The project''s client association has changed. Refresh the project and try again.';
  END IF;

  canonical_id := locked_id::text;

  PERFORM 1
  FROM public.profiles
  WHERE profiles.id = previous_client
  FOR SHARE;

  DELETE FROM public.access_grants
  WHERE access_grants.user_id = previous_client
    AND access_grants.resource = 'projects'
    AND pg_catalog.btrim(access_grants.record_id) = canonical_id;

  SELECT profiles.role
    INTO previous_role
  FROM public.profiles
  WHERE profiles.id = previous_client;

  IF previous_role = 'client' THEN
    DELETE FROM public.project_assignments
    WHERE project_assignments.user_id = previous_client
      AND project_assignments.project_id = locked_id;
  END IF;

  UPDATE public.projects
  SET
    client_user_id = NULL,
    developer_user_id = CASE
      WHEN previous_developer IS NOT DISTINCT FROM previous_client THEN NULL
      ELSE previous_developer
    END
  WHERE projects.id = locked_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'The project client could not be cleared.';
  END IF;
END;
$function$;

ALTER FUNCTION public.clear_project_client(text, uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.clear_project_client(text, uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.clear_project_client(text, uuid) FROM anon;
REVOKE ALL ON FUNCTION public.clear_project_client(text, uuid) FROM service_role;
GRANT EXECUTE ON FUNCTION public.clear_project_client(text, uuid) TO authenticated;

COMMENT ON FUNCTION public.clear_project_client(text, uuid) IS
  'Clears one project client in a single transaction when the locked client matches the expected id. Locks the previous profile FOR SHARE, deletes that user''s project grant, deletes the assignment only when the locked role is client, and clears developer_user_id only when it is that client.';

CREATE OR REPLACE FUNCTION public.revoke_project_access(
  target_project_id text,
  target_user_id uuid,
  remove_assignment boolean
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $function$
DECLARE
  canonical_id text;
BEGIN
  IF auth.uid() IS NULL OR auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'Sign in before revoking project access.';
  END IF;

  IF target_user_id IS NULL OR target_project_id IS NULL OR pg_catalog.btrim(target_project_id) = '' THEN
    RAISE EXCEPTION 'A project and a user are required to revoke project access.';
  END IF;

  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'An active admin is required to revoke project access.';
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM public.profiles
    WHERE profiles.id = auth.uid()
      AND profiles.role = 'admin'
      AND profiles.status = 'active'
  ) THEN
    RAISE EXCEPTION 'An active admin is required to revoke project access.';
  END IF;

  SELECT projects.id::text
    INTO canonical_id
  FROM public.projects
  WHERE projects.id::text = pg_catalog.btrim(target_project_id)
  FOR UPDATE;

  IF canonical_id IS NULL THEN
    RAISE EXCEPTION 'That project was not found.';
  END IF;

  DELETE FROM public.access_grants
  WHERE access_grants.user_id = target_user_id
    AND access_grants.resource = 'projects'
    AND pg_catalog.btrim(access_grants.record_id) = canonical_id;

  UPDATE public.projects
  SET
    client_user_id = CASE
      WHEN projects.client_user_id = target_user_id THEN NULL
      ELSE projects.client_user_id
    END,
    developer_user_id = CASE
      WHEN projects.developer_user_id = target_user_id THEN NULL
      ELSE projects.developer_user_id
    END
  WHERE projects.id::text = canonical_id
    AND (
      projects.client_user_id = target_user_id
      OR projects.developer_user_id = target_user_id
    );

  IF COALESCE(remove_assignment, false) THEN
    DELETE FROM public.project_assignments
    WHERE project_assignments.user_id = target_user_id
      AND project_assignments.project_id::text = canonical_id;

    UPDATE public.tasks
    SET assignee_user_id = NULL
    WHERE tasks.assignee_user_id = target_user_id
      AND tasks.project_id::text = canonical_id;
  END IF;
END;
$function$;

ALTER FUNCTION public.revoke_project_access(text, uuid, boolean) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.revoke_project_access(text, uuid, boolean) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.revoke_project_access(text, uuid, boolean) FROM anon;
REVOKE ALL ON FUNCTION public.revoke_project_access(text, uuid, boolean) FROM service_role;
GRANT EXECUTE ON FUNCTION public.revoke_project_access(text, uuid, boolean) TO authenticated;

COMMENT ON FUNCTION public.revoke_project_access(text, uuid, boolean) IS
  'Active admin revocation of one user on one project. When remove_assignment is true, that user''s assignment is removed and only that user''s tasks on that project are unassigned.';

REVOKE UPDATE ON TABLE public.projects FROM PUBLIC;
REVOKE UPDATE ON TABLE public.projects FROM anon;
REVOKE UPDATE ON TABLE public.projects FROM authenticated;
REVOKE UPDATE ON TABLE public.projects FROM service_role;

DO $revoke_column_update$
DECLARE
  column_name text;
BEGIN
  FOR column_name IN
    SELECT a.attname
    FROM pg_catalog.pg_attribute AS a
    WHERE a.attrelid = pg_catalog.to_regclass('public.projects')
      AND a.attnum > 0
      AND NOT a.attisdropped
    ORDER BY a.attnum
  LOOP
    EXECUTE pg_catalog.format(
      'REVOKE UPDATE (%I) ON TABLE public.projects FROM PUBLIC, anon, authenticated, service_role',
      column_name
    );
  END LOOP;
END
$revoke_column_update$;

GRANT UPDATE (
  lead_id,
  name,
  description,
  budget,
  status,
  start_date,
  deadline,
  assigned_to,
  updated_at,
  employer_user_id,
  developer_user_id,
  scope
) ON TABLE public.projects TO authenticated;

DO $postflight$
DECLARE
  function_oid regprocedure;
  search_path_setting text;
  function_body text;
  approved_columns text[] := ARRAY[
    'lead_id',
    'name',
    'description',
    'budget',
    'status',
    'start_date',
    'deadline',
    'assigned_to',
    'updated_at',
    'employer_user_id',
    'developer_user_id',
    'scope'
  ];
  denied_columns text[] := ARRAY[
    'client_user_id',
    'progress',
    'id',
    'created_at'
  ];
  column_name text;
  role_name text;
BEGIN
  IF pg_catalog.has_table_privilege('authenticated', 'public.projects', 'UPDATE') THEN
    RAISE EXCEPTION 'authenticated still has table-level UPDATE on public.projects.';
  END IF;

  FOREACH column_name IN ARRAY denied_columns
  LOOP
    IF pg_catalog.has_column_privilege('authenticated', 'public.projects', column_name, 'UPDATE') THEN
      RAISE EXCEPTION 'authenticated can still UPDATE public.projects.%.', column_name;
    END IF;
  END LOOP;

  FOREACH column_name IN ARRAY approved_columns
  LOOP
    IF NOT pg_catalog.has_column_privilege('authenticated', 'public.projects', column_name, 'UPDATE') THEN
      RAISE EXCEPTION 'authenticated cannot UPDATE public.projects.%.', column_name;
    END IF;
  END LOOP;

  IF NOT pg_catalog.has_table_privilege('authenticated', 'public.projects', 'INSERT')
    OR NOT pg_catalog.has_table_privilege('authenticated', 'public.projects', 'DELETE')
    OR NOT pg_catalog.has_column_privilege('authenticated', 'public.projects', 'name', 'SELECT')
    OR NOT pg_catalog.has_column_privilege('authenticated', 'public.projects', 'client_user_id', 'SELECT')
  THEN
    RAISE EXCEPTION 'authenticated lost an existing INSERT, DELETE, or SELECT privilege on public.projects.';
  END IF;

  IF pg_catalog.has_table_privilege('anon', 'public.projects', 'UPDATE')
    OR pg_catalog.has_any_column_privilege('anon', 'public.projects', 'UPDATE')
  THEN
    RAISE EXCEPTION 'anon can UPDATE public.projects.';
  END IF;

  IF pg_catalog.has_table_privilege('service_role', 'public.projects', 'UPDATE')
    OR pg_catalog.has_any_column_privilege('service_role', 'public.projects', 'UPDATE')
  THEN
    RAISE EXCEPTION 'service_role can UPDATE public.projects.';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM pg_catalog.pg_class AS c
    CROSS JOIN LATERAL pg_catalog.aclexplode(
      COALESCE(c.relacl, pg_catalog.acldefault('r', c.relowner))
    ) AS acl
    WHERE c.oid = pg_catalog.to_regclass('public.projects')
      AND acl.grantee = 0
      AND acl.privilege_type = 'UPDATE'
  ) OR EXISTS (
    SELECT 1
    FROM pg_catalog.pg_attribute AS a
    CROSS JOIN LATERAL pg_catalog.aclexplode(a.attacl) AS acl
    WHERE a.attrelid = pg_catalog.to_regclass('public.projects')
      AND a.attacl IS NOT NULL
      AND acl.grantee = 0
      AND acl.privilege_type = 'UPDATE'
  ) THEN
    RAISE EXCEPTION 'PUBLIC still has an UPDATE privilege on public.projects.';
  END IF;

  FOREACH role_name IN ARRAY ARRAY['anon', 'authenticated', 'service_role']
  LOOP
    IF EXISTS (
      SELECT 1
      FROM pg_catalog.pg_roles AS granted_role
      WHERE granted_role.rolname IS DISTINCT FROM role_name
        AND pg_catalog.pg_has_role(role_name, granted_role.oid, 'USAGE')
        AND (
          pg_catalog.has_table_privilege(granted_role.oid, 'public.projects', 'UPDATE')
          OR pg_catalog.has_column_privilege(granted_role.oid, 'public.projects', 'client_user_id', 'UPDATE')
        )
    ) THEN
      RAISE EXCEPTION '% inherits a prohibited project UPDATE privilege.', role_name;
    END IF;
  END LOOP;

  FOREACH function_oid IN ARRAY ARRAY[
    pg_catalog.to_regprocedure('public.reassign_project_client(text,uuid)'),
    pg_catalog.to_regprocedure('public.reassign_project_client_expected(text,uuid,uuid)'),
    pg_catalog.to_regprocedure('public.clear_project_client(text,uuid)'),
    pg_catalog.to_regprocedure('public.revoke_project_access(text,uuid,boolean)')
  ]
  LOOP
    IF function_oid IS NULL THEN
      RAISE EXCEPTION 'A relationship RPC is missing after hardening.';
    END IF;

    SELECT
      (
        SELECT pg_catalog.btrim(pg_catalog.split_part(config_item, '=', 2))
        FROM unnest(p.proconfig) AS config_item
        WHERE pg_catalog.split_part(config_item, '=', 1) = 'search_path'
        LIMIT 1
      ),
      pg_catalog.pg_get_functiondef(p.oid)
    INTO search_path_setting, function_body
    FROM pg_catalog.pg_proc AS p
    WHERE p.oid = function_oid;

    IF NOT EXISTS (
      SELECT 1
      FROM pg_catalog.pg_proc AS p
      WHERE p.oid = function_oid
        AND p.prosecdef
        AND pg_catalog.pg_get_userbyid(p.proowner) = 'postgres'
    ) THEN
      RAISE EXCEPTION 'A relationship RPC is not a postgres-owned SECURITY DEFINER function.';
    END IF;

    IF search_path_setting IS DISTINCT FROM 'pg_catalog, public, pg_temp' THEN
      RAISE EXCEPTION 'A relationship RPC search_path is not pg_catalog, public, pg_temp.';
    END IF;

    IF pg_catalog.strpos(function_body, 'auth.uid()') = 0
      OR pg_catalog.strpos(function_body, 'auth.role()') = 0
      OR pg_catalog.strpos(function_body, 'public.is_admin()') = 0
    THEN
      RAISE EXCEPTION 'A relationship RPC is missing an independent authorization check.';
    END IF;

    IF function_oid IN (
      pg_catalog.to_regprocedure('public.reassign_project_client(text,uuid)'),
      pg_catalog.to_regprocedure('public.clear_project_client(text,uuid)')
    ) AND pg_catalog.strpos(pg_catalog.lower(function_body), 'for share') = 0 THEN
      RAISE EXCEPTION 'A relationship RPC does not lock the involved profile FOR SHARE.';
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
      RAISE EXCEPTION 'A relationship RPC EXECUTE privilege is not limited to authenticated.';
    END IF;
  END LOOP;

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
    RAISE EXCEPTION 'An unexpected relationship RPC overload is present after hardening.';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM hardening_trigger_snapshot AS before_row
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
          OR (n.nspname = 'public' AND c.relname = 'tasks' AND t.tgname = 'tasks_sync_project_progress')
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
    RAISE EXCEPTION 'An existing eligibility, progress, grant, profile, or task trigger definition changed.';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM hardening_rls_snapshot AS before_row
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
        AND policy_row.tablename = 'projects'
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
    RAISE EXCEPTION 'A project RLS policy definition changed.';
  END IF;

  IF pg_catalog.has_schema_privilege('anon', 'public', 'CREATE')
    OR pg_catalog.has_schema_privilege('authenticated', 'public', 'CREATE')
    OR pg_catalog.has_schema_privilege('service_role', 'public', 'CREATE')
  THEN
    RAISE EXCEPTION 'An untrusted role can CREATE in schema public after hardening.';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM pg_catalog.pg_namespace AS n
    CROSS JOIN LATERAL pg_catalog.aclexplode(
      COALESCE(n.nspacl, pg_catalog.acldefault('n', n.nspowner))
    ) AS acl
    WHERE n.nspname = 'public'
      AND acl.grantee = 0
      AND acl.privilege_type = 'CREATE'
  ) THEN
    RAISE EXCEPTION 'PUBLIC can CREATE in schema public after hardening.';
  END IF;
END
$postflight$;

COMMIT;
