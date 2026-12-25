-- Read-only inspection of project client-write privileges, relationship
-- functions, foreign keys, and triggers.
-- Run this by hand against freelance_crm_concurrency_test as postgres.
-- It does not insert, update, delete, grant, revoke, or alter any object.
-- It does not execute trigger functions.
-- Do not run it against the working postgres database or a hosted project.

BEGIN READ ONLY;

DO $guard$
BEGIN
  IF current_database() IS DISTINCT FROM 'freelance_crm_concurrency_test'
    OR current_user IS DISTINCT FROM 'postgres'
  THEN
    RAISE EXCEPTION
      'Inspection refused: expected database freelance_crm_concurrency_test as postgres. current_database=%, current_user=%',
      current_database(),
      current_user;
  END IF;
END
$guard$;

-- 1. Database identity and transaction read-only status.
SELECT
  '01_database_identity'::text AS inspection_section,
  current_database() AS database_name,
  current_user AS db_user,
  session_user AS session_user_name,
  current_setting('transaction_read_only') AS transaction_read_only,
  current_setting('transaction_isolation') AS transaction_isolation,
  current_setting('server_version') AS server_version,
  pg_catalog.to_regclass('public.projects') IS NOT NULL AS projects_table_exists;

-- 2. Projects table ownership and RLS configuration.
SELECT
  '02_projects_table_ownership_rls'::text AS inspection_section,
  n.nspname AS schema_name,
  c.relname AS table_name,
  pg_catalog.pg_get_userbyid(c.relowner) AS table_owner,
  c.relkind AS relkind,
  c.relrowsecurity AS rls_enabled,
  c.relforcerowsecurity AS rls_forced,
  c.relacl IS NULL AS table_acl_is_default
FROM pg_catalog.pg_class AS c
JOIN pg_catalog.pg_namespace AS n
  ON n.oid = c.relnamespace
WHERE n.nspname = 'public'
  AND c.relname = 'projects';

-- 3. Raw table ACLs.
SELECT
  '03_raw_table_acl'::text AS inspection_section,
  n.nspname AS schema_name,
  c.relname AS table_name,
  c.relacl::text AS raw_table_acl,
  pg_catalog.acldefault('r', c.relowner)::text AS default_table_acl_if_null
FROM pg_catalog.pg_class AS c
JOIN pg_catalog.pg_namespace AS n
  ON n.oid = c.relnamespace
WHERE n.nspname = 'public'
  AND c.relname = 'projects';

SELECT
  '03_expanded_table_acl'::text AS inspection_section,
  CASE
    WHEN acl.grantee = 0 THEN 'PUBLIC'
    ELSE pg_catalog.pg_get_userbyid(acl.grantee)
  END AS grantee,
  pg_catalog.pg_get_userbyid(acl.grantor) AS grantor,
  acl.privilege_type,
  acl.is_grantable,
  c.relacl IS NULL AS expanded_from_default_acl
FROM pg_catalog.pg_class AS c
JOIN pg_catalog.pg_namespace AS n
  ON n.oid = c.relnamespace
CROSS JOIN LATERAL pg_catalog.aclexplode(
  COALESCE(c.relacl, pg_catalog.acldefault('r', c.relowner))
) AS acl
WHERE n.nspname = 'public'
  AND c.relname = 'projects'
ORDER BY grantee, acl.privilege_type;

-- 4. Raw column ACLs.
SELECT
  '04_raw_column_acl'::text AS inspection_section,
  a.attnum,
  a.attname AS column_name,
  pg_catalog.format_type(a.atttypid, a.atttypmod) AS data_type,
  a.attacl::text AS raw_column_acl,
  a.attacl IS NULL AS column_acl_is_absent
FROM pg_catalog.pg_attribute AS a
WHERE a.attrelid = pg_catalog.to_regclass('public.projects')
  AND a.attnum > 0
  AND NOT a.attisdropped
ORDER BY a.attnum;

SELECT
  '04_expanded_column_acl'::text AS inspection_section,
  a.attname AS column_name,
  CASE
    WHEN acl.grantee = 0 THEN 'PUBLIC'
    ELSE pg_catalog.pg_get_userbyid(acl.grantee)
  END AS grantee,
  pg_catalog.pg_get_userbyid(acl.grantor) AS grantor,
  acl.privilege_type,
  acl.is_grantable
FROM pg_catalog.pg_attribute AS a
CROSS JOIN LATERAL pg_catalog.aclexplode(a.attacl) AS acl
WHERE a.attrelid = pg_catalog.to_regclass('public.projects')
  AND a.attnum > 0
  AND NOT a.attisdropped
  AND a.attacl IS NOT NULL
ORDER BY a.attname, grantee, acl.privilege_type;

-- 5. Effective table privileges for anon, authenticated, service_role and postgres.
SELECT
  '05_role_existence'::text AS inspection_section,
  wanted.role_name,
  r.oid IS NOT NULL AS role_exists,
  r.rolinherit,
  r.rolsuper,
  r.rolbypassrls,
  r.rolcanlogin
FROM (
  VALUES
    ('anon'),
    ('authenticated'),
    ('service_role'),
    ('postgres')
) AS wanted(role_name)
LEFT JOIN pg_catalog.pg_roles AS r
  ON r.rolname = wanted.role_name
ORDER BY wanted.role_name;

SELECT
  '05_effective_table_privileges'::text AS inspection_section,
  r.rolname AS role_name,
  pg_catalog.has_table_privilege(r.oid, c.oid, 'SELECT') AS table_select,
  pg_catalog.has_table_privilege(r.oid, c.oid, 'INSERT') AS table_insert,
  pg_catalog.has_table_privilege(r.oid, c.oid, 'UPDATE') AS table_update,
  pg_catalog.has_table_privilege(r.oid, c.oid, 'DELETE') AS table_delete,
  pg_catalog.has_table_privilege(r.oid, c.oid, 'TRUNCATE') AS table_truncate,
  pg_catalog.has_table_privilege(r.oid, c.oid, 'REFERENCES') AS table_references,
  pg_catalog.has_table_privilege(r.oid, c.oid, 'TRIGGER') AS table_trigger,
  pg_catalog.has_any_column_privilege(r.oid, c.oid, 'SELECT') AS any_column_select,
  pg_catalog.has_any_column_privilege(r.oid, c.oid, 'INSERT') AS any_column_insert,
  pg_catalog.has_any_column_privilege(r.oid, c.oid, 'UPDATE') AS any_column_update,
  pg_catalog.has_any_column_privilege(r.oid, c.oid, 'REFERENCES') AS any_column_references
FROM pg_catalog.pg_roles AS r
CROSS JOIN pg_catalog.pg_class AS c
WHERE r.rolname IN ('anon', 'authenticated', 'service_role', 'postgres')
  AND c.oid = pg_catalog.to_regclass('public.projects')
ORDER BY r.rolname;

-- 6. Effective UPDATE privileges for every projects column.
SELECT
  '06_effective_column_update'::text AS inspection_section,
  r.rolname AS role_name,
  a.attnum,
  a.attname AS column_name,
  pg_catalog.has_column_privilege(r.oid, a.attrelid, a.attnum, 'UPDATE') AS effective_column_update,
  pg_catalog.has_column_privilege(r.oid, a.attrelid, a.attnum, 'SELECT') AS effective_column_select,
  pg_catalog.has_column_privilege(r.oid, a.attrelid, a.attnum, 'INSERT') AS effective_column_insert
FROM pg_catalog.pg_roles AS r
CROSS JOIN pg_catalog.pg_attribute AS a
WHERE r.rolname IN ('anon', 'authenticated', 'service_role', 'postgres')
  AND a.attrelid = pg_catalog.to_regclass('public.projects')
  AND a.attnum > 0
  AND NOT a.attisdropped
ORDER BY r.rolname, a.attnum;

-- 7. Explicit column-level UPDATE grants.
SELECT
  '07_explicit_column_update_grants'::text AS inspection_section,
  a.attname AS column_name,
  CASE
    WHEN acl.grantee = 0 THEN 'PUBLIC'
    ELSE pg_catalog.pg_get_userbyid(acl.grantee)
  END AS grantee,
  pg_catalog.pg_get_userbyid(acl.grantor) AS grantor,
  acl.privilege_type,
  acl.is_grantable
FROM pg_catalog.pg_attribute AS a
CROSS JOIN LATERAL pg_catalog.aclexplode(a.attacl) AS acl
WHERE a.attrelid = pg_catalog.to_regclass('public.projects')
  AND a.attnum > 0
  AND NOT a.attisdropped
  AND a.attacl IS NOT NULL
  AND acl.privilege_type = 'UPDATE'
ORDER BY a.attname, grantee;

SELECT
  '07_explicit_column_update_grant_summary'::text AS inspection_section,
  EXISTS (
    SELECT 1
    FROM pg_catalog.pg_attribute AS a
    WHERE a.attrelid = pg_catalog.to_regclass('public.projects')
      AND a.attnum > 0
      AND NOT a.attisdropped
      AND a.attacl IS NOT NULL
  ) AS any_explicit_column_acl_exists,
  EXISTS (
    SELECT 1
    FROM pg_catalog.pg_attribute AS a
    CROSS JOIN LATERAL pg_catalog.aclexplode(a.attacl) AS acl
    WHERE a.attrelid = pg_catalog.to_regclass('public.projects')
      AND a.attnum > 0
      AND NOT a.attisdropped
      AND a.attacl IS NOT NULL
      AND acl.privilege_type = 'UPDATE'
  ) AS any_explicit_column_update_grant_exists;

-- 8. PUBLIC privileges, including default ACL behaviour.
SELECT
  '08_public_table_acl'::text AS inspection_section,
  CASE
    WHEN acl.grantee = 0 THEN 'PUBLIC'
    ELSE pg_catalog.pg_get_userbyid(acl.grantee)
  END AS grantee,
  acl.privilege_type,
  acl.is_grantable,
  c.relacl IS NULL AS expanded_from_default_acl
FROM pg_catalog.pg_class AS c
CROSS JOIN LATERAL pg_catalog.aclexplode(
  COALESCE(c.relacl, pg_catalog.acldefault('r', c.relowner))
) AS acl
WHERE c.oid = pg_catalog.to_regclass('public.projects')
  AND acl.grantee = 0
ORDER BY acl.privilege_type;

SELECT
  '08_public_column_acl'::text AS inspection_section,
  a.attname AS column_name,
  acl.privilege_type,
  acl.is_grantable
FROM pg_catalog.pg_attribute AS a
CROSS JOIN LATERAL pg_catalog.aclexplode(a.attacl) AS acl
WHERE a.attrelid = pg_catalog.to_regclass('public.projects')
  AND a.attnum > 0
  AND NOT a.attisdropped
  AND a.attacl IS NOT NULL
  AND acl.grantee = 0
ORDER BY a.attname, acl.privilege_type;

SELECT
  '08_default_acl_behaviour'::text AS inspection_section,
  pg_catalog.pg_get_userbyid(d.defaclrole) AS default_acl_owner,
  COALESCE(n.nspname, '') AS schema_name,
  d.defaclobjtype AS object_type,
  CASE
    WHEN acl.grantee = 0 THEN 'PUBLIC'
    ELSE pg_catalog.pg_get_userbyid(acl.grantee)
  END AS grantee,
  acl.privilege_type,
  acl.is_grantable
FROM pg_catalog.pg_default_acl AS d
LEFT JOIN pg_catalog.pg_namespace AS n
  ON n.oid = d.defaclnamespace
CROSS JOIN LATERAL pg_catalog.aclexplode(d.defaclacl) AS acl
WHERE d.defaclnamespace IN (0, COALESCE(pg_catalog.to_regnamespace('public'), 0))
  AND d.defaclobjtype IN ('r', 'f', 'n')
ORDER BY default_acl_owner, schema_name, object_type, grantee, acl.privilege_type;

SELECT
  '08_public_schema_acl'::text AS inspection_section,
  n.nspname AS schema_name,
  n.nspacl::text AS raw_schema_acl,
  CASE
    WHEN acl.grantee = 0 THEN 'PUBLIC'
    ELSE pg_catalog.pg_get_userbyid(acl.grantee)
  END AS grantee,
  acl.privilege_type,
  acl.is_grantable
FROM pg_catalog.pg_namespace AS n
CROSS JOIN LATERAL pg_catalog.aclexplode(
  COALESCE(n.nspacl, pg_catalog.acldefault('n', n.nspowner))
) AS acl
WHERE n.nspname = 'public'
  AND acl.grantee = 0
ORDER BY acl.privilege_type;

-- 9. Direct and inherited role memberships.
SELECT
  '09_direct_role_memberships'::text AS inspection_section,
  member_role.rolname AS member_role,
  granted_role.rolname AS granted_role,
  grantor_role.rolname AS grantor,
  m.admin_option,
  m.inherit_option,
  m.set_option
FROM pg_catalog.pg_auth_members AS m
JOIN pg_catalog.pg_roles AS granted_role
  ON granted_role.oid = m.roleid
JOIN pg_catalog.pg_roles AS member_role
  ON member_role.oid = m.member
JOIN pg_catalog.pg_roles AS grantor_role
  ON grantor_role.oid = m.grantor
WHERE member_role.rolname IN ('anon', 'authenticated', 'service_role', 'postgres', 'authenticator')
   OR granted_role.rolname IN ('anon', 'authenticated', 'service_role', 'postgres', 'authenticator')
ORDER BY member_role.rolname, granted_role.rolname;

SELECT
  '09_inherited_role_memberships'::text AS inspection_section,
  member_role.rolname AS member_role,
  granted_role.rolname AS granted_role,
  pg_catalog.pg_has_role(member_role.oid, granted_role.oid, 'MEMBER') AS is_member,
  pg_catalog.pg_has_role(member_role.oid, granted_role.oid, 'USAGE') AS inherits_privileges,
  pg_catalog.pg_has_role(member_role.oid, granted_role.oid, 'SET') AS can_set_role
FROM pg_catalog.pg_roles AS member_role
CROSS JOIN pg_catalog.pg_roles AS granted_role
WHERE member_role.rolname IN ('anon', 'authenticated', 'service_role', 'postgres', 'authenticator')
  AND granted_role.rolname IN ('anon', 'authenticated', 'service_role', 'postgres', 'authenticator')
  AND member_role.oid IS DISTINCT FROM granted_role.oid
ORDER BY member_role.rolname, granted_role.rolname;

-- 10. Relevant role inheritance and SET ROLE capabilities.
SELECT
  '10_role_inheritance_and_set_role'::text AS inspection_section,
  r.rolname AS role_name,
  r.rolinherit,
  r.rolsuper,
  r.rolbypassrls,
  r.rolcanlogin,
  pg_catalog.pg_has_role(r.oid, 'authenticated', 'USAGE') AS inherits_authenticated,
  pg_catalog.pg_has_role(r.oid, 'service_role', 'USAGE') AS inherits_service_role,
  pg_catalog.pg_has_role(r.oid, 'postgres', 'USAGE') AS inherits_postgres,
  pg_catalog.pg_has_role(r.oid, 'authenticated', 'SET') AS can_set_role_authenticated,
  pg_catalog.pg_has_role(r.oid, 'service_role', 'SET') AS can_set_role_service_role,
  pg_catalog.pg_has_role(r.oid, 'postgres', 'SET') AS can_set_role_postgres
FROM pg_catalog.pg_roles AS r
WHERE r.rolname IN ('anon', 'authenticated', 'service_role', 'postgres', 'authenticator')
ORDER BY r.rolname;

-- 11. Schema ownership.
SELECT
  '11_schema_ownership'::text AS inspection_section,
  n.nspname AS schema_name,
  pg_catalog.pg_get_userbyid(n.nspowner) AS schema_owner,
  n.nspacl::text AS raw_schema_acl,
  n.nspacl IS NULL AS schema_acl_is_default
FROM pg_catalog.pg_namespace AS n
WHERE n.nspname IN ('public', 'auth', 'pg_catalog')
ORDER BY n.nspname;

SELECT
  '11_expanded_schema_acl'::text AS inspection_section,
  n.nspname AS schema_name,
  CASE
    WHEN acl.grantee = 0 THEN 'PUBLIC'
    ELSE pg_catalog.pg_get_userbyid(acl.grantee)
  END AS grantee,
  pg_catalog.pg_get_userbyid(acl.grantor) AS grantor,
  acl.privilege_type,
  acl.is_grantable
FROM pg_catalog.pg_namespace AS n
CROSS JOIN LATERAL pg_catalog.aclexplode(
  COALESCE(n.nspacl, pg_catalog.acldefault('n', n.nspowner))
) AS acl
WHERE n.nspname = 'public'
ORDER BY grantee, acl.privilege_type;

-- 12. Effective schema USAGE and CREATE privileges.
SELECT
  '12_effective_schema_privileges'::text AS inspection_section,
  r.rolname AS role_name,
  n.nspname AS schema_name,
  pg_catalog.has_schema_privilege(r.oid, n.oid, 'USAGE') AS schema_usage,
  pg_catalog.has_schema_privilege(r.oid, n.oid, 'CREATE') AS schema_create
FROM pg_catalog.pg_roles AS r
CROSS JOIN pg_catalog.pg_namespace AS n
WHERE r.rolname IN ('anon', 'authenticated', 'service_role', 'postgres')
  AND n.nspname IN ('public', 'auth')
ORDER BY n.nspname, r.rolname;

SELECT
  '12_public_schema_create_from_acl'::text AS inspection_section,
  CASE
    WHEN acl.grantee = 0 THEN 'PUBLIC'
    ELSE pg_catalog.pg_get_userbyid(acl.grantee)
  END AS grantee,
  acl.privilege_type,
  acl.is_grantable
FROM pg_catalog.pg_namespace AS n
CROSS JOIN LATERAL pg_catalog.aclexplode(
  COALESCE(n.nspacl, pg_catalog.acldefault('n', n.nspowner))
) AS acl
WHERE n.nspname = 'public'
  AND acl.privilege_type = 'CREATE'
ORDER BY grantee;

-- 13. Existing project RLS policies.
SELECT
  '13_project_rls_policies'::text AS inspection_section,
  pol.polname AS policy_name,
  pol.polcmd AS command,
  pol.polpermissive AS permissive,
  ARRAY(
    SELECT CASE
      WHEN role_oid = 0 THEN 'PUBLIC'
      ELSE pg_catalog.pg_get_userbyid(role_oid)
    END
    FROM unnest(pol.polroles) AS role_oid
    ORDER BY 1
  ) AS policy_roles,
  pg_catalog.pg_get_expr(pol.polqual, pol.polrelid) AS using_expression,
  pg_catalog.pg_get_expr(pol.polwithcheck, pol.polrelid) AS with_check_expression
FROM pg_catalog.pg_policy AS pol
WHERE pol.polrelid = pg_catalog.to_regclass('public.projects')
ORDER BY pol.polname;

-- Relationship functions: exact signatures, overloads, owner, security mode,
-- search_path only, EXECUTE privileges, and PUBLIC EXECUTE.
SELECT
  '14_relationship_function_signatures'::text AS inspection_section,
  wanted.signature,
  proc.oid IS NOT NULL AS function_exists,
  proc.oid::regprocedure AS resolved_signature,
  pg_catalog.pg_get_userbyid(proc.proowner) AS function_owner,
  CASE
    WHEN proc.oid IS NULL THEN NULL
    WHEN proc.prosecdef THEN 'SECURITY DEFINER'
    ELSE 'SECURITY INVOKER'
  END AS security_mode,
  (
    SELECT pg_catalog.btrim(pg_catalog.split_part(config_item, '=', 2))
    FROM unnest(proc.proconfig) AS config_item
    WHERE pg_catalog.split_part(config_item, '=', 1) = 'search_path'
    LIMIT 1
  ) AS search_path,
  EXISTS (
    SELECT 1
    FROM unnest(proc.proconfig) AS config_item
    WHERE pg_catalog.split_part(config_item, '=', 1) IS DISTINCT FROM 'search_path'
  ) AS has_non_search_path_config,
  proc.proacl::text AS raw_function_acl,
  proc.proacl IS NULL AS function_acl_is_default
FROM (
  VALUES
    ('public.reassign_project_client(text,uuid)'),
    ('public.reassign_project_client_expected(text,uuid,uuid)'),
    ('public.clear_project_client(text,uuid)'),
    ('public.revoke_project_access(text,uuid,boolean)'),
    ('public.is_admin()'),
    ('public.can_read_record(text,text)'),
    ('public.projects_guard_client_eligibility()')
) AS wanted(signature)
LEFT JOIN pg_catalog.pg_proc AS proc
  ON proc.oid = pg_catalog.to_regprocedure(wanted.signature)
ORDER BY wanted.signature;

SELECT
  '14_relationship_function_execute_privileges'::text AS inspection_section,
  wanted.signature,
  r.rolname AS role_name,
  CASE
    WHEN proc.oid IS NULL THEN NULL
    ELSE pg_catalog.has_function_privilege(r.oid, proc.oid, 'EXECUTE')
  END AS effective_execute
FROM (
  VALUES
    ('public.reassign_project_client(text,uuid)'),
    ('public.reassign_project_client_expected(text,uuid,uuid)'),
    ('public.clear_project_client(text,uuid)'),
    ('public.revoke_project_access(text,uuid,boolean)'),
    ('public.is_admin()'),
    ('public.can_read_record(text,text)'),
    ('public.projects_guard_client_eligibility()')
) AS wanted(signature)
LEFT JOIN pg_catalog.pg_proc AS proc
  ON proc.oid = pg_catalog.to_regprocedure(wanted.signature)
CROSS JOIN pg_catalog.pg_roles AS r
WHERE r.rolname IN ('anon', 'authenticated', 'service_role', 'postgres')
ORDER BY wanted.signature, r.rolname;

SELECT
  '14_relationship_function_public_execute'::text AS inspection_section,
  wanted.signature,
  proc.oid IS NOT NULL AS function_exists,
  proc.proacl IS NULL AS function_acl_is_default,
  CASE
    WHEN proc.oid IS NULL THEN NULL
    ELSE EXISTS (
      SELECT 1
      FROM pg_catalog.aclexplode(
        COALESCE(proc.proacl, pg_catalog.acldefault('f', proc.proowner))
      ) AS acl
      WHERE acl.grantee = 0
        AND acl.privilege_type = 'EXECUTE'
    )
  END AS public_execute_granted
FROM (
  VALUES
    ('public.reassign_project_client(text,uuid)'),
    ('public.reassign_project_client_expected(text,uuid,uuid)'),
    ('public.clear_project_client(text,uuid)'),
    ('public.revoke_project_access(text,uuid,boolean)'),
    ('public.is_admin()'),
    ('public.can_read_record(text,text)'),
    ('public.projects_guard_client_eligibility()')
) AS wanted(signature)
LEFT JOIN pg_catalog.pg_proc AS proc
  ON proc.oid = pg_catalog.to_regprocedure(wanted.signature)
ORDER BY wanted.signature;

SELECT
  '14_relationship_function_overloads'::text AS inspection_section,
  n.nspname AS schema_name,
  proc.proname AS function_name,
  pg_catalog.pg_get_function_identity_arguments(proc.oid) AS identity_arguments,
  proc.oid::regprocedure AS resolved_signature,
  pg_catalog.pg_get_userbyid(proc.proowner) AS function_owner,
  CASE
    WHEN proc.prosecdef THEN 'SECURITY DEFINER'
    ELSE 'SECURITY INVOKER'
  END AS security_mode
FROM pg_catalog.pg_proc AS proc
JOIN pg_catalog.pg_namespace AS n
  ON n.oid = proc.pronamespace
WHERE n.nspname = 'public'
  AND proc.proname IN (
    'reassign_project_client',
    'reassign_project_client_expected',
    'clear_project_client',
    'revoke_project_access',
    'is_admin',
    'can_read_record',
    'projects_guard_client_eligibility'
  )
ORDER BY proc.proname, identity_arguments;

SELECT
  '14_authorization_helper_configuration'::text AS inspection_section,
  proc.oid::regprocedure AS resolved_signature,
  pg_catalog.pg_get_userbyid(proc.proowner) AS function_owner,
  CASE
    WHEN proc.prosecdef THEN 'SECURITY DEFINER'
    ELSE 'SECURITY INVOKER'
  END AS security_mode,
  (
    SELECT pg_catalog.btrim(pg_catalog.split_part(config_item, '=', 2))
    FROM unnest(proc.proconfig) AS config_item
    WHERE pg_catalog.split_part(config_item, '=', 1) = 'search_path'
    LIMIT 1
  ) AS search_path,
  proc.provolatile AS volatility,
  proc.proacl::text AS raw_function_acl
FROM pg_catalog.pg_proc AS proc
WHERE proc.oid IN (
  pg_catalog.to_regprocedure('public.is_admin()'),
  pg_catalog.to_regprocedure('public.can_read_record(text,text)'),
  pg_catalog.to_regprocedure('public.app_role()'),
  pg_catalog.to_regprocedure('public.profile_status()'),
  pg_catalog.to_regprocedure('public.is_project_member(text)')
)
ORDER BY resolved_signature;

-- Foreign keys involving the relationship tables.
SELECT
  '15_foreign_keys'::text AS inspection_section,
  con.conname AS constraint_name,
  nsp_from.nspname || '.' || rel_from.relname AS referencing_table,
  (
    SELECT pg_catalog.string_agg(att.attname, ', ' ORDER BY cols.ordinality)
    FROM unnest(con.conkey) WITH ORDINALITY AS cols(attnum, ordinality)
    JOIN pg_catalog.pg_attribute AS att
      ON att.attrelid = con.conrelid
     AND att.attnum = cols.attnum
  ) AS referencing_columns,
  nsp_to.nspname || '.' || rel_to.relname AS referenced_table,
  (
    SELECT pg_catalog.string_agg(att.attname, ', ' ORDER BY cols.ordinality)
    FROM unnest(con.confkey) WITH ORDINALITY AS cols(attnum, ordinality)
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
  END AS update_action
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
    (nsp_from.nspname = 'public' AND rel_from.relname IN (
      'projects', 'profiles', 'project_assignments', 'access_grants', 'tasks'
    ))
    OR (nsp_to.nspname = 'public' AND rel_to.relname IN (
      'projects', 'profiles', 'project_assignments', 'access_grants', 'tasks'
    ))
    OR (nsp_from.nspname = 'auth' AND rel_from.relname = 'users')
    OR (nsp_to.nspname = 'auth' AND rel_to.relname = 'users')
  )
ORDER BY referencing_table, constraint_name;

-- Triggers on the relationship tables. Catalog rows only; functions are not executed.
SELECT
  '16_triggers'::text AS inspection_section,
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
WHERE (
    (n.nspname = 'public' AND c.relname IN (
      'projects', 'profiles', 'project_assignments', 'access_grants', 'tasks'
    ))
    OR (n.nspname = 'auth' AND c.relname = 'users')
  )
ORDER BY n.nspname, c.relname, t.tgisinternal, t.tgname;

-- Installation prerequisite findings. These rows report the current baseline.
-- They do not raise merely because a vulnerable privilege is present.
SELECT
  '17_installation_prerequisite_findings'::text AS inspection_section,
  pg_catalog.has_table_privilege('authenticated', 'public.projects', 'UPDATE')
    AS authenticated_has_table_update,
  pg_catalog.has_column_privilege('authenticated', 'public.projects', 'client_user_id', 'UPDATE')
    AS authenticated_has_client_user_id_update,
  pg_catalog.has_column_privilege('service_role', 'public.projects', 'client_user_id', 'UPDATE')
    AS service_role_has_client_user_id_update,
  EXISTS (
    SELECT 1
    FROM pg_catalog.pg_class AS c
    CROSS JOIN LATERAL pg_catalog.aclexplode(
      COALESCE(c.relacl, pg_catalog.acldefault('r', c.relowner))
    ) AS acl
    WHERE c.oid = pg_catalog.to_regclass('public.projects')
      AND acl.grantee = 0
      AND acl.privilege_type = 'UPDATE'
  ) AS public_table_acl_grants_update,
  EXISTS (
    SELECT 1
    FROM pg_catalog.pg_attribute AS a
    CROSS JOIN LATERAL pg_catalog.aclexplode(a.attacl) AS acl
    WHERE a.attrelid = pg_catalog.to_regclass('public.projects')
      AND a.attname = 'client_user_id'
      AND a.attacl IS NOT NULL
      AND acl.grantee = 0
      AND acl.privilege_type = 'UPDATE'
  ) AS public_column_acl_grants_client_user_id_update,
  EXISTS (
    SELECT 1
    FROM pg_catalog.pg_roles AS granted_role
    WHERE granted_role.rolname IS DISTINCT FROM 'authenticated'
      AND pg_catalog.pg_has_role('authenticated', granted_role.oid, 'USAGE')
      AND pg_catalog.has_table_privilege(granted_role.oid, 'public.projects', 'UPDATE')
  ) AS authenticated_inherits_role_with_table_update,
  EXISTS (
    SELECT 1
    FROM pg_catalog.pg_attribute AS a
    CROSS JOIN LATERAL pg_catalog.aclexplode(a.attacl) AS acl
    JOIN pg_catalog.pg_roles AS r
      ON r.oid = acl.grantee
    WHERE a.attrelid = pg_catalog.to_regclass('public.projects')
      AND a.attnum > 0
      AND NOT a.attisdropped
      AND a.attacl IS NOT NULL
      AND acl.privilege_type = 'UPDATE'
      AND r.rolname = 'authenticated'
  ) AS authenticated_has_explicit_column_update_grant,
  pg_catalog.has_schema_privilege('authenticated', 'public', 'CREATE')
    AS authenticated_can_create_in_public,
  pg_catalog.has_schema_privilege('anon', 'public', 'CREATE')
    AS anon_can_create_in_public,
  pg_catalog.has_schema_privilege('service_role', 'public', 'CREATE')
    AS service_role_can_create_in_public,
  EXISTS (
    SELECT 1
    FROM pg_catalog.pg_namespace AS n
    CROSS JOIN LATERAL pg_catalog.aclexplode(
      COALESCE(n.nspacl, pg_catalog.acldefault('n', n.nspowner))
    ) AS acl
    WHERE n.nspname = 'public'
      AND acl.grantee = 0
      AND acl.privilege_type = 'CREATE'
  ) AS public_schema_acl_grants_create,
  pg_catalog.to_regprocedure('public.reassign_project_client(text,uuid)') IS NOT NULL
    AS reassign_project_client_exists,
  pg_catalog.to_regprocedure('public.reassign_project_client_expected(text,uuid,uuid)') IS NOT NULL
    AS reassign_project_client_expected_exists,
  pg_catalog.to_regprocedure('public.clear_project_client(text,uuid)') IS NOT NULL
    AS clear_project_client_exists,
  pg_catalog.to_regprocedure('public.revoke_project_access(text,uuid,boolean)') IS NOT NULL
    AS revoke_project_access_exists,
  EXISTS (
    SELECT 1
    FROM pg_catalog.pg_trigger AS t
    WHERE t.tgrelid = pg_catalog.to_regclass('public.projects')
      AND t.tgname = 'projects_guard_client_eligibility'
      AND NOT t.tgisinternal
      AND t.tgenabled <> 'D'
  ) AS eligibility_trigger_exists_and_enabled;

ROLLBACK;
