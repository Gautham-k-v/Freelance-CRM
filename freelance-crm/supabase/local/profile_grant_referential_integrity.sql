-- Profile grant referential integrity.
-- Disposable database only: freelance_crm_concurrency_test.
-- Run this by hand as postgres after supabase/local/project_client_write_security.sql
-- and after supabase/local/profile_deletion_integrity_inspection.sql has been reviewed.
-- It is not one of the 37 editor scripts and not one of the 12 migrations.
--
-- This file adds exactly one foreign key:
--   public.access_grants(user_id) REFERENCES public.profiles(id) ON DELETE CASCADE
-- The existing access_grants foreign key to auth.users(id) ON DELETE CASCADE remains.
-- It does not add an index. The existing unique index already begins with user_id.
-- It does not delete or repair orphaned grants.
-- It does not change relationship RPCs, profile-deletion triggers, or account lifecycle functions.
-- The foreign key prevents committed orphaned grants. It does not by itself prove
-- deadlock freedom for concurrent grant insertion, profile deletion, Auth deletion,
-- reassignment, revocation, or clearing.
-- Do not run it against the working postgres database or a hosted project.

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
END
$guard$;

-- Lock order matches Auth-user deletion and profile deletion:
-- auth.users, then public.profiles, then public.access_grants.
-- These locks are taken before the final orphan and constraint checks.
-- Other sessions are not terminated, and locks are not forced.
LOCK TABLE auth.users IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE public.profiles IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE public.access_grants IN ACCESS EXCLUSIVE MODE;

CREATE TEMP TABLE profile_grant_constraint_snapshot ON COMMIT DROP AS
SELECT
  nsp.nspname AS schema_name,
  rel.relname AS table_name,
  con.conname AS constraint_name,
  con.contype AS constraint_type,
  con.convalidated AS constraint_validated,
  con.condeferrable AS constraint_deferrable,
  con.condeferred AS constraint_initially_deferred,
  pg_catalog.pg_get_constraintdef(con.oid) AS definition
FROM pg_catalog.pg_constraint AS con
JOIN pg_catalog.pg_class AS rel
  ON rel.oid = con.conrelid
JOIN pg_catalog.pg_namespace AS nsp
  ON nsp.oid = rel.relnamespace
WHERE (
    nsp.nspname = 'public'
    AND rel.relname IN (
      'access_grants',
      'profiles',
      'projects',
      'project_assignments',
      'tasks',
      'clients',
      'employees',
      'employers',
      'leads',
      'notifications',
      'email_outbox'
    )
  )
  OR (
    nsp.nspname = 'auth'
    AND rel.relname = 'users'
  );

CREATE TEMP TABLE profile_grant_index_snapshot ON COMMIT DROP AS
SELECT
  n.nspname AS schema_name,
  t.relname AS table_name,
  idx.relname AS index_name,
  i.indisunique AS is_unique,
  i.indisprimary AS is_primary,
  i.indisvalid AS is_valid,
  i.indisready AS is_ready,
  i.indislive AS is_live,
  pg_catalog.pg_get_indexdef(i.indexrelid) AS definition
FROM pg_catalog.pg_index AS i
JOIN pg_catalog.pg_class AS idx
  ON idx.oid = i.indexrelid
JOIN pg_catalog.pg_class AS t
  ON t.oid = i.indrelid
JOIN pg_catalog.pg_namespace AS n
  ON n.oid = t.relnamespace
WHERE n.nspname = 'public'
  AND t.relname IN (
    'access_grants',
    'profiles',
    'projects',
    'project_assignments',
    'tasks',
    'clients',
    'employees',
    'employers',
    'leads'
  );

CREATE TEMP TABLE profile_grant_trigger_snapshot ON COMMIT DROP AS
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
    (n.nspname = 'auth' AND c.relname = 'users')
    OR (
      n.nspname = 'public'
      AND c.relname IN (
        'access_grants',
        'profiles',
        'projects',
        'project_assignments',
        'tasks',
        'clients',
        'employees',
        'employers'
      )
    )
  );

CREATE TEMP TABLE profile_grant_policy_snapshot ON COMMIT DROP AS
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
  AND policy_row.tablename IN ('profiles', 'access_grants', 'projects', 'project_assignments', 'tasks');

CREATE TEMP TABLE profile_grant_privilege_snapshot ON COMMIT DROP AS
SELECT
  n.nspname AS schema_name,
  c.relname AS table_name,
  c.relrowsecurity AS rls_enabled,
  c.relforcerowsecurity AS rls_forced,
  c.relacl::text AS table_acl,
  pg_catalog.has_table_privilege('authenticated', c.oid, 'SELECT') AS authenticated_select,
  pg_catalog.has_table_privilege('authenticated', c.oid, 'INSERT') AS authenticated_insert,
  pg_catalog.has_table_privilege('authenticated', c.oid, 'UPDATE') AS authenticated_update,
  pg_catalog.has_table_privilege('authenticated', c.oid, 'DELETE') AS authenticated_delete,
  pg_catalog.has_table_privilege('anon', c.oid, 'DELETE') AS anon_delete,
  pg_catalog.has_table_privilege('service_role', c.oid, 'DELETE') AS service_role_delete,
  pg_catalog.has_table_privilege('postgres', c.oid, 'DELETE') AS postgres_delete
FROM pg_catalog.pg_class AS c
JOIN pg_catalog.pg_namespace AS n
  ON n.oid = c.relnamespace
WHERE n.nspname = 'public'
  AND c.relname IN ('profiles', 'access_grants');

CREATE TEMP TABLE profile_grant_function_snapshot ON COMMIT DROP AS
SELECT
  p.oid::regprocedure AS function_identity,
  pg_catalog.pg_get_userbyid(p.proowner) AS owner,
  p.prosecdef AS security_definer,
  p.proconfig AS config,
  pg_catalog.pg_get_functiondef(p.oid) AS definition,
  pg_catalog.has_function_privilege('authenticated', p.oid, 'EXECUTE') AS authenticated_execute,
  pg_catalog.has_function_privilege('anon', p.oid, 'EXECUTE') AS anon_execute,
  pg_catalog.has_function_privilege('service_role', p.oid, 'EXECUTE') AS service_role_execute
FROM pg_catalog.pg_proc AS p
JOIN pg_catalog.pg_namespace AS n
  ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
  AND p.proname IN (
    'reassign_project_client',
    'reassign_project_client_expected',
    'clear_project_client',
    'revoke_project_access',
    'access_grants_limit_recipient',
    'access_grants_require_project',
    'can_read_record',
    'handle_new_user'
  );

DO $preflight$
DECLARE
  missing_object text := '';
  grants_without_profiles bigint;
  grants_without_auth_users bigint;
  auth_fk_count integer;
  profile_fk_count integer;
  named_constraint_count integer;
  function_oid regprocedure;
  function_owner text;
  security_definer boolean;
  search_path_setting text;
  required_column text;
BEGIN
  IF pg_catalog.to_regclass('auth.users') IS NULL THEN
    missing_object := missing_object || ' auth.users';
  END IF;
  IF pg_catalog.to_regclass('public.profiles') IS NULL THEN
    missing_object := missing_object || ' public.profiles';
  END IF;
  IF pg_catalog.to_regclass('public.access_grants') IS NULL THEN
    missing_object := missing_object || ' public.access_grants';
  END IF;
  IF pg_catalog.to_regclass('public.projects') IS NULL THEN
    missing_object := missing_object || ' public.projects';
  END IF;
  IF pg_catalog.to_regclass('public.project_assignments') IS NULL THEN
    missing_object := missing_object || ' public.project_assignments';
  END IF;
  IF pg_catalog.to_regclass('public.tasks') IS NULL THEN
    missing_object := missing_object || ' public.tasks';
  END IF;
  IF pg_catalog.to_regclass('public.clients') IS NULL THEN
    missing_object := missing_object || ' public.clients';
  END IF;
  IF pg_catalog.to_regclass('public.employees') IS NULL THEN
    missing_object := missing_object || ' public.employees';
  END IF;
  IF pg_catalog.to_regclass('public.employers') IS NULL THEN
    missing_object := missing_object || ' public.employers';
  END IF;
  IF pg_catalog.to_regclass('public.leads') IS NULL THEN
    missing_object := missing_object || ' public.leads';
  END IF;
  IF pg_catalog.to_regclass('public.notifications') IS NULL THEN
    missing_object := missing_object || ' public.notifications';
  END IF;
  IF pg_catalog.to_regclass('public.email_outbox') IS NULL THEN
    missing_object := missing_object || ' public.email_outbox';
  END IF;
  IF missing_object <> '' THEN
    RAISE EXCEPTION 'A required relation is missing:%. Installation was not applied.', missing_object;
  END IF;

  FOREACH required_column IN ARRAY ARRAY['id']
  LOOP
    IF NOT EXISTS (
      SELECT 1
      FROM pg_catalog.pg_attribute AS att
      WHERE att.attrelid = pg_catalog.to_regclass('public.profiles')
        AND att.attname = required_column
        AND NOT att.attisdropped
    ) THEN
      RAISE EXCEPTION 'public.profiles.% is missing. Installation was not applied.', required_column;
    END IF;
  END LOOP;

  IF NOT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_attribute AS att
    WHERE att.attrelid = pg_catalog.to_regclass('public.access_grants')
      AND att.attname = 'user_id'
      AND NOT att.attisdropped
      AND att.atttypid = 'uuid'::regtype
      AND att.attnotnull
  ) THEN
    RAISE EXCEPTION 'public.access_grants.user_id is not UUID NOT NULL. Installation was not applied.';
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_constraint AS con
    JOIN pg_catalog.pg_attribute AS att
      ON att.attrelid = con.conrelid
     AND att.attnum = ANY (con.conkey)
     AND NOT att.attisdropped
    WHERE con.conrelid = pg_catalog.to_regclass('public.profiles')
      AND con.contype = 'p'
      AND con.convalidated
      AND att.attname = 'id'
      AND att.atttypid = 'uuid'::regtype
      AND att.attnotnull
      AND pg_catalog.cardinality(con.conkey) = 1
  ) THEN
    RAISE EXCEPTION 'public.profiles.id is not a compatible UUID primary key. Installation was not applied.';
  END IF;

  SELECT count(*)
    INTO auth_fk_count
  FROM pg_catalog.pg_constraint AS con
  WHERE con.conrelid = pg_catalog.to_regclass('public.access_grants')
    AND con.contype = 'f'
    AND con.confrelid = pg_catalog.to_regclass('auth.users')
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
    ) = 'id';

  IF auth_fk_count <> 1 THEN
    RAISE EXCEPTION 'The validated access_grants Auth-user foreign key is missing or not unique. Installation was not applied.';
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_constraint AS con
    JOIN pg_catalog.pg_index AS i
      ON i.indexrelid = con.conindid
    WHERE con.conrelid = pg_catalog.to_regclass('public.access_grants')
      AND con.contype = 'u'
      AND i.indisunique
      AND i.indisvalid
      AND i.indisready
      AND i.indislive
      AND i.indkey[0] = (
        SELECT att.attnum
        FROM pg_catalog.pg_attribute AS att
        WHERE att.attrelid = pg_catalog.to_regclass('public.access_grants')
          AND att.attname = 'user_id'
          AND NOT att.attisdropped
      )
  ) THEN
    RAISE EXCEPTION 'The access_grants unique index is missing, invalid, or does not begin with user_id. Installation was not applied.';
  END IF;

  FOREACH function_oid IN ARRAY ARRAY[
    pg_catalog.to_regprocedure('public.reassign_project_client(text,uuid)'),
    pg_catalog.to_regprocedure('public.reassign_project_client_expected(text,uuid,uuid)'),
    pg_catalog.to_regprocedure('public.clear_project_client(text,uuid)'),
    pg_catalog.to_regprocedure('public.revoke_project_access(text,uuid,boolean)')
  ]
  LOOP
    IF function_oid IS NULL THEN
      RAISE EXCEPTION 'A hardened relationship RPC is missing. Installation was not applied.';
    END IF;

    SELECT
      pg_catalog.pg_get_userbyid(p.proowner),
      p.prosecdef,
      (
        SELECT pg_catalog.btrim(pg_catalog.split_part(config_item, '=', 2))
        FROM pg_catalog.unnest(p.proconfig) AS config_item
        WHERE pg_catalog.split_part(config_item, '=', 1) = 'search_path'
        LIMIT 1
      )
    INTO function_owner, security_definer, search_path_setting
    FROM pg_catalog.pg_proc AS p
    WHERE p.oid = function_oid;

    IF function_owner IS DISTINCT FROM 'postgres'
      OR security_definer IS NOT TRUE
      OR search_path_setting IS DISTINCT FROM 'pg_catalog, public, pg_temp'
    THEN
      RAISE EXCEPTION 'A relationship RPC is not in the reviewed hardened security configuration. Installation was not applied.';
    END IF;

    IF NOT pg_catalog.has_function_privilege('authenticated', function_oid, 'EXECUTE')
      OR pg_catalog.has_function_privilege('anon', function_oid, 'EXECUTE')
      OR pg_catalog.has_function_privilege('service_role', function_oid, 'EXECUTE')
    THEN
      RAISE EXCEPTION 'A relationship RPC EXECUTE privilege is not the reviewed hardened grant. Installation was not applied.';
    END IF;
  END LOOP;

  IF (
    SELECT count(*)
    FROM pg_catalog.pg_proc AS p
    JOIN pg_catalog.pg_namespace AS n
      ON n.oid = p.pronamespace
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

  IF pg_catalog.to_regprocedure('public.access_grants_limit_recipient()') IS NULL
    OR NOT EXISTS (
      SELECT 1
      FROM pg_catalog.pg_trigger AS t
      WHERE t.tgrelid = pg_catalog.to_regclass('public.access_grants')
        AND t.tgname = 'access_grants_limit_recipient'
        AND NOT t.tgisinternal
        AND t.tgenabled <> 'D'
    )
  THEN
    RAISE EXCEPTION 'The access-grant recipient restriction is missing. Installation was not applied.';
  END IF;

  SELECT count(*)
    INTO grants_without_profiles
  FROM public.access_grants
  WHERE NOT EXISTS (
    SELECT 1
    FROM public.profiles
    WHERE profiles.id = access_grants.user_id
  );

  SELECT count(*)
    INTO grants_without_auth_users
  FROM public.access_grants
  WHERE NOT EXISTS (
    SELECT 1
    FROM auth.users
    WHERE users.id = access_grants.user_id
  );

  IF grants_without_profiles > 0 OR grants_without_auth_users > 0 THEN
    RAISE EXCEPTION
      'Orphaned access grants were found and left unchanged: grants_without_profiles=%, grants_without_auth_users=%',
      grants_without_profiles,
      grants_without_auth_users;
  END IF;

  SELECT count(*)
    INTO named_constraint_count
  FROM pg_catalog.pg_constraint AS con
  WHERE con.conname = 'access_grants_profile_user_id_fkey';

  SELECT count(*)
    INTO profile_fk_count
  FROM pg_catalog.pg_constraint AS con
  WHERE con.conrelid = pg_catalog.to_regclass('public.access_grants')
    AND con.contype = 'f'
    AND con.confrelid = pg_catalog.to_regclass('public.profiles');

  IF named_constraint_count > 1 OR profile_fk_count > 1 THEN
    RAISE EXCEPTION 'A conflicting profile foreign key already exists. Installation was not applied.';
  END IF;

  IF named_constraint_count = 1 THEN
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
        AND NOT con.condeferred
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
      RAISE EXCEPTION 'access_grants_profile_user_id_fkey exists with a conflicting definition. Installation was not applied.';
    END IF;
  ELSIF profile_fk_count = 1 THEN
    RAISE EXCEPTION 'A different access_grants profile foreign key already exists. Installation was not applied.';
  END IF;
END
$preflight$;

DO $install$
BEGIN
  IF EXISTS (
    SELECT 1
    FROM pg_catalog.pg_constraint AS con
    WHERE con.conname = 'access_grants_profile_user_id_fkey'
      AND con.conrelid = pg_catalog.to_regclass('public.access_grants')
  ) THEN
    RAISE NOTICE 'access_grants_profile_user_id_fkey is already present with the reviewed definition. No constraint was added.';
    RETURN;
  END IF;

  ALTER TABLE public.access_grants
    ADD CONSTRAINT access_grants_profile_user_id_fkey
    FOREIGN KEY (user_id)
    REFERENCES public.profiles(id)
    ON DELETE CASCADE;
END
$install$;

DO $postflight$
DECLARE
  grants_without_profiles bigint;
  grants_without_auth_users bigint;
BEGIN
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
      AND NOT con.condeferred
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
    RAISE EXCEPTION 'The installed profile foreign key does not match the reviewed definition.';
  END IF;

  IF (
    SELECT count(*)
    FROM pg_catalog.pg_constraint AS con
    WHERE con.conrelid = pg_catalog.to_regclass('public.access_grants')
      AND con.contype = 'f'
      AND con.confrelid = pg_catalog.to_regclass('auth.users')
      AND con.convalidated
      AND con.confdeltype = 'c'
      AND (
        SELECT att.attname
        FROM pg_catalog.pg_attribute AS att
        WHERE att.attrelid = con.conrelid
          AND att.attnum = con.conkey[1]
      ) = 'user_id'
  ) <> 1 THEN
    RAISE EXCEPTION 'The original Auth-user foreign key is no longer present with ON DELETE CASCADE.';
  END IF;

  SELECT count(*)
    INTO grants_without_profiles
  FROM public.access_grants
  WHERE NOT EXISTS (
    SELECT 1
    FROM public.profiles
    WHERE profiles.id = access_grants.user_id
  );

  SELECT count(*)
    INTO grants_without_auth_users
  FROM public.access_grants
  WHERE NOT EXISTS (
    SELECT 1
    FROM auth.users
    WHERE users.id = access_grants.user_id
  );

  IF grants_without_profiles > 0 OR grants_without_auth_users > 0 THEN
    RAISE EXCEPTION
      'Orphaned access grants remain after installation: grants_without_profiles=%, grants_without_auth_users=%',
      grants_without_profiles,
      grants_without_auth_users;
  END IF;

  IF EXISTS (
    SELECT 1
    FROM profile_grant_constraint_snapshot AS before_row
    FULL JOIN (
      SELECT
        nsp.nspname AS schema_name,
        rel.relname AS table_name,
        con.conname AS constraint_name,
        con.contype AS constraint_type,
        con.convalidated AS constraint_validated,
        con.condeferrable AS constraint_deferrable,
        con.condeferred AS constraint_initially_deferred,
        pg_catalog.pg_get_constraintdef(con.oid) AS definition
      FROM pg_catalog.pg_constraint AS con
      JOIN pg_catalog.pg_class AS rel
        ON rel.oid = con.conrelid
      JOIN pg_catalog.pg_namespace AS nsp
        ON nsp.oid = rel.relnamespace
      WHERE (
          nsp.nspname = 'public'
          AND rel.relname IN (
            'access_grants',
            'profiles',
            'projects',
            'project_assignments',
            'tasks',
            'clients',
            'employees',
            'employers',
            'leads',
            'notifications',
            'email_outbox'
          )
        )
        OR (
          nsp.nspname = 'auth'
          AND rel.relname = 'users'
        )
    ) AS after_row
      ON after_row.schema_name = before_row.schema_name
     AND after_row.table_name = before_row.table_name
     AND after_row.constraint_name = before_row.constraint_name
    WHERE (
        before_row.constraint_name IS DISTINCT FROM 'access_grants_profile_user_id_fkey'
        AND after_row.constraint_name IS DISTINCT FROM 'access_grants_profile_user_id_fkey'
      )
      AND (
        before_row.constraint_name IS NULL
        OR after_row.constraint_name IS NULL
        OR before_row.constraint_type IS DISTINCT FROM after_row.constraint_type
        OR before_row.constraint_validated IS DISTINCT FROM after_row.constraint_validated
        OR before_row.constraint_deferrable IS DISTINCT FROM after_row.constraint_deferrable
        OR before_row.constraint_initially_deferred IS DISTINCT FROM after_row.constraint_initially_deferred
        OR before_row.definition IS DISTINCT FROM after_row.definition
      )
  ) THEN
    RAISE EXCEPTION 'An unrelated constraint definition changed.';
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_constraint AS con
    WHERE con.conname = 'projects_client_user_id_fkey'
      AND con.conrelid = pg_catalog.to_regclass('public.projects')
      AND con.confdeltype = 'n'
  ) OR NOT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_constraint AS con
    WHERE con.conname = 'projects_developer_user_id_fkey'
      AND con.conrelid = pg_catalog.to_regclass('public.projects')
      AND con.confdeltype = 'n'
  ) OR NOT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_constraint AS con
    WHERE con.conname = 'projects_employer_user_id_fkey'
      AND con.conrelid = pg_catalog.to_regclass('public.projects')
      AND con.confdeltype = 'n'
  ) OR NOT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_constraint AS con
    WHERE con.conrelid = pg_catalog.to_regclass('public.project_assignments')
      AND con.contype = 'f'
      AND con.confrelid = pg_catalog.to_regclass('public.profiles')
      AND con.confdeltype = 'c'
  ) OR NOT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_constraint AS con
    WHERE con.conname = 'tasks_assignee_user_id_fkey'
      AND con.conrelid = pg_catalog.to_regclass('public.tasks')
      AND con.confrelid = pg_catalog.to_regclass('public.profiles')
      AND con.confdeltype = 'n'
  ) OR NOT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_constraint AS con
    WHERE con.conrelid = pg_catalog.to_regclass('public.clients')
      AND con.contype = 'f'
      AND con.confrelid = pg_catalog.to_regclass('public.profiles')
      AND con.confdeltype = 'c'
  ) OR NOT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_constraint AS con
    WHERE con.conrelid = pg_catalog.to_regclass('public.employees')
      AND con.contype = 'f'
      AND con.confrelid = pg_catalog.to_regclass('public.profiles')
      AND con.confdeltype = 'c'
  ) OR NOT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_constraint AS con
    WHERE con.conrelid = pg_catalog.to_regclass('public.employers')
      AND con.contype = 'f'
      AND con.confrelid = pg_catalog.to_regclass('public.profiles')
      AND con.confdeltype = 'c'
  ) OR NOT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_constraint AS con
    WHERE con.conname = 'leads_client_user_id_fkey'
      AND con.conrelid = pg_catalog.to_regclass('public.leads')
      AND con.confrelid = pg_catalog.to_regclass('public.clients')
      AND con.confdeltype = 'n'
  ) OR NOT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_constraint AS con
    WHERE con.conname = 'notifications_recipient_user_id_fkey'
      AND con.conrelid = pg_catalog.to_regclass('public.notifications')
      AND con.confrelid = pg_catalog.to_regclass('auth.users')
      AND con.confdeltype = 'r'
  ) OR NOT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_constraint AS con
    WHERE con.conname = 'email_outbox_recipient_user_id_fkey'
      AND con.conrelid = pg_catalog.to_regclass('public.email_outbox')
      AND con.confrelid = pg_catalog.to_regclass('auth.users')
      AND con.confdeltype = 'r'
  ) THEN
    RAISE EXCEPTION 'A preserved relationship foreign key is missing or changed.';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM profile_grant_index_snapshot AS before_row
    FULL JOIN (
      SELECT
        n.nspname AS schema_name,
        t.relname AS table_name,
        idx.relname AS index_name,
        i.indisunique AS is_unique,
        i.indisprimary AS is_primary,
        i.indisvalid AS is_valid,
        i.indisready AS is_ready,
        i.indislive AS is_live,
        pg_catalog.pg_get_indexdef(i.indexrelid) AS definition
      FROM pg_catalog.pg_index AS i
      JOIN pg_catalog.pg_class AS idx
        ON idx.oid = i.indexrelid
      JOIN pg_catalog.pg_class AS t
        ON t.oid = i.indrelid
      JOIN pg_catalog.pg_namespace AS n
        ON n.oid = t.relnamespace
      WHERE n.nspname = 'public'
        AND t.relname IN (
          'access_grants',
          'profiles',
          'projects',
          'project_assignments',
          'tasks',
          'clients',
          'employees',
          'employers',
          'leads'
        )
    ) AS after_row
      ON after_row.schema_name = before_row.schema_name
     AND after_row.table_name = before_row.table_name
     AND after_row.index_name = before_row.index_name
    WHERE before_row.index_name IS NULL
      OR after_row.index_name IS NULL
      OR before_row.is_unique IS DISTINCT FROM after_row.is_unique
      OR before_row.is_primary IS DISTINCT FROM after_row.is_primary
      OR before_row.is_valid IS DISTINCT FROM after_row.is_valid
      OR before_row.is_ready IS DISTINCT FROM after_row.is_ready
      OR before_row.is_live IS DISTINCT FROM after_row.is_live
      OR before_row.definition IS DISTINCT FROM after_row.definition
  ) THEN
    RAISE EXCEPTION 'An existing index definition changed.';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM profile_grant_trigger_snapshot AS before_row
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
          (n.nspname = 'auth' AND c.relname = 'users')
          OR (
            n.nspname = 'public'
            AND c.relname IN (
              'access_grants',
              'profiles',
              'projects',
              'project_assignments',
              'tasks',
              'clients',
              'employees',
              'employers'
            )
          )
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
    RAISE EXCEPTION 'An existing application trigger definition changed.';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM profile_grant_policy_snapshot AS before_row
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
        AND policy_row.tablename IN ('profiles', 'access_grants', 'projects', 'project_assignments', 'tasks')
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
    RAISE EXCEPTION 'An existing RLS policy definition changed.';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM profile_grant_privilege_snapshot AS before_row
    FULL JOIN (
      SELECT
        n.nspname AS schema_name,
        c.relname AS table_name,
        c.relrowsecurity AS rls_enabled,
        c.relforcerowsecurity AS rls_forced,
        c.relacl::text AS table_acl,
        pg_catalog.has_table_privilege('authenticated', c.oid, 'SELECT') AS authenticated_select,
        pg_catalog.has_table_privilege('authenticated', c.oid, 'INSERT') AS authenticated_insert,
        pg_catalog.has_table_privilege('authenticated', c.oid, 'UPDATE') AS authenticated_update,
        pg_catalog.has_table_privilege('authenticated', c.oid, 'DELETE') AS authenticated_delete,
        pg_catalog.has_table_privilege('anon', c.oid, 'DELETE') AS anon_delete,
        pg_catalog.has_table_privilege('service_role', c.oid, 'DELETE') AS service_role_delete,
        pg_catalog.has_table_privilege('postgres', c.oid, 'DELETE') AS postgres_delete
      FROM pg_catalog.pg_class AS c
      JOIN pg_catalog.pg_namespace AS n
        ON n.oid = c.relnamespace
      WHERE n.nspname = 'public'
        AND c.relname IN ('profiles', 'access_grants')
    ) AS after_row
      ON after_row.schema_name = before_row.schema_name
     AND after_row.table_name = before_row.table_name
    WHERE before_row.table_name IS NULL
      OR after_row.table_name IS NULL
      OR before_row.rls_enabled IS DISTINCT FROM after_row.rls_enabled
      OR before_row.rls_forced IS DISTINCT FROM after_row.rls_forced
      OR before_row.table_acl IS DISTINCT FROM after_row.table_acl
      OR before_row.authenticated_select IS DISTINCT FROM after_row.authenticated_select
      OR before_row.authenticated_insert IS DISTINCT FROM after_row.authenticated_insert
      OR before_row.authenticated_update IS DISTINCT FROM after_row.authenticated_update
      OR before_row.authenticated_delete IS DISTINCT FROM after_row.authenticated_delete
      OR before_row.anon_delete IS DISTINCT FROM after_row.anon_delete
      OR before_row.service_role_delete IS DISTINCT FROM after_row.service_role_delete
      OR before_row.postgres_delete IS DISTINCT FROM after_row.postgres_delete
  ) THEN
    RAISE EXCEPTION 'An existing profile or access-grant privilege changed.';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM profile_grant_function_snapshot AS before_row
    FULL JOIN (
      SELECT
        p.oid::regprocedure AS function_identity,
        pg_catalog.pg_get_userbyid(p.proowner) AS owner,
        p.prosecdef AS security_definer,
        p.proconfig AS config,
        pg_catalog.pg_get_functiondef(p.oid) AS definition,
        pg_catalog.has_function_privilege('authenticated', p.oid, 'EXECUTE') AS authenticated_execute,
        pg_catalog.has_function_privilege('anon', p.oid, 'EXECUTE') AS anon_execute,
        pg_catalog.has_function_privilege('service_role', p.oid, 'EXECUTE') AS service_role_execute
      FROM pg_catalog.pg_proc AS p
      JOIN pg_catalog.pg_namespace AS n
        ON n.oid = p.pronamespace
      WHERE n.nspname = 'public'
        AND p.proname IN (
          'reassign_project_client',
          'reassign_project_client_expected',
          'clear_project_client',
          'revoke_project_access',
          'access_grants_limit_recipient',
          'access_grants_require_project',
          'can_read_record',
          'handle_new_user'
        )
    ) AS after_row
      ON after_row.function_identity = before_row.function_identity
    WHERE before_row.function_identity IS NULL
      OR after_row.function_identity IS NULL
      OR before_row.owner IS DISTINCT FROM after_row.owner
      OR before_row.security_definer IS DISTINCT FROM after_row.security_definer
      OR before_row.config IS DISTINCT FROM after_row.config
      OR before_row.definition IS DISTINCT FROM after_row.definition
      OR before_row.authenticated_execute IS DISTINCT FROM after_row.authenticated_execute
      OR before_row.anon_execute IS DISTINCT FROM after_row.anon_execute
      OR before_row.service_role_execute IS DISTINCT FROM after_row.service_role_execute
  ) THEN
    RAISE EXCEPTION 'A preserved lifecycle or relationship function changed.';
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_trigger AS t
    WHERE t.tgrelid = pg_catalog.to_regclass('public.access_grants')
      AND t.tgname = 'access_grants_limit_recipient'
      AND NOT t.tgisinternal
      AND t.tgenabled <> 'D'
  ) THEN
    RAISE EXCEPTION 'The access-grant recipient restriction trigger is missing after installation.';
  END IF;
END
$postflight$;

DO $success$
BEGIN
  RAISE NOTICE 'Profile grant referential integrity installation completed.';
END
$success$;

COMMIT;
