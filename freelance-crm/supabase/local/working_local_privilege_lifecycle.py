#!/usr/bin/env python3
"""Working-local temporary MAINTAIN privilege lifecycle and State A/B/C checks.

This helper never executes unrestricted administrative SQL. The only
permitted mutations are the exact GRANT and REVOKE statements for
storage.migrations MAINTAIN to postgres. Installer execution remains a
separate postgres session.
"""

from __future__ import annotations

import hashlib
import importlib.util
import json
import os
import stat
from datetime import datetime, timezone
from pathlib import Path

SCRIPT_DIR = Path(__file__).resolve().parent
SCHEMA_VERSION = "working-local-privilege-lifecycle/v1"
GRANT_HEADER = "WORKING-LOCAL-PRIVILEGE-GRANT"
REVOKE_HEADER = "WORKING-LOCAL-PRIVILEGE-REVOKE"
STATE_B_HEADER = "WORKING-LOCAL-STATE-B-BASELINE"
GRANT_AUTH_HEADER = "WORKING-LOCAL-PRIVILEGE-GRANT-AUTHORIZATION"
REVOKE_AUTH_HEADER = "WORKING-LOCAL-PRIVILEGE-REVOKE-AUTHORIZATION"
GRANT_AUTH_PHRASE = "AUTHORIZE WORKING LOCAL STORAGE MIGRATIONS MAINTAIN GRANT"
REVOKE_AUTH_PHRASE = "AUTHORIZE WORKING LOCAL STORAGE MIGRATIONS MAINTAIN REVOKE"
GRANT_SQL = "GRANT MAINTAIN ON TABLE storage.migrations TO postgres;"
REVOKE_SQL = "REVOKE MAINTAIN ON TABLE storage.migrations FROM postgres;"
AUTHORIZED_TABLE = "storage.migrations"
AUTHORIZED_SCHEMA = "storage"
AUTHORIZED_RELATION = "migrations"
AUTHORIZED_GRANTEE = "postgres"
AUTHORIZED_PRIVILEGE = "MAINTAIN"
AUTHORIZED_OWNER = "supabase_storage_admin"
ADMIN_DB_USER = "supabase_admin"
EXPECTED_ROW_COUNT = 82
FILE_MODE = 0o600
WORKING_CONTAINER = "supabase_db_freelance-crm-local"
WORKING_CONTAINER_ID = "f9be47cb190f793203d581b864a569a9d207719628f27388786c431d039564fc"
WORKING_VOLUME = "supabase_db_freelance-crm-local"
WORKING_IMAGE = "public.ecr.aws/supabase/postgres:17.12.0.002"
WORKING_IMAGE_ID = "sha256:0b64586fb84124b9070525a6528616594a1aa84a75d84cd4c3d43acc8de3ba92"
DATABASE = "postgres"
FORBIDDEN_DATABASE = "freelance_crm_concurrency_test"
ORIGINAL_ACL = None
TEMPORARY_ACL = "{supabase_storage_admin=arwdDxtm/supabase_storage_admin,postgres=m/supabase_storage_admin}"
OWNER_DEFAULT_ACL = "{supabase_storage_admin=arwdDxtm/supabase_storage_admin}"
HISTORICAL_INSTALLER_SHA256 = "c43e3b4957e53f97cc7314c25c11bfe32c33e5736ee71627498071ff53fdd558"
APPROVED_REVISION_SHA256 = "03077bec155d9b5ec75ef5ea0d5189f6d79f62c7aa4033a8a6ea06067954e683"
BACKUP_ID = "wlb_20261223T173833Z_12139d0c697d10f9"
MAINTENANCE_WINDOW_ID = "wlmw_20261223T173608Z_86e8890d454d316c"
STATE_A_CATALOG = "4cdb2e516b0978795f9a2387e3a18fbc90f498f53ab722e6627a0edf051b57a5"
STATE_A_METADATA = "2d445e125ae7dde5ca2b809c5c7521325ca8ac6754aabb62f1057c25b0d3a1c2"

FAILURE_CASES = {
    "A": {
        "name": "Preflight failure before privilege grant",
        "persistent_state": "State A unchanged",
        "temporary_privilege_remains": False,
        "cleanup_safe": False,
        "further_approval_required": True,
        "services_remain_stopped": True,
        "automatic_retry": False,
        "automatic_restore": False,
    },
    "B": {
        "name": "Privilege grant failure",
        "persistent_state": "State A expected; inspect ACL before any further mutation",
        "temporary_privilege_remains": False,
        "cleanup_safe": False,
        "further_approval_required": True,
        "services_remain_stopped": True,
        "automatic_retry": False,
        "automatic_restore": False,
    },
    "C": {
        "name": "Privilege grant succeeds but independent delta verification fails",
        "persistent_state": "Privilege may be present; catalog must be inspected",
        "temporary_privilege_remains": True,
        "cleanup_safe": False,
        "further_approval_required": True,
        "services_remain_stopped": True,
        "automatic_retry": False,
        "automatic_restore": False,
    },
    "D": {
        "name": "Installer not started after successful grant",
        "persistent_state": "State B",
        "temporary_privilege_remains": True,
        "cleanup_safe": True,
        "further_approval_required": True,
        "services_remain_stopped": True,
        "automatic_retry": False,
        "automatic_restore": False,
    },
    "E": {
        "name": "Installer fails before COMMIT with independently confirmed rollback",
        "persistent_state": "State B restored",
        "temporary_privilege_remains": True,
        "cleanup_safe": True,
        "further_approval_required": True,
        "services_remain_stopped": True,
        "automatic_retry": False,
        "automatic_restore": False,
    },
    "F": {
        "name": "Installer outcome ambiguous",
        "persistent_state": "Unknown until session settlement and independent inspection",
        "temporary_privilege_remains": True,
        "cleanup_safe": False,
        "further_approval_required": True,
        "services_remain_stopped": True,
        "automatic_retry": False,
        "automatic_restore": False,
    },
    "G": {
        "name": "COMMIT acknowledged but independent verification fails",
        "persistent_state": "Installed catalog with temporary MAINTAIN still present",
        "temporary_privilege_remains": True,
        "cleanup_safe": False,
        "further_approval_required": True,
        "services_remain_stopped": True,
        "automatic_retry": False,
        "automatic_restore": False,
    },
    "H": {
        "name": "Installation verified but privilege cleanup fails",
        "persistent_state": "Installed catalog; MAINTAIN may remain",
        "temporary_privilege_remains": True,
        "cleanup_safe": False,
        "further_approval_required": True,
        "services_remain_stopped": True,
        "automatic_retry": False,
        "automatic_restore": False,
    },
    "I": {
        "name": "Privilege cleanup succeeds but final verification fails",
        "persistent_state": "Installed catalog after revoke; State C not confirmed",
        "temporary_privilege_remains": False,
        "cleanup_safe": False,
        "further_approval_required": True,
        "services_remain_stopped": True,
        "automatic_retry": False,
        "automatic_restore": False,
    },
}


class PrivilegeLifecycleError(ValueError):
    """Raised when a working-local privilege lifecycle check fails."""


def load_module(name: str, path: Path):
    spec = importlib.util.spec_from_file_location(name, path)
    if spec is None or spec.loader is None:
        raise PrivilegeLifecycleError(path.name + " could not be loaded.")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def load_semantic():
    return load_module("restore_semantic_compare", SCRIPT_DIR / "restore_semantic_compare.py")


def utc_now() -> str:
    return datetime.now(timezone.utc).replace(microsecond=0).isoformat()


def sha256_file(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def refuse_unauthorized_sql(sql_text: str, *, revoke: bool = False) -> str:
    expected = REVOKE_SQL if revoke else GRANT_SQL
    normalized = " ".join((sql_text or "").split())
    if normalized != expected:
        raise PrivilegeLifecycleError("Privilege lifecycle refused: SQL is not the exact authorized statement.")
    upper = normalized.upper()
    if "WITH GRANT OPTION" in upper:
        raise PrivilegeLifecycleError("Privilege lifecycle refused: GRANT OPTION is not authorized.")
    if any(token in upper for token in ("INSERT", "UPDATE", "DELETE", "TRUNCATE", "GRANT ROLE", "ALTER TABLE")):
        raise PrivilegeLifecycleError("Privilege lifecycle refused: additional privileges or ownership changes are not authorized.")
    if "STORAGE.MIGRATIONS" not in upper:
        raise PrivilegeLifecycleError("Privilege lifecycle refused: table is not storage.migrations.")
    if " TO POSTGRES" not in upper and " FROM POSTGRES" not in upper:
        raise PrivilegeLifecycleError("Privilege lifecycle refused: grantee is not postgres.")
    return expected


def explode_table_acl(acl_value, owner: str = AUTHORIZED_OWNER) -> list[dict]:
    return load_semantic().expand_acl(acl_value, owner=owner, kind="table")


def authorized_grant_delta(before_acl, after_acl, owner: str = AUTHORIZED_OWNER) -> dict:
    before = explode_table_acl(before_acl, owner)
    after = explode_table_acl(after_acl, owner)
    expected_extra = {
        "grantor": owner,
        "grantee": AUTHORIZED_GRANTEE,
        "privilege": AUTHORIZED_PRIVILEGE,
        "grantable": False,
    }
    if before_acl is not None:
        raise PrivilegeLifecycleError("Privilege lifecycle refused: original storage.migrations ACL is not NULL.")
    if expected_extra in before:
        raise PrivilegeLifecycleError("Privilege lifecycle refused: MAINTAIN is already present.")
    expected_after = sorted(before + [expected_extra], key=lambda item: (item["grantor"], item["grantee"], item["privilege"], item["grantable"]))
    if after != expected_after:
        raise PrivilegeLifecycleError("Privilege lifecycle verification failed: ACL delta is not the exact authorized MAINTAIN grant.")
    extra = [item for item in after if item not in before]
    missing = [item for item in before if item not in after]
    if extra != [expected_extra] or missing:
        raise PrivilegeLifecycleError("Privilege lifecycle verification failed: unexpected ACL entries changed.")
    if after_acl != TEMPORARY_ACL:
        raise PrivilegeLifecycleError("Privilege lifecycle verification failed: temporary ACL representation is unexpected.")
    return {
        "table": AUTHORIZED_TABLE,
        "owner": owner,
        "before_raw_acl": before_acl,
        "after_raw_acl": after_acl,
        "before_exploded": before,
        "after_exploded": after,
        "added": extra,
        "removed": missing,
    }


def cleanup_acl_assessment(original_raw_acl, current_raw_acl, owner: str = AUTHORIZED_OWNER) -> dict:
    original = explode_table_acl(original_raw_acl, owner)
    current = explode_table_acl(current_raw_acl, owner)
    owner_default = current_raw_acl == OWNER_DEFAULT_ACL
    unexpected = current_raw_acl not in {None, OWNER_DEFAULT_ACL}
    if unexpected:
        raise PrivilegeLifecycleError("Privilege lifecycle verification failed: unexpected post-cleanup ACL representation.")
    if original != current:
        raise PrivilegeLifecycleError("Privilege lifecycle verification failed: post-cleanup ACL semantics do not match the original owner privileges.")
    return {
        "original_raw_acl": original_raw_acl,
        "current_raw_acl": current_raw_acl,
        "raw_acl_restored_exactly": original_raw_acl == current_raw_acl,
        "semantic_acl_match": original == current,
        "original_exploded": original,
        "current_exploded": current,
        "null_versus_explicit": original_raw_acl is None and current_raw_acl == OWNER_DEFAULT_ACL,
        "approved_owner_default_candidate": owner_default,
    }


def table_acl_row(snapshot: dict) -> dict:
    for row in snapshot.get("table_acls") or []:
        if row.get("schema") == AUTHORIZED_SCHEMA and row.get("table") == AUTHORIZED_RELATION:
            return row
    raise PrivilegeLifecycleError("storage.migrations table ACL is missing from the catalog snapshot.")


def snapshots_differ_only_by_authorized_acl(current: dict, baseline: dict) -> dict:
    if not isinstance(current, dict) or not isinstance(baseline, dict):
        raise PrivilegeLifecycleError("Catalog snapshot is missing.")
    current_copy = dict(current)
    baseline_copy = dict(baseline)
    current_acls = list(current_copy.pop("table_acls") or [])
    baseline_acls = list(baseline_copy.pop("table_acls") or [])
    if current_copy != baseline_copy:
        raise PrivilegeLifecycleError("Unexpected catalog difference outside table ACLs.")
    current_index = {(row.get("schema"), row.get("table")): row for row in current_acls}
    baseline_index = {(row.get("schema"), row.get("table")): row for row in baseline_acls}
    if set(current_index) != set(baseline_index):
        raise PrivilegeLifecycleError("Table ACL relation identity changed.")
    changed = []
    for key, before in baseline_index.items():
        after = current_index[key]
        if key == (AUTHORIZED_SCHEMA, AUTHORIZED_RELATION):
            changed.append(authorized_grant_delta(before.get("acl"), after.get("acl")))
            continue
        if after != before:
            raise PrivilegeLifecycleError("Unrelated table privilege changed: " + str(key) + ".")
    if len(changed) != 1:
        raise PrivilegeLifecycleError("Authorized storage.migrations ACL delta was not observed.")
    return changed[0]


def catalog_for_state_c_comparison(current: dict, original_acl=None) -> dict:
    assessment_row = table_acl_row(current)
    cleanup_acl_assessment(original_acl, assessment_row.get("acl"))
    rewritten = dict(current)
    rewritten_acls = []
    for row in current.get("table_acls") or []:
        item = dict(row)
        if item.get("schema") == AUTHORIZED_SCHEMA and item.get("table") == AUTHORIZED_RELATION:
            item["acl"] = original_acl
        rewritten_acls.append(item)
    rewritten["table_acls"] = rewritten_acls
    return rewritten


def inspect_sql() -> str:
    return """
BEGIN TRANSACTION ISOLATION LEVEL READ COMMITTED READ ONLY;
SELECT json_build_object(
  'current_user', current_user,
  'database', current_database(),
  'unix_socket', pg_catalog.inet_server_addr() IS NULL AND pg_catalog.inet_client_addr() IS NULL,
  'rolsuper', (SELECT rolsuper FROM pg_catalog.pg_roles WHERE rolname = current_user),
  'memberships', (
    SELECT coalesce(json_agg(granted.rolname ORDER BY granted.rolname), '[]'::json)
    FROM pg_catalog.pg_auth_members m
    JOIN pg_catalog.pg_roles member ON member.oid = m.member
    JOIN pg_catalog.pg_roles granted ON granted.oid = m.roleid
    WHERE member.rolname = current_user
  ),
  'exists', pg_catalog.to_regclass('storage.migrations') IS NOT NULL,
  'owner', (SELECT pg_catalog.pg_get_userbyid(relowner) FROM pg_catalog.pg_class WHERE oid = 'storage.migrations'::regclass),
  'raw_acl', (SELECT relacl::text FROM pg_catalog.pg_class WHERE oid = 'storage.migrations'::regclass),
  'row_count', (SELECT count(*) FROM storage.migrations),
  'fingerprint', (
    SELECT md5(coalesce(string_agg(md5(pg_catalog.row_to_json(src)::text), '' ORDER BY md5(pg_catalog.row_to_json(src)::text), pg_catalog.row_to_json(src)::text), ''))
    FROM storage.migrations AS src
  ),
  'select', has_table_privilege('postgres', 'storage.migrations', 'SELECT'),
  'insert', has_table_privilege('postgres', 'storage.migrations', 'INSERT'),
  'update', has_table_privilege('postgres', 'storage.migrations', 'UPDATE'),
  'delete', has_table_privilege('postgres', 'storage.migrations', 'DELETE'),
  'truncate', has_table_privilege('postgres', 'storage.migrations', 'TRUNCATE'),
  'maintain', has_table_privilege('postgres', 'storage.migrations', 'MAINTAIN'),
  'maintain_grantable', has_table_privilege('postgres', 'storage.migrations', 'MAINTAIN WITH GRANT OPTION')
);
ROLLBACK;
"""


def require_state_a_privilege(state: dict, expected_fingerprint: str) -> None:
    if state.get("exists") is not True:
        raise PrivilegeLifecycleError("State A refused: storage.migrations is missing.")
    if state.get("owner") != AUTHORIZED_OWNER:
        raise PrivilegeLifecycleError("State A refused: storage.migrations owner is unexpected.")
    if state.get("raw_acl") is not None:
        raise PrivilegeLifecycleError("State A refused: storage.migrations ACL is not the original NULL ACL.")
    if state.get("rolsuper") is not False:
        raise PrivilegeLifecycleError("State A refused: postgres is a superuser.")
    if state.get("maintain") is not False:
        raise PrivilegeLifecycleError("State A refused: postgres already has MAINTAIN.")
    for privilege in ("insert", "update", "delete", "truncate"):
        if state.get(privilege) is not False:
            raise PrivilegeLifecycleError("State A refused: postgres already has " + privilege.upper() + ".")
    if int(state.get("row_count") or -1) != EXPECTED_ROW_COUNT:
        raise PrivilegeLifecycleError("State A refused: storage.migrations row count is unexpected.")
    if expected_fingerprint and state.get("fingerprint") != expected_fingerprint:
        raise PrivilegeLifecycleError("State A refused: storage.migrations data fingerprint changed.")
    if state.get("current_user") != "postgres" or state.get("unix_socket") is not True:
        raise PrivilegeLifecycleError("State A refused: inspection identity is unexpected.")


def require_state_b_privilege(state: dict, before: dict) -> None:
    if state.get("owner") != AUTHORIZED_OWNER:
        raise PrivilegeLifecycleError("State B verification failed: table ownership changed.")
    if state.get("rolsuper") is not False:
        raise PrivilegeLifecycleError("State B verification failed: postgres became a superuser.")
    if state.get("maintain") is not True:
        raise PrivilegeLifecycleError("State B verification failed: postgres lacks MAINTAIN.")
    if state.get("maintain_grantable") is not False:
        raise PrivilegeLifecycleError("State B verification failed: GRANT OPTION is present.")
    for privilege in ("insert", "update", "delete", "truncate"):
        if state.get(privilege) is not False:
            raise PrivilegeLifecycleError("State B verification failed: postgres gained " + privilege.upper() + ".")
    if state.get("memberships") != before.get("memberships"):
        raise PrivilegeLifecycleError("State B verification failed: role memberships changed.")
    if int(state.get("row_count") or -1) != int(before.get("row_count") or -2):
        raise PrivilegeLifecycleError("State B verification failed: storage.migrations row count changed.")
    if state.get("fingerprint") != before.get("fingerprint"):
        raise PrivilegeLifecycleError("State B verification failed: storage.migrations data changed.")
    authorized_grant_delta(before.get("raw_acl"), state.get("raw_acl"))


def require_state_c_privilege(state: dict, original_memberships) -> dict:
    if state.get("owner") != AUTHORIZED_OWNER:
        raise PrivilegeLifecycleError("State C verification failed: table ownership changed.")
    if state.get("maintain") is not False:
        raise PrivilegeLifecycleError("State C verification failed: postgres still has MAINTAIN.")
    for privilege in ("insert", "update", "delete", "truncate"):
        if state.get(privilege) is not False:
            raise PrivilegeLifecycleError("State C verification failed: unexpected " + privilege.upper() + " privilege remains.")
    if original_memberships is not None and state.get("memberships") != original_memberships:
        raise PrivilegeLifecycleError("State C verification failed: role memberships changed.")
    return cleanup_acl_assessment(None, state.get("raw_acl"))


def parse_key_value_file(path: Path, expected_header: str) -> dict[str, str]:
    if path.is_symlink() or not path.is_file():
        raise PrivilegeLifecycleError("Authorization file is missing.")
    if stat.S_IMODE(path.stat().st_mode) != FILE_MODE:
        raise PrivilegeLifecycleError("Authorization file permissions are not private.")
    lines = [line.strip() for line in path.read_text(encoding="utf-8").splitlines() if line.strip() and not line.strip().startswith("#")]
    if not lines or lines[0] != expected_header:
        raise PrivilegeLifecycleError("Authorization header is missing or malformed.")
    values: dict[str, str] = {}
    for line in lines[1:]:
        if "=" not in line:
            raise PrivilegeLifecycleError("Authorization contains a malformed line.")
        key, value = line.split("=", 1)
        values[key.strip()] = value.strip()
    return values


def validate_grant_authorization(values: dict, identity: dict) -> None:
    required = {
        "installer_sha256": APPROVED_REVISION_SHA256,
        "historical_installer_sha256": HISTORICAL_INSTALLER_SHA256,
        "maintenance_window_id": MAINTENANCE_WINDOW_ID,
        "authorization_phrase": GRANT_AUTH_PHRASE,
        "evidence_id": BACKUP_ID,
        "container": WORKING_CONTAINER,
        "container_id": WORKING_CONTAINER_ID,
        "volume": WORKING_VOLUME,
        "database": DATABASE,
        "table": AUTHORIZED_TABLE,
        "grantee": AUTHORIZED_GRANTEE,
        "privilege": AUTHORIZED_PRIVILEGE,
        "grant_option": "false",
        "working_installation_authorized": "false",
    }
    for key, expected in required.items():
        if str(values.get(key) or "") != str(expected):
            raise PrivilegeLifecycleError("Privilege grant refused: authorization binding failed for " + key + ".")
    if identity.get("container_id") != WORKING_CONTAINER_ID:
        raise PrivilegeLifecycleError("Privilege grant refused: working-local container identity is unexpected.")
    if values.get("database") == FORBIDDEN_DATABASE:
        raise PrivilegeLifecycleError("Privilege grant refused: disposable concurrency database is forbidden.")


def validate_revoke_authorization(values: dict, identity: dict) -> None:
    required = {
        "installer_sha256": APPROVED_REVISION_SHA256,
        "historical_installer_sha256": HISTORICAL_INSTALLER_SHA256,
        "maintenance_window_id": MAINTENANCE_WINDOW_ID,
        "authorization_phrase": REVOKE_AUTH_PHRASE,
        "evidence_id": BACKUP_ID,
        "container": WORKING_CONTAINER,
        "container_id": WORKING_CONTAINER_ID,
        "volume": WORKING_VOLUME,
        "database": DATABASE,
        "table": AUTHORIZED_TABLE,
        "grantee": AUTHORIZED_GRANTEE,
        "privilege": AUTHORIZED_PRIVILEGE,
        "working_installation_authorized": "false",
    }
    for key, expected in required.items():
        if str(values.get(key) or "") != str(expected):
            raise PrivilegeLifecycleError("Privilege cleanup refused: authorization binding failed for " + key + ".")
    if identity.get("container_id") != WORKING_CONTAINER_ID:
        raise PrivilegeLifecycleError("Privilege cleanup refused: working-local container identity is unexpected.")


def write_private_json(path: Path, payload: dict) -> dict:
    if path.exists() or path.is_symlink():
        raise PrivilegeLifecycleError("Privilege lifecycle evidence overwrite is not allowed.")
    path.write_text(json.dumps(payload, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    os.chmod(path, FILE_MODE)
    return {"path": str(path), "sha256": sha256_file(path)}


def failure_matrix() -> dict:
    return FAILURE_CASES
