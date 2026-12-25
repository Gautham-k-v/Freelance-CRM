-- Project client eligibility concurrency correction.
-- Disposable database only: freelance_crm_concurrency_test.
-- Run this by hand as postgres after supabase/local/project_client_write_security.sql
-- and supabase/local/profile_grant_referential_integrity.sql.
-- It is not one of the 37 editor scripts and not one of the 12 migrations.
--
-- This file replaces three function bodies:
--   public.projects_guard_client_eligibility()
--   public.reassign_project_client(text, uuid)
--   public.clear_project_client(text, uuid)
-- It keeps project-first locking, then locks the involved profile rows with
-- FOR SHARE. When two profiles are involved, those locks are taken in
-- ascending UUID order. Eligibility and previous-client role are read from
-- the locked row versions.
--
-- It does not change reassign_project_client_expected(), revoke_project_access(),
-- can_read_record(), profile lifecycle functions, RLS policies, table
-- privileges, or the profile-grant foreign key.
-- It does not rerun the complete direct-write security installation.
-- Do not run it against the working postgres database or a hosted project.
-- Do not rerun older eligibility or INVOKER relationship scripts after this
-- file. Those files can restore unlocked definitions.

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

CREATE TEMP TABLE eligibility_concurrency_function_snapshot ON COMMIT DROP AS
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

CREATE TEMP TABLE eligibility_concurrency_trigger_snapshot ON COMMIT DROP AS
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

CREATE TEMP TABLE eligibility_concurrency_policy_snapshot ON COMMIT DROP AS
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

CREATE TEMP TABLE eligibility_concurrency_privilege_snapshot ON COMMIT DROP AS
SELECT
  pg_catalog.has_table_privilege('authenticated', 'public.profiles', 'SELECT') AS profiles_authenticated_select,
  pg_catalog.has_table_privilege('authenticated', 'public.profiles', 'UPDATE') AS profiles_authenticated_update,
  pg_catalog.has_table_privilege('authenticated', 'public.projects', 'INSERT') AS projects_authenticated_insert,
  pg_catalog.has_table_privilege('authenticated', 'public.projects', 'UPDATE') AS projects_authenticated_table_update,
  pg_catalog.has_column_privilege('authenticated', 'public.projects', 'client_user_id', 'UPDATE') AS projects_authenticated_client_update,
  pg_catalog.has_column_privilege('authenticated', 'public.projects', 'progress', 'UPDATE') AS projects_authenticated_progress_update;

DO $preflight$
DECLARE
  function_oid regprocedure;
  function_owner text;
  argument_names text[];
  return_type text;
  function_body text;
  security_definer boolean;
  search_path_setting text;
  trigger_enabled "char";
  trigger_def text;
  eligibility_locked boolean;
  reassign_locked boolean;
  clear_locked boolean;
BEGIN
  IF pg_catalog.to_regclass('public.projects') IS NULL
    OR pg_catalog.to_regclass('public.profiles') IS NULL
    OR pg_catalog.to_regclass('public.access_grants') IS NULL
    OR pg_catalog.to_regclass('public.project_assignments') IS NULL
    OR pg_catalog.to_regclass('public.tasks') IS NULL
  THEN
    RAISE EXCEPTION 'A required relationship table is missing. Installation was not applied.';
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
      AND pg_catalog.cardinality(con.conkey) = 1
      AND pg_catalog.cardinality(con.confkey) = 1
      AND (
        SELECT att.attname
        FROM pg_catalog.pg_attribute AS att
        WHERE att.attrelid = con.conrelid
          AND att.attnum = con.conkey[1]
      ) = 'user_id'
      AND (
        SELECT att.attname
        FROM pg_catalog.pg_attribute AS att
        WHERE att.attrelid = con.confrelid
          AND att.attnum = con.confkey[1]
      ) = 'id'
  ) THEN
    RAISE EXCEPTION 'The validated profile-grant foreign key is missing. Installation was not applied.';
  END IF;

  IF NOT pg_catalog.has_table_privilege('authenticated', 'public.profiles', 'SELECT')
    OR NOT pg_catalog.has_table_privilege('authenticated', 'public.profiles', 'UPDATE')
  THEN
    RAISE EXCEPTION 'authenticated lacks SELECT or UPDATE on public.profiles. Installation was not applied.';
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_policies
    WHERE schemaname = 'public'
      AND tablename = 'profiles'
      AND policyname = 'profiles_select'
      AND cmd = 'SELECT'
      AND 'authenticated' = ANY (roles)
      AND coalesce(qual, '') ILIKE '%is_admin()%'
  ) OR NOT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_policies
    WHERE schemaname = 'public'
      AND tablename = 'profiles'
      AND policyname = 'profiles_update_admin'
      AND cmd = 'UPDATE'
      AND 'authenticated' = ANY (roles)
      AND coalesce(qual, '') ILIKE '%is_admin()%'
  ) THEN
    RAISE EXCEPTION 'profiles_select or profiles_update_admin does not allow an active admin. Installation was not applied.';
  END IF;

  IF pg_catalog.has_table_privilege('authenticated', 'public.projects', 'UPDATE')
    OR pg_catalog.has_column_privilege('authenticated', 'public.projects', 'client_user_id', 'UPDATE')
    OR pg_catalog.has_column_privilege('authenticated', 'public.projects', 'progress', 'UPDATE')
  THEN
    RAISE EXCEPTION 'authenticated still has a prohibited project UPDATE privilege. Installation was not applied.';
  END IF;

  IF NOT pg_catalog.has_table_privilege('authenticated', 'public.projects', 'INSERT') THEN
    RAISE EXCEPTION 'authenticated cannot INSERT public.projects. Installation was not applied.';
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
    OR pg_catalog.strpos(function_body, 'Choose a client account. Only active clients can be newly assigned to projects.') = 0
    OR NOT pg_catalog.has_function_privilege('authenticated', function_oid, 'EXECUTE')
    OR NOT pg_catalog.has_function_privilege('postgres', function_oid, 'EXECUTE')
    OR pg_catalog.has_function_privilege('anon', function_oid, 'EXECUTE')
    OR pg_catalog.has_function_privilege('service_role', function_oid, 'EXECUTE')
  THEN
    RAISE EXCEPTION 'projects_guard_client_eligibility() failed the signature, owner, security, or privilege preflight. Installation was not applied.';
  END IF;
  eligibility_locked := pg_catalog.strpos(pg_catalog.lower(function_body), 'for share') > 0;

  SELECT t.tgenabled, pg_catalog.pg_get_triggerdef(t.oid, true)
    INTO trigger_enabled, trigger_def
  FROM pg_catalog.pg_trigger AS t
  WHERE t.tgrelid = pg_catalog.to_regclass('public.projects')
    AND t.tgname = 'projects_guard_client_eligibility'
    AND NOT t.tgisinternal;
  IF trigger_enabled IS NULL
    OR trigger_enabled = 'D'
    OR trigger_def IS NULL
    OR pg_catalog.strpos(pg_catalog.lower(trigger_def), 'projects_guard_client_eligibility') = 0
    OR pg_catalog.strpos(pg_catalog.lower(trigger_def), 'client_user_id') = 0
  THEN
    RAISE EXCEPTION 'projects_guard_client_eligibility is missing, disabled, or attached incorrectly. Installation was not applied.';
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
    OR pg_catalog.strpos(function_body, 'auth.uid()') = 0
    OR pg_catalog.strpos(function_body, 'public.is_admin()') = 0
    OR pg_catalog.strpos(pg_catalog.lower(function_body), 'for update') = 0
    OR NOT pg_catalog.has_function_privilege('authenticated', function_oid, 'EXECUTE')
    OR pg_catalog.has_function_privilege('anon', function_oid, 'EXECUTE')
    OR pg_catalog.has_function_privilege('service_role', function_oid, 'EXECUTE')
  THEN
    RAISE EXCEPTION 'reassign_project_client failed the hardened signature or authorization preflight. Installation was not applied.';
  END IF;
  reassign_locked := pg_catalog.strpos(pg_catalog.lower(function_body), 'for share') > 0;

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
    OR pg_catalog.strpos(pg_catalog.lower(function_body), 'for share') > 0
  THEN
    RAISE EXCEPTION 'reassign_project_client_expected failed the unchanged wrapper preflight. Installation was not applied.';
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
    OR pg_catalog.strpos(function_body, 'auth.uid()') = 0
    OR pg_catalog.strpos(function_body, 'public.is_admin()') = 0
    OR pg_catalog.strpos(pg_catalog.lower(function_body), 'for update') = 0
  THEN
    RAISE EXCEPTION 'clear_project_client failed the hardened signature or authorization preflight. Installation was not applied.';
  END IF;
  clear_locked := pg_catalog.strpos(pg_catalog.lower(function_body), 'for share') > 0;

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
    OR pg_catalog.strpos(pg_catalog.lower(function_body), 'for update') = 0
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

  IF eligibility_locked IS DISTINCT FROM reassign_locked
    OR eligibility_locked IS DISTINCT FROM clear_locked
  THEN
    RAISE EXCEPTION 'The eligibility and relationship lock state is mixed. Installation was not applied.';
  END IF;

  IF NOT eligibility_locked THEN
    IF pg_catalog.strpos(
      (
        SELECT pg_catalog.pg_get_functiondef(pg_catalog.to_regprocedure('public.projects_guard_client_eligibility()'))
      ),
      'Ordinary read. No profile lock.'
    ) = 0 THEN
      RAISE EXCEPTION 'The unlocked eligibility baseline is not the reviewed definition. Installation was not applied.';
    END IF;
  END IF;
END
$preflight$;

CREATE OR REPLACE FUNCTION public.projects_guard_client_eligibility()
RETURNS trigger
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = public
AS $function$
DECLARE
  client_role text;
  client_status text;
BEGIN
  IF tg_op = 'UPDATE'
    AND new.client_user_id IS NOT DISTINCT FROM old.client_user_id
  THEN
    RETURN new;
  END IF;

  IF new.client_user_id IS NULL THEN
    RETURN new;
  END IF;

  -- Lock the target profile until this transaction ends. After a wait,
  -- READ COMMITTED returns the latest committed role and status.
  SELECT profiles.role, profiles.status
    INTO client_role, client_status
  FROM public.profiles
  WHERE profiles.id = new.client_user_id
  FOR SHARE;

  IF client_role IS DISTINCT FROM 'client'
    OR client_status IS DISTINCT FROM 'active'
  THEN
    RAISE EXCEPTION 'Choose a client account. Only active clients can be newly assigned to projects.';
  END IF;

  RETURN new;
END;
$function$;

ALTER FUNCTION public.projects_guard_client_eligibility() OWNER TO postgres;

REVOKE ALL ON FUNCTION public.projects_guard_client_eligibility() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.projects_guard_client_eligibility() FROM anon;
REVOKE ALL ON FUNCTION public.projects_guard_client_eligibility() FROM service_role;
GRANT EXECUTE ON FUNCTION public.projects_guard_client_eligibility() TO postgres, authenticated;

COMMENT ON FUNCTION public.projects_guard_client_eligibility() IS
  'Allows a null or unchanged project client. A new client must be a visible profile with role client and status active. The target profile is locked FOR SHARE until the transaction ends.';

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

DO $postflight$
DECLARE
  function_oid regprocedure;
  function_owner text;
  argument_names text[];
  return_type text;
  function_body text;
  security_definer boolean;
  search_path_setting text;
  trigger_enabled "char";
  trigger_def text;
  client_column smallint;
  trigger_type smallint;
  first_column smallint;
  second_column smallint;
BEGIN
  function_oid := pg_catalog.to_regprocedure('public.projects_guard_client_eligibility()');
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
  IF function_oid IS NULL
    OR function_owner IS DISTINCT FROM 'postgres'
    OR return_type IS DISTINCT FROM 'trigger'
    OR security_definer IS DISTINCT FROM FALSE
    OR search_path_setting IS DISTINCT FROM 'public'
    OR pg_catalog.strpos(pg_catalog.lower(function_body), 'for share') = 0
    OR pg_catalog.strpos(pg_catalog.lower(function_body), 'new.client_user_id is not distinct from old.client_user_id') = 0
    OR pg_catalog.strpos(function_body, 'Choose a client account. Only active clients can be newly assigned to projects.') = 0
  THEN
    RAISE EXCEPTION 'projects_guard_client_eligibility() is not the reviewed locking definition.';
  END IF;

  IF NOT pg_catalog.has_function_privilege('authenticated', function_oid, 'EXECUTE')
    OR NOT pg_catalog.has_function_privilege('postgres', function_oid, 'EXECUTE')
    OR pg_catalog.has_function_privilege('anon', function_oid, 'EXECUTE')
    OR pg_catalog.has_function_privilege('public', function_oid, 'EXECUTE')
    OR pg_catalog.has_function_privilege('service_role', function_oid, 'EXECUTE')
  THEN
    RAISE EXCEPTION 'projects_guard_client_eligibility() execution privileges changed.';
  END IF;

  SELECT attribute.attnum
    INTO client_column
  FROM pg_catalog.pg_attribute AS attribute
  WHERE attribute.attrelid = pg_catalog.to_regclass('public.projects')
    AND attribute.attname = 'client_user_id'
    AND NOT attribute.attisdropped;

  SELECT
    project_trigger.tgtype,
    project_trigger.tgenabled,
    project_trigger.tgattr[0],
    project_trigger.tgattr[1],
    pg_catalog.pg_get_triggerdef(project_trigger.oid, true)
    INTO trigger_type, trigger_enabled, first_column, second_column, trigger_def
  FROM pg_catalog.pg_trigger AS project_trigger
  WHERE project_trigger.tgrelid = pg_catalog.to_regclass('public.projects')
    AND project_trigger.tgname = 'projects_guard_client_eligibility'
    AND NOT project_trigger.tgisinternal
    AND project_trigger.tgfoid = function_oid;

  IF trigger_type IS NULL
    OR trigger_enabled IS DISTINCT FROM 'O'
    OR (trigger_type & 1) <> 1
    OR (trigger_type & 2) <> 2
    OR (trigger_type & 4) <> 4
    OR (trigger_type & 16) <> 16
    OR first_column IS DISTINCT FROM client_column
    OR second_column IS NOT NULL
  THEN
    RAISE EXCEPTION 'projects_guard_client_eligibility is not the preserved before insert or update of client_user_id trigger.';
  END IF;

  function_oid := pg_catalog.to_regprocedure('public.reassign_project_client(text,uuid)');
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
    OR pg_catalog.strpos(pg_catalog.lower(function_body), 'execute') > 0
  THEN
    RAISE EXCEPTION 'reassign_project_client is not the reviewed project-first locking definition.';
  END IF;

  function_oid := pg_catalog.to_regprocedure('public.clear_project_client(text,uuid)');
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
    OR pg_catalog.strpos(pg_catalog.lower(function_body), 'execute') > 0
  THEN
    RAISE EXCEPTION 'clear_project_client is not the reviewed project-first locking definition.';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM eligibility_concurrency_function_snapshot AS before_row
    JOIN pg_catalog.pg_proc AS p
      ON p.oid = before_row.function_identity
    WHERE before_row.function_identity IN (
        'public.reassign_project_client_expected(text,uuid,uuid)'::regprocedure,
        'public.revoke_project_access(text,uuid,boolean)'::regprocedure,
        'public.can_read_record(text,text)'::regprocedure,
        'public.is_admin()'::regprocedure,
        'public.profile_status()'::regprocedure,
        'public.app_role()'::regprocedure,
        'public.handle_new_user()'::regprocedure,
        'public.profiles_guard_account_access()'::regprocedure,
        'public.satellite_guard_profile_role()'::regprocedure,
        'public.profiles_guard_role_satellites()'::regprocedure,
        'public.access_grants_limit_recipient()'::regprocedure,
        'public.access_grants_require_project()'::regprocedure,
        'public.is_project_member(text)'::regprocedure,
        'public.projects_guard_progress()'::regprocedure,
        'public.tasks_sync_project_progress()'::regprocedure
      )
      AND (
        before_row.owner IS DISTINCT FROM pg_catalog.pg_get_userbyid(p.proowner)
        OR before_row.security_definer IS DISTINCT FROM p.prosecdef
        OR before_row.config IS DISTINCT FROM p.proconfig
        OR before_row.definition IS DISTINCT FROM pg_catalog.pg_get_functiondef(p.oid)
        OR before_row.authenticated_execute IS DISTINCT FROM pg_catalog.has_function_privilege('authenticated', p.oid, 'EXECUTE')
        OR before_row.anon_execute IS DISTINCT FROM pg_catalog.has_function_privilege('anon', p.oid, 'EXECUTE')
        OR before_row.service_role_execute IS DISTINCT FROM pg_catalog.has_function_privilege('service_role', p.oid, 'EXECUTE')
      )
  ) THEN
    RAISE EXCEPTION 'An unchanged wrapper, revocation, lifecycle, grant, or progress function changed.';
  END IF;

  FOREACH function_oid IN ARRAY ARRAY[
    pg_catalog.to_regprocedure('public.reassign_project_client(text,uuid)'),
    pg_catalog.to_regprocedure('public.reassign_project_client_expected(text,uuid,uuid)'),
    pg_catalog.to_regprocedure('public.clear_project_client(text,uuid)'),
    pg_catalog.to_regprocedure('public.revoke_project_access(text,uuid,boolean)')
  ]
  LOOP
    IF NOT pg_catalog.has_function_privilege('authenticated', function_oid, 'EXECUTE')
      OR pg_catalog.has_function_privilege('anon', function_oid, 'EXECUTE')
      OR pg_catalog.has_function_privilege('service_role', function_oid, 'EXECUTE')
    THEN
      RAISE EXCEPTION 'A relationship RPC EXECUTE privilege is not limited to authenticated.';
    END IF;
  END LOOP;

  IF EXISTS (
    SELECT 1
    FROM eligibility_concurrency_trigger_snapshot AS before_row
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
    FROM eligibility_concurrency_policy_snapshot AS before_row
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
    FROM eligibility_concurrency_privilege_snapshot AS before_row
    WHERE before_row.profiles_authenticated_select IS DISTINCT FROM pg_catalog.has_table_privilege('authenticated', 'public.profiles', 'SELECT')
      OR before_row.profiles_authenticated_update IS DISTINCT FROM pg_catalog.has_table_privilege('authenticated', 'public.profiles', 'UPDATE')
      OR before_row.projects_authenticated_insert IS DISTINCT FROM pg_catalog.has_table_privilege('authenticated', 'public.projects', 'INSERT')
      OR before_row.projects_authenticated_table_update IS DISTINCT FROM pg_catalog.has_table_privilege('authenticated', 'public.projects', 'UPDATE')
      OR before_row.projects_authenticated_client_update IS DISTINCT FROM pg_catalog.has_column_privilege('authenticated', 'public.projects', 'client_user_id', 'UPDATE')
      OR before_row.projects_authenticated_progress_update IS DISTINCT FROM pg_catalog.has_column_privilege('authenticated', 'public.projects', 'progress', 'UPDATE')
  ) THEN
    RAISE EXCEPTION 'A preserved profile or project privilege changed.';
  END IF;

  IF pg_catalog.has_table_privilege('authenticated', 'public.projects', 'UPDATE')
    OR pg_catalog.has_column_privilege('authenticated', 'public.projects', 'client_user_id', 'UPDATE')
    OR pg_catalog.has_column_privilege('authenticated', 'public.projects', 'progress', 'UPDATE')
  THEN
    RAISE EXCEPTION 'authenticated gained a prohibited project UPDATE privilege.';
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
  ) THEN
    RAISE EXCEPTION 'The validated profile-grant foreign key is missing after installation.';
  END IF;
END
$postflight$;

COMMIT;
