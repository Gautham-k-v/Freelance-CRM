-- Read-only inspection of profile-deletion integrity prerequisites.
-- Proposed later change, not installed by this file:
--   public.access_grants(user_id) REFERENCES public.profiles(id) ON DELETE CASCADE
-- The existing access_grants foreign key to auth.users must remain.
--
-- Run this by hand as postgres against only:
--   postgres
--   freelance_crm_concurrency_test
-- It returns aggregate counts and structural metadata only.
-- It does not insert, update, delete, truncate, grant, revoke, or alter any object.
-- It does not clean up orphaned grants.
-- Do not run it against a hosted project.

BEGIN TRANSACTION READ ONLY;

DO $guard$
DECLARE
  missing_object text := '';
BEGIN
  IF current_user IS DISTINCT FROM 'postgres' THEN
    RAISE EXCEPTION
      'Inspection refused: expected current_user postgres. current_user=%',
      current_user;
  END IF;

  IF current_setting('transaction_read_only') IS DISTINCT FROM 'on' THEN
    RAISE EXCEPTION
      'Inspection refused: expected transaction_read_only=on. transaction_read_only=%',
      current_setting('transaction_read_only');
  END IF;

  IF current_database() IS DISTINCT FROM 'postgres'
    AND current_database() IS DISTINCT FROM 'freelance_crm_concurrency_test'
  THEN
    RAISE EXCEPTION
      'Inspection refused: expected database postgres or freelance_crm_concurrency_test. current_database=%',
      current_database();
  END IF;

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
    RAISE EXCEPTION
      'Inspection refused: required relations are missing:%',
      missing_object;
  END IF;

  IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'anon')
    OR NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'authenticated')
    OR NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'service_role')
    OR NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'postgres')
  THEN
    RAISE EXCEPTION 'Inspection refused: a required database role is missing.';
  END IF;
END
$guard$;

-- A. Database identity and transaction safety.
SELECT
  'A_database_identity'::text AS inspection_section,
  current_database() AS database_name,
  current_user AS database_user,
  session_user AS session_user_name,
  current_setting('transaction_read_only') AS transaction_read_only,
  current_setting('transaction_isolation') AS transaction_isolation,
  current_setting('server_version') AS server_version,
  pg_catalog.to_regclass('auth.users') IS NOT NULL AS auth_users_exists,
  pg_catalog.to_regclass('public.profiles') IS NOT NULL AS profiles_exists,
  pg_catalog.to_regclass('public.access_grants') IS NOT NULL AS access_grants_exists;

-- B. Aggregate orphan counts. No user identifiers are returned.
SELECT
  'B_access_grant_orphan_counts'::text AS inspection_section,
  count(*) AS total_access_grants,
  count(*) FILTER (WHERE profiles.id IS NULL) AS grants_without_profiles,
  count(*) FILTER (WHERE users.id IS NULL) AS grants_without_auth_users,
  count(*) FILTER (
    WHERE users.id IS NOT NULL AND profiles.id IS NULL
  ) AS grants_with_auth_users_but_missing_profiles,
  count(*) FILTER (
    WHERE access_grants.resource = 'projects' AND profiles.id IS NULL
  ) AS project_grants_without_profiles,
  count(*) FILTER (
    WHERE access_grants.resource IS DISTINCT FROM 'projects' AND profiles.id IS NULL
  ) AS non_project_grants_without_profiles
FROM public.access_grants
LEFT JOIN public.profiles
  ON profiles.id = access_grants.user_id
LEFT JOIN auth.users
  ON users.id = access_grants.user_id;

SELECT
  'B_profile_auth_orphan_counts'::text AS inspection_section,
  (SELECT count(*) FROM public.profiles) AS total_profiles,
  (
    SELECT count(*)
    FROM public.profiles
    LEFT JOIN auth.users
      ON users.id = profiles.id
    WHERE users.id IS NULL
  ) AS profiles_without_auth_users,
  (SELECT count(*) FROM auth.users) AS total_auth_users,
  (
    SELECT count(*)
    FROM auth.users
    LEFT JOIN public.profiles
      ON profiles.id = users.id
    WHERE profiles.id IS NULL
  ) AS auth_users_without_profiles;

-- C. Foreign-key definitions.
SELECT
  'C_foreign_keys'::text AS inspection_section,
  nsp_from.nspname || '.' || rel_from.relname AS referencing_table,
  con.conname AS constraint_name,
  (
    SELECT pg_catalog.string_agg(att.attname, ', ' ORDER BY cols.ordinality)
    FROM pg_catalog.unnest(con.conkey) WITH ORDINALITY AS cols(attnum, ordinality)
    JOIN pg_catalog.pg_attribute AS att
      ON att.attrelid = con.conrelid
     AND att.attnum = cols.attnum
  ) AS referencing_columns,
  nsp_to.nspname || '.' || rel_to.relname AS referenced_table,
  (
    SELECT pg_catalog.string_agg(att.attname, ', ' ORDER BY cols.ordinality)
    FROM pg_catalog.unnest(con.confkey) WITH ORDINALITY AS cols(attnum, ordinality)
    JOIN pg_catalog.pg_attribute AS att
      ON att.attrelid = con.confrelid
     AND att.attnum = cols.attnum
  ) AS referenced_columns,
  CASE con.confdeltype
    WHEN 'a' THEN 'NO ACTION'
    WHEN 'r' THEN 'RESTRICT'
    WHEN 'c' THEN 'CASCADE'
    WHEN 'n' THEN 'SET NULL'
    WHEN 'd' THEN 'SET DEFAULT'
    ELSE con.confdeltype::text
  END AS delete_action,
  CASE con.confupdtype
    WHEN 'a' THEN 'NO ACTION'
    WHEN 'r' THEN 'RESTRICT'
    WHEN 'c' THEN 'CASCADE'
    WHEN 'n' THEN 'SET NULL'
    WHEN 'd' THEN 'SET DEFAULT'
    ELSE con.confupdtype::text
  END AS update_action,
  con.convalidated AS constraint_validated,
  con.condeferrable AS constraint_deferrable,
  con.condeferred AS constraint_initially_deferred,
  pg_catalog.pg_get_constraintdef(con.oid) AS definition
FROM pg_catalog.pg_constraint AS con
JOIN pg_catalog.pg_class AS rel_from
  ON rel_from.oid = con.conrelid
JOIN pg_catalog.pg_namespace AS nsp_from
  ON nsp_from.oid = rel_from.relnamespace
JOIN pg_catalog.pg_class AS rel_to
  ON rel_to.oid = con.confrelid
JOIN pg_catalog.pg_namespace AS nsp_to
  ON nsp_to.oid = rel_to.relnamespace
WHERE con.contype = 'f'
  AND (
    (nsp_from.nspname = 'public' AND rel_from.relname = 'access_grants')
    OR (nsp_from.nspname = 'public' AND rel_from.relname = 'profiles')
    OR (
      nsp_from.nspname = 'public'
      AND rel_from.relname = 'projects'
      AND con.conname IN (
        'projects_client_user_id_fkey',
        'projects_developer_user_id_fkey',
        'projects_employer_user_id_fkey'
      )
    )
    OR (nsp_from.nspname = 'public' AND rel_from.relname = 'project_assignments')
    OR (
      nsp_from.nspname = 'public'
      AND rel_from.relname = 'tasks'
      AND con.conname = 'tasks_assignee_user_id_fkey'
    )
    OR (nsp_from.nspname = 'public' AND rel_from.relname IN ('clients', 'employees', 'employers'))
    OR (
      nsp_from.nspname = 'public'
      AND rel_from.relname = 'leads'
      AND con.conname = 'leads_client_user_id_fkey'
    )
    OR (
      nsp_from.nspname = 'public'
      AND rel_from.relname = 'notifications'
      AND con.conname IN (
        'notifications_recipient_user_id_fkey',
        'notifications_actor_user_id_fkey'
      )
    )
    OR (
      nsp_from.nspname = 'public'
      AND rel_from.relname = 'email_outbox'
      AND con.conname = 'email_outbox_recipient_user_id_fkey'
    )
  )
ORDER BY referencing_table, constraint_name;

SELECT
  'C_access_grants_auth_fk'::text AS inspection_section,
  EXISTS (
    SELECT 1
    FROM pg_catalog.pg_constraint AS con
    WHERE con.conrelid = pg_catalog.to_regclass('public.access_grants')
      AND con.contype = 'f'
      AND con.confrelid = pg_catalog.to_regclass('auth.users')
      AND con.convalidated
      AND con.confdeltype = 'c'
      AND pg_catalog.pg_get_constraintdef(con.oid) ILIKE '%FOREIGN KEY (user_id)%REFERENCES auth.users%'
  ) AS auth_user_fk_valid,
  EXISTS (
    SELECT 1
    FROM pg_catalog.pg_constraint AS con
    WHERE con.conrelid = pg_catalog.to_regclass('public.access_grants')
      AND con.contype = 'f'
      AND con.confrelid = pg_catalog.to_regclass('public.profiles')
  ) AS profile_fk_present;

SELECT
  'C_profile_primary_key'::text AS inspection_section,
  con.conname AS constraint_name,
  con.contype,
  con.convalidated AS constraint_validated,
  con.condeferrable AS constraint_deferrable,
  con.condeferred AS constraint_initially_deferred,
  pg_catalog.pg_get_constraintdef(con.oid) AS definition,
  pg_catalog.format_type(att.atttypid, att.atttypmod) AS id_type,
  att.attnotnull AS id_not_null
FROM pg_catalog.pg_constraint AS con
JOIN pg_catalog.pg_attribute AS att
  ON att.attrelid = con.conrelid
 AND att.attname = 'id'
 AND NOT att.attisdropped
WHERE con.conrelid = pg_catalog.to_regclass('public.profiles')
  AND con.contype = 'p';

SELECT
  'C_key_column_types'::text AS inspection_section,
  nsp.nspname || '.' || rel.relname AS table_name,
  att.attname AS column_name,
  pg_catalog.format_type(att.atttypid, att.atttypmod) AS data_type,
  att.attnotnull AS not_null
FROM pg_catalog.pg_attribute AS att
JOIN pg_catalog.pg_class AS rel
  ON rel.oid = att.attrelid
JOIN pg_catalog.pg_namespace AS nsp
  ON nsp.oid = rel.relnamespace
WHERE att.attnum > 0
  AND NOT att.attisdropped
  AND (
    (nsp.nspname = 'public' AND rel.relname = 'profiles' AND att.attname = 'id')
    OR (nsp.nspname = 'public' AND rel.relname = 'access_grants' AND att.attname = 'user_id')
    OR (nsp.nspname = 'auth' AND rel.relname = 'users' AND att.attname = 'id')
  )
ORDER BY table_name, column_name;

-- D. Index compatibility.
SELECT
  'D_access_grants_unique_index'::text AS inspection_section,
  con.conname AS constraint_name,
  idx.relname AS index_name,
  i.indisunique AS is_unique,
  i.indisvalid AS is_valid,
  i.indisready AS is_ready,
  i.indislive AS is_live,
  (
    SELECT att.attname
    FROM pg_catalog.pg_attribute AS att
    WHERE att.attrelid = i.indrelid
      AND att.attnum = i.indkey[0]
  ) AS leading_column,
  (
    SELECT pg_catalog.string_agg(att.attname, ', ' ORDER BY cols.ordinality)
    FROM pg_catalog.unnest(i.indkey) WITH ORDINALITY AS cols(attnum, ordinality)
    JOIN pg_catalog.pg_attribute AS att
      ON att.attrelid = i.indrelid
     AND att.attnum = cols.attnum
    WHERE cols.attnum > 0
  ) AS index_columns,
  pg_catalog.pg_get_indexdef(i.indexrelid) AS definition
FROM pg_catalog.pg_constraint AS con
JOIN pg_catalog.pg_class AS idx
  ON idx.oid = con.conindid
JOIN pg_catalog.pg_index AS i
  ON i.indexrelid = con.conindid
WHERE con.conrelid = pg_catalog.to_regclass('public.access_grants')
  AND con.contype = 'u';

SELECT
  'D_relationship_indexes'::text AS inspection_section,
  n.nspname AS schema_name,
  t.relname AS table_name,
  idx.relname AS index_name,
  i.indisunique AS is_unique,
  i.indisprimary AS is_primary,
  i.indisvalid AS is_valid,
  i.indisready AS is_ready,
  i.indislive AS is_live,
  (
    SELECT att.attname
    FROM pg_catalog.pg_attribute AS att
    WHERE att.attrelid = i.indrelid
      AND att.attnum = i.indkey[0]
  ) AS leading_column,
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
    'profiles',
    'access_grants',
    'projects',
    'project_assignments',
    'tasks',
    'clients',
    'employees',
    'employers',
    'leads'
  )
ORDER BY t.relname, idx.relname;

-- E. Effective privileges, RLS flags, and policies.
SELECT
  'E_profile_delete_privileges'::text AS inspection_section,
  role_name,
  CASE
    WHEN role_name = 'PUBLIC' THEN EXISTS (
      SELECT 1
      FROM pg_catalog.pg_class AS c
      CROSS JOIN LATERAL pg_catalog.aclexplode(
        COALESCE(c.relacl, pg_catalog.acldefault('r', c.relowner))
      ) AS acl
      WHERE c.oid = pg_catalog.to_regclass('public.profiles')
        AND acl.grantee = 0
        AND acl.privilege_type = 'DELETE'
    )
    ELSE pg_catalog.has_table_privilege(role_name, 'public.profiles', 'DELETE')
  END AS can_delete_profiles
FROM (
  VALUES
    ('authenticated'),
    ('anon'),
    ('service_role'),
    ('postgres'),
    ('PUBLIC')
) AS roles(role_name)
ORDER BY role_name;

SELECT
  'E_access_grant_write_privileges'::text AS inspection_section,
  role_name,
  CASE
    WHEN role_name = 'PUBLIC' THEN EXISTS (
      SELECT 1
      FROM pg_catalog.pg_class AS c
      CROSS JOIN LATERAL pg_catalog.aclexplode(
        COALESCE(c.relacl, pg_catalog.acldefault('r', c.relowner))
      ) AS acl
      WHERE c.oid = pg_catalog.to_regclass('public.access_grants')
        AND acl.grantee = 0
        AND acl.privilege_type = 'INSERT'
    )
    ELSE pg_catalog.has_table_privilege(role_name, 'public.access_grants', 'INSERT')
  END AS can_insert_grants,
  CASE
    WHEN role_name = 'PUBLIC' THEN EXISTS (
      SELECT 1
      FROM pg_catalog.pg_class AS c
      CROSS JOIN LATERAL pg_catalog.aclexplode(
        COALESCE(c.relacl, pg_catalog.acldefault('r', c.relowner))
      ) AS acl
      WHERE c.oid = pg_catalog.to_regclass('public.access_grants')
        AND acl.grantee = 0
        AND acl.privilege_type = 'DELETE'
    )
    ELSE pg_catalog.has_table_privilege(role_name, 'public.access_grants', 'DELETE')
  END AS can_delete_grants
FROM (
  VALUES
    ('authenticated'),
    ('anon'),
    ('service_role'),
    ('postgres'),
    ('PUBLIC')
) AS roles(role_name)
ORDER BY role_name;

SELECT
  'E_rls_flags'::text AS inspection_section,
  n.nspname AS schema_name,
  c.relname AS table_name,
  pg_catalog.pg_get_userbyid(c.relowner) AS table_owner,
  c.relrowsecurity AS rls_enabled,
  c.relforcerowsecurity AS rls_forced
FROM pg_catalog.pg_class AS c
JOIN pg_catalog.pg_namespace AS n
  ON n.oid = c.relnamespace
WHERE n.nspname = 'public'
  AND c.relname IN ('profiles', 'access_grants')
ORDER BY c.relname;

SELECT
  'E_rls_policies'::text AS inspection_section,
  schemaname,
  tablename,
  policyname,
  permissive,
  roles,
  cmd,
  qual,
  with_check
FROM pg_catalog.pg_policies
WHERE schemaname = 'public'
  AND tablename IN ('profiles', 'access_grants')
ORDER BY tablename, policyname;

-- F. Relevant lifecycle triggers.
SELECT
  'F_lifecycle_triggers'::text AS inspection_section,
  n.nspname AS schema_name,
  c.relname AS table_name,
  t.tgname AS trigger_name,
  t.tgisinternal AS is_internal_trigger,
  CASE t.tgenabled
    WHEN 'O' THEN 'enabled_origin'
    WHEN 'D' THEN 'disabled'
    WHEN 'R' THEN 'enabled_replica'
    WHEN 'A' THEN 'enabled_always'
    ELSE t.tgenabled::text
  END AS enabled_status,
  CASE
    WHEN (t.tgtype & 2) = 2 THEN 'BEFORE'
    WHEN (t.tgtype & 64) = 64 THEN 'INSTEAD OF'
    ELSE 'AFTER'
  END AS timing,
  ARRAY_REMOVE(ARRAY[
    CASE WHEN (t.tgtype & 4) = 4 THEN 'INSERT' END,
    CASE WHEN (t.tgtype & 8) = 8 THEN 'DELETE' END,
    CASE WHEN (t.tgtype & 16) = 16 THEN 'UPDATE' END,
    CASE WHEN (t.tgtype & 32) = 32 THEN 'TRUNCATE' END
  ], NULL) AS events,
  CASE
    WHEN (t.tgtype & 1) = 1 THEN 'ROW'
    ELSE 'STATEMENT'
  END AS level,
  p.oid::regprocedure AS function_identity,
  pg_catalog.pg_get_triggerdef(t.oid, true) AS trigger_definition
FROM pg_catalog.pg_trigger AS t
JOIN pg_catalog.pg_class AS c
  ON c.oid = t.tgrelid
JOIN pg_catalog.pg_namespace AS n
  ON n.oid = c.relnamespace
JOIN pg_catalog.pg_proc AS p
  ON p.oid = t.tgfoid
WHERE NOT t.tgisinternal
  AND (
    (n.nspname = 'auth' AND c.relname = 'users' AND t.tgname = 'on_auth_user_created')
    OR (n.nspname = 'public' AND c.relname = 'profiles')
    OR (n.nspname = 'public' AND c.relname = 'access_grants')
    OR (
      n.nspname = 'public'
      AND c.relname = 'projects'
      AND t.tgname IN (
        'projects_guard_client_eligibility',
        'projects_guard_progress',
        'projects_delete_project_grants'
      )
    )
    OR (n.nspname = 'public' AND c.relname = 'project_assignments')
    OR (
      n.nspname = 'public'
      AND c.relname = 'tasks'
      AND t.tgname IN (
        'tasks_guard_developer_update',
        'tasks_sync_project_progress'
      )
    )
    OR (
      n.nspname = 'public'
      AND c.relname IN ('clients', 'employees', 'employers')
    )
  )
ORDER BY n.nspname, c.relname, t.tgname;

-- G. Relevant lifecycle function metadata.
SELECT
  'G_lifecycle_functions'::text AS inspection_section,
  proc.oid::regprocedure AS function_identity,
  pg_catalog.pg_get_userbyid(proc.proowner) AS owner,
  proc.prosecdef AS security_definer,
  (
    SELECT pg_catalog.btrim(pg_catalog.split_part(config_item, '=', 2))
    FROM pg_catalog.unnest(proc.proconfig) AS config_item
    WHERE pg_catalog.split_part(config_item, '=', 1) = 'search_path'
    LIMIT 1
  ) AS search_path,
  pg_catalog.has_function_privilege('postgres', proc.oid, 'EXECUTE') AS postgres_execute,
  pg_catalog.has_function_privilege('authenticated', proc.oid, 'EXECUTE') AS authenticated_execute,
  pg_catalog.has_function_privilege('anon', proc.oid, 'EXECUTE') AS anon_execute,
  pg_catalog.has_function_privilege('service_role', proc.oid, 'EXECUTE') AS service_role_execute,
  EXISTS (
    SELECT 1
    FROM pg_catalog.aclexplode(
      COALESCE(proc.proacl, pg_catalog.acldefault('f', proc.proowner))
    ) AS acl
    WHERE acl.grantee = 0
      AND acl.privilege_type = 'EXECUTE'
  ) AS public_execute
FROM pg_catalog.pg_proc AS proc
JOIN pg_catalog.pg_namespace AS nsp
  ON nsp.oid = proc.pronamespace
WHERE nsp.nspname = 'public'
  AND proc.proname IN (
    'handle_new_user',
    'profile_status',
    'app_role',
    'is_admin',
    'can_read_record',
    'is_project_member',
    'activate_invited_account',
    'profile_password_is_ready',
    'profiles_guard_account_access',
    'profiles_guard_role_satellites',
    'satellite_guard_profile_role',
    'access_grants_limit_recipient',
    'access_grants_require_project',
    'projects_guard_client_eligibility',
    'projects_delete_project_grants',
    'reassign_project_client',
    'reassign_project_client_expected',
    'clear_project_client',
    'revoke_project_access'
  )
ORDER BY function_identity;

-- H. Final readiness summary.
-- Catalog inspection cannot establish concurrency safety.
WITH grant_counts AS (
  SELECT
    count(*) FILTER (WHERE profiles.id IS NULL) AS orphan_grant_count
  FROM public.access_grants
  LEFT JOIN public.profiles
    ON profiles.id = access_grants.user_id
),
auth_fk AS (
  SELECT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_constraint AS con
    WHERE con.conrelid = pg_catalog.to_regclass('public.access_grants')
      AND con.contype = 'f'
      AND con.confrelid = pg_catalog.to_regclass('auth.users')
      AND con.convalidated
      AND con.confdeltype = 'c'
      AND pg_catalog.pg_get_constraintdef(con.oid) ILIKE '%FOREIGN KEY (user_id)%REFERENCES auth.users%'
  ) AS auth_fk_valid
),
profile_fk AS (
  SELECT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_constraint AS con
    WHERE con.conrelid = pg_catalog.to_regclass('public.access_grants')
      AND con.contype = 'f'
      AND con.confrelid = pg_catalog.to_regclass('public.profiles')
  ) AS profile_fk_present
),
profile_pk AS (
  SELECT EXISTS (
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
  ) AS profile_pk_compatible
),
grant_user_id AS (
  SELECT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_attribute AS att
    WHERE att.attrelid = pg_catalog.to_regclass('public.access_grants')
      AND att.attname = 'user_id'
      AND NOT att.attisdropped
      AND att.atttypid = 'uuid'::regtype
      AND att.attnotnull
  ) AS grant_user_id_compatible
),
supporting_index AS (
  SELECT EXISTS (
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
  ) AS supporting_index_available
)
SELECT
  'H_readiness_summary'::text AS inspection_section,
  current_database() AS database_name,
  current_user AS database_user,
  current_setting('transaction_read_only') AS transaction_read_only,
  grant_counts.orphan_grant_count,
  auth_fk.auth_fk_valid AS existing_auth_fk_valid,
  profile_pk.profile_pk_compatible,
  grant_user_id.grant_user_id_compatible,
  supporting_index.supporting_index_available,
  profile_fk.profile_fk_present AS existing_profile_fk_present,
  (
    NOT auth_fk.auth_fk_valid
    OR NOT profile_pk.profile_pk_compatible
    OR NOT grant_user_id.grant_user_id_compatible
    OR NOT supporting_index.supporting_index_available
  ) AS structural_installation_blocker,
  false AS concurrency_safety_assessed,
  CASE
    WHEN NOT auth_fk.auth_fk_valid
      OR NOT profile_pk.profile_pk_compatible
      OR NOT grant_user_id.grant_user_id_compatible
      OR NOT supporting_index.supporting_index_available
    THEN 'BLOCKED_BY_SCHEMA_MISMATCH'
    WHEN profile_fk.profile_fk_present
    THEN 'ALREADY_PRESENT_REVIEW_REQUIRED'
    WHEN grant_counts.orphan_grant_count > 0
    THEN 'BLOCKED_BY_ORPHAN_GRANTS'
    ELSE 'READY_FOR_IMPLEMENTATION_REVIEW'
  END AS readiness_status
FROM grant_counts, auth_fk, profile_fk, profile_pk, grant_user_id, supporting_index;

ROLLBACK;
