#!/usr/bin/env python3
"""Separately versioned restore-semantic evidence for isolated backup verification.

This module records structured proof for restoration-generated catalog and
metadata differences. It does not change the meaning of working-local
backup-evidence/v2 baseline fingerprint fields.
"""

from __future__ import annotations

import hashlib
import importlib.util
import json
import subprocess
import sys
from collections import Counter
from pathlib import Path

SCRIPT_DIR = Path(__file__).resolve().parent
if str(SCRIPT_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPT_DIR))

import restore_semantic_compare as semantic

SCHEMA_VERSION = "working-local-restore-semantic-evidence/v1"
HEADER = "WORKING-LOCAL-RESTORE-SEMANTIC-EVIDENCE"
COMPARE_VERSION = "restore-semantic-compare/v1"
COMPARE_PATH = Path(__file__).resolve().parent / "restore_semantic_compare.py"
WORKING_CONTAINER = "supabase_db_freelance-crm-local"
WORKING_CONTAINER_ID = "f9be47cb190f793203d581b864a569a9d207719628f27388786c431d039564fc"
SOCKET_DIR = "/var/run/postgresql"
DATABASE = "postgres"
DB_USER = "postgres"
OWNER_DEFAULT_TABLES = (
    ("public", "email_outbox"),
    ("public", "notification_email_status"),
    ("public", "rate_limit_counters"),
    ("public", "users"),
    ("public", "workspace_settings"),
)
DROPPED_COLUMN_TABLES = (
    ("auth", "oauth_clients"),
    ("auth", "saml_relay_states"),
)
REQUIRED_FIELDS = (
    "schema_version",
    "header",
    "evidence_id",
    "maintenance_window_id",
    "pending_manifest_sha256",
    "database_backup_sha256",
    "role_ownership_sha256",
    "database_metadata_sha256",
    "installer_sha256",
    "original_catalog_fingerprint",
    "original_database_metadata_fingerprint",
    "restored_raw_catalog_fingerprint",
    "restored_raw_database_metadata_fingerprint",
    "raw_catalog_fingerprint_match",
    "raw_database_metadata_fingerprint_match",
    "semantic_compare_version",
    "semantic_compare_sha256",
    "verified_at",
    "original_restore_completed_at",
    "isolated_identity",
    "results",
    "proof",
)


class SemanticEvidenceError(ValueError):
    """Raised when semantic evidence is missing, tampered, or incomplete."""


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def compare_implementation_sha256() -> str:
    if not COMPARE_PATH.is_file() or COMPARE_PATH.is_symlink():
        raise SemanticEvidenceError("Semantic comparison implementation is missing.")
    return sha256_file(COMPARE_PATH)


def _psql_json(container: str, sql: str, run=subprocess.run) -> object:
    if container == WORKING_CONTAINER:
        inspected = run(
            ["docker", "inspect", "--format", "{{.Id}}", WORKING_CONTAINER],
            capture_output=True,
            text=True,
            check=False,
        )
        if inspected.returncode != 0 or inspected.stdout.strip() != WORKING_CONTAINER_ID:
            raise SemanticEvidenceError("Working-local container identity could not be verified.")
    wrapped = (
        "BEGIN TRANSACTION ISOLATION LEVEL REPEATABLE READ READ ONLY;\n"
        + sql
        + "\nROLLBACK;\n"
    )
    completed = run(
        [
            "docker", "exec", "-i",
            "-e", f"PGHOST={SOCKET_DIR}",
            container,
            "psql", "-X", "-U", DB_USER, "-d", DATABASE, "-h", SOCKET_DIR,
            "-v", "ON_ERROR_STOP=1", "-t", "-A",
        ],
        input=wrapped,
        capture_output=True,
        text=True,
        check=False,
    )
    if completed.returncode != 0:
        raise SemanticEvidenceError("Supplemental semantic inspection failed.")
    lines = [line for line in completed.stdout.splitlines() if line not in ("BEGIN", "ROLLBACK") and line.strip()]
    if len(lines) != 1:
        raise SemanticEvidenceError("Supplemental semantic inspection returned an unexpected result.")
    try:
        return json.loads(lines[0])
    except json.JSONDecodeError as error:
        raise SemanticEvidenceError("Supplemental semantic inspection returned malformed JSON.") from error


SUPPLEMENTAL_SQL = """
SELECT json_build_object(
  'identity', json_build_object(
    'database', current_database(),
    'current_user', current_user,
    'session_user', session_user,
    'unix_socket', inet_client_addr() IS NULL,
    'transaction_read_only', current_setting('transaction_read_only')
  ),
  'database_acl', (
    SELECT json_build_object(
      'datacl_is_null', d.datacl IS NULL,
      'owner', pg_get_userbyid(d.datdba),
      'exploded', (
        SELECT coalesce(json_agg(json_build_object(
          'grantor', pg_get_userbyid(acl.grantor),
          'grantee', CASE WHEN acl.grantee = 0 THEN 'PUBLIC' ELSE pg_get_userbyid(acl.grantee) END,
          'privilege', acl.privilege_type,
          'grantable', acl.is_grantable
        ) ORDER BY pg_get_userbyid(acl.grantor),
                   CASE WHEN acl.grantee = 0 THEN 'PUBLIC' ELSE pg_get_userbyid(acl.grantee) END,
                   acl.privilege_type, acl.is_grantable), '[]'::json)
        FROM aclexplode(coalesce(d.datacl, acldefault('d', d.datdba))) acl
      )
    )
    FROM pg_database d WHERE d.datname = current_database()
  ),
  'table_acls', (
    SELECT coalesce(json_agg(json_build_object(
      'schema', n.nspname,
      'table', c.relname,
      'owner', pg_get_userbyid(c.relowner),
      'acl_is_null', c.relacl IS NULL,
      'acl_text', c.relacl::text,
      'default_acl', acldefault('r', c.relowner)::text,
      'exploded', (
        SELECT coalesce(json_agg(json_build_object(
          'grantor', pg_get_userbyid(acl.grantor),
          'grantee', CASE WHEN acl.grantee = 0 THEN 'PUBLIC' ELSE pg_get_userbyid(acl.grantee) END,
          'privilege', acl.privilege_type,
          'grantable', acl.is_grantable
        ) ORDER BY pg_get_userbyid(acl.grantor),
                   CASE WHEN acl.grantee = 0 THEN 'PUBLIC' ELSE pg_get_userbyid(acl.grantee) END,
                   acl.privilege_type, acl.is_grantable), '[]'::json)
        FROM aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) acl
      )
    ) ORDER BY n.nspname, c.relname), '[]'::json)
    FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname IN ('public', 'auth', 'storage') AND c.relkind = 'r'
  ),
  'columns', (
    SELECT coalesce(json_agg(json_build_object(
      'schema', n.nspname,
      'table', c.relname,
      'column', a.attname,
      'attnum', a.attnum,
      'dropped', a.attisdropped,
      'type', CASE WHEN a.attisdropped THEN NULL ELSE pg_catalog.format_type(a.atttypid, a.atttypmod) END,
      'not_null', a.attnotnull,
      'identity', a.attidentity,
      'generated', a.attgenerated,
      'collation', CASE WHEN a.attcollation = 0 THEN NULL ELSE (SELECT collname FROM pg_collation WHERE oid = a.attcollation) END,
      'default', CASE WHEN a.attisdropped THEN NULL ELSE pg_get_expr(ad.adbin, ad.adrelid) END
    ) ORDER BY n.nspname, c.relname, a.attnum), '[]'::json)
    FROM pg_attribute a
    JOIN pg_class c ON c.oid = a.attrelid
    JOIN pg_namespace n ON n.oid = c.relnamespace
    LEFT JOIN pg_attrdef ad ON ad.adrelid = a.attrelid AND ad.adnum = a.attnum
    WHERE n.nspname IN ('public', 'auth', 'storage')
      AND c.relkind = 'r' AND a.attnum > 0
  ),
  'triggers', (
    SELECT coalesce(json_agg(json_build_object(
      'schema', n.nspname,
      'table', c.relname,
      'name', t.tgname,
      'internal', t.tgisinternal,
      'enabled', t.tgenabled,
      'constraint_name', con.conname,
      'referenced_schema', rn.nspname,
      'referenced_table', rc.relname,
      'function_schema', pn.nspname,
      'function_name', p.proname,
      'tgtype', t.tgtype,
      'deferrable', t.tgdeferrable,
      'initdeferred', t.tginitdeferred,
      'nargs', t.tgnargs,
      'definition', pg_get_triggerdef(t.oid, true)
    ) ORDER BY n.nspname, c.relname, t.tgname), '[]'::json)
    FROM pg_trigger t
    JOIN pg_class c ON c.oid = t.tgrelid
    JOIN pg_namespace n ON n.oid = c.relnamespace
    LEFT JOIN pg_constraint con ON con.oid = t.tgconstraint
    LEFT JOIN pg_class rc ON rc.oid = t.tgconstrrelid
    LEFT JOIN pg_namespace rn ON rn.oid = rc.relnamespace
    LEFT JOIN pg_proc p ON p.oid = t.tgfoid
    LEFT JOIN pg_namespace pn ON pn.oid = p.pronamespace
    WHERE n.nspname IN ('public', 'auth', 'storage')
  ),
  'postgres_superuser', (SELECT rolsuper FROM pg_roles WHERE rolname = 'postgres'),
  'save_project_atomic_overloads', (
    SELECT count(*) FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public' AND p.proname = 'save_project_atomic'
  )
);
"""


def capture_supplemental_catalog(container: str, run=subprocess.run) -> dict:
    payload = _psql_json(container, SUPPLEMENTAL_SQL, run=run)
    if not isinstance(payload, dict):
        raise SemanticEvidenceError("Supplemental semantic inspection is malformed.")
    identity = payload.get("identity") or {}
    if (
        identity.get("database") != DATABASE
        or identity.get("current_user") != DB_USER
        or identity.get("session_user") != DB_USER
        or identity.get("unix_socket") is not True
        or identity.get("transaction_read_only") != "on"
    ):
        raise SemanticEvidenceError("Supplemental semantic inspection identity is unexpected.")
    return payload


def _visible_columns(rows: list[dict]) -> list[dict]:
    visible = []
    for row in rows:
        if row.get("dropped"):
            continue
        visible.append({
            "schema": row.get("schema"),
            "table": row.get("table"),
            "column": row.get("column"),
            "attnum": row.get("attnum"),
            "type": row.get("type"),
            "not_null": row.get("not_null"),
            "identity": row.get("identity"),
            "generated": row.get("generated"),
            "collation": row.get("collation"),
            "default": row.get("default"),
        })
    return visible


def _visible_order(rows: list[dict]) -> list[tuple]:
    return [
        (row.get("schema"), row.get("table"), row.get("column"), row.get("type"), row.get("not_null"))
        for row in _visible_columns(rows)
    ]


def _internal_trigger_keys(rows: list[dict]) -> list[dict]:
    keys = []
    for row in rows:
        if row.get("internal") is not True:
            continue
        if not semantic._is_generated_internal_trigger(row):
            raise SemanticEvidenceError("Unrecognized internal trigger cannot be recorded as generated RI proof.")
        normalized = semantic._normalize_generated_trigger(row)
        keys.append({
            "schema": normalized["schema"],
            "table": normalized["table"],
            "enabled": normalized["enabled"],
            "constraint_name": normalized["constraint_name"],
            "referenced_schema": row.get("referenced_schema"),
            "referenced_table": row.get("referenced_table"),
            "function_schema": row.get("function_schema"),
            "function_name": row.get("function_name"),
            "tgtype": row.get("tgtype"),
            "deferrable": row.get("deferrable"),
            "initdeferred": row.get("initdeferred"),
            "nargs": row.get("nargs"),
            "definition": normalized["definition"],
        })
    keys.sort(key=lambda item: json.dumps(item, sort_keys=True))
    return keys


def _application_triggers(rows: list[dict]) -> list[dict]:
    items = []
    for row in rows:
        if row.get("internal") is False:
            items.append({
                "schema": row.get("schema"),
                "table": row.get("table"),
                "name": row.get("name"),
                "enabled": row.get("enabled"),
                "constraint_name": row.get("constraint_name"),
                "definition": row.get("definition"),
            })
    items.sort(key=lambda item: (item["schema"], item["table"], item["name"]))
    return items


def build_proof(original: dict, restored: dict) -> dict:
    original_db = original.get("database_acl") or {}
    restored_db = restored.get("database_acl") or {}
    if original_db.get("exploded") != restored_db.get("exploded"):
        raise SemanticEvidenceError("Database ACL semantics are not equivalent.")
    original_tables = {(row["schema"], row["table"]): row for row in original.get("table_acls") or []}
    restored_tables = {(row["schema"], row["table"]): row for row in restored.get("table_acls") or []}
    if set(original_tables) != set(restored_tables):
        raise SemanticEvidenceError("Table ACL relation identity changed.")
    ordering = []
    owner_defaults = []
    for key, before in original_tables.items():
        after = restored_tables[key]
        if before.get("owner") != after.get("owner") or before.get("exploded") != after.get("exploded"):
            raise SemanticEvidenceError("Table ACL semantics changed.")
        if before.get("acl_text") != after.get("acl_text"):
            ordering.append({
                "schema": key[0],
                "table": key[1],
                "owner": before.get("owner"),
                "original_acl_is_null": before.get("acl_is_null"),
                "restored_acl_is_null": after.get("acl_is_null"),
                "exploded": before.get("exploded"),
            })
        if key in OWNER_DEFAULT_TABLES:
            if before.get("acl_is_null") is not False or after.get("acl_is_null") is not True:
                raise SemanticEvidenceError("Owner-default ACL evidence is incomplete.")
            if before.get("acl_text") != before.get("default_acl") or after.get("default_acl") != before.get("default_acl"):
                raise SemanticEvidenceError("Owner-default ACL does not match the captured explicit ACL.")
            owner_defaults.append({
                "schema": key[0],
                "table": key[1],
                "owner": before.get("owner"),
                "original_acl_text": before.get("acl_text"),
                "restored_acl_is_null": True,
                "owner_default_acl": before.get("default_acl"),
                "exploded": before.get("exploded"),
            })
    if len(owner_defaults) != 5:
        raise SemanticEvidenceError("Owner-default ACL proof is incomplete.")
    dropped = []
    for schema, table in DROPPED_COLUMN_TABLES:
        original_dropped = [
            {"attnum": row["attnum"], "column": row["column"]}
            for row in original.get("columns") or []
            if row.get("schema") == schema and row.get("table") == table and row.get("dropped")
        ]
        restored_dropped = [
            row for row in restored.get("columns") or []
            if row.get("schema") == schema and row.get("table") == table and row.get("dropped")
        ]
        if not original_dropped or restored_dropped:
            raise SemanticEvidenceError("Dropped-column gap evidence is incomplete.")
        dropped.append({
            "schema": schema,
            "table": table,
            "original_dropped_columns": original_dropped,
            "restored_dropped_columns": [],
        })
    if _visible_order(original.get("columns") or []) != _visible_order(restored.get("columns") or []):
        raise SemanticEvidenceError("Visible column ordering or attributes changed.")
    original_visible = _visible_columns(original.get("columns") or [])
    restored_visible = _visible_columns(restored.get("columns") or [])
    original_internal = _internal_trigger_keys(original.get("triggers") or [])
    restored_internal = _internal_trigger_keys(restored.get("triggers") or [])
    if Counter(json.dumps(item, sort_keys=True) for item in original_internal) != Counter(
        json.dumps(item, sort_keys=True) for item in restored_internal
    ):
        raise SemanticEvidenceError("Internal RI trigger semantics or multiplicity changed.")
    original_app = _application_triggers(original.get("triggers") or [])
    restored_app = _application_triggers(restored.get("triggers") or [])
    if original_app != restored_app:
        raise SemanticEvidenceError("Application triggers changed.")
    if restored.get("postgres_superuser") is not False:
        raise SemanticEvidenceError("Isolated postgres is a superuser.")
    if int(restored.get("save_project_atomic_overloads") or 0) != 0:
        raise SemanticEvidenceError("Atomic save RPC is present on the restored baseline.")
    return {
        "database_acl": {
            "original_datacl_is_null": original_db.get("datacl_is_null"),
            "restored_datacl_is_null": restored_db.get("datacl_is_null"),
            "owner": original_db.get("owner"),
            "exploded": original_db.get("exploded"),
            "equivalent": True,
        },
        "table_acl_ordering": ordering,
        "owner_default_acl": owner_defaults,
        "dropped_column_gaps": dropped,
        "visible_columns": {
            "original_count": len(original_visible),
            "restored_count": len(restored_visible),
            "visible_order_and_attributes_match": True,
        },
        "internal_ri_triggers": {
            "original_count": len(original_internal),
            "restored_count": len(restored_internal),
            "keys": original_internal,
            "multiplicity_match": True,
        },
        "application_triggers": {
            "count": len(original_app),
            "exact_match": True,
            "triggers": original_app,
        },
    }


def build_semantic_evidence(
    *,
    pending: dict,
    resource: dict,
    original_supplemental: dict,
    restored_supplemental: dict,
    restored_raw_catalog_fingerprint: str,
    restored_raw_metadata_fingerprint: str,
    verified_at: str,
    original_restore_completed_at: str,
) -> dict:
    proof = build_proof(original_supplemental, restored_supplemental)
    raw_catalog_match = restored_raw_catalog_fingerprint == pending["baseline_catalog_fingerprint"]
    raw_metadata_match = restored_raw_metadata_fingerprint == pending["baseline_database_metadata_fingerprint"]
    return {
        "schema_version": SCHEMA_VERSION,
        "header": HEADER,
        "evidence_id": pending["evidence_id"],
        "maintenance_window_id": pending["maintenance_window_id"],
        "pending_manifest_sha256": pending.get("_pending_sha256"),
        "database_backup_sha256": pending["database_backup_sha256"],
        "role_ownership_sha256": pending["role_ownership_sha256"],
        "database_metadata_sha256": pending["database_metadata_sha256"],
        "installer_sha256": pending["installer_sha256"],
        "original_catalog_fingerprint": pending["baseline_catalog_fingerprint"],
        "original_database_metadata_fingerprint": pending["baseline_database_metadata_fingerprint"],
        "restored_raw_catalog_fingerprint": restored_raw_catalog_fingerprint,
        "restored_raw_database_metadata_fingerprint": restored_raw_metadata_fingerprint,
        "raw_catalog_fingerprint_match": raw_catalog_match,
        "raw_database_metadata_fingerprint_match": raw_metadata_match,
        "semantic_compare_version": COMPARE_VERSION,
        "semantic_compare_sha256": compare_implementation_sha256(),
        "verified_at": verified_at,
        "original_restore_completed_at": original_restore_completed_at,
        "isolated_identity": {
            "rehearsal_id": resource["rehearsal_id"],
            "container": resource["container"],
            "container_id": resource["container_id"],
            "volume": resource["volume"],
            "network": resource["network"],
            "network_id": resource.get("network_id"),
            "image_id": resource["image_id"],
        },
        "results": {
            "catalog_semantics_match": True,
            "database_metadata_semantics_match": True,
            "role_semantics_match": True,
            "relation_fingerprints_match": True,
            "sequence_state_match": True,
            "extension_inventory_match": True,
            "classification": "RESTORE SEMANTICS VERIFIED",
        },
        "proof": proof,
    }


def validate_semantic_evidence_payload(payload: object, evidence: dict | None = None) -> dict:
    if not isinstance(payload, dict):
        raise SemanticEvidenceError("Semantic evidence is malformed.")
    if payload.get("header") != HEADER or payload.get("schema_version") != SCHEMA_VERSION:
        raise SemanticEvidenceError("Semantic evidence schema is unsupported.")
    missing = [name for name in REQUIRED_FIELDS if payload.get(name) in (None, "", [], {})]
    if missing:
        raise SemanticEvidenceError("Semantic evidence is incomplete: " + ", ".join(missing))
    if payload.get("semantic_compare_version") != COMPARE_VERSION:
        raise SemanticEvidenceError("Semantic comparison version is unsupported.")
    if payload.get("semantic_compare_sha256") != compare_implementation_sha256():
        raise SemanticEvidenceError("Semantic comparison implementation checksum does not match.")
    if payload.get("raw_catalog_fingerprint_match") not in (True, False):
        raise SemanticEvidenceError("Raw catalog match flag is malformed.")
    if payload.get("raw_database_metadata_fingerprint_match") not in (True, False):
        raise SemanticEvidenceError("Raw metadata match flag is malformed.")
    if payload.get("original_catalog_fingerprint") == payload.get("restored_raw_catalog_fingerprint"):
        if payload.get("raw_catalog_fingerprint_match") is not True:
            raise SemanticEvidenceError("Raw catalog match flag disagrees with the recorded fingerprints.")
    elif payload.get("raw_catalog_fingerprint_match") is not False:
        raise SemanticEvidenceError("A raw catalog mismatch was reported as an exact raw match.")
    if payload.get("original_database_metadata_fingerprint") == payload.get("restored_raw_database_metadata_fingerprint"):
        if payload.get("raw_database_metadata_fingerprint_match") is not True:
            raise SemanticEvidenceError("Raw metadata match flag disagrees with the recorded fingerprints.")
    elif payload.get("raw_database_metadata_fingerprint_match") is not False:
        raise SemanticEvidenceError("A raw metadata mismatch was reported as an exact raw match.")
    results = payload.get("results") or {}
    required_results = (
        "catalog_semantics_match",
        "database_metadata_semantics_match",
        "role_semantics_match",
        "relation_fingerprints_match",
        "sequence_state_match",
        "extension_inventory_match",
    )
    if any(results.get(name) is not True for name in required_results):
        raise SemanticEvidenceError("Semantic verification results are incomplete or failed.")
    if results.get("classification") != "RESTORE SEMANTICS VERIFIED":
        raise SemanticEvidenceError("Semantic verification classification is unexpected.")
    proof = payload.get("proof") or {}
    for key in (
        "database_acl",
        "table_acl_ordering",
        "owner_default_acl",
        "dropped_column_gaps",
        "visible_columns",
        "internal_ri_triggers",
        "application_triggers",
    ):
        if key not in proof:
            raise SemanticEvidenceError("Semantic proof is missing " + key + ".")
    if (proof.get("database_acl") or {}).get("equivalent") is not True:
        raise SemanticEvidenceError("Database ACL proof is incomplete.")
    if not isinstance(proof.get("database_acl", {}).get("exploded"), list) or not proof["database_acl"]["exploded"]:
        raise SemanticEvidenceError("Database ACL grantor evidence is missing.")
    if len(proof.get("owner_default_acl") or []) != 5:
        raise SemanticEvidenceError("Owner-default ACL proof is incomplete.")
    if len(proof.get("dropped_column_gaps") or []) != 2:
        raise SemanticEvidenceError("Dropped-column gap proof is incomplete.")
    if (proof.get("visible_columns") or {}).get("visible_order_and_attributes_match") is not True:
        raise SemanticEvidenceError("Visible column proof is incomplete.")
    internal = proof.get("internal_ri_triggers") or {}
    if internal.get("multiplicity_match") is not True or not isinstance(internal.get("keys"), list) or not internal["keys"]:
        raise SemanticEvidenceError("Internal RI trigger proof is incomplete.")
    if internal.get("original_count") != internal.get("restored_count") or internal.get("original_count") != len(internal["keys"]):
        raise SemanticEvidenceError("Internal RI trigger multiplicity proof is inconsistent.")
    application = proof.get("application_triggers") or {}
    if application.get("exact_match") is not True or not isinstance(application.get("triggers"), list):
        raise SemanticEvidenceError("Application trigger proof is incomplete.")
    identity = payload.get("isolated_identity") or {}
    for key in ("rehearsal_id", "container", "container_id", "volume", "network", "image_id"):
        if not identity.get(key):
            raise SemanticEvidenceError("Semantic evidence isolated identity is incomplete.")
    if identity.get("container") == WORKING_CONTAINER:
        raise SemanticEvidenceError("Semantic evidence names the working-local container as the restore target.")
    if evidence is not None:
        if payload.get("evidence_id") != evidence.get("evidence_id"):
            raise SemanticEvidenceError("Semantic evidence backup identity does not match.")
        if payload.get("maintenance_window_id") != evidence.get("maintenance_window_id"):
            raise SemanticEvidenceError("Semantic evidence maintenance window does not match.")
        if payload.get("installer_sha256") != evidence.get("installer_sha256"):
            raise SemanticEvidenceError("Semantic evidence installer checksum does not match.")
        if payload.get("database_backup_sha256") != evidence.get("database_backup_sha256"):
            raise SemanticEvidenceError("Semantic evidence archive checksum does not match.")
        if payload.get("role_ownership_sha256") != evidence.get("role_ownership_sha256"):
            raise SemanticEvidenceError("Semantic evidence role artifact checksum does not match.")
        if payload.get("database_metadata_sha256") != evidence.get("database_metadata_sha256"):
            raise SemanticEvidenceError("Semantic evidence metadata artifact checksum does not match.")
        if payload.get("original_catalog_fingerprint") != evidence.get("baseline_catalog_fingerprint"):
            raise SemanticEvidenceError("Semantic evidence original catalog fingerprint does not match.")
        if payload.get("original_database_metadata_fingerprint") != evidence.get("baseline_database_metadata_fingerprint"):
            raise SemanticEvidenceError("Semantic evidence original metadata fingerprint does not match.")
        restore = evidence.get("restore_verification") or {}
        if identity.get("container") != restore.get("restored_container"):
            raise SemanticEvidenceError("Semantic evidence isolated container does not match restore verification.")
        if identity.get("container_id") != restore.get("restored_container_id"):
            raise SemanticEvidenceError("Semantic evidence isolated container identity does not match restore verification.")
        if identity.get("rehearsal_id") != restore.get("rehearsal_id"):
            raise SemanticEvidenceError("Semantic evidence rehearsal identity does not match restore verification.")
        if payload.get("pending_manifest_sha256") != restore.get("pending_manifest_sha256"):
            raise SemanticEvidenceError("Semantic evidence pending manifest checksum does not match.")
        if payload.get("restored_raw_catalog_fingerprint") != restore.get("restored_raw_catalog_fingerprint"):
            raise SemanticEvidenceError("Semantic evidence restored catalog fingerprint does not match.")
        if payload.get("restored_raw_database_metadata_fingerprint") != restore.get("restored_raw_database_metadata_fingerprint"):
            raise SemanticEvidenceError("Semantic evidence restored metadata fingerprint does not match.")
    return payload


def validate_semantic_evidence_file(path_text: str, expected_sha256: str, evidence: dict | None = None) -> dict:
    path = Path(path_text)
    if path.is_symlink() or not path.is_file():
        raise SemanticEvidenceError("Semantic evidence file is missing.")
    if path.stat().st_mode & 0o777 != 0o600:
        raise SemanticEvidenceError("Semantic evidence permissions are not 0600.")
    actual = sha256_file(path)
    if expected_sha256 and actual != expected_sha256.lower():
        raise SemanticEvidenceError("Semantic evidence checksum does not match.")
    try:
        payload = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise SemanticEvidenceError("Semantic evidence is malformed.") from error
    validated = validate_semantic_evidence_payload(payload, evidence)
    validated["_sha256"] = actual
    return validated
