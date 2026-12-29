#!/usr/bin/env python3
"""Read-only catalog comparison for the local working and disposable databases.

This script does not modify either database. It never selects a database from
the environment, and it never connects to a hosted project.

--atomic-project-save remains the pre-install mode: the working database must
not contain save_project_atomic. --atomic-project-save-installed is the
explicit post-install mode: the working database must contain the approved
save_project_atomic definition. --relationship-integrity-installed is the
explicit Phase 12 post-install mode: both databases must contain the approved
lead-project linking RPCs, atomic project creation, and the project INSERT
column restrictions. --public-tracking-installed is the explicit Phase 13B
post-install mode: both databases must contain the approved public visibility
contract, hash-only tracking links, restricted reader, and abuse limiter.
--messaging-installed is the explicit Phase 14 post-install mode: both
databases must contain the approved conversation, membership, and messaging
authorization objects.
"""

from __future__ import annotations

import hashlib
import json
import re
import subprocess
import sys
from pathlib import Path

CONTAINER = "supabase_db_freelance-crm-local"
DB_USER = "postgres"
SOURCE_DB = "postgres"
DEST_DB = "freelance_crm_concurrency_test"
TIMEOUT_SECONDS = 60
SCRIPT_DIR = Path(__file__).resolve().parent
HARDENING_SQL = SCRIPT_DIR / "project_client_write_security.sql"
ELIGIBILITY_SQL = SCRIPT_DIR / "project_client_eligibility.sql"
CONCURRENCY_SQL = SCRIPT_DIR / "project_client_eligibility_concurrency.sql"
ATOMIC_SAVE_SQL = SCRIPT_DIR / "save_project_atomic.sql"
LEAD_PROJECT_LINKING_SQL = SCRIPT_DIR / "lead_project_client_linking.sql"
CREATE_PROJECT_ATOMIC_SQL = SCRIPT_DIR / "create_project_atomic.sql"
HARDENED_SEARCH_PATH = "pg_catalog, public, pg_temp"
HARDENED_SEARCH_PATH_CONFIG = "search_path=" + HARDENED_SEARCH_PATH
ELIGIBILITY_SIGNATURE = "public.projects_guard_client_eligibility()"
LOCKING_RPC_SIGNATURES = (
    "public.reassign_project_client(text,uuid)",
    "public.clear_project_client(text,uuid)",
)
UNCHANGED_RPC_SIGNATURES = (
    "public.reassign_project_client_expected(text,uuid,uuid)",
    "public.revoke_project_access(text,uuid,boolean)",
)
ATOMIC_SAVE_NAME = "public.save_project_atomic"
ATOMIC_SAVE_SIGNATURE = (
    "public.save_project_atomic(text,uuid,text,uuid,uuid,text,uuid,text,integer,numeric,text,text,date,date,text)"
)
ATOMIC_SAVE_ARGUMENT_NAMES = (
    "target_project_id",
    "expected_client_id",
    "client_intent",
    "target_client_id",
    "expected_employer_id",
    "employer_intent",
    "target_employer_id",
    "project_name",
    "project_lead_id",
    "project_budget",
    "project_description",
    "project_status",
    "project_start_date",
    "project_deadline",
    "project_scope",
)

RPC_SIGNATURES = (
    "public.reassign_project_client(text,uuid)",
    "public.reassign_project_client_expected(text,uuid,uuid)",
    "public.clear_project_client(text,uuid)",
    "public.revoke_project_access(text,uuid,boolean)",
)

APPROVED_UPDATE_COLUMNS = (
    "lead_id",
    "name",
    "description",
    "budget",
    "status",
    "start_date",
    "deadline",
    "assigned_to",
    "updated_at",
    "employer_user_id",
    "developer_user_id",
    "scope",
)

APPROVED_SELECT_COLUMNS = (
    "id",
    "name",
    "description",
    "status",
    "start_date",
    "deadline",
    "scope",
    "progress",
    "client_user_id",
    "employer_user_id",
    "developer_user_id",
    "created_at",
)

DENIED_SELECT_COLUMNS = (
    "budget",
    "lead_id",
)

APPROVED_INSERT_COLUMNS = (
    "lead_id",
    "name",
    "description",
    "budget",
    "status",
    "start_date",
    "deadline",
    "assigned_to",
    "employer_user_id",
    "developer_user_id",
    "scope",
)

DENIED_INSERT_COLUMNS = (
    "client_user_id",
    "progress",
    "id",
    "created_at",
    "updated_at",
)

REVIEW_PROJECTS_NAME = "public.review_converted_lead_projects"
LINK_PROJECTS_NAME = "public.link_lead_unassigned_projects"
CREATE_PROJECT_NAME = "public.create_project_atomic"
REVIEW_PROJECTS_SIGNATURE = "public.review_converted_lead_projects(integer)"
LINK_PROJECTS_SIGNATURE = (
    "public.link_lead_unassigned_projects(integer,uuid,integer[])"
)
CREATE_PROJECT_SIGNATURE = (
    "public.create_project_atomic(text,integer,numeric,text,text,date,date,text,uuid,uuid)"
)
RELATIONSHIP_FUNCTION_NAMES = (
    REVIEW_PROJECTS_NAME,
    LINK_PROJECTS_NAME,
    CREATE_PROJECT_NAME,
)
RELATIONSHIP_SIGNATURES = (
    REVIEW_PROJECTS_SIGNATURE,
    LINK_PROJECTS_SIGNATURE,
    CREATE_PROJECT_SIGNATURE,
)
PUBLIC_TRACKING_FUNCTION_NAMES = (
    "public.admin_require_active_administrator",
    "public.admin_read_project_public_profile",
    "public.admin_save_project_public_profile",
    "public.admin_set_project_public_sharing",
    "public.admin_publish_project_milestone",
    "public.admin_unpublish_project_milestone",
    "public.admin_publish_project_update",
    "public.admin_unpublish_project_update",
    "public.admin_read_project_public_content",
    "public.admin_generate_project_tracking_link",
    "public.admin_read_project_tracking_link_status",
    "public.admin_rotate_project_tracking_link",
    "public.admin_revoke_project_tracking_link",
    "public.project_public_tracking_projection",
    "public.read_public_project_tracking",
    "public.preview_project_public_tracking",
    "public.consume_project_tracking_limit",
    "public.project_tracking_canonical_token_ok",
    "public.project_tracking_token_hash",
    "public.project_tracking_new_token",
)
PUBLIC_TRACKING_TABLES = (
    ("public", "project_public_profiles"),
    ("public", "project_tracking_links"),
    ("public", "project_tracking_rate_limits"),
)
REVIEW_PROJECTS_ARGUMENT_NAMES = (
    "target_lead_id",
    "lead_id",
    "lead_name",
    "lead_client_user_id",
    "client_full_name",
    "client_status",
    "client_eligible",
    "project_id",
    "project_name",
    "project_status",
    "project_client_user_id",
    "link_state",
    "eligible_for_linking",
)
LINK_PROJECTS_ARGUMENT_NAMES = (
    "target_lead_id",
    "expected_client_id",
    "target_project_ids",
)
CREATE_PROJECT_ARGUMENT_NAMES = (
    "project_name",
    "project_lead_id",
    "project_budget",
    "project_description",
    "project_status",
    "project_start_date",
    "project_deadline",
    "project_scope",
    "target_client_id",
    "target_employer_id",
)
REVIEW_PROJECTS_RETURN_TYPE = (
    "TABLE(lead_id integer, lead_name text, lead_client_user_id uuid, "
    "client_full_name text, client_status text, client_eligible boolean, "
    "project_id integer, project_name text, project_status text, "
    "project_client_user_id uuid, link_state text, eligible_for_linking boolean)"
)

RPC_NAMES = (
    "public.reassign_project_client",
    "public.revoke_project_access",
    "public.clear_project_client",
    "public.reassign_project_client_expected",
)

ACCESS_FUNCTION_NAMES = (
    "public.projects_guard_client_eligibility",
    "public.can_read_record",
    "public.is_admin",
    "auth.uid",
    "auth.role",
)

LIFECYCLE_FUNCTION_NAMES = (
    "public.profile_status",
    "public.app_role",
    "public.handle_new_user",
    "public.profile_password_is_ready",
    "public.activate_invited_account",
    "public.profiles_guard_account_access",
    "public.satellite_guard_profile_role",
    "public.profiles_guard_role_satellites",
    "public.access_grants_limit_recipient",
    "public.is_project_member",
    "public.projects_guard_progress",
    "public.admin_read_projects",
)

REQUIRED_FUNCTIONS = RPC_NAMES + ACCESS_FUNCTION_NAMES + LIFECYCLE_FUNCTION_NAMES

REQUIRED_SIGNATURES = (
    "public.reassign_project_client(text,uuid)",
    "public.revoke_project_access(text,uuid,boolean)",
    "public.clear_project_client(text,uuid)",
    "public.reassign_project_client_expected(text,uuid,uuid)",
    "public.projects_guard_client_eligibility()",
    "public.can_read_record(text,text)",
    "public.is_admin()",
    "public.profile_status()",
    "public.app_role()",
    "public.handle_new_user()",
    "public.profile_password_is_ready(uuid)",
    "public.activate_invited_account()",
    "public.profiles_guard_account_access()",
    "public.satellite_guard_profile_role()",
    "public.profiles_guard_role_satellites()",
    "public.access_grants_limit_recipient()",
    "public.is_project_member(text)",
    "public.projects_guard_progress()",
    "public.admin_read_projects(integer)",
)

REQUIRED_TRIGGERS = (
    ("public", "projects", "projects_guard_client_eligibility"),
    ("public", "projects", "projects_guard_progress"),
    ("public", "profiles", "profiles_guard_account_access"),
    ("public", "profiles", "profiles_guard_role_satellites"),
    ("public", "clients", "clients_guard_profile_role"),
    ("public", "employees", "employees_guard_profile_role"),
    ("public", "employers", "employers_guard_profile_role"),
    ("auth", "users", "on_auth_user_created"),
    ("public", "access_grants", "access_grants_limit_recipient"),
    ("public", "profiles", "meeting_profiles_revoke_media"),
    ("public", "project_assignments", "meeting_assignment_revoke_media"),
    ("public", "projects", "meeting_project_revoke_media"),
)

COMPARED_TABLES = (
    ("public", "projects"),
    ("public", "profiles"),
    ("public", "access_grants"),
    ("public", "project_assignments"),
    ("public", "tasks"),
    ("public", "clients"),
    ("public", "employees"),
    ("public", "employers"),
    ("public", "project_messages"),
    ("public", "project_milestones"),
    ("public", "project_updates"),
    ("public", "project_public_profiles"),
    ("public", "project_tracking_links"),
    ("public", "project_tracking_rate_limits"),
    ("storage", "objects"),
    ("auth", "users"),
)

POLICY_TABLES = COMPARED_TABLES[:-1]

SENSITIVE_SETTING_MARKERS = (
    "jwt",
    "secret",
    "password",
    "token",
    "credential",
    "apikey",
    "api_key",
)

TABLE_LIST_SQL = ", ".join(f"('{schema}', '{table}')" for schema, table in COMPARED_TABLES)
POLICY_TABLE_LIST_SQL = ", ".join(f"('{schema}', '{table}')" for schema, table in POLICY_TABLES)
CATALOG_FUNCTION_NAMES = (
    REQUIRED_FUNCTIONS
    + (ATOMIC_SAVE_NAME,)
    + RELATIONSHIP_FUNCTION_NAMES
    + PUBLIC_TRACKING_FUNCTION_NAMES
)
FUNCTION_LIST_SQL = ", ".join(f"'{name}'" for name in CATALOG_FUNCTION_NAMES)

PUBLIC_TABLE_PRIVILEGE_SQL = """
exists (
  select 1
  from aclexplode(coalesce(class_row.relacl, acldefault('r', class_row.relowner))) as acl_row
  where acl_row.grantee = 0
    and acl_row.privilege_type = '{privilege}'
)
""".strip()

PUBLIC_COLUMN_PRIVILEGE_SQL = """
(
  exists (
    select 1
    from aclexplode(coalesce(class_row.relacl, acldefault('r', class_row.relowner))) as acl_row
    where acl_row.grantee = 0
      and acl_row.privilege_type = '{privilege}'
  )
  or exists (
    select 1
    from aclexplode(coalesce(attribute_row.attacl, acldefault('c', class_row.relowner))) as acl_row
    where acl_row.grantee = 0
      and acl_row.privilege_type = '{privilege}'
  )
)
""".strip()


def public_table_privilege(privilege: str) -> str:
    return PUBLIC_TABLE_PRIVILEGE_SQL.format(privilege=privilege)


def public_column_privilege(privilege: str) -> str:
    return PUBLIC_COLUMN_PRIVILEGE_SQL.format(privilege=privilege)


CATALOG_SQL = f"""
BEGIN TRANSACTION READ ONLY;

SELECT json_build_object(
  'session', json_build_object(
    'database', current_database(),
    'user', current_user,
    'read_only', current_setting('transaction_read_only')
  ),
  'database', (
    SELECT json_build_object(
      'encoding', pg_encoding_to_char(database_row.encoding),
      'collate', database_row.datcollate,
      'ctype', database_row.datctype,
      'owner', pg_get_userbyid(database_row.datdba)
    )
    FROM pg_database AS database_row
    WHERE database_row.datname = current_database()
  ),
  'settings', (
    SELECT coalesce(json_agg(setting_row.item ORDER BY setting_row.item), '[]'::json)
    FROM (
      SELECT unnest(setting_source.setconfig) AS item
      FROM pg_db_role_setting AS setting_source
      JOIN pg_database AS database_row ON database_row.oid = setting_source.setdatabase
      WHERE database_row.datname = current_database()
        AND setting_source.setrole = 0
    ) AS setting_row
  ),
  'extensions', (
    SELECT coalesce(json_agg(json_build_object(
      'name', extension_row.extname,
      'version', extension_row.extversion,
      'schema', namespace_row.nspname
    ) ORDER BY extension_row.extname), '[]'::json)
    FROM pg_extension AS extension_row
    JOIN pg_namespace AS namespace_row ON namespace_row.oid = extension_row.extnamespace
  ),
  'functions', (
    SELECT coalesce(json_agg(json_build_object(
      'name', namespace_row.nspname || '.' || procedure_row.proname,
      'signature', namespace_row.nspname || '.' || procedure_row.proname || '(' || pg_get_function_identity_arguments(procedure_row.oid) || ')',
      'owner', pg_get_userbyid(procedure_row.proowner),
      'security_definer', procedure_row.prosecdef,
      'config', procedure_row.proconfig,
      'volatility', procedure_row.provolatile,
      'definition', pg_get_functiondef(procedure_row.oid),
      'argument_names', to_json(procedure_row.proargnames),
      'return_type', pg_get_function_result(procedure_row.oid),
      'execute', json_build_object(
        'postgres', has_function_privilege('postgres', procedure_row.oid, 'EXECUTE'),
        'authenticated', has_function_privilege('authenticated', procedure_row.oid, 'EXECUTE'),
        'anon', has_function_privilege('anon', procedure_row.oid, 'EXECUTE'),
        'service_role', has_function_privilege('service_role', procedure_row.oid, 'EXECUTE'),
        'public', exists (
          SELECT 1
          FROM aclexplode(coalesce(procedure_row.proacl, acldefault('f', procedure_row.proowner))) AS acl_row
          WHERE acl_row.grantee = 0
            AND acl_row.privilege_type = 'EXECUTE'
        )
      )
    ) ORDER BY namespace_row.nspname, procedure_row.proname, pg_get_function_identity_arguments(procedure_row.oid)), '[]'::json)
    FROM pg_proc AS procedure_row
    JOIN pg_namespace AS namespace_row ON namespace_row.oid = procedure_row.pronamespace
    WHERE (namespace_row.nspname || '.' || procedure_row.proname) IN ({FUNCTION_LIST_SQL})
  ),
  'triggers', (
    SELECT coalesce(json_agg(json_build_object(
      'schema', namespace_row.nspname,
      'table', class_row.relname,
      'name', trigger_row.tgname,
      'enabled', trigger_row.tgenabled,
      'type', trigger_row.tgtype,
      'function', function_namespace.nspname || '.' || function_row.proname,
      'definition', pg_get_triggerdef(trigger_row.oid)
    ) ORDER BY namespace_row.nspname, class_row.relname, trigger_row.tgname), '[]'::json)
    FROM pg_trigger AS trigger_row
    JOIN pg_class AS class_row ON class_row.oid = trigger_row.tgrelid
    JOIN pg_namespace AS namespace_row ON namespace_row.oid = class_row.relnamespace
    JOIN pg_proc AS function_row ON function_row.oid = trigger_row.tgfoid
    JOIN pg_namespace AS function_namespace ON function_namespace.oid = function_row.pronamespace
    WHERE NOT trigger_row.tgisinternal
      AND (namespace_row.nspname, class_row.relname) IN ({TABLE_LIST_SQL})
  ),
  'policies', (
    SELECT coalesce(json_agg(json_build_object(
      'schema', policy_row.schemaname,
      'table', policy_row.tablename,
      'name', policy_row.policyname,
      'permissive', policy_row.permissive,
      'roles', policy_row.roles,
      'command', policy_row.cmd,
      'using', policy_row.qual,
      'check', policy_row.with_check
    ) ORDER BY policy_row.schemaname, policy_row.tablename, policy_row.policyname), '[]'::json)
    FROM pg_policies AS policy_row
    WHERE (policy_row.schemaname, policy_row.tablename) IN ({POLICY_TABLE_LIST_SQL})
  ),
  'rls', (
    SELECT coalesce(json_agg(json_build_object(
      'schema', namespace_row.nspname,
      'table', class_row.relname,
      'enabled', class_row.relrowsecurity,
      'forced', class_row.relforcerowsecurity
    ) ORDER BY namespace_row.nspname, class_row.relname), '[]'::json)
    FROM pg_class AS class_row
    JOIN pg_namespace AS namespace_row ON namespace_row.oid = class_row.relnamespace
    WHERE (namespace_row.nspname, class_row.relname) IN ({POLICY_TABLE_LIST_SQL})
  ),
  'table_privileges', (
    SELECT coalesce(json_agg(privilege_row.item ORDER BY privilege_row.schema_name, privilege_row.table_name, privilege_row.role_name), '[]'::json)
    FROM (
      SELECT
        namespace_row.nspname AS schema_name,
        class_row.relname AS table_name,
        role_name.rolname AS role_name,
        json_build_object(
          'schema', namespace_row.nspname,
          'table', class_row.relname,
          'role', role_name.rolname,
          'select', has_table_privilege(role_name.rolname, class_row.oid, 'SELECT'),
          'insert', has_table_privilege(role_name.rolname, class_row.oid, 'INSERT'),
          'update', has_table_privilege(role_name.rolname, class_row.oid, 'UPDATE'),
          'delete', has_table_privilege(role_name.rolname, class_row.oid, 'DELETE'),
          'truncate', has_table_privilege(role_name.rolname, class_row.oid, 'TRUNCATE'),
          'references', has_table_privilege(role_name.rolname, class_row.oid, 'REFERENCES'),
          'trigger', has_table_privilege(role_name.rolname, class_row.oid, 'TRIGGER')
        ) AS item
      FROM pg_class AS class_row
      JOIN pg_namespace AS namespace_row ON namespace_row.oid = class_row.relnamespace
      CROSS JOIN (VALUES ('postgres'), ('authenticated'), ('anon'), ('service_role')) AS role_name(rolname)
      WHERE (namespace_row.nspname, class_row.relname) IN ({TABLE_LIST_SQL})
      UNION ALL
      SELECT
        namespace_row.nspname,
        class_row.relname,
        'PUBLIC',
        json_build_object(
          'schema', namespace_row.nspname,
          'table', class_row.relname,
          'role', 'PUBLIC',
          'select', {public_table_privilege('SELECT')},
          'insert', {public_table_privilege('INSERT')},
          'update', {public_table_privilege('UPDATE')},
          'delete', {public_table_privilege('DELETE')},
          'truncate', {public_table_privilege('TRUNCATE')},
          'references', {public_table_privilege('REFERENCES')},
          'trigger', {public_table_privilege('TRIGGER')}
        )
      FROM pg_class AS class_row
      JOIN pg_namespace AS namespace_row ON namespace_row.oid = class_row.relnamespace
      WHERE (namespace_row.nspname, class_row.relname) IN ({TABLE_LIST_SQL})
    ) AS privilege_row
  ),
  'column_privileges', (
    SELECT coalesce(json_agg(privilege_row.item ORDER BY privilege_row.schema_name, privilege_row.table_name, privilege_row.column_name, privilege_row.role_name), '[]'::json)
    FROM (
      SELECT
        namespace_row.nspname AS schema_name,
        class_row.relname AS table_name,
        attribute_row.attname AS column_name,
        role_name.rolname AS role_name,
        json_build_object(
          'schema', namespace_row.nspname,
          'table', class_row.relname,
          'column', attribute_row.attname,
          'role', role_name.rolname,
          'select', has_column_privilege(role_name.rolname, class_row.oid, attribute_row.attnum, 'SELECT'),
          'insert', has_column_privilege(role_name.rolname, class_row.oid, attribute_row.attnum, 'INSERT'),
          'update', has_column_privilege(role_name.rolname, class_row.oid, attribute_row.attnum, 'UPDATE'),
          'references', has_column_privilege(role_name.rolname, class_row.oid, attribute_row.attnum, 'REFERENCES')
        ) AS item
      FROM pg_class AS class_row
      JOIN pg_namespace AS namespace_row ON namespace_row.oid = class_row.relnamespace
      JOIN pg_attribute AS attribute_row ON attribute_row.attrelid = class_row.oid
      CROSS JOIN (VALUES ('postgres'), ('authenticated'), ('anon'), ('service_role')) AS role_name(rolname)
      WHERE attribute_row.attnum > 0
        AND NOT attribute_row.attisdropped
        AND (namespace_row.nspname, class_row.relname) IN ({TABLE_LIST_SQL})
      UNION ALL
      SELECT
        namespace_row.nspname,
        class_row.relname,
        attribute_row.attname,
        'PUBLIC',
        json_build_object(
          'schema', namespace_row.nspname,
          'table', class_row.relname,
          'column', attribute_row.attname,
          'role', 'PUBLIC',
          'select', {public_column_privilege('SELECT')},
          'insert', {public_column_privilege('INSERT')},
          'update', {public_column_privilege('UPDATE')},
          'references', {public_column_privilege('REFERENCES')}
        )
      FROM pg_class AS class_row
      JOIN pg_namespace AS namespace_row ON namespace_row.oid = class_row.relnamespace
      JOIN pg_attribute AS attribute_row ON attribute_row.attrelid = class_row.oid
      WHERE attribute_row.attnum > 0
        AND NOT attribute_row.attisdropped
        AND (namespace_row.nspname, class_row.relname) IN ({TABLE_LIST_SQL})
    ) AS privilege_row
  ),
  'columns', (
    SELECT coalesce(json_agg(json_build_object(
      'schema', namespace_row.nspname,
      'table', class_row.relname,
      'column', attribute_row.attname,
      'type', pg_catalog.format_type(attribute_row.atttypid, attribute_row.atttypmod),
      'nullable', NOT attribute_row.attnotnull,
      'default', pg_get_expr(default_row.adbin, default_row.adrelid),
      'identity', attribute_row.attidentity,
      'generated', attribute_row.attgenerated
    ) ORDER BY namespace_row.nspname, class_row.relname, attribute_row.attname), '[]'::json)
    FROM pg_class AS class_row
    JOIN pg_namespace AS namespace_row ON namespace_row.oid = class_row.relnamespace
    JOIN pg_attribute AS attribute_row ON attribute_row.attrelid = class_row.oid
    LEFT JOIN pg_attrdef AS default_row
      ON default_row.adrelid = class_row.oid
     AND default_row.adnum = attribute_row.attnum
    WHERE attribute_row.attnum > 0
      AND NOT attribute_row.attisdropped
      AND (namespace_row.nspname, class_row.relname) IN ({TABLE_LIST_SQL})
  ),
  'constraints', (
    SELECT coalesce(json_agg(json_build_object(
      'schema', namespace_row.nspname,
      'table', class_row.relname,
      'name', constraint_row.conname,
      'type', constraint_row.contype,
      'definition', pg_get_constraintdef(constraint_row.oid)
    ) ORDER BY namespace_row.nspname, class_row.relname, constraint_row.conname), '[]'::json)
    FROM pg_constraint AS constraint_row
    JOIN pg_class AS class_row ON class_row.oid = constraint_row.conrelid
    JOIN pg_namespace AS namespace_row ON namespace_row.oid = class_row.relnamespace
    WHERE (namespace_row.nspname, class_row.relname) IN ({TABLE_LIST_SQL})
  ),
  'indexes', (
    SELECT coalesce(json_agg(json_build_object(
      'schema', index_row.schemaname,
      'table', index_row.tablename,
      'name', index_row.indexname,
      'definition', index_row.indexdef
    ) ORDER BY index_row.schemaname, index_row.tablename, index_row.indexname), '[]'::json)
    FROM pg_indexes AS index_row
    WHERE (index_row.schemaname, index_row.tablename) IN ({TABLE_LIST_SQL})
  ),
  'sequences', (
    SELECT coalesce(json_agg(json_build_object(
      'schema', sequence_row.schemaname,
      'name', sequence_row.sequencename,
      'type', sequence_row.data_type,
      'start', sequence_row.start_value,
      'increment', sequence_row.increment_by,
      'min', sequence_row.min_value,
      'max', sequence_row.max_value,
      'cycle', sequence_row.cycle
    ) ORDER BY sequence_row.schemaname, sequence_row.sequencename), '[]'::json)
    FROM pg_sequences AS sequence_row
    WHERE sequence_row.schemaname IN ('public', 'auth')
  )
)::text;

ROLLBACK;
"""


class CatalogError(Exception):
    pass


def run_catalog(database: str) -> dict:
    if database not in (SOURCE_DB, DEST_DB):
        raise CatalogError("Refusing a database other than the working or disposable database.")

    command = [
        "docker",
        "exec",
        "-i",
        CONTAINER,
        "psql",
        "-X",
        "-U",
        DB_USER,
        "-d",
        database,
        "-v",
        "ON_ERROR_STOP=1",
        "-A",
        "-t",
        "-q",
    ]
    try:
        completed = subprocess.run(
            command,
            input=CATALOG_SQL,
            text=True,
            capture_output=True,
            timeout=TIMEOUT_SECONDS,
            check=False,
        )
    except subprocess.TimeoutExpired as error:
        raise CatalogError(f"{database}: catalog query timed out.") from error
    except OSError as error:
        raise CatalogError(f"{database}: could not start the catalog query.") from error

    if completed.returncode != 0:
        detail = (completed.stderr or completed.stdout or "catalog query failed").strip()
        raise CatalogError(f"{database}: {detail.splitlines()[-1]}")

    payload = completed.stdout.strip()
    if not payload:
        raise CatalogError(f"{database}: catalog query returned no rows.")
    try:
        catalog = json.loads(payload)
    except json.JSONDecodeError as error:
        raise CatalogError(f"{database}: catalog query did not return JSON.") from error

    session = catalog.get("session") or {}
    if session.get("database") != database:
        raise CatalogError(f"{database}: current_database() was {session.get('database')!r}.")
    if session.get("user") != DB_USER:
        raise CatalogError(f"{database}: current_user was {session.get('user')!r}.")
    if session.get("read_only") != "on":
        raise CatalogError(f"{database}: transaction_read_only was {session.get('read_only')!r}.")
    return catalog


def normalized_signature(signature: str) -> str:
    name, _, arguments = signature.partition("(")
    parts = []
    for raw_part in arguments.rstrip(")").split(","):
        token = raw_part.strip()
        if not token:
            continue
        parts.append(token.split()[-1])
    return name + "(" + ",".join(parts) + ")"


def index_by(rows: list, key_fn) -> dict:
    return {key_fn(row): row for row in rows}


def field_differences(source_row: dict, dest_row: dict, fields: tuple[str, ...]) -> list[str]:
    return [field for field in fields if source_row.get(field) != dest_row.get(field)]


def compare_maps(source: dict, dest: dict, label: str, fields: tuple[str, ...] | None = None) -> list[str]:
    details = []
    for key in sorted(set(source) | set(dest)):
        if key not in source:
            details.append(f"{label} missing on source: {key}")
        elif key not in dest:
            details.append(f"{label} missing on destination: {key}")
        elif fields is None:
            if source[key] != dest[key]:
                details.append(f"{label} differs: {key}")
        else:
            changed = field_differences(source[key], dest[key], fields)
            if changed:
                details.append(f"{label} differs: {key} ({', '.join(changed)})")
    return details


def setting_name(item: str) -> str:
    return item.split("=", 1)[0]


def setting_value(item: str) -> str:
    if "=" not in item:
        return ""
    return item.split("=", 1)[1]


def is_sensitive_setting(name: str) -> bool:
    lowered = name.lower()
    return any(marker in lowered for marker in SENSITIVE_SETTING_MARKERS)


def digest(value: str) -> str:
    return hashlib.sha256(value.encode("utf-8")).hexdigest()


def require_nonempty(catalog: dict, key: str, database: str) -> None:
    if not catalog.get(key):
        raise CatalogError(f"{database}: required catalog category {key} is empty.")


def functions_named(catalog: dict, names: tuple[str, ...]) -> dict:
    selected = {}
    for row in catalog["functions"]:
        if row["name"] in names:
            selected[normalized_signature(row["signature"])] = row
    return selected


def missing_required(source: dict, dest: dict) -> list[str]:
    details = []
    source_functions = {row["name"] for row in source["functions"]}
    dest_functions = {row["name"] for row in dest["functions"]}
    for name in REQUIRED_FUNCTIONS:
        if name not in source_functions:
            details.append(f"required function missing on source: {name}")
        if name not in dest_functions:
            details.append(f"required function missing on destination: {name}")

    source_signatures = {normalized_signature(row["signature"]) for row in source["functions"]}
    dest_signatures = {normalized_signature(row["signature"]) for row in dest["functions"]}
    for signature in REQUIRED_SIGNATURES:
        if signature not in source_signatures:
            details.append(f"required signature missing on source: {signature}")
        if signature not in dest_signatures:
            details.append(f"required signature missing on destination: {signature}")

    source_triggers = {(row["schema"], row["table"], row["name"]) for row in source["triggers"]}
    dest_triggers = {(row["schema"], row["table"], row["name"]) for row in dest["triggers"]}
    for trigger in REQUIRED_TRIGGERS:
        label = ".".join(trigger)
        if trigger not in source_triggers:
            details.append(f"required trigger missing on source: {label}")
        if trigger not in dest_triggers:
            details.append(f"required trigger missing on destination: {label}")

    source_rls = {(row["schema"], row["table"]): row for row in source["rls"]}
    dest_rls = {(row["schema"], row["table"]): row for row in dest["rls"]}
    for schema, table in POLICY_TABLES:
        label = f"{schema}.{table}"
        source_policies = [
            row for row in source["policies"] if row["schema"] == schema and row["table"] == table
        ]
        dest_policies = [
            row for row in dest["policies"] if row["schema"] == schema and row["table"] == table
        ]
        if (schema, table) not in PUBLIC_TRACKING_TABLES:
            if not source_policies:
                details.append(f"required policies missing on source: {label}")
            if not dest_policies:
                details.append(f"required policies missing on destination: {label}")
        if (schema, table) not in source_rls:
            details.append(f"required table missing on source: {label}")
        if (schema, table) not in dest_rls:
            details.append(f"required table missing on destination: {label}")
        if (schema, table) in source_rls and not source_rls[(schema, table)]["enabled"]:
            details.append(f"row-level security is off on source: {label}")
        if (schema, table) in dest_rls and not dest_rls[(schema, table)]["enabled"]:
            details.append(f"row-level security is off on destination: {label}")

    if not source["extensions"] or not dest["extensions"]:
        details.append("installed extensions are missing on one or both databases")
    if not source["columns"] or not dest["columns"]:
        details.append("required column catalog is empty")
    if not source["constraints"] or not dest["constraints"]:
        details.append("required constraint catalog is empty")
    if not source["indexes"] or not dest["indexes"]:
        details.append("required index catalog is empty")
    if not source["sequences"] or not dest["sequences"]:
        details.append("required sequence catalog is empty")
    return details


def compare_settings(source_settings: list, dest_settings: list) -> tuple[list[str], list[str]]:
    source_map = {setting_name(item): setting_value(item) for item in source_settings}
    dest_map = {setting_name(item): setting_value(item) for item in dest_settings}
    expected = []
    unexpected = []
    for name in sorted(set(source_map) | set(dest_map)):
        source_present = name in source_map
        dest_present = name in dest_map
        same_value = (
            source_present
            and dest_present
            and digest(source_map[name]) == digest(dest_map[name])
        )
        if source_present and dest_present and same_value:
            continue
        if is_sensitive_setting(name):
            expected.append(
                f"expected sensitive setting {name}: source present={source_present}, "
                f"destination present={dest_present}, values differ"
            )
            continue
        if source_present and dest_present:
            unexpected.append(
                f"database setting {name} differs: source={source_map[name]!r}, "
                f"destination={dest_map[name]!r}"
            )
        else:
            unexpected.append(
                f"database setting {name}: source present={source_present}, "
                f"destination present={dest_present}"
            )
    return expected, unexpected


def normalize_sql(text: str) -> str:
    return " ".join((text or "").split())


def sql_bodies_equivalent(left: str, right: str) -> bool:
    """Compare function bodies after whitespace and unquoted keyword case folding.

    PostgreSQL pg_get_functiondef lowercases unquoted keywords. Reviewed SQL files
    may keep uppercase keywords. Quoted identifiers and string literals stay
    case-sensitive.
    """
    return _fold_unquoted_sql(left) == _fold_unquoted_sql(right)


def _fold_unquoted_sql(text: str) -> str:
    source = normalize_sql(text)
    folded = []
    index = 0
    length = len(source)
    while index < length:
        char = source[index]
        if char in ("'", '"'):
            quote = char
            folded.append(char)
            index += 1
            while index < length:
                folded.append(source[index])
                if source[index] == quote:
                    if index + 1 < length and source[index + 1] == quote:
                        folded.append(source[index + 1])
                        index += 2
                        continue
                    index += 1
                    break
                index += 1
            continue
        folded.append(char.lower())
        index += 1
    return "".join(folded)


def extract_function_body(definition: str) -> str:
    match = re.search(
        r"AS\s+(\$[A-Za-z0-9_]*\$)(.*?)\1",
        definition or "",
        flags=re.IGNORECASE | re.DOTALL,
    )
    if not match:
        return ""
    return normalize_sql(match.group(2))


def reviewed_rpc_bodies() -> dict[str, str]:
    try:
        sql = HARDENING_SQL.read_text(encoding="utf-8")
    except OSError as error:
        raise CatalogError("The reviewed hardening SQL could not be read.") from error

    bodies = {}
    patterns = {
        "public.reassign_project_client(text,uuid)": r"CREATE OR REPLACE FUNCTION public\.reassign_project_client\(",
        "public.reassign_project_client_expected(text,uuid,uuid)": r"CREATE OR REPLACE FUNCTION public\.reassign_project_client_expected\(",
        "public.clear_project_client(text,uuid)": r"CREATE OR REPLACE FUNCTION public\.clear_project_client\(",
        "public.revoke_project_access(text,uuid,boolean)": r"CREATE OR REPLACE FUNCTION public\.revoke_project_access\(",
    }
    for signature, pattern in patterns.items():
        match = re.search(pattern, sql)
        if not match:
            raise CatalogError(f"Reviewed hardening SQL is missing {signature}.")
        body = extract_function_body(sql[match.start() :])
        if not body:
            raise CatalogError(f"Reviewed hardening SQL body could not be extracted for {signature}.")
        bodies[signature] = body
    return bodies


def extract_named_function_body(sql: str, pattern: str, signature: str) -> str:
    match = re.search(pattern, sql)
    if not match:
        raise CatalogError(f"Reviewed SQL is missing {signature}.")
    body = extract_function_body(sql[match.start() :])
    if not body:
        raise CatalogError(f"Reviewed SQL body could not be extracted for {signature}.")
    return body


def reviewed_eligibility_concurrency_bodies() -> dict[str, str]:
    try:
        eligibility_sql = ELIGIBILITY_SQL.read_text(encoding="utf-8")
        concurrency_sql = CONCURRENCY_SQL.read_text(encoding="utf-8")
        hardening_sql = HARDENING_SQL.read_text(encoding="utf-8")
    except OSError as error:
        raise CatalogError("A reviewed eligibility concurrency SQL file could not be read.") from error

    canonical_eligibility = extract_named_function_body(
        eligibility_sql,
        r"create or replace function public\.projects_guard_client_eligibility\(\)",
        ELIGIBILITY_SIGNATURE,
    )
    bodies = {
        ELIGIBILITY_SIGNATURE: extract_named_function_body(
            concurrency_sql,
            r"CREATE OR REPLACE FUNCTION public\.projects_guard_client_eligibility\(\)",
            ELIGIBILITY_SIGNATURE,
        ),
        "public.reassign_project_client(text,uuid)": extract_named_function_body(
            hardening_sql,
            r"CREATE OR REPLACE FUNCTION public\.reassign_project_client\(",
            "public.reassign_project_client(text,uuid)",
        ),
        "public.clear_project_client(text,uuid)": extract_named_function_body(
            hardening_sql,
            r"CREATE OR REPLACE FUNCTION public\.clear_project_client\(",
            "public.clear_project_client(text,uuid)",
        ),
        "public.reassign_project_client_expected(text,uuid,uuid)": extract_named_function_body(
            hardening_sql,
            r"CREATE OR REPLACE FUNCTION public\.reassign_project_client_expected\(",
            "public.reassign_project_client_expected(text,uuid,uuid)",
        ),
        "public.revoke_project_access(text,uuid,boolean)": extract_named_function_body(
            hardening_sql,
            r"CREATE OR REPLACE FUNCTION public\.revoke_project_access\(",
            "public.revoke_project_access(text,uuid,boolean)",
        ),
    }
    concurrency_reassign = extract_named_function_body(
        concurrency_sql,
        r"CREATE OR REPLACE FUNCTION public\.reassign_project_client\(",
        "public.reassign_project_client(text,uuid)",
    )
    concurrency_clear = extract_named_function_body(
        concurrency_sql,
        r"CREATE OR REPLACE FUNCTION public\.clear_project_client\(",
        "public.clear_project_client(text,uuid)",
    )
    if bodies["public.reassign_project_client(text,uuid)"] != concurrency_reassign:
        raise CatalogError("Reviewed reassignment bodies differ between hardening and concurrency SQL.")
    if bodies["public.clear_project_client(text,uuid)"] != concurrency_clear:
        raise CatalogError("Reviewed clear-client bodies differ between hardening and concurrency SQL.")
    if canonical_eligibility.lower() != bodies[ELIGIBILITY_SIGNATURE].lower():
        raise CatalogError("Reviewed eligibility bodies differ between canonical and concurrency SQL.")
    if "for share" not in bodies[ELIGIBILITY_SIGNATURE].lower():
        raise CatalogError("Reviewed eligibility body does not contain FOR SHARE.")
    if "for share" not in bodies["public.reassign_project_client(text,uuid)"].lower():
        raise CatalogError("Reviewed reassignment body does not contain FOR SHARE.")
    if "for share" not in bodies["public.clear_project_client(text,uuid)"].lower():
        raise CatalogError("Reviewed clear-client body does not contain FOR SHARE.")
    if "for share" in bodies["public.reassign_project_client_expected(text,uuid,uuid)"].lower():
        raise CatalogError("Reviewed guarded wrapper unexpectedly contains FOR SHARE.")
    return bodies


def reviewed_atomic_save_body() -> str:
    try:
        sql = ATOMIC_SAVE_SQL.read_text(encoding="utf-8")
    except OSError as error:
        raise CatalogError("The reviewed atomic project save SQL could not be read.") from error
    return extract_named_function_body(
        sql,
        r"CREATE FUNCTION public\.save_project_atomic\(",
        ATOMIC_SAVE_SIGNATURE,
    )


def atomic_save_functions(catalog: dict) -> list[dict]:
    return [
        row
        for row in catalog.get("functions") or []
        if row.get("name") == ATOMIC_SAVE_NAME
    ]


def reject_unapproved_atomic_project_save(source: dict, dest: dict) -> list[str]:
    details = []
    if atomic_save_functions(source):
        details.append(
            "working database contains an unexpected save_project_atomic function"
        )
    if atomic_save_functions(dest):
        details.append(
            "destination contains save_project_atomic that requires "
            "--hardened --profile-grant-integrity --profile-eligibility-concurrency "
            "--atomic-project-save"
        )
    return details


def atomic_save_row_issues(row: dict, reviewed_body: str, location: str = "destination") -> list[str]:
    details = []
    signature = normalized_signature(row.get("signature") or "")
    if signature != ATOMIC_SAVE_SIGNATURE:
        details.append(f"atomic save {location} signature differs: {signature}")
    argument_names = row.get("argument_names")
    if argument_names != list(ATOMIC_SAVE_ARGUMENT_NAMES):
        details.append(f"atomic save {location} argument names differ from the reviewed definition")
    if row.get("return_type") != "integer":
        details.append(
            f"atomic save {location} return type differs: {row.get('return_type')!r}"
        )
    if row.get("owner") != "postgres":
        details.append(f"atomic save {location} owner differs")
    if row.get("security_definer") is not True:
        details.append(f"atomic save {location} is not SECURITY DEFINER")
    if search_path_setting(row.get("config")) != HARDENED_SEARCH_PATH:
        details.append(f"atomic save {location} search_path differs")
    if row.get("volatility") != "v":
        details.append(f"atomic save {location} volatility differs")
    dest_body = extract_function_body(row.get("definition") or "")
    if dest_body != reviewed_body:
        details.append(f"atomic save {location} body differs from the reviewed source")
    execute = row.get("execute") or {}
    expected_execute = expected_hardened_execute()
    for role_name, expected in expected_execute.items():
        if execute.get(role_name) is not expected:
            details.append(
                f"atomic save {location} EXECUTE differs: {role_name}={execute.get(role_name)!r}"
            )
    return details


def validate_atomic_project_save(source: dict, dest: dict, reviewed_body: str) -> list[str]:
    details = []
    source_rows = atomic_save_functions(source)
    dest_rows = atomic_save_functions(dest)
    if source_rows:
        details.append(
            "working database contains an unexpected save_project_atomic function"
        )
        if len(source_rows) != 1:
            details.append(
                f"working database has an unexpected save_project_atomic overload count: {len(source_rows)}"
            )
    if not dest_rows:
        details.append(f"atomic save destination is missing {ATOMIC_SAVE_SIGNATURE}")
        return details
    if len(dest_rows) != 1:
        signatures = ", ".join(
            sorted(normalized_signature(row.get("signature") or "") for row in dest_rows)
        )
        details.append(
            "atomic save destination has an unexpected overload: " + signatures
        )
        return details
    details.extend(atomic_save_row_issues(dest_rows[0], reviewed_body))
    return details


def validate_installed_atomic_project_save(source: dict, dest: dict, reviewed_body: str) -> list[str]:
    details = []
    source_rows = atomic_save_functions(source)
    dest_rows = atomic_save_functions(dest)
    if not source_rows:
        details.append(f"working database is missing {ATOMIC_SAVE_SIGNATURE}")
    elif len(source_rows) != 1:
        signatures = ", ".join(
            sorted(normalized_signature(row.get("signature") or "") for row in source_rows)
        )
        details.append(
            "working database has an unexpected save_project_atomic overload: " + signatures
        )
    else:
        details.extend(
            atomic_save_row_issues(source_rows[0], reviewed_body, location="working database")
        )
    if not dest_rows:
        details.append(f"atomic save destination is missing {ATOMIC_SAVE_SIGNATURE}")
    elif len(dest_rows) != 1:
        signatures = ", ".join(
            sorted(normalized_signature(row.get("signature") or "") for row in dest_rows)
        )
        details.append(
            "atomic save destination has an unexpected overload: " + signatures
        )
    else:
        details.extend(atomic_save_row_issues(dest_rows[0], reviewed_body))
    if len(source_rows) == 1 and len(dest_rows) == 1:
        source_body = extract_function_body(source_rows[0].get("definition") or "")
        dest_body = extract_function_body(dest_rows[0].get("definition") or "")
        if source_body != dest_body:
            details.append(
                "working database save_project_atomic body differs from the destination"
            )
        for field in (
            "owner",
            "security_definer",
            "config",
            "volatility",
            "return_type",
            "argument_names",
            "execute",
        ):
            if source_rows[0].get(field) != dest_rows[0].get(field):
                details.append(
                    f"working database save_project_atomic {field} differs from the destination"
                )
    return details


def without_atomic_save_functions(functions: dict) -> dict:
    return {
        key: value
        for key, value in functions.items()
        if not key.startswith(ATOMIC_SAVE_NAME + "(")
    }


def without_relationship_functions(functions: dict) -> dict:
    prefixes = tuple(name + "(" for name in RELATIONSHIP_FUNCTION_NAMES)
    return {
        key: value
        for key, value in functions.items()
        if not key.startswith(prefixes)
    }


def relationship_functions(catalog: dict) -> list[dict]:
    names = set(RELATIONSHIP_FUNCTION_NAMES)
    return [
        row
        for row in catalog.get("functions") or []
        if row.get("name") in names
    ]


def reviewed_relationship_bodies() -> dict[str, str]:
    try:
        linking_sql = LEAD_PROJECT_LINKING_SQL.read_text(encoding="utf-8")
        create_sql = CREATE_PROJECT_ATOMIC_SQL.read_text(encoding="utf-8")
    except OSError as error:
        raise CatalogError("A reviewed Phase 12 SQL file could not be read.") from error
    return {
        REVIEW_PROJECTS_SIGNATURE: extract_named_function_body(
            linking_sql,
            r"create or replace function public\.review_converted_lead_projects\(",
            REVIEW_PROJECTS_SIGNATURE,
        ),
        LINK_PROJECTS_SIGNATURE: extract_named_function_body(
            linking_sql,
            r"create or replace function public\.link_lead_unassigned_projects\(",
            LINK_PROJECTS_SIGNATURE,
        ),
        CREATE_PROJECT_SIGNATURE: extract_named_function_body(
            create_sql,
            r"create or replace function public\.create_project_atomic\(",
            CREATE_PROJECT_SIGNATURE,
        ),
    }


def relationship_row_spec(signature: str) -> dict:
    if signature == REVIEW_PROJECTS_SIGNATURE:
        return {
            "argument_names": list(REVIEW_PROJECTS_ARGUMENT_NAMES),
            "return_type": REVIEW_PROJECTS_RETURN_TYPE,
            "volatility": "s",
        }
    if signature == LINK_PROJECTS_SIGNATURE:
        return {
            "argument_names": list(LINK_PROJECTS_ARGUMENT_NAMES),
            "return_type": "integer",
            "volatility": "v",
        }
    return {
        "argument_names": list(CREATE_PROJECT_ARGUMENT_NAMES),
        "return_type": "integer",
        "volatility": "v",
    }


def relationship_row_issues(row: dict, signature: str, reviewed_body: str, location: str) -> list[str]:
    details = []
    spec = relationship_row_spec(signature)
    actual_signature = normalized_signature(row.get("signature") or "")
    if actual_signature != signature:
        details.append(f"relationship {location} signature differs: {actual_signature}")
    if row.get("argument_names") != spec["argument_names"]:
        details.append(f"relationship {location} argument names differ: {signature}")
    if row.get("return_type") != spec["return_type"]:
        details.append(
            f"relationship {location} return type differs: {signature} {row.get('return_type')!r}"
        )
    if row.get("owner") != "postgres":
        details.append(f"relationship {location} owner differs: {signature}")
    if row.get("security_definer") is not True:
        details.append(f"relationship {location} is not SECURITY DEFINER: {signature}")
    if search_path_setting(row.get("config")) != HARDENED_SEARCH_PATH:
        details.append(f"relationship {location} search_path differs: {signature}")
    if row.get("volatility") != spec["volatility"]:
        details.append(f"relationship {location} volatility differs: {signature}")
    if extract_function_body(row.get("definition") or "") != reviewed_body:
        details.append(f"relationship {location} body differs from the reviewed source: {signature}")
    execute = row.get("execute") or {}
    expected_execute = expected_hardened_execute()
    for role_name, expected in expected_execute.items():
        if execute.get(role_name) is not expected:
            details.append(
                f"relationship {location} EXECUTE differs: {signature} {role_name}={execute.get(role_name)!r}"
            )
    return details


def reject_unapproved_relationship_integrity(source: dict, dest: dict) -> list[str]:
    details = []
    if relationship_functions(source):
        details.append(
            "working database contains an unexpected Phase 12 relationship function"
        )
    if relationship_functions(dest):
        details.append(
            "destination contains a Phase 12 relationship function that requires "
            "--hardened --profile-grant-integrity --profile-eligibility-concurrency "
            "--atomic-project-save-installed --relationship-integrity-installed"
        )
    return details


def public_tracking_functions(catalog: dict) -> list[dict]:
    names = set(PUBLIC_TRACKING_FUNCTION_NAMES)
    return [
        row
        for row in catalog.get("functions") or []
        if row.get("name") in names
    ]


def public_tracking_tables(catalog: dict) -> set[tuple[str, str]]:
    found = set()
    for row in catalog.get("columns") or []:
        key = (row.get("schema"), row.get("table"))
        if key in PUBLIC_TRACKING_TABLES:
            found.add(key)
    return found


MESSAGING_TABLES = (
    "conversations",
    "conversation_members",
    "conversation_messages",
    "conversation_message_reads",
    "conversation_preferences",
    "message_attachments",
    "messaging_rate_limits",
)
MESSAGING_FUNCTIONS = (
    "can_access_conversation",
    "list_messaging_inbox",
    "send_conversation_message",
    "open_direct_conversation",
    "create_group_conversation",
)


def probe_messaging(database: str) -> dict:
    if database not in (SOURCE_DB, DEST_DB):
        raise CatalogError("Refusing a database other than the working or disposable database.")
    sql = """
    select json_build_object(
      'tables', (
        select coalesce(json_agg(table_name order by table_name), '[]'::json)
        from information_schema.tables
        where table_schema = 'public'
          and table_name in (
            'conversations', 'conversation_members', 'conversation_messages',
            'conversation_message_reads', 'conversation_preferences',
            'message_attachments', 'messaging_rate_limits'
          )
      ),
      'functions', (
        select coalesce(json_agg(proname order by proname), '[]'::json)
        from pg_proc
        join pg_namespace on pg_namespace.oid = pg_proc.pronamespace
        where nspname = 'public'
          and proname in (
            'can_access_conversation', 'list_messaging_inbox',
            'send_conversation_message', 'open_direct_conversation',
            'create_group_conversation'
          )
      ),
      'rls', (
        select coalesce(json_object_agg(relname, relrowsecurity), '{}'::json)
        from pg_class
        join pg_namespace on pg_namespace.oid = pg_class.relnamespace
        where nspname = 'public'
          and relname in (
            'conversations', 'conversation_members', 'conversation_messages',
            'conversation_message_reads', 'conversation_preferences',
            'message_attachments', 'messaging_rate_limits'
          )
      )
    )::text;
    """
    completed = subprocess.run(
        ["docker", "exec", "-i", CONTAINER, "psql", "-X", "-U", DB_USER, "-d", database, "-v", "ON_ERROR_STOP=1", "-A", "-t", "-q"],
        input=sql,
        text=True,
        capture_output=True,
        timeout=TIMEOUT_SECONDS,
        check=False,
    )
    if completed.returncode != 0:
        raise CatalogError("Messaging catalog probe failed.")
    return json.loads(completed.stdout.strip() or "{}")


def reject_unapproved_messaging(source_probe: dict, dest_probe: dict) -> list[str]:
    details = []
    if source_probe.get("tables") or source_probe.get("functions"):
        details.append("working database contains unexpected Phase 14 messaging objects")
    if dest_probe.get("tables") or dest_probe.get("functions"):
        details.append(
            "destination contains Phase 14 messaging objects that require "
            "--hardened --profile-grant-integrity --profile-eligibility-concurrency "
            "--atomic-project-save-installed --relationship-integrity-installed "
            "--public-tracking-installed --messaging-installed"
        )
    return details


def validate_installed_messaging(source_probe: dict, dest_probe: dict) -> list[str]:
    details = []
    expected_tables = set(MESSAGING_TABLES)
    expected_functions = set(MESSAGING_FUNCTIONS)
    for location, probe in (("working database", source_probe), ("destination", dest_probe)):
        tables = set(probe.get("tables") or [])
        functions = set(probe.get("functions") or [])
        missing_tables = sorted(expected_tables - tables)
        missing_functions = sorted(expected_functions - functions)
        if missing_tables:
            details.append(f"{location} is missing messaging tables: {', '.join(missing_tables)}")
        if missing_functions:
            details.append(f"{location} is missing messaging functions: {', '.join(missing_functions)}")
        rls = probe.get("rls") or {}
        for table in MESSAGING_TABLES:
            if rls.get(table) is not True:
                details.append(f"{location} RLS is not enabled on public.{table}")
    return details


def reject_unapproved_public_tracking(source: dict, dest: dict) -> list[str]:
    details = []
    if public_tracking_functions(source) or public_tracking_tables(source):
        details.append(
            "working database contains unexpected Phase 13 public tracking objects"
        )
    if public_tracking_functions(dest) or public_tracking_tables(dest):
        details.append(
            "destination contains Phase 13 public tracking objects that require "
            "--hardened --profile-grant-integrity --profile-eligibility-concurrency "
            "--atomic-project-save-installed --relationship-integrity-installed "
            "--public-tracking-installed"
        )
    return details


def validate_installed_public_tracking(source: dict, dest: dict) -> list[str]:
    details = []
    expected_functions = set(PUBLIC_TRACKING_FUNCTION_NAMES)
    for location, catalog in (("working database", source), ("destination", dest)):
        names = {row.get("name") for row in public_tracking_functions(catalog)}
        missing = sorted(expected_functions - names)
        if missing:
            details.append(f"{location} is missing public tracking functions: {', '.join(missing)}")
        tables = public_tracking_tables(catalog)
        missing_tables = [f"{schema}.{table}" for schema, table in PUBLIC_TRACKING_TABLES if (schema, table) not in tables]
        if missing_tables:
            details.append(f"{location} is missing public tracking tables: {', '.join(missing_tables)}")
        rls_rows = {
            (row.get("schema"), row.get("table")): row
            for row in catalog.get("rls") or []
        }
        for schema, table in PUBLIC_TRACKING_TABLES:
            row = rls_rows.get((schema, table))
            if row is None or row.get("enabled") is not True:
                details.append(f"{location} RLS is not enabled on {schema}.{table}")
        table_privs = {
            (row.get("schema"), row.get("table"), row.get("role")): row
            for row in catalog.get("table_privileges") or []
        }
        for schema, table in PUBLIC_TRACKING_TABLES:
            for role_name in ("anon", "authenticated", "PUBLIC"):
                row = table_privs.get((schema, table, role_name))
                if row and (row.get("select") or row.get("insert") or row.get("update") or row.get("delete")):
                    details.append(f"{location} {role_name} has table access to {schema}.{table}")
        functions = {
            row.get("name"): row
            for row in public_tracking_functions(catalog)
        }
        reader = functions.get("public.read_public_project_tracking")
        if reader:
            execute = reader.get("execute") or {}
            if execute.get("anon") or execute.get("authenticated") or execute.get("public"):
                details.append(f"{location} public reader EXECUTE is too broad")
            if execute.get("service_role") is not True:
                details.append(f"{location} public reader is not executable by service_role")
            if reader.get("owner") != "postgres" or reader.get("security_definer") is not True:
                details.append(f"{location} public reader ownership or SECURITY DEFINER differs")
            if search_path_setting(reader.get("config")) != HARDENED_SEARCH_PATH:
                details.append(f"{location} public reader search_path differs")
        generate = functions.get("public.admin_generate_project_tracking_link")
        if generate:
            execute = generate.get("execute") or {}
            if execute.get("authenticated") is not True or execute.get("anon") or execute.get("service_role"):
                details.append(f"{location} generate EXECUTE grants differ")
    source_columns = {
        (row.get("table"), row.get("column"))
        for row in source.get("columns") or []
        if row.get("table") in ("project_milestones", "project_updates")
    }
    dest_columns = {
        (row.get("table"), row.get("column"))
        for row in dest.get("columns") or []
        if row.get("table") in ("project_milestones", "project_updates")
    }
    required_columns = {
        ("project_milestones", "is_public"),
        ("project_milestones", "public_title"),
        ("project_updates", "is_public"),
        ("project_updates", "public_body"),
    }
    if not required_columns <= source_columns or not required_columns <= dest_columns:
        details.append("public milestone or update columns are missing")
    return details


def validate_installed_relationship_integrity(
    source: dict,
    dest: dict,
    reviewed_bodies: dict[str, str],
) -> list[str]:
    details = []
    source_rows = {
        normalized_signature(row.get("signature") or ""): row
        for row in relationship_functions(source)
    }
    dest_rows = {
        normalized_signature(row.get("signature") or ""): row
        for row in relationship_functions(dest)
    }
    if len(relationship_functions(source)) != len(RELATIONSHIP_SIGNATURES):
        details.append(
            "working database has an unexpected Phase 12 relationship overload count: "
            + str(len(relationship_functions(source)))
        )
    if len(relationship_functions(dest)) != len(RELATIONSHIP_SIGNATURES):
        details.append(
            "destination has an unexpected Phase 12 relationship overload count: "
            + str(len(relationship_functions(dest)))
        )
    for signature in RELATIONSHIP_SIGNATURES:
        reviewed_body = reviewed_bodies.get(signature) or ""
        source_row = source_rows.get(signature)
        dest_row = dest_rows.get(signature)
        if source_row is None:
            details.append(f"working database is missing {signature}")
        else:
            details.extend(
                relationship_row_issues(source_row, signature, reviewed_body, "working database")
            )
        if dest_row is None:
            details.append(f"destination is missing {signature}")
        else:
            details.extend(
                relationship_row_issues(dest_row, signature, reviewed_body, "destination")
            )
        if source_row is not None and dest_row is not None:
            source_body = extract_function_body(source_row.get("definition") or "")
            dest_body = extract_function_body(dest_row.get("definition") or "")
            if source_body != dest_body:
                details.append(
                    f"working database {signature} body differs from the destination"
                )
            for field in (
                "owner",
                "security_definer",
                "config",
                "volatility",
                "return_type",
                "argument_names",
                "execute",
            ):
                if source_row.get(field) != dest_row.get(field):
                    details.append(
                        f"working database {signature} {field} differs from the destination"
                    )
    return details


def function_body_contains_for_share(row: dict | None) -> bool:
    if not row:
        return False
    return "for share" in extract_function_body(row.get("definition") or "").lower()


def reject_unapproved_eligibility_concurrency(dest: dict) -> list[str]:
    details = []
    dest_functions = {
        normalized_signature(row["signature"]): row for row in dest.get("functions") or []
    }
    for signature in (ELIGIBILITY_SIGNATURE,) + LOCKING_RPC_SIGNATURES:
        if function_body_contains_for_share(dest_functions.get(signature)):
            details.append(
                "destination contains an eligibility concurrency change that requires "
                f"--hardened --profile-grant-integrity --profile-eligibility-concurrency: {signature}"
            )
    return details


def validate_eligibility_concurrency_destination(dest: dict, reviewed_bodies: dict[str, str]) -> list[str]:
    details = []
    dest_functions = {
        normalized_signature(row["signature"]): row for row in dest.get("functions") or []
    }
    eligibility = dest_functions.get(ELIGIBILITY_SIGNATURE)
    if eligibility is None:
        details.append(f"eligibility concurrency destination is missing {ELIGIBILITY_SIGNATURE}")
    else:
        if eligibility.get("owner") != "postgres":
            details.append("eligibility concurrency destination owner differs: eligibility trigger")
        if eligibility.get("security_definer") is not False:
            details.append("eligibility concurrency destination is not SECURITY INVOKER")
        if search_path_setting(eligibility.get("config")) != "public":
            details.append("eligibility concurrency destination search_path differs: eligibility trigger")
        if not sql_bodies_equivalent(
            extract_function_body(eligibility.get("definition") or ""),
            reviewed_bodies.get(ELIGIBILITY_SIGNATURE) or "",
        ):
            details.append("eligibility concurrency destination body differs from the reviewed locking definition")
        execute = eligibility.get("execute") or {}
        if execute.get("authenticated") is not True or execute.get("postgres") is not True:
            details.append("eligibility concurrency destination EXECUTE differs: eligibility trigger")
        if execute.get("anon") is not False or execute.get("service_role") is not False:
            details.append("eligibility concurrency destination EXECUTE is not limited: eligibility trigger")

    for signature in LOCKING_RPC_SIGNATURES + UNCHANGED_RPC_SIGNATURES:
        row = dest_functions.get(signature)
        if row is None:
            details.append(f"eligibility concurrency destination is missing {signature}")
            continue
        if extract_function_body(row.get("definition") or "") != reviewed_bodies.get(signature):
            details.append(f"eligibility concurrency destination body differs from reviewed source: {signature}")
        if row.get("security_definer") is not True:
            details.append(f"eligibility concurrency destination is not SECURITY DEFINER: {signature}")
        if search_path_setting(row.get("config")) != HARDENED_SEARCH_PATH:
            details.append(f"eligibility concurrency destination search_path differs: {signature}")
        execute = row.get("execute") or {}
        expected_execute = expected_hardened_execute()
        for role_name, expected in expected_execute.items():
            if execute.get(role_name) is not expected:
                details.append(
                    f"eligibility concurrency destination EXECUTE differs: {signature} {role_name}={execute.get(role_name)!r}"
                )
    return details


def compare_access_functions_eligibility_concurrency(
    source_access: dict,
    dest_access: dict,
    reviewed_bodies: dict[str, str],
) -> tuple[list[str], list[str]]:
    expected = []
    unexpected = []
    eligibility_key = ELIGIBILITY_SIGNATURE
    source_rest = {key: value for key, value in source_access.items() if key != eligibility_key}
    dest_rest = {key: value for key, value in dest_access.items() if key != eligibility_key}
    unexpected.extend(
        compare_maps(
            source_rest,
            dest_rest,
            "access function",
            ("owner", "security_definer", "config", "volatility", "definition"),
        )
    )
    source_row = source_access.get(eligibility_key)
    dest_row = dest_access.get(eligibility_key)
    if source_row is None:
        unexpected.append(f"access function missing on source: {eligibility_key}")
        return expected, unexpected
    if dest_row is None:
        unexpected.append(f"access function missing on destination: {eligibility_key}")
        return expected, unexpected
    dest_body = extract_function_body(dest_row.get("definition") or "")
    reviewed_ok = (
        dest_row.get("owner") == "postgres"
        and dest_row.get("security_definer") is False
        and search_path_setting(dest_row.get("config")) == "public"
        and sql_bodies_equivalent(dest_body, reviewed_bodies.get(eligibility_key) or "")
    )
    changed = field_differences(
        source_row,
        dest_row,
        ("owner", "security_definer", "config", "volatility", "definition"),
    )
    if not changed:
        if not reviewed_ok:
            unexpected.append("eligibility destination is not the reviewed locking definition")
        return expected, unexpected
    if reviewed_ok:
        expected.append(
            "expected eligibility concurrency change: "
            + eligibility_key
            + " ("
            + ", ".join(changed)
            + ")"
        )
    else:
        unexpected.append(
            "eligibility differs beyond the reviewed locking definition: "
            + eligibility_key
            + " ("
            + ", ".join(changed)
            + ")"
        )
    return expected, unexpected


def search_path_setting(config) -> str:
    for item in config or []:
        if str(item).startswith("search_path="):
            return str(item).split("=", 1)[1].strip()
    return ""


def expected_hardened_execute() -> dict:
    return {
        "postgres": True,
        "authenticated": True,
        "anon": False,
        "service_role": False,
        "public": False,
    }


def privilege_issue(role_name: str, table_name: str, privilege: str, expected, actual, column_name: str | None = None) -> str:
    target = f"{table_name}.{column_name}" if column_name else table_name
    return (
        f"hardened destination {role_name} {privilege} differs: {target} "
        f"expected={expected!r} actual={actual!r}"
    )


def validate_hardened_destination(
    source: dict,
    dest: dict,
    reviewed_bodies: dict[str, str],
    relationship_integrity_installed: bool = False,
) -> list[str]:
    details = []
    dest_functions = {
        normalized_signature(row["signature"]): row for row in dest.get("functions") or []
    }
    for signature in RPC_SIGNATURES:
        row = dest_functions.get(signature)
        if row is None:
            details.append(f"hardened destination is missing {signature}")
            continue
        if row.get("owner") != "postgres":
            details.append(f"hardened destination owner differs: {signature}")
        if row.get("security_definer") is not True:
            details.append(f"hardened destination is not SECURITY DEFINER: {signature}")
        if search_path_setting(row.get("config")) != HARDENED_SEARCH_PATH:
            details.append(f"hardened destination search_path differs: {signature}")
        if extract_function_body(row.get("definition") or "") != reviewed_bodies.get(signature):
            details.append(f"hardened destination body differs from reviewed source: {signature}")
        execute = row.get("execute") or {}
        expected_execute = expected_hardened_execute()
        for role_name, expected in expected_execute.items():
            if execute.get(role_name) is not expected:
                details.append(
                    f"hardened destination EXECUTE differs: {signature} {role_name}={execute.get(role_name)!r}"
                )

    table_rows = {
        (row["schema"], row["table"], row["role"]): row
        for row in dest.get("table_privileges") or []
    }
    authenticated_table = table_rows.get(("public", "projects", "authenticated"))
    if authenticated_table is None:
        details.append("hardened destination table privilege missing: public.projects.authenticated")
    else:
        expected_table = {
            "select": False,
            "insert": not relationship_integrity_installed,
            "delete": True,
            "update": False,
        }
        for privilege, expected in expected_table.items():
            actual = authenticated_table.get(privilege)
            if actual is not expected:
                details.append(
                    privilege_issue("authenticated", "public.projects", privilege, expected, actual)
                )

    for role_name in ("anon", "service_role", "PUBLIC"):
        row = table_rows.get(("public", "projects", role_name))
        if row is None:
            details.append(f"hardened destination table privilege missing: public.projects.{role_name}")
            continue
        if row.get("update") is not False:
            details.append(
                privilege_issue(role_name, "public.projects", "update", False, row.get("update"))
            )

    source_column_rows = {
        (row["schema"], row["table"], row["column"], row["role"]): row
        for row in source.get("column_privileges") or []
    }
    column_rows = {
        (row["schema"], row["table"], row["column"], row["role"]): row
        for row in dest.get("column_privileges") or []
    }
    source_project_columns = {
        row["column"]
        for row in source.get("column_privileges") or []
        if row.get("schema") == "public" and row.get("table") == "projects" and row.get("role") == "authenticated"
    }
    project_columns = {
        row["column"]
        for row in dest.get("column_privileges") or []
        if row.get("schema") == "public" and row.get("table") == "projects" and row.get("role") == "authenticated"
    }
    if not source_project_columns:
        details.append("hardened source project column privileges are missing")
    if not project_columns:
        details.append("hardened destination project column privileges are missing")

    required_select_columns = set(APPROVED_SELECT_COLUMNS) | set(DENIED_SELECT_COLUMNS)
    missing_required_columns = sorted(required_select_columns - project_columns)
    for column_name in missing_required_columns:
        details.append(
            f"hardened destination column privilege missing: public.projects.{column_name}.authenticated SELECT"
        )

    for column_name in sorted(project_columns | source_project_columns | required_select_columns):
        authenticated = column_rows.get(("public", "projects", column_name, "authenticated"))
        source_authenticated = source_column_rows.get(("public", "projects", column_name, "authenticated"))
        if authenticated is None:
            details.append(
                f"hardened destination column privilege missing: public.projects.{column_name}.authenticated"
            )
            continue
        expected_update = column_name in APPROVED_UPDATE_COLUMNS
        if authenticated.get("update") is not expected_update:
            details.append(
                privilege_issue(
                    "authenticated",
                    "public.projects",
                    "update",
                    expected_update,
                    authenticated.get("update"),
                    column_name,
                )
            )
        if column_name in APPROVED_SELECT_COLUMNS:
            if authenticated.get("select") is not True:
                details.append(
                    privilege_issue(
                        "authenticated",
                        "public.projects",
                        "select",
                        True,
                        authenticated.get("select"),
                        column_name,
                    )
                )
        elif column_name in DENIED_SELECT_COLUMNS:
            if authenticated.get("select") is not False:
                details.append(
                    privilege_issue(
                        "authenticated",
                        "public.projects",
                        "select",
                        False,
                        authenticated.get("select"),
                        column_name,
                    )
                )
        else:
            if source_authenticated is None:
                details.append(
                    f"hardened source column privilege missing: public.projects.{column_name}.authenticated SELECT"
                )
            elif authenticated.get("select") is not source_authenticated.get("select"):
                details.append(
                    privilege_issue(
                        "authenticated",
                        "public.projects",
                        "select",
                        source_authenticated.get("select"),
                        authenticated.get("select"),
                        column_name,
                    )
                )
        for role_name in ("anon", "service_role", "PUBLIC"):
            row = column_rows.get(("public", "projects", column_name, role_name))
            if row is None:
                details.append(
                    f"hardened destination column privilege missing: public.projects.{column_name}.{role_name}"
                )
                continue
            if row.get("update") is not False:
                details.append(
                    privilege_issue(
                        role_name,
                        "public.projects",
                        "update",
                        False,
                        row.get("update"),
                        column_name,
                    )
                )
        if relationship_integrity_installed:
            expected_insert = column_name in APPROVED_INSERT_COLUMNS
            if authenticated.get("insert") is not expected_insert:
                details.append(
                    privilege_issue(
                        "authenticated",
                        "public.projects",
                        "insert",
                        expected_insert,
                        authenticated.get("insert"),
                        column_name,
                    )
                )
            if column_name in DENIED_INSERT_COLUMNS and authenticated.get("insert") is not False:
                details.append(
                    privilege_issue(
                        "authenticated",
                        "public.projects",
                        "insert",
                        False,
                        authenticated.get("insert"),
                        column_name,
                    )
                )
            for role_name in ("anon", "service_role", "PUBLIC"):
                row = column_rows.get(("public", "projects", column_name, role_name))
                if row is None:
                    continue
                if row.get("insert") is not False:
                    details.append(
                        privilege_issue(
                            role_name,
                            "public.projects",
                            "insert",
                            False,
                            row.get("insert"),
                            column_name,
                        )
                    )
    return details


def compare_rpc_definitions_hardened(
    source_rpcs: dict,
    dest_rpcs: dict,
    reviewed_bodies: dict[str, str],
) -> tuple[list[str], list[str]]:
    expected = []
    unexpected = []
    for key in sorted(set(source_rpcs) | set(dest_rpcs)):
        if key not in source_rpcs:
            unexpected.append(f"rpc missing on source: {key}")
            continue
        if key not in dest_rpcs:
            unexpected.append(f"rpc missing on destination: {key}")
            continue
        source_row = source_rpcs[key]
        dest_row = dest_rpcs[key]
        if source_row.get("owner") != dest_row.get("owner") or source_row.get("volatility") != dest_row.get("volatility"):
            unexpected.append(f"rpc owner or volatility differs: {key}")
        dest_body = extract_function_body(dest_row.get("definition") or "")
        reviewed = reviewed_bodies.get(key)
        hardened_ok = (
            dest_row.get("security_definer") is True
            and search_path_setting(dest_row.get("config")) == HARDENED_SEARCH_PATH
            and dest_body == reviewed
        )
        changed = field_differences(
            source_row,
            dest_row,
            ("security_definer", "config", "definition"),
        )
        if not changed:
            if not hardened_ok:
                unexpected.append(f"rpc destination is not the reviewed hardened definition: {key}")
            continue
        if hardened_ok:
            expected.append(
                f"expected hardened rpc change: {key} ({', '.join(changed)})"
            )
        else:
            unexpected.append(
                f"rpc differs beyond the reviewed hardened definition: {key} ({', '.join(changed)})"
            )
    return expected, unexpected


def compare_function_security_hardened(source_functions: dict, dest_functions: dict) -> tuple[list[str], list[str]]:
    expected = []
    unexpected = []
    rpc_keys = set(RPC_SIGNATURES)
    for key in sorted(set(source_functions) | set(dest_functions)):
        if key not in source_functions:
            unexpected.append(f"function security missing on source: {key}")
            continue
        if key not in dest_functions:
            unexpected.append(f"function security missing on destination: {key}")
            continue
        source_row = source_functions[key]
        dest_row = dest_functions[key]
        if key not in rpc_keys:
            changed = field_differences(
                source_row,
                dest_row,
                ("owner", "security_definer", "config", "execute"),
            )
            if changed:
                unexpected.append(f"function security differs: {key} ({', '.join(changed)})")
            continue
        if source_row.get("owner") != dest_row.get("owner"):
            unexpected.append(f"function security owner differs: {key}")
        dest_execute = dest_row.get("execute") or {}
        expected_execute = expected_hardened_execute()
        execute_ok = all(dest_execute.get(role_name) is value for role_name, value in expected_execute.items())
        hardened_ok = (
            dest_row.get("security_definer") is True
            and search_path_setting(dest_row.get("config")) == HARDENED_SEARCH_PATH
            and execute_ok
        )
        changed = field_differences(
            source_row,
            dest_row,
            ("security_definer", "config", "execute"),
        )
        if not changed:
            if not hardened_ok:
                unexpected.append(f"function security destination is not hardened: {key}")
            continue
        if hardened_ok:
            expected.append(f"expected hardened function security change: {key} ({', '.join(changed)})")
        else:
            unexpected.append(
                f"function security differs beyond the approved hardened values: {key} ({', '.join(changed)})"
            )
    return expected, unexpected


def compare_table_privileges_hardened(source_privs: dict, dest_privs: dict) -> tuple[list[str], list[str]]:
    expected = []
    unexpected = []
    permitted_roles = {"authenticated", "anon", "service_role", "PUBLIC"}
    for key in sorted(set(source_privs) | set(dest_privs)):
        if key not in source_privs:
            unexpected.append(f"table privilege missing on source: {key}")
            continue
        if key not in dest_privs:
            unexpected.append(f"table privilege missing on destination: {key}")
            continue
        source_row = source_privs[key]
        dest_row = dest_privs[key]
        other_fields = ("select", "insert", "delete", "truncate", "references", "trigger")
        changed_other = field_differences(source_row, dest_row, other_fields)
        if changed_other:
            unexpected.append(f"table privilege differs: {key} ({', '.join(changed_other)})")
        if source_row.get("update") == dest_row.get("update"):
            continue
        schema, table, role_name = key.split(".", 2)
        if schema == "public" and table == "projects" and role_name in permitted_roles and dest_row.get("update") is False:
            expected.append(
                f"expected hardened table UPDATE change: {key} source={source_row.get('update')!r} destination=False"
            )
        else:
            unexpected.append(
                f"table privilege differs: {key} (update)"
            )
    return expected, unexpected


def compare_column_privileges_hardened(source_privs: dict, dest_privs: dict) -> tuple[list[str], list[str]]:
    expected = []
    unexpected = []
    permitted_roles = {"authenticated", "anon", "service_role", "PUBLIC"}
    for key in sorted(set(source_privs) | set(dest_privs)):
        if key not in source_privs:
            unexpected.append(f"column privilege missing on source: {key}")
            continue
        if key not in dest_privs:
            unexpected.append(f"column privilege missing on destination: {key}")
            continue
        source_row = source_privs[key]
        dest_row = dest_privs[key]
        changed_other = field_differences(source_row, dest_row, ("select", "insert", "references"))
        if changed_other:
            unexpected.append(f"column privilege differs: {key} ({', '.join(changed_other)})")
        if source_row.get("update") == dest_row.get("update"):
            continue
        parts = key.split(".")
        if len(parts) < 4:
            unexpected.append(f"column privilege differs: {key} (update)")
            continue
        schema, table, column_name, role_name = parts[0], parts[1], parts[2], ".".join(parts[3:])
        dest_update = dest_row.get("update")
        approved = (
            schema == "public"
            and table == "projects"
            and role_name in permitted_roles
            and (
                (role_name == "authenticated" and dest_update is (column_name in APPROVED_UPDATE_COLUMNS))
                or (role_name != "authenticated" and dest_update is False)
            )
        )
        if approved:
            expected.append(
                f"expected hardened column UPDATE change: {key} source={source_row.get('update')!r} destination={dest_update!r}"
            )
        else:
            unexpected.append(f"column privilege differs: {key} (update)")
    return expected, unexpected


def add_hardened_row(
    rows: list,
    category: str,
    source_count: int,
    dest_count: int,
    expected: list[str],
    unexpected: list[str],
) -> None:
    details = unexpected + expected
    if unexpected:
        status = "DIFFERENCE"
    elif expected:
        status = "EXPECTED"
    else:
        status = "MATCH"
    rows.append(
        {
            "category": category,
            "source": source_count,
            "destination": dest_count,
            "status": status,
            "details": details,
        }
    )


def add_row(
    rows: list,
    category: str,
    source_count: int,
    dest_count: int,
    details: list[str],
    expected_only: bool = False,
) -> None:
    if details and expected_only:
        status = "EXPECTED"
    elif details:
        status = "DIFFERENCE"
    else:
        status = "MATCH"
    rows.append(
        {
            "category": category,
            "source": source_count,
            "destination": dest_count,
            "status": status,
            "details": details,
        }
    )


def print_table(rows: list) -> None:
    print(f"{'category':<36} {'source':>8} {'destination':>12} {'result':<12} details")
    for row in rows:
        detail = "; ".join(row["details"][:6])
        if len(row["details"]) > 6:
            detail += f"; and {len(row['details']) - 6} more"
        print(
            f"{row['category']:<36} {row['source']:>8} {row['destination']:>12} {row['status']:<12} {detail}"
        )


PROFILE_GRANT_FK_KEY = "public.access_grants.access_grants_profile_user_id_fkey"


def normalize_constraint_definition(definition: str) -> str:
    return " ".join((definition or "").split()).lower()


def profile_grant_fk_issues(row: dict | None, database: str) -> list[str]:
    if row is None:
        return [f"profile grant foreign key missing on {database}"]
    issues = []
    if row.get("type") != "f":
        issues.append(f"profile grant constraint type is {row.get('type')!r} on {database}")
    definition = normalize_constraint_definition(row.get("definition") or "")
    if "foreign key (user_id)" not in definition:
        issues.append(f"profile grant foreign key does not reference user_id on {database}")
    if "references profiles(id)" not in definition and "references public.profiles(id)" not in definition:
        issues.append(f"profile grant foreign key does not reference profiles(id) on {database}")
    if "on delete cascade" not in definition:
        issues.append(f"profile grant foreign key is not ON DELETE CASCADE on {database}")
    if "on update cascade" in definition or "on update set null" in definition or "on update restrict" in definition:
        issues.append(f"profile grant foreign key update action is not NO ACTION on {database}")
    if "on update" in definition and "on update no action" not in definition:
        issues.append(f"profile grant foreign key has an unexpected update action on {database}")
    if "deferrable" in definition:
        issues.append(f"profile grant foreign key is deferrable on {database}")
    return issues


def compare_constraints_profile_grant_integrity(source: dict, dest: dict) -> list[str]:
    details = []
    dest_row = dest.get(PROFILE_GRANT_FK_KEY)
    details.extend(profile_grant_fk_issues(dest_row, "destination"))
    source_row = source.get(PROFILE_GRANT_FK_KEY)
    if source_row is not None:
        details.extend(profile_grant_fk_issues(source_row, "source"))
        if dest_row is not None:
            changed = field_differences(source_row, dest_row, ("type", "definition"))
            if changed:
                details.append(
                    "constraint differs: "
                    + PROFILE_GRANT_FK_KEY
                    + " ("
                    + ", ".join(changed)
                    + ")"
                )
    source_rest = {key: value for key, value in source.items() if key != PROFILE_GRANT_FK_KEY}
    dest_rest = {key: value for key, value in dest.items() if key != PROFILE_GRANT_FK_KEY}
    details.extend(compare_maps(source_rest, dest_rest, "constraint", ("type", "definition")))
    return details


def parse_mode(args: list[str] | None = None) -> tuple[bool, bool, bool, bool, bool, bool, bool, bool]:
    if args is None:
        args = sys.argv[1:]
    if not args:
        return False, False, False, False, False, False, False, False
    if args == ["--hardened"]:
        return True, False, False, False, False, False, False, False
    if args == ["--hardened", "--profile-grant-integrity"]:
        return True, True, False, False, False, False, False, False
    if args == ["--hardened", "--profile-grant-integrity", "--profile-eligibility-concurrency"]:
        return True, True, True, False, False, False, False, False
    if args == [
        "--hardened",
        "--profile-grant-integrity",
        "--profile-eligibility-concurrency",
        "--atomic-project-save",
    ]:
        return True, True, True, True, False, False, False, False
    if args == [
        "--hardened",
        "--profile-grant-integrity",
        "--profile-eligibility-concurrency",
        "--atomic-project-save-installed",
    ]:
        return True, True, True, False, True, False, False, False
    if args == [
        "--hardened",
        "--profile-grant-integrity",
        "--profile-eligibility-concurrency",
        "--atomic-project-save-installed",
        "--relationship-integrity-installed",
    ]:
        return True, True, True, False, True, True, False, False
    if args == [
        "--hardened",
        "--profile-grant-integrity",
        "--profile-eligibility-concurrency",
        "--atomic-project-save-installed",
        "--relationship-integrity-installed",
        "--public-tracking-installed",
    ]:
        return True, True, True, False, True, True, True, False
    if args == [
        "--hardened",
        "--profile-grant-integrity",
        "--profile-eligibility-concurrency",
        "--atomic-project-save-installed",
        "--relationship-integrity-installed",
        "--public-tracking-installed",
        "--messaging-installed",
    ]:
        return True, True, True, False, True, True, True, True
    raise CatalogError(
        "This script accepts only an optional --hardened flag, "
        "--hardened --profile-grant-integrity, "
        "--hardened --profile-grant-integrity --profile-eligibility-concurrency, "
        "--hardened --profile-grant-integrity --profile-eligibility-concurrency "
        "--atomic-project-save, "
        "--hardened --profile-grant-integrity --profile-eligibility-concurrency "
        "--atomic-project-save-installed, "
        "--hardened --profile-grant-integrity --profile-eligibility-concurrency "
        "--atomic-project-save-installed --relationship-integrity-installed, "
        "--hardened --profile-grant-integrity --profile-eligibility-concurrency "
        "--atomic-project-save-installed --relationship-integrity-installed "
        "--public-tracking-installed, or "
        "--hardened --profile-grant-integrity --profile-eligibility-concurrency "
        "--atomic-project-save-installed --relationship-integrity-installed "
        "--public-tracking-installed --messaging-installed."
    )


def main() -> int:
    try:
        (
            hardened,
            profile_grant_integrity,
            eligibility_concurrency,
            atomic_project_save,
            atomic_project_save_installed,
            relationship_integrity_installed,
            public_tracking_installed,
            messaging_installed,
        ) = parse_mode()
        source = run_catalog(SOURCE_DB)
        dest = run_catalog(DEST_DB)
        for catalog, database in ((source, SOURCE_DB), (dest, DEST_DB)):
            for key in (
                "functions",
                "triggers",
                "policies",
                "rls",
                "table_privileges",
                "column_privileges",
                "columns",
                "constraints",
                "indexes",
                "sequences",
                "extensions",
            ):
                require_nonempty(catalog, key, database)
    except CatalogError as error:
        print(f"{'execution':<36} {'-':>8} {'-':>12} {'ERROR':<12} {error}")
        print("CATALOG EQUIVALENCE FAILED")
        return 2

    rows = []
    missing = missing_required(source, dest)
    reviewed_bodies = {}
    reviewed_eligibility_bodies = {}
    reviewed_atomic_body = ""
    reviewed_relationship_bodies_map = {}
    if hardened:
        try:
            reviewed_bodies = reviewed_rpc_bodies()
            if eligibility_concurrency:
                reviewed_eligibility_bodies = reviewed_eligibility_concurrency_bodies()
            if atomic_project_save or atomic_project_save_installed:
                reviewed_atomic_body = reviewed_atomic_save_body()
            if relationship_integrity_installed:
                reviewed_relationship_bodies_map = reviewed_relationship_bodies()
        except CatalogError as error:
            print(f"{'execution':<36} {'-':>8} {'-':>12} {'ERROR':<12} {error}")
            print("CATALOG EQUIVALENCE FAILED")
            return 2
        destination_issues = validate_hardened_destination(
            source,
            dest,
            reviewed_bodies,
            relationship_integrity_installed,
        )
        add_row(rows, "hardened destination", 0, len(RPC_SIGNATURES), destination_issues)
        if eligibility_concurrency:
            eligibility_issues = validate_eligibility_concurrency_destination(
                dest, reviewed_eligibility_bodies
            )
            add_row(
                rows,
                "eligibility concurrency destination",
                0,
                5,
                eligibility_issues,
            )
        else:
            add_row(
                rows,
                "unapproved eligibility concurrency",
                0,
                3,
                reject_unapproved_eligibility_concurrency(dest),
            )
        if atomic_project_save:
            atomic_issues = validate_atomic_project_save(source, dest, reviewed_atomic_body)
            add_row(
                rows,
                "atomic project save destination",
                0,
                1,
                atomic_issues,
            )
        elif atomic_project_save_installed:
            atomic_issues = validate_installed_atomic_project_save(
                source, dest, reviewed_atomic_body
            )
            add_row(
                rows,
                "installed atomic project save",
                1,
                1,
                atomic_issues,
            )
        else:
            add_row(
                rows,
                "unapproved atomic project save",
                0,
                1,
                reject_unapproved_atomic_project_save(source, dest),
            )
        if relationship_integrity_installed:
            relationship_issues = validate_installed_relationship_integrity(
                source, dest, reviewed_relationship_bodies_map
            )
            add_row(
                rows,
                "installed relationship integrity",
                3,
                3,
                relationship_issues,
            )
        else:
            add_row(
                rows,
                "unapproved relationship integrity",
                0,
                3,
                reject_unapproved_relationship_integrity(source, dest),
            )
        if public_tracking_installed:
            tracking_issues = validate_installed_public_tracking(source, dest)
            add_row(
                rows,
                "installed public tracking",
                3,
                3,
                tracking_issues,
            )
        else:
            add_row(
                rows,
                "unapproved public tracking",
                0,
                3,
                reject_unapproved_public_tracking(source, dest),
            )
        source_messaging = probe_messaging(SOURCE_DB)
        dest_messaging = probe_messaging(DEST_DB)
        if messaging_installed:
            messaging_issues = validate_installed_messaging(source_messaging, dest_messaging)
            add_row(
                rows,
                "installed messaging",
                7,
                7,
                messaging_issues,
            )
        else:
            add_row(
                rows,
                "unapproved messaging",
                0,
                7,
                reject_unapproved_messaging(source_messaging, dest_messaging),
            )

    if not hardened:
        add_row(
            rows,
            "unapproved eligibility concurrency",
            0,
            3,
            reject_unapproved_eligibility_concurrency(dest),
        )
        add_row(
            rows,
            "unapproved atomic project save",
            0,
            1,
            reject_unapproved_atomic_project_save(source, dest),
        )
        add_row(
            rows,
            "unapproved relationship integrity",
            0,
            3,
            reject_unapproved_relationship_integrity(source, dest),
        )
        add_row(
            rows,
            "unapproved public tracking",
            0,
            3,
            reject_unapproved_public_tracking(source, dest),
        )
        add_row(
            rows,
            "unapproved messaging",
            0,
            7,
            reject_unapproved_messaging(probe_messaging(SOURCE_DB), probe_messaging(DEST_DB)),
        )

    source_rpcs = functions_named(source, RPC_NAMES)
    dest_rpcs = functions_named(dest, RPC_NAMES)
    if hardened:
        expected, unexpected = compare_rpc_definitions_hardened(source_rpcs, dest_rpcs, reviewed_bodies)
        add_hardened_row(rows, "rpc definitions", len(source_rpcs), len(dest_rpcs), expected, unexpected)
    else:
        add_row(
            rows,
            "rpc definitions",
            len(source_rpcs),
            len(dest_rpcs),
            compare_maps(source_rpcs, dest_rpcs, "rpc", ("owner", "security_definer", "config", "volatility", "definition")),
        )

    source_access = functions_named(source, ACCESS_FUNCTION_NAMES)
    dest_access = functions_named(dest, ACCESS_FUNCTION_NAMES)
    if eligibility_concurrency:
        expected, unexpected = compare_access_functions_eligibility_concurrency(
            source_access, dest_access, reviewed_eligibility_bodies
        )
        add_hardened_row(
            rows,
            "access-control functions",
            len(source_access),
            len(dest_access),
            expected,
            unexpected,
        )
    else:
        add_row(
            rows,
            "access-control functions",
            len(source_access),
            len(dest_access),
            compare_maps(
                source_access,
                dest_access,
                "access function",
                ("owner", "security_definer", "config", "volatility", "definition"),
            ),
        )

    source_lifecycle = functions_named(source, LIFECYCLE_FUNCTION_NAMES)
    dest_lifecycle = functions_named(dest, LIFECYCLE_FUNCTION_NAMES)
    add_row(
        rows,
        "lifecycle functions",
        len(source_lifecycle),
        len(dest_lifecycle),
        compare_maps(
            source_lifecycle,
            dest_lifecycle,
            "lifecycle function",
            ("owner", "security_definer", "config", "volatility", "definition"),
        ),
    )

    source_triggers = index_by(source["triggers"], lambda row: f"{row['schema']}.{row['table']}.{row['name']}")
    dest_triggers = index_by(dest["triggers"], lambda row: f"{row['schema']}.{row['table']}.{row['name']}")
    add_row(
        rows,
        "triggers",
        len(source_triggers),
        len(dest_triggers),
        compare_maps(source_triggers, dest_triggers, "trigger", ("enabled", "type", "function", "definition")),
    )

    source_policies = index_by(source["policies"], lambda row: f"{row['schema']}.{row['table']}.{row['name']}")
    dest_policies = index_by(dest["policies"], lambda row: f"{row['schema']}.{row['table']}.{row['name']}")
    add_row(
        rows,
        "policies",
        len(source_policies),
        len(dest_policies),
        compare_maps(
            source_policies,
            dest_policies,
            "policy",
            ("permissive", "roles", "command", "using", "check"),
        ),
    )

    source_rls = index_by(source["rls"], lambda row: f"{row['schema']}.{row['table']}")
    dest_rls = index_by(dest["rls"], lambda row: f"{row['schema']}.{row['table']}")
    add_row(
        rows,
        "row-level security flags",
        len(source_rls),
        len(dest_rls),
        compare_maps(source_rls, dest_rls, "rls", ("enabled", "forced")),
    )

    source_table_privs = index_by(
        source["table_privileges"], lambda row: f"{row['schema']}.{row['table']}.{row['role']}"
    )
    dest_table_privs = index_by(
        dest["table_privileges"], lambda row: f"{row['schema']}.{row['table']}.{row['role']}"
    )
    if hardened:
        expected, unexpected = compare_table_privileges_hardened(source_table_privs, dest_table_privs)
        add_hardened_row(rows, "table privileges", len(source_table_privs), len(dest_table_privs), expected, unexpected)
    else:
        add_row(
            rows,
            "table privileges",
            len(source_table_privs),
            len(dest_table_privs),
            compare_maps(
                source_table_privs,
                dest_table_privs,
                "table privilege",
                ("select", "insert", "update", "delete", "truncate", "references", "trigger"),
            ),
        )

    source_column_privs = index_by(
        source["column_privileges"],
        lambda row: f"{row['schema']}.{row['table']}.{row['column']}.{row['role']}",
    )
    dest_column_privs = index_by(
        dest["column_privileges"],
        lambda row: f"{row['schema']}.{row['table']}.{row['column']}.{row['role']}",
    )
    if hardened:
        expected, unexpected = compare_column_privileges_hardened(source_column_privs, dest_column_privs)
        add_hardened_row(rows, "column privileges", len(source_column_privs), len(dest_column_privs), expected, unexpected)
    else:
        add_row(
            rows,
            "column privileges",
            len(source_column_privs),
            len(dest_column_privs),
            compare_maps(
                source_column_privs,
                dest_column_privs,
                "column privilege",
                ("select", "insert", "update", "references"),
            ),
        )

    source_functions = index_by(source["functions"], lambda row: normalized_signature(row["signature"]))
    dest_functions = index_by(dest["functions"], lambda row: normalized_signature(row["signature"]))
    if atomic_project_save or atomic_project_save_installed:
        source_functions = without_atomic_save_functions(source_functions)
        dest_functions = without_atomic_save_functions(dest_functions)
    if relationship_integrity_installed:
        source_functions = without_relationship_functions(source_functions)
        dest_functions = without_relationship_functions(dest_functions)
    if hardened:
        expected, unexpected = compare_function_security_hardened(source_functions, dest_functions)
        add_hardened_row(
            rows,
            "function security and execute",
            len(source_functions),
            len(dest_functions),
            expected,
            unexpected,
        )
    else:
        add_row(
            rows,
            "function security and execute",
            len(source_functions),
            len(dest_functions),
            compare_maps(
                source_functions,
                dest_functions,
                "function security",
                ("owner", "security_definer", "config", "execute"),
            ),
        )

    source_columns = index_by(source["columns"], lambda row: f"{row['schema']}.{row['table']}.{row['column']}")
    dest_columns = index_by(dest["columns"], lambda row: f"{row['schema']}.{row['table']}.{row['column']}")
    add_row(
        rows,
        "columns",
        len(source_columns),
        len(dest_columns),
        compare_maps(
            source_columns,
            dest_columns,
            "column",
            ("type", "nullable", "default", "identity", "generated"),
        ),
    )

    source_constraints = index_by(
        source["constraints"], lambda row: f"{row['schema']}.{row['table']}.{row['name']}"
    )
    dest_constraints = index_by(dest["constraints"], lambda row: f"{row['schema']}.{row['table']}.{row['name']}")
    if profile_grant_integrity:
        constraint_details = compare_constraints_profile_grant_integrity(
            source_constraints, dest_constraints
        )
    else:
        constraint_details = compare_maps(
            source_constraints, dest_constraints, "constraint", ("type", "definition")
        )
    add_row(
        rows,
        "constraints",
        len(source_constraints),
        len(dest_constraints),
        constraint_details,
    )

    source_indexes = index_by(source["indexes"], lambda row: f"{row['schema']}.{row['table']}.{row['name']}")
    dest_indexes = index_by(dest["indexes"], lambda row: f"{row['schema']}.{row['table']}.{row['name']}")
    add_row(
        rows,
        "indexes",
        len(source_indexes),
        len(dest_indexes),
        compare_maps(source_indexes, dest_indexes, "index", ("definition",)),
    )

    source_sequences = index_by(source["sequences"], lambda row: f"{row['schema']}.{row['name']}")
    dest_sequences = index_by(dest["sequences"], lambda row: f"{row['schema']}.{row['name']}")
    add_row(
        rows,
        "sequences",
        len(source_sequences),
        len(dest_sequences),
        compare_maps(
            source_sequences,
            dest_sequences,
            "sequence",
            ("type", "start", "increment", "min", "max", "cycle"),
        ),
    )

    source_extensions = index_by(source["extensions"], lambda row: row["name"])
    dest_extensions = index_by(dest["extensions"], lambda row: row["name"])
    add_row(
        rows,
        "extensions",
        len(source_extensions),
        len(dest_extensions),
        compare_maps(source_extensions, dest_extensions, "extension", ("version", "schema")),
    )

    database_details = []
    if source.get("database") != dest.get("database"):
        database_details.append("encoding, locale, or owner differs")
    add_row(rows, "database identity", 1, 1, database_details)

    expected_settings, unexpected_settings = compare_settings(
        source.get("settings") or [], dest.get("settings") or []
    )
    add_row(
        rows,
        "database settings",
        len(source.get("settings") or []),
        len(dest.get("settings") or []),
        expected_settings + unexpected_settings,
        expected_only=bool(expected_settings) and not unexpected_settings,
    )

    add_row(rows, "required objects", len(REQUIRED_FUNCTIONS), len(REQUIRED_FUNCTIONS), missing)

    print_table(rows)
    unexpected = [row for row in rows if row["status"] in ("DIFFERENCE", "ERROR")]
    if unexpected:
        print("HARDENED CATALOG COMPARISON FAILED" if hardened else "CATALOG EQUIVALENCE FAILED")
        return 1
    print("HARDENED CATALOG COMPARISON PASSED" if hardened else "CATALOG EQUIVALENCE PASSED")
    return 0


if __name__ == "__main__":
    sys.exit(main())
