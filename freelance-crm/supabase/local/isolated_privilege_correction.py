#!/usr/bin/env python3
"""Guarded isolated GRANT/REVOKE of storage.migrations MAINTAIN for postgres.

This helper never targets the working-local database. It does not change the
approved installer, original backup evidence, or working-local verification.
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
SCHEMA_VERSION = "working-local-isolated-privilege-correction/v1"
HEADER = "WORKING-LOCAL-ISOLATED-PRIVILEGE-CORRECTION"
GRANT_AUTH_HEADER = "WORKING-LOCAL-ISOLATED-PRIVILEGE-GRANT-AUTHORIZATION"
GRANT_AUTH_PHRASE = "AUTHORIZE WORKING LOCAL ISOLATED STORAGE MIGRATIONS MAINTAIN GRANT"
REVOKE_AUTH_HEADER = "WORKING-LOCAL-ISOLATED-PRIVILEGE-REVOKE-AUTHORIZATION"
REVOKE_AUTH_PHRASE = "AUTHORIZE WORKING LOCAL ISOLATED STORAGE MIGRATIONS MAINTAIN REVOKE"
APPROVED_INSTALLER_SHA256 = "c43e3b4957e53f97cc7314c25c11bfe32c33e5736ee71627498071ff53fdd558"
AUTHORIZED_TABLE = "storage.migrations"
AUTHORIZED_SCHEMA = "storage"
AUTHORIZED_RELATION = "migrations"
AUTHORIZED_GRANTEE = "postgres"
AUTHORIZED_PRIVILEGE = "MAINTAIN"
AUTHORIZED_OWNER = "supabase_storage_admin"
EXPECTED_ROW_COUNT = 82
FILE_MODE = 0o600
GRANT_SQL = "GRANT MAINTAIN ON TABLE storage.migrations TO postgres;"
REVOKE_SQL = "REVOKE MAINTAIN ON TABLE storage.migrations FROM postgres;"
WORKING_CONTAINER = "supabase_db_freelance-crm-local"
FORBIDDEN_DATABASE = "freelance_crm_concurrency_test"

REQUIRED_EVIDENCE_FIELDS = (
    "schema_version",
    "header",
    "evidence_id",
    "maintenance_window_id",
    "backup_evidence_sha256",
    "installer_sha256",
    "isolated_identity",
    "original_isolated_raw_catalog_fingerprint",
    "original_isolated_raw_database_metadata_fingerprint",
    "corrected_isolated_raw_catalog_fingerprint",
    "corrected_isolated_raw_database_metadata_fingerprint",
    "original_raw_acl",
    "corrected_raw_acl",
    "authorized_acl_delta",
    "executed_at",
    "verification_result",
    "raw_catalog_match_to_pre_grant",
)


class PrivilegeCorrectionError(ValueError):
    """Raised when isolated privilege correction cannot be authorized or verified."""


def load_module(name: str, path: Path):
    spec = importlib.util.spec_from_file_location(name, path)
    if spec is None or spec.loader is None:
        raise PrivilegeCorrectionError(path.name + " could not be loaded.")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def load_restore():
    return load_module("restore_working_local_backup", SCRIPT_DIR / "restore_working_local_backup.py")


def load_semantic():
    return load_module("restore_semantic_compare", SCRIPT_DIR / "restore_semantic_compare.py")


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def utc_now() -> str:
    return datetime.now(timezone.utc).replace(microsecond=0).isoformat()


def refuse_unauthorized_sql(sql_text: str, *, revoke: bool = False) -> str:
    expected = REVOKE_SQL if revoke else GRANT_SQL
    normalized = " ".join((sql_text or "").split())
    if normalized != expected:
        raise PrivilegeCorrectionError("Privilege correction refused: SQL is not the exact authorized statement.")
    upper = normalized.upper()
    if "WITH GRANT OPTION" in upper:
        raise PrivilegeCorrectionError("Privilege correction refused: GRANT OPTION is not authorized.")
    if "INSERT" in upper or "UPDATE" in upper or "DELETE" in upper or "TRUNCATE" in upper:
        raise PrivilegeCorrectionError("Privilege correction refused: additional privileges are not authorized.")
    if "STORAGE.MIGRATIONS" not in upper:
        raise PrivilegeCorrectionError("Privilege correction refused: table is not storage.migrations.")
    if " TO POSTGRES" not in upper and " FROM POSTGRES" not in upper:
        raise PrivilegeCorrectionError("Privilege correction refused: grantee is not postgres.")
    return expected


def validate_grant_authorization(values: dict, resource: dict, evidence: dict, installer_checksum: str, window: str) -> None:
    required = {
        "installer_sha256": installer_checksum,
        "maintenance_window_id": window,
        "authorization_phrase": GRANT_AUTH_PHRASE,
        "evidence_id": evidence.get("evidence_id"),
        "backup_evidence_sha256": evidence.get("_evidence_sha256") or evidence.get("backup_evidence_sha256"),
        "rehearsal_id": resource.get("rehearsal_id"),
        "container": resource.get("container"),
        "container_id": resource.get("container_id"),
        "volume": resource.get("volume"),
        "network": resource.get("network"),
        "table": AUTHORIZED_TABLE,
        "grantee": AUTHORIZED_GRANTEE,
        "privilege": AUTHORIZED_PRIVILEGE,
        "grant_option": "false",
    }
    for key, expected in required.items():
        if str(values.get(key) or "") != str(expected or ""):
            raise PrivilegeCorrectionError("Privilege correction refused: authorization binding failed for " + key + ".")
    if values.get("container") == WORKING_CONTAINER:
        raise PrivilegeCorrectionError("Privilege correction refused: working-local target is forbidden.")
    if values.get("database") == FORBIDDEN_DATABASE or resource.get("database") == FORBIDDEN_DATABASE:
        raise PrivilegeCorrectionError("Privilege correction refused: disposable concurrency database is forbidden.")
    if values.get("privilege") != AUTHORIZED_PRIVILEGE:
        raise PrivilegeCorrectionError("Privilege correction refused: privilege is not MAINTAIN.")
    if values.get("table") != AUTHORIZED_TABLE:
        raise PrivilegeCorrectionError("Privilege correction refused: table is not storage.migrations.")
    if values.get("grantee") != AUTHORIZED_GRANTEE:
        raise PrivilegeCorrectionError("Privilege correction refused: grantee is not postgres.")


def validate_revoke_authorization(values: dict, resource: dict, evidence: dict, installer_checksum: str, window: str) -> None:
    required = {
        "installer_sha256": installer_checksum,
        "maintenance_window_id": window,
        "authorization_phrase": REVOKE_AUTH_PHRASE,
        "evidence_id": evidence.get("evidence_id"),
        "rehearsal_id": resource.get("rehearsal_id"),
        "container": resource.get("container"),
        "container_id": resource.get("container_id"),
        "volume": resource.get("volume"),
        "network": resource.get("network"),
        "table": AUTHORIZED_TABLE,
        "grantee": AUTHORIZED_GRANTEE,
        "privilege": AUTHORIZED_PRIVILEGE,
    }
    for key, expected in required.items():
        if str(values.get(key) or "") != str(expected or ""):
            raise PrivilegeCorrectionError("Privilege cleanup refused: authorization binding failed for " + key + ".")
    if values.get("container") == WORKING_CONTAINER:
        raise PrivilegeCorrectionError("Privilege cleanup refused: working-local target is forbidden.")


def explode_table_acl(acl_value, owner: str) -> list[dict]:
    semantic = load_semantic()
    return semantic.expand_acl(acl_value, owner=owner, kind="table")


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
        raise PrivilegeCorrectionError("Privilege correction refused: original storage.migrations ACL is not NULL.")
    if expected_extra in before:
        raise PrivilegeCorrectionError("Privilege correction refused: MAINTAIN is already present.")
    expected_after = sorted(before + [expected_extra], key=lambda item: (item["grantor"], item["grantee"], item["privilege"], item["grantable"]))
    if after != expected_after:
        raise PrivilegeCorrectionError("Privilege correction verification failed: ACL delta is not the exact authorized MAINTAIN grant.")
    extra = [item for item in after if item not in before]
    missing = [item for item in before if item not in after]
    if extra != [expected_extra] or missing:
        raise PrivilegeCorrectionError("Privilege correction verification failed: unexpected ACL entries changed.")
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
    return {
        "original_raw_acl": original_raw_acl,
        "current_raw_acl": current_raw_acl,
        "raw_acl_restored_exactly": original_raw_acl == current_raw_acl,
        "semantic_acl_match": original == current,
        "original_exploded": original,
        "current_exploded": current,
        "null_versus_explicit": original_raw_acl is None and current_raw_acl is not None,
    }


def table_acl_row(snapshot: dict) -> dict:
    for row in snapshot.get("table_acls") or []:
        if row.get("schema") == AUTHORIZED_SCHEMA and row.get("table") == AUTHORIZED_RELATION:
            return row
    raise PrivilegeCorrectionError("storage.migrations table ACL is missing from the catalog snapshot.")


def snapshots_differ_only_by_authorized_acl(current: dict, baseline: dict, owner: str = AUTHORIZED_OWNER) -> dict:
    if not isinstance(current, dict) or not isinstance(baseline, dict):
        raise PrivilegeCorrectionError("Catalog snapshot is missing.")
    current_copy = dict(current)
    baseline_copy = dict(baseline)
    current_acls = list(current_copy.pop("table_acls") or [])
    baseline_acls = list(baseline_copy.pop("table_acls") or [])
    if current_copy != baseline_copy:
        raise PrivilegeCorrectionError("Unexpected catalog difference outside table ACLs.")
    current_index = {(row.get("schema"), row.get("table")): row for row in current_acls}
    baseline_index = {(row.get("schema"), row.get("table")): row for row in baseline_acls}
    if set(current_index) != set(baseline_index):
        raise PrivilegeCorrectionError("Table ACL relation identity changed.")
    changed = []
    for key, before in baseline_index.items():
        after = current_index[key]
        if key == (AUTHORIZED_SCHEMA, AUTHORIZED_RELATION):
            changed.append(authorized_grant_delta(before.get("acl"), after.get("acl"), owner))
            continue
        if after != before:
            raise PrivilegeCorrectionError("Unrelated table privilege changed: " + str(key) + ".")
    if len(changed) != 1:
        raise PrivilegeCorrectionError("Authorized storage.migrations ACL delta was not observed.")
    return changed[0]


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


def require_pre_grant_state(state: dict, expected_fingerprint: str) -> None:
    if state.get("exists") is not True:
        raise PrivilegeCorrectionError("Privilege correction refused: storage.migrations is missing.")
    if state.get("owner") != AUTHORIZED_OWNER:
        raise PrivilegeCorrectionError("Privilege correction refused: storage.migrations owner is unexpected.")
    if state.get("raw_acl") is not None:
        raise PrivilegeCorrectionError("Privilege correction refused: storage.migrations ACL is not the original NULL ACL.")
    if state.get("rolsuper") is not False:
        raise PrivilegeCorrectionError("Privilege correction refused: postgres is a superuser.")
    if state.get("maintain") is not False:
        raise PrivilegeCorrectionError("Privilege correction refused: postgres already has MAINTAIN.")
    for privilege in ("insert", "update", "delete", "truncate"):
        if state.get(privilege) is not False:
            raise PrivilegeCorrectionError("Privilege correction refused: postgres already has " + privilege.upper() + ".")
    if int(state.get("row_count") or -1) != EXPECTED_ROW_COUNT:
        raise PrivilegeCorrectionError("Privilege correction refused: storage.migrations row count is unexpected.")
    if state.get("fingerprint") != expected_fingerprint:
        raise PrivilegeCorrectionError("Privilege correction refused: storage.migrations data fingerprint changed.")
    if state.get("current_user") != "postgres" or state.get("unix_socket") is not True:
        raise PrivilegeCorrectionError("Privilege correction refused: inspection identity is unexpected.")


def require_post_grant_state(state: dict, before: dict) -> None:
    if state.get("owner") != AUTHORIZED_OWNER:
        raise PrivilegeCorrectionError("Privilege correction verification failed: table ownership changed.")
    if state.get("rolsuper") is not False:
        raise PrivilegeCorrectionError("Privilege correction verification failed: postgres became a superuser.")
    if state.get("maintain") is not True:
        raise PrivilegeCorrectionError("Privilege correction verification failed: postgres lacks MAINTAIN.")
    if state.get("maintain_grantable") is not False:
        raise PrivilegeCorrectionError("Privilege correction verification failed: GRANT OPTION is present.")
    for privilege in ("insert", "update", "delete", "truncate"):
        if state.get(privilege) is not False:
            raise PrivilegeCorrectionError("Privilege correction verification failed: postgres gained " + privilege.upper() + ".")
    if state.get("memberships") != before.get("memberships"):
        raise PrivilegeCorrectionError("Privilege correction verification failed: role memberships changed.")
    if int(state.get("row_count") or -1) != int(before.get("row_count") or -2):
        raise PrivilegeCorrectionError("Privilege correction verification failed: storage.migrations row count changed.")
    if state.get("fingerprint") != before.get("fingerprint"):
        raise PrivilegeCorrectionError("Privilege correction verification failed: storage.migrations data changed.")
    authorized_grant_delta(before.get("raw_acl"), state.get("raw_acl"), AUTHORIZED_OWNER)


def validate_privilege_evidence_payload(payload: dict, resource: dict | None = None, backup_evidence: dict | None = None) -> dict:
    if not isinstance(payload, dict) or payload.get("header") != HEADER:
        raise PrivilegeCorrectionError("Privilege-correction evidence header is missing or malformed.")
    if payload.get("schema_version") != SCHEMA_VERSION:
        raise PrivilegeCorrectionError("Privilege-correction evidence schema is unsupported.")
    missing = []
    for name in REQUIRED_EVIDENCE_FIELDS:
        if name not in payload:
            missing.append(name)
            continue
        if name == "original_raw_acl":
            continue
        if payload.get(name) in (None, "", [], {}):
            missing.append(name)
    if missing:
        raise PrivilegeCorrectionError("Privilege-correction evidence is incomplete: " + ", ".join(missing))
    if payload.get("installer_sha256") != APPROVED_INSTALLER_SHA256:
        raise PrivilegeCorrectionError("Privilege-correction evidence installer checksum is unexpected.")
    if payload.get("raw_catalog_match_to_pre_grant") is not False:
        raise PrivilegeCorrectionError("Privilege-correction evidence reported the corrected catalog as an exact pre-grant match.")
    if payload.get("verification_result") != "PRIVILEGE CORRECTION VERIFIED":
        raise PrivilegeCorrectionError("Privilege-correction evidence verification result is not PASS.")
    identity = payload.get("isolated_identity") or {}
    if resource is not None:
        for key in ("rehearsal_id", "container", "container_id", "volume", "network"):
            if identity.get(key) != resource.get(key):
                raise PrivilegeCorrectionError("Privilege-correction evidence cannot be reused across different instances.")
    if backup_evidence is not None:
        if payload.get("evidence_id") != backup_evidence.get("evidence_id"):
            raise PrivilegeCorrectionError("Privilege-correction evidence backup identity is unexpected.")
        if payload.get("maintenance_window_id") != backup_evidence.get("maintenance_window_id"):
            raise PrivilegeCorrectionError("Privilege-correction evidence maintenance window is unexpected.")
        expected_sha = backup_evidence.get("_evidence_sha256")
        if expected_sha and payload.get("backup_evidence_sha256") != expected_sha:
            raise PrivilegeCorrectionError("Privilege-correction evidence is not bound to the original backup evidence.")
    delta = payload.get("authorized_acl_delta") or {}
    added = delta.get("added") or []
    if added != [{
        "grantor": AUTHORIZED_OWNER,
        "grantee": AUTHORIZED_GRANTEE,
        "privilege": AUTHORIZED_PRIVILEGE,
        "grantable": False,
    }]:
        raise PrivilegeCorrectionError("Privilege-correction evidence ACL delta is unexpected.")
    return payload


def validate_privilege_evidence_file(path_text: str, expected_sha256: str = "", resource: dict | None = None, backup_evidence: dict | None = None) -> dict:
    path = Path(path_text)
    if path.is_symlink() or not path.is_file():
        raise PrivilegeCorrectionError("Privilege-correction evidence is missing.")
    mode = stat.S_IMODE(path.stat().st_mode)
    if mode != FILE_MODE:
        raise PrivilegeCorrectionError("Privilege-correction evidence permissions are not private.")
    actual = sha256_file(path)
    if expected_sha256 and actual != expected_sha256:
        raise PrivilegeCorrectionError("Privilege-correction evidence checksum does not match.")
    try:
        payload = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise PrivilegeCorrectionError("Privilege-correction evidence is malformed.") from error
    payload["_evidence_sha256"] = actual
    return validate_privilege_evidence_payload(payload, resource=resource, backup_evidence=backup_evidence)


def write_private_json(path: Path, payload: dict) -> dict:
    if path.exists() or path.is_symlink():
        raise PrivilegeCorrectionError("Privilege-correction evidence overwrite is not allowed.")
    path.write_text(json.dumps(payload, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    os.chmod(path, FILE_MODE)
    return {"path": str(path), "sha256": sha256_file(path), "size_bytes": path.stat().st_size}
