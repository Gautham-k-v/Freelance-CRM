#!/usr/bin/env python3
"""Fresh-instance R2 revision binding for one controlled rollback rehearsal.

This contract accepts only the approved R1-to-R2 revision and binds it to a
newly restored isolated instance. It rejects the previously successful
isolated instance, the working-local container, and working-local
installation.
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
SCHEMA_VERSION = "working-local-installer-rollback-revision/v1"
HEADER = "WORKING-LOCAL-INSTALLER-ROLLBACK-REVISION"
AUTH_HEADER = "WORKING-LOCAL-INSTALLER-ROLLBACK-REVISION-AUTHORIZATION"
AUTH_PHRASE = "AUTHORIZE EXACT INSTALLER REVISION FOR CONTROLLED ROLLBACK REHEARSAL"
PURPOSE = "controlled_rollback_rehearsal"
FILE_MODE = 0o600
WORKING_CONTAINER = "supabase_db_freelance-crm-local"
FORBIDDEN_DATABASE = "freelance_crm_concurrency_test"
PROTECTED_SUCCESS_REHEARSAL_ID = "wlr_20261223T174557Z_4e80450564eb"
PROTECTED_SUCCESS_CONTAINER_ID = "b5b75b67af7c677423deda8c05215663b388491fdcc0f40dd39ab1e5b3a0b15f"
EXISTING_SUCCESS_REVISION_SHA256 = "e96805c86224b54afc453d2ae736fbf8eabe6daed340271d235f096bb2426887"
EXISTING_SUCCESS_PRIVILEGE_SHA256 = "44d128d6279e121b9a8d2a7407b3e46d4ef0ceb81bf731a3c654706fd6ff43b5"

REQUIRED_AUTH_FIELDS = (
    "original_installer_sha256",
    "approved_revision_sha256",
    "backup_id",
    "maintenance_window_id",
    "rehearsal_id",
    "container",
    "container_id",
    "volume",
    "network",
    "final_evidence_sha256",
    "semantic_evidence_sha256",
    "restoration_evidence_sha256",
    "privilege_correction_sha256",
    "purpose",
    "authorization_phrase",
    "working_installation_authorized",
)

REQUIRED_EVIDENCE_FIELDS = (
    "schema_version",
    "header",
    "original_installer_sha256",
    "approved_revision_sha256",
    "approved_sql_diff_sha256",
    "backup_id",
    "maintenance_window_id",
    "final_evidence_sha256",
    "semantic_evidence_sha256",
    "restoration_evidence_sha256",
    "privilege_correction_sha256",
    "isolated_identity",
    "purpose",
    "authorization_sha256",
    "working_installation_authorized",
    "verified_at",
)


class RollbackRevisionError(ValueError):
    """Raised when a rollback revision binding cannot be verified."""


def load_revision():
    spec = importlib.util.spec_from_file_location("installer_revision", SCRIPT_DIR / "installer_revision.py")
    if spec is None or spec.loader is None:
        raise RollbackRevisionError("The installer revision validator could not be loaded.")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def utc_now() -> str:
    return datetime.now(timezone.utc).replace(microsecond=0).isoformat()


def sha256_file(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def canonical_json(payload: dict) -> str:
    return json.dumps(payload, indent=2, sort_keys=True) + "\n"


def require_private_file(path: Path, label: str) -> None:
    if path.is_symlink() or not path.is_file():
        raise RollbackRevisionError(label + " is missing.")
    if stat.S_IMODE(path.stat().st_mode) != FILE_MODE:
        raise RollbackRevisionError(label + " permissions are not private.")


def parse_key_value_file(path: Path, expected_header: str) -> dict[str, str]:
    require_private_file(path, "Authorization file")
    lines = [line.strip() for line in path.read_text(encoding="utf-8").splitlines() if line.strip() and not line.strip().startswith("#")]
    if not lines or lines[0] != expected_header:
        raise RollbackRevisionError("Rollback revision authorization header is missing or malformed.")
    values: dict[str, str] = {}
    for line in lines[1:]:
        if "=" not in line:
            raise RollbackRevisionError("Rollback revision authorization contains a malformed line.")
        key, value = line.split("=", 1)
        values[key.strip()] = value.strip()
    return values


def refuse_protected_or_forbidden_identity(identity: dict) -> None:
    if identity.get("container") == WORKING_CONTAINER:
        raise RollbackRevisionError("Rollback revision cannot target the working-local container.")
    if identity.get("database") == FORBIDDEN_DATABASE:
        raise RollbackRevisionError("Rollback revision cannot target the disposable concurrency database.")
    if identity.get("rehearsal_id") == PROTECTED_SUCCESS_REHEARSAL_ID:
        raise RollbackRevisionError("Rollback revision cannot reuse the successfully installed isolated instance.")
    if identity.get("container_id") == PROTECTED_SUCCESS_CONTAINER_ID:
        raise RollbackRevisionError("Rollback revision cannot reuse the successfully installed isolated instance.")
    required = ("rehearsal_id", "container", "container_id", "volume", "network")
    missing = [name for name in required if not identity.get(name)]
    if missing:
        raise RollbackRevisionError("Fresh isolated identity is incomplete: " + ", ".join(missing))


def validate_rollback_authorization(path_text: str, resource: dict | None = None) -> dict:
    if not path_text:
        raise RollbackRevisionError("Rollback revision authorization is required.")
    path = Path(path_text)
    values = parse_key_value_file(path, AUTH_HEADER)
    missing = [name for name in REQUIRED_AUTH_FIELDS if not values.get(name)]
    if missing:
        raise RollbackRevisionError("Rollback revision authorization is incomplete: " + ", ".join(missing))
    revision = load_revision()
    expected = {
        "original_installer_sha256": revision.HISTORICAL_INSTALLER_SHA256,
        "approved_revision_sha256": revision.APPROVED_REVISION_SHA256,
        "backup_id": revision.BACKUP_ID,
        "maintenance_window_id": revision.MAINTENANCE_WINDOW_ID,
        "final_evidence_sha256": revision.FINAL_EVIDENCE_SHA256,
        "semantic_evidence_sha256": revision.SEMANTIC_EVIDENCE_SHA256,
        "purpose": PURPOSE,
        "authorization_phrase": AUTH_PHRASE,
        "working_installation_authorized": "false",
    }
    for key, value in expected.items():
        if values.get(key) != value:
            raise RollbackRevisionError("Rollback revision authorization binding failed for " + key + ".")
    if values.get("privilege_correction_sha256") == EXISTING_SUCCESS_PRIVILEGE_SHA256:
        raise RollbackRevisionError("Rollback revision cannot reuse the previous instance privilege evidence.")
    identity = {
        "rehearsal_id": values.get("rehearsal_id"),
        "container": values.get("container"),
        "container_id": values.get("container_id"),
        "volume": values.get("volume"),
        "network": values.get("network"),
        "database": values.get("database") or "postgres",
    }
    refuse_protected_or_forbidden_identity(identity)
    if resource is not None:
        for key in ("rehearsal_id", "container", "container_id", "volume", "network"):
            if values.get(key) != resource.get(key):
                raise RollbackRevisionError("Rollback revision authorization cannot be reused across isolated instances.")
    values["_authorization_sha256"] = sha256_file(path)
    values["_authorization_path"] = str(path)
    return values


def validate_rollback_evidence_payload(payload: dict, authorization: dict | None = None, resource: dict | None = None) -> dict:
    if not isinstance(payload, dict) or payload.get("header") != HEADER:
        raise RollbackRevisionError("Rollback revision evidence header is missing or malformed.")
    if payload.get("schema_version") != SCHEMA_VERSION:
        raise RollbackRevisionError("Rollback revision evidence schema is unsupported.")
    missing = [name for name in REQUIRED_EVIDENCE_FIELDS if payload.get(name) in (None, "", [], {})]
    if missing:
        raise RollbackRevisionError("Rollback revision evidence is incomplete: " + ", ".join(missing))
    revision = load_revision()
    expected = {
        "original_installer_sha256": revision.HISTORICAL_INSTALLER_SHA256,
        "approved_revision_sha256": revision.APPROVED_REVISION_SHA256,
        "approved_sql_diff_sha256": revision.APPROVED_DIFF_SHA256,
        "backup_id": revision.BACKUP_ID,
        "maintenance_window_id": revision.MAINTENANCE_WINDOW_ID,
        "final_evidence_sha256": revision.FINAL_EVIDENCE_SHA256,
        "semantic_evidence_sha256": revision.SEMANTIC_EVIDENCE_SHA256,
        "purpose": PURPOSE,
        "working_installation_authorized": False,
    }
    for key, value in expected.items():
        if payload.get(key) != value:
            raise RollbackRevisionError("Rollback revision evidence binding failed for " + key + ".")
    if payload.get("_evidence_sha256") == EXISTING_SUCCESS_REVISION_SHA256:
        raise RollbackRevisionError("Existing successful-instance revision evidence cannot authorize rollback.")
    if payload.get("privilege_correction_sha256") == EXISTING_SUCCESS_PRIVILEGE_SHA256:
        raise RollbackRevisionError("Rollback revision cannot reuse the previous instance privilege evidence.")
    identity = payload.get("isolated_identity") or {}
    refuse_protected_or_forbidden_identity(identity)
    if resource is not None:
        for key in ("rehearsal_id", "container", "container_id", "volume", "network"):
            if identity.get(key) != resource.get(key):
                raise RollbackRevisionError("Rollback revision evidence cannot be reused across isolated instances.")
    bytes_report = revision.verify_approved_revision_bytes()
    if payload.get("approved_sql_diff_sha256") != bytes_report["approved_sql_diff_sha256"]:
        raise RollbackRevisionError("Rollback revision SQL diff does not match the approved files.")
    if authorization is not None:
        if payload.get("authorization_sha256") != authorization.get("_authorization_sha256"):
            raise RollbackRevisionError("Rollback revision evidence is not bound to the supplied authorization.")
        for key in ("rehearsal_id", "container", "container_id", "volume", "network"):
            if identity.get(key) != authorization.get(key):
                raise RollbackRevisionError("Rollback revision evidence identity does not match authorization.")
        if payload.get("restoration_evidence_sha256") != authorization.get("restoration_evidence_sha256"):
            raise RollbackRevisionError("Rollback revision evidence restoration binding failed.")
        if payload.get("privilege_correction_sha256") != authorization.get("privilege_correction_sha256"):
            raise RollbackRevisionError("Rollback revision evidence privilege binding failed.")
    if payload.get("working_installation_authorized") is not False:
        raise RollbackRevisionError("Rollback revision evidence must not authorize working-local installation.")
    return payload


def validate_rollback_evidence_file(path_text: str, expected_sha256: str = "", authorization: dict | None = None, resource: dict | None = None) -> dict:
    path = Path(path_text)
    require_private_file(path, "Rollback revision evidence")
    actual = sha256_file(path)
    if actual == EXISTING_SUCCESS_REVISION_SHA256:
        raise RollbackRevisionError("Existing successful-instance revision evidence cannot authorize rollback.")
    if expected_sha256 and actual != expected_sha256:
        raise RollbackRevisionError("Rollback revision evidence checksum does not match.")
    try:
        payload = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise RollbackRevisionError("Rollback revision evidence is malformed.") from error
    payload["_evidence_sha256"] = actual
    payload["_evidence_path"] = str(path)
    return validate_rollback_evidence_payload(payload, authorization=authorization, resource=resource)


def require_rollback_revision_for_execution(evidence_path: str, authorization_path: str, resource: dict | None = None) -> dict:
    revision = load_revision()
    identity = revision.resolve_live_installer_identity()
    if identity["execution_installer_sha256"] != revision.APPROVED_REVISION_SHA256:
        raise RollbackRevisionError("Controlled rollback of this revision requires the approved R2 installer bytes.")
    authorization = validate_rollback_authorization(authorization_path, resource=resource)
    evidence = validate_rollback_evidence_file(evidence_path, authorization=authorization, resource=resource)
    revision.historical_artifact_hashes()
    restoration_path = Path(str(evidence.get("restoration_evidence_path") or authorization.get("restoration_evidence_path") or ""))
    if restoration_path:
        if not restoration_path.is_file() or sha256_file(restoration_path) != evidence.get("restoration_evidence_sha256"):
            raise RollbackRevisionError("Restoration verification evidence hash mismatch.")
    privilege_path = Path(str(evidence.get("privilege_correction_path") or authorization.get("privilege_correction_path") or ""))
    if privilege_path:
        if not privilege_path.is_file() or sha256_file(privilege_path) != evidence.get("privilege_correction_sha256"):
            raise RollbackRevisionError("Privilege-correction evidence hash mismatch.")
    return {
        "evidence": evidence,
        "authorization": authorization,
        "historical_installer_sha256": revision.HISTORICAL_INSTALLER_SHA256,
        "execution_installer_sha256": revision.APPROVED_REVISION_SHA256,
    }


def write_private_json(path: Path, payload: dict) -> dict:
    if path.exists() or path.is_symlink():
        raise RollbackRevisionError("Rollback revision evidence overwrite is not allowed.")
    path.write_text(canonical_json(payload), encoding="utf-8")
    os.chmod(path, FILE_MODE)
    return {"path": str(path), "sha256": sha256_file(path)}


def write_private_text(path: Path, text: str) -> dict:
    if path.exists() or path.is_symlink():
        raise RollbackRevisionError("Authorization overwrite is not allowed.")
    path.write_text(text, encoding="utf-8")
    os.chmod(path, FILE_MODE)
    return {"path": str(path), "sha256": sha256_file(path)}
