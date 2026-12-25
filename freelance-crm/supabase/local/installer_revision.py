#!/usr/bin/env python3
"""Exact working-local installer revision binding for isolated rehearsal.

This module accepts only the original approved installer R1 and the single
approved PL/pgSQL correction R2. It does not authorize working-local
installation and does not accept arbitrary later revisions.
"""

from __future__ import annotations

import difflib
import hashlib
import json
import os
import re
import stat
from datetime import datetime, timezone
from pathlib import Path

SCRIPT_DIR = Path(__file__).resolve().parent
INSTALLER_PATH = SCRIPT_DIR / "working_local_atomic_save_install.sql"
WRAPPER_PATH = SCRIPT_DIR / "install_working_local_atomic_save.py"

HISTORICAL_INSTALLER_SHA256 = "c43e3b4957e53f97cc7314c25c11bfe32c33e5736ee71627498071ff53fdd558"
APPROVED_REVISION_SHA256 = "03077bec155d9b5ec75ef5ea0d5189f6d79f62c7aa4033a8a6ea06067954e683"
APPROVED_DIFF_SHA256 = "6cae295821c01e128d4955ac42c72cb2ed6aa1f049822f054cb9c8e2515b54d8"

BACKUP_ID = "wlb_20261223T173833Z_12139d0c697d10f9"
MAINTENANCE_WINDOW_ID = "wlmw_20261223T173608Z_86e8890d454d316c"
REHEARSAL_ID = "wlr_20261223T174557Z_4e80450564eb"
CONTAINER = "freelance-crm-rehearsal-db-wlr-20261223T174557Z-4e80450564eb"
CONTAINER_ID = "b5b75b67af7c677423deda8c05215663b388491fdcc0f40dd39ab1e5b3a0b15f"
VOLUME = "freelance-crm-rehearsal-pgdata-wlr-20261223T174557Z-4e80450564eb"
NETWORK = "freelance-crm-rehearsal-net-wlr-20261223T174557Z-4e80450564eb"
NETWORK_ID = "8bd323a67227b009ad61791a1c4e0af143cfa62927c0debed09e4932b0d9a731"

DUMP_SHA256 = "d4167901a19f219aa1aa37cc9375404e559aea36450b22b918cadb15226530c8"
ROLES_SHA256 = "8d94e3673817097a10dc1336f1bd0029e3953ff72cc0bb8c879584e043e1726a"
METADATA_SHA256 = "8b73f5fdf07b314736900ddb38acb63094bdd95232dd48853f1af03e2b25d2a6"
PENDING_SHA256 = "c3d7229ec7730d37f318d678af3ec2c3981008a934e526076227403e9d54abc7"
FINAL_EVIDENCE_SHA256 = "06304516cf321b2d4c5d58994578060ec0bd99ec42152bccb87b49e3c34e362d"
SEMANTIC_EVIDENCE_SHA256 = "630acc34e0541a662eab77b1b611aa871fc9b3c8268a58eaa024bedf48f5ddab"
PRIVILEGE_EVIDENCE_SHA256 = "44d128d6279e121b9a8d2a7407b3e46d4ef0ceb81bf731a3c654706fd6ff43b5"
WORKING_CATALOG_FINGERPRINT = "4cdb2e516b0978795f9a2387e3a18fbc90f498f53ab722e6627a0edf051b57a5"
WORKING_METADATA_FINGERPRINT = "2d445e125ae7dde5ca2b809c5c7521325ca8ac6754aabb62f1057c25b0d3a1c2"
ISOLATED_CORRECTED_CATALOG = "9bd1376475298e5fc5d1caa4bec645914a47fab015c626e3c791a1c64fcfbf3e"
ISOLATED_METADATA = "c972a67efd439531bed5a1f973f038938633b84b41357439031609918ed33ca2"

ORIGINAL_COPY = Path(
    "/Users/gautham/FreelanceCRM-working-local-rehearsals/"
    "installer-revision-wlb_20261223T173833Z_12139d0c697d10f9/"
    "working_local_atomic_save_install.sql.original-"
    + HISTORICAL_INSTALLER_SHA256
)
CANDIDATE_COPY = Path(
    "/Users/gautham/FreelanceCRM-working-local-rehearsals/"
    "installer-revision-wlb_20261223T173833Z_12139d0c697d10f9/"
    "working_local_atomic_save_install.sql.candidate-"
    + APPROVED_REVISION_SHA256
)
BACKUP_DIR = Path("/Users/gautham/FreelanceCRM-working-local-backups") / BACKUP_ID
FINAL_EVIDENCE_PATH = Path(
    "/Users/gautham/FreelanceCRM-working-local-rehearsals/"
    "finalize-" + BACKUP_ID + "/" + BACKUP_ID + "-backup-evidence.json"
)
SEMANTIC_EVIDENCE_PATH = Path(
    "/Users/gautham/FreelanceCRM-working-local-rehearsals/"
    "finalize-" + BACKUP_ID + "/" + BACKUP_ID + "-restore-semantic-evidence.json"
)
PRIVILEGE_EVIDENCE_PATH = Path(
    "/Users/gautham/FreelanceCRM-working-local-rehearsals/"
    "privilege-correction-" + REHEARSAL_ID + "/"
    + BACKUP_ID + "-isolated-privilege-correction.json"
)
RESOURCE_MANIFEST_PATH = Path(
    "/Users/gautham/FreelanceCRM-working-local-rehearsals/"
    "restore-retry-" + BACKUP_ID + "/" + REHEARSAL_ID + "-resources.json"
)

SCHEMA_VERSION = "working-local-installer-revision/v1"
HEADER = "WORKING-LOCAL-INSTALLER-REVISION"
AUTH_HEADER = "WORKING-LOCAL-INSTALLER-REVISION-AUTHORIZATION"
AUTH_PHRASE = "AUTHORIZE EXACT INSTALLER REVISION FOR ISOLATED REHEARSAL"
FILE_MODE = 0o600
WORKING_CONTAINER = "supabase_db_freelance-crm-local"

FINAL_SIGNATURES = (
    "public.projects_guard_client_eligibility()",
    "public.reassign_project_client(text,uuid)",
    "public.reassign_project_client_expected(text,uuid,uuid)",
    "public.clear_project_client(text,uuid)",
    "public.revoke_project_access(text,uuid,boolean)",
    "public.save_project_atomic(text,uuid,text,uuid,uuid,text,uuid,text,integer,numeric,text,text,date,date,text)",
)

REQUIRED_EVIDENCE_FIELDS = (
    "schema_version",
    "header",
    "original_installer_sha256",
    "approved_revision_sha256",
    "original_copy_sha256",
    "candidate_copy_sha256",
    "approved_sql_diff",
    "approved_sql_diff_sha256",
    "backup_id",
    "maintenance_window_id",
    "database_backup_sha256",
    "role_ownership_sha256",
    "database_metadata_sha256",
    "pending_manifest_sha256",
    "final_evidence_sha256",
    "semantic_evidence_sha256",
    "working_local_catalog_fingerprint",
    "working_local_metadata_fingerprint",
    "relation_fingerprints",
    "sequence_state",
    "extension_inventory",
    "privilege_correction_sha256",
    "isolated_identity",
    "verified_at",
    "regression_results",
    "authorization_sha256",
    "working_installation_authorized",
)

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
    "privilege_correction_sha256",
    "authorization_phrase",
    "working_installation_authorized",
)

_ACTIVATED_REVISION = None


class InstallerRevisionError(ValueError):
    """Raised when an installer revision cannot be independently verified."""


def utc_now() -> str:
    return datetime.now(timezone.utc).replace(microsecond=0).isoformat()


def sha256_bytes(payload: bytes) -> str:
    return hashlib.sha256(payload).hexdigest()


def sha256_file(path: Path) -> str:
    return sha256_bytes(path.read_bytes())


def canonical_json(payload: dict) -> str:
    return json.dumps(payload, indent=2, sort_keys=True) + "\n"


def require_private_file(path: Path, label: str) -> None:
    if path.is_symlink() or not path.is_file():
        raise InstallerRevisionError(label + " is missing.")
    if stat.S_IMODE(path.stat().st_mode) != FILE_MODE:
        raise InstallerRevisionError(label + " permissions are not private.")


def extract_block(text: str, tag: str) -> str:
    match = re.search(rf"DO \${tag}\$(.*?)\$" + tag + r"\$;", text, re.S)
    if not match:
        raise InstallerRevisionError("Missing DO block: " + tag)
    return match.group(1)


def extract_final_bodies(text: str) -> dict[str, str]:
    bodies = {}
    pattern = re.compile(
        r"INSERT INTO working_local_expected_body \(phase, signature, exact_body\) VALUES \('final', '([^']+)', \$expected_body\$(.*?)\$expected_body\$\);",
        re.S,
    )
    for signature, body in pattern.findall(text):
        bodies[signature] = body
    return bodies


def extract_locks(text: str) -> list[str]:
    return [line.strip() for line in text.splitlines() if line.startswith("LOCK TABLE ")]


def approved_sql_diff(original_text: str, candidate_text: str) -> str:
    return "".join(
        difflib.unified_diff(
            original_text.splitlines(True),
            candidate_text.splitlines(True),
            fromfile="original",
            tofile="candidate",
        )
    )


def reconstructed_candidate(original_text: str) -> str:
    original_postflight = extract_block(original_text, "postflight")
    reconstructed_postflight = (
        original_postflight
        .replace("sequence_schema", "v_sequence_schema")
        .replace("sequence_name", "v_sequence_name")
        .replace("relation_name", "v_relation_name")
        .replace("before_row.v_sequence_name", "before_row.sequence_name")
        .replace("preserved.v_relation_name", "preserved.relation_name")
        .replace("before_row.v_relation_name", "before_row.relation_name")
    )
    if original_postflight not in original_text:
        raise InstallerRevisionError("Original postflight block could not be reconstructed.")
    return original_text.replace(original_postflight, reconstructed_postflight, 1)


def verify_approved_revision_bytes(
    original_path: Path = ORIGINAL_COPY,
    candidate_path: Path = CANDIDATE_COPY,
    live_path: Path = INSTALLER_PATH,
) -> dict:
    require_private_file(original_path, "Original installer copy")
    require_private_file(candidate_path, "Candidate installer copy")
    if live_path.is_symlink() or not live_path.is_file():
        raise InstallerRevisionError("Live installer file is missing.")
    original_bytes = original_path.read_bytes()
    candidate_bytes = candidate_path.read_bytes()
    live_bytes = live_path.read_bytes()
    original_sha = sha256_bytes(original_bytes)
    candidate_sha = sha256_bytes(candidate_bytes)
    live_sha = sha256_bytes(live_bytes)
    if original_sha != HISTORICAL_INSTALLER_SHA256:
        raise InstallerRevisionError("Original installer copy hash mismatch.")
    if candidate_sha != APPROVED_REVISION_SHA256:
        raise InstallerRevisionError("Candidate installer copy hash mismatch.")
    if live_sha != APPROVED_REVISION_SHA256:
        raise InstallerRevisionError("Live installer bytes do not match the approved revision.")
    if live_bytes != candidate_bytes:
        raise InstallerRevisionError("Live installer bytes do not match the preserved candidate copy.")
    original_text = original_bytes.decode("utf-8")
    candidate_text = candidate_bytes.decode("utf-8")
    if reconstructed_candidate(original_text) != candidate_text:
        raise InstallerRevisionError("Unexpected SQL difference exists outside the approved postflight renames.")
    diff = approved_sql_diff(original_text, candidate_text)
    if sha256_bytes(diff.encode("utf-8")) != APPROVED_DIFF_SHA256:
        raise InstallerRevisionError("Approved SQL diff hash mismatch.")
    original_bodies = extract_final_bodies(original_text)
    candidate_bodies = extract_final_bodies(candidate_text)
    for signature in FINAL_SIGNATURES:
        if original_bodies.get(signature) != candidate_bodies.get(signature):
            raise InstallerRevisionError("Application function body modification rejected: " + signature)
    if extract_locks(original_text) != extract_locks(candidate_text):
        raise InstallerRevisionError("Lock inventory modification rejected.")
    for tag in ("identity", "preflight", "data_ready", "sequence_before", "fingerprint_before"):
        if extract_block(original_text, tag) != extract_block(candidate_text, tag):
            raise InstallerRevisionError("Verification weakening rejected in " + tag + ".")
    if original_text.count("BEGIN TRANSACTION ISOLATION LEVEL READ COMMITTED;") != 1:
        raise InstallerRevisionError("Original transaction boundary is unexpected.")
    if candidate_text.count("BEGIN TRANSACTION ISOLATION LEVEL READ COMMITTED;") != 1:
        raise InstallerRevisionError("Revision transaction boundary changed.")
    if len(re.findall(r"(?m)^COMMIT;$", original_text)) != 1 or len(re.findall(r"(?m)^COMMIT;$", candidate_text)) != 1:
        raise InstallerRevisionError("Revision COMMIT boundary changed.")
    if "variable_conflict" in candidate_text:
        raise InstallerRevisionError("Global variable_conflict setting is not approved.")
    if candidate_text.count("EXCEPTION WHEN") != original_text.count("EXCEPTION WHEN"):
        raise InstallerRevisionError("Exception suppression is not approved.")
    if "GRANT UPDATE (" not in candidate_text or "access_grants_profile_user_id_fkey" not in candidate_text:
        raise InstallerRevisionError("Approved privilege or foreign-key definition is missing.")
    return {
        "original_installer_sha256": original_sha,
        "approved_revision_sha256": candidate_sha,
        "live_installer_sha256": live_sha,
        "approved_sql_diff": diff,
        "approved_sql_diff_sha256": APPROVED_DIFF_SHA256,
        "original_copy_sha256": original_sha,
        "candidate_copy_sha256": candidate_sha,
    }


def parse_key_value_file(path: Path, expected_header: str) -> dict[str, str]:
    require_private_file(path, "Authorization file")
    lines = [line.strip() for line in path.read_text(encoding="utf-8").splitlines() if line.strip() and not line.strip().startswith("#")]
    if not lines or lines[0] != expected_header:
        raise InstallerRevisionError("Revision authorization header is missing or malformed.")
    values: dict[str, str] = {}
    for line in lines[1:]:
        if "=" not in line:
            raise InstallerRevisionError("Revision authorization contains a malformed line.")
        key, value = line.split("=", 1)
        values[key.strip()] = value.strip()
    return values


def validate_revision_authorization(path_text: str) -> dict:
    if not path_text:
        raise InstallerRevisionError("Revision authorization is required.")
    path = Path(path_text)
    values = parse_key_value_file(path, AUTH_HEADER)
    missing = [name for name in REQUIRED_AUTH_FIELDS if not values.get(name)]
    if missing:
        raise InstallerRevisionError("Revision authorization is incomplete: " + ", ".join(missing))
    expected = {
        "original_installer_sha256": HISTORICAL_INSTALLER_SHA256,
        "approved_revision_sha256": APPROVED_REVISION_SHA256,
        "backup_id": BACKUP_ID,
        "maintenance_window_id": MAINTENANCE_WINDOW_ID,
        "rehearsal_id": REHEARSAL_ID,
        "container": CONTAINER,
        "container_id": CONTAINER_ID,
        "volume": VOLUME,
        "network": NETWORK,
        "final_evidence_sha256": FINAL_EVIDENCE_SHA256,
        "privilege_correction_sha256": PRIVILEGE_EVIDENCE_SHA256,
        "authorization_phrase": AUTH_PHRASE,
        "working_installation_authorized": "false",
    }
    for key, value in expected.items():
        if values.get(key) != value:
            raise InstallerRevisionError("Revision authorization binding failed for " + key + ".")
    if values.get("authorization_phrase") != AUTH_PHRASE:
        raise InstallerRevisionError("Revision authorization phrase is incorrect.")
    if "AUTHORIZE WORKING LOCAL ATOMIC SAVE INSTALL" in values.get("authorization_phrase", ""):
        raise InstallerRevisionError("Working-local installation authorization is not accepted.")
    if values.get("container") == WORKING_CONTAINER:
        raise InstallerRevisionError("Revision authorization cannot target the working-local container.")
    values["_authorization_sha256"] = sha256_file(path)
    values["_authorization_path"] = str(path)
    return values


def historical_artifact_hashes() -> dict:
    mapping = {
        "database_backup_sha256": BACKUP_DIR / "database.dump",
        "role_ownership_sha256": BACKUP_DIR / "roles.sql",
        "database_metadata_sha256": BACKUP_DIR / "database-metadata.json",
        "pending_manifest_sha256": BACKUP_DIR / "pending-manifest.json",
        "final_evidence_sha256": FINAL_EVIDENCE_PATH,
        "semantic_evidence_sha256": SEMANTIC_EVIDENCE_PATH,
        "privilege_correction_sha256": PRIVILEGE_EVIDENCE_PATH,
    }
    expected = {
        "database_backup_sha256": DUMP_SHA256,
        "role_ownership_sha256": ROLES_SHA256,
        "database_metadata_sha256": METADATA_SHA256,
        "pending_manifest_sha256": PENDING_SHA256,
        "final_evidence_sha256": FINAL_EVIDENCE_SHA256,
        "semantic_evidence_sha256": SEMANTIC_EVIDENCE_SHA256,
        "privilege_correction_sha256": PRIVILEGE_EVIDENCE_SHA256,
    }
    actual = {}
    for key, path in mapping.items():
        if path.is_symlink() or not path.is_file():
            raise InstallerRevisionError("Historical artifact is missing: " + path.name)
        digest = sha256_file(path)
        if digest != expected[key]:
            raise InstallerRevisionError("Historical artifact hash mismatch: " + key)
        actual[key] = digest
    pending = json.loads((BACKUP_DIR / "pending-manifest.json").read_text(encoding="utf-8"))
    final_evidence = json.loads(FINAL_EVIDENCE_PATH.read_text(encoding="utf-8"))
    if pending.get("installer_sha256") != HISTORICAL_INSTALLER_SHA256:
        raise InstallerRevisionError("Pending manifest historical installer checksum changed.")
    if final_evidence.get("installer_sha256") != HISTORICAL_INSTALLER_SHA256:
        raise InstallerRevisionError("Final evidence historical installer checksum changed.")
    if final_evidence.get("evidence_id") != BACKUP_ID:
        raise InstallerRevisionError("Final evidence backup identity is unexpected.")
    if final_evidence.get("maintenance_window_id") != MAINTENANCE_WINDOW_ID:
        raise InstallerRevisionError("Final evidence maintenance window is unexpected.")
    privilege = json.loads(PRIVILEGE_EVIDENCE_PATH.read_text(encoding="utf-8"))
    if privilege.get("installer_sha256") != HISTORICAL_INSTALLER_SHA256:
        raise InstallerRevisionError("Privilege-correction evidence historical installer checksum changed.")
    identity = privilege.get("isolated_identity") or {}
    if identity.get("rehearsal_id") != REHEARSAL_ID or identity.get("container_id") != CONTAINER_ID:
        raise InstallerRevisionError("Privilege-correction evidence isolated identity is unexpected.")
    actual["final_evidence"] = final_evidence
    actual["privilege_evidence"] = privilege
    return actual


def isolated_identity() -> dict:
    return {
        "rehearsal_id": REHEARSAL_ID,
        "container": CONTAINER,
        "container_id": CONTAINER_ID,
        "volume": VOLUME,
        "network": NETWORK,
        "network_id": NETWORK_ID,
    }


def validate_revision_evidence_payload(payload: dict, authorization: dict | None = None) -> dict:
    if not isinstance(payload, dict) or payload.get("header") != HEADER:
        raise InstallerRevisionError("Revision evidence header is missing or malformed.")
    if payload.get("schema_version") != SCHEMA_VERSION:
        raise InstallerRevisionError("Revision evidence schema is unsupported.")
    missing = [name for name in REQUIRED_EVIDENCE_FIELDS if payload.get(name) in (None, "", [], {})]
    if missing:
        raise InstallerRevisionError("Revision evidence is incomplete: " + ", ".join(missing))
    expected = {
        "original_installer_sha256": HISTORICAL_INSTALLER_SHA256,
        "approved_revision_sha256": APPROVED_REVISION_SHA256,
        "original_copy_sha256": HISTORICAL_INSTALLER_SHA256,
        "candidate_copy_sha256": APPROVED_REVISION_SHA256,
        "approved_sql_diff_sha256": APPROVED_DIFF_SHA256,
        "backup_id": BACKUP_ID,
        "maintenance_window_id": MAINTENANCE_WINDOW_ID,
        "database_backup_sha256": DUMP_SHA256,
        "role_ownership_sha256": ROLES_SHA256,
        "database_metadata_sha256": METADATA_SHA256,
        "pending_manifest_sha256": PENDING_SHA256,
        "final_evidence_sha256": FINAL_EVIDENCE_SHA256,
        "semantic_evidence_sha256": SEMANTIC_EVIDENCE_SHA256,
        "working_local_catalog_fingerprint": WORKING_CATALOG_FINGERPRINT,
        "working_local_metadata_fingerprint": WORKING_METADATA_FINGERPRINT,
        "privilege_correction_sha256": PRIVILEGE_EVIDENCE_SHA256,
        "working_installation_authorized": False,
    }
    for key, value in expected.items():
        if payload.get(key) != value:
            raise InstallerRevisionError("Revision evidence binding failed for " + key + ".")
    identity = payload.get("isolated_identity") or {}
    for key, value in isolated_identity().items():
        if identity.get(key) != value:
            raise InstallerRevisionError("Revision evidence cannot be reused across isolated instances.")
    bytes_report = verify_approved_revision_bytes()
    if payload.get("approved_sql_diff") != bytes_report["approved_sql_diff"]:
        raise InstallerRevisionError("Revision evidence SQL diff does not match the approved files.")
    if authorization is not None:
        if payload.get("authorization_sha256") != authorization.get("_authorization_sha256"):
            raise InstallerRevisionError("Revision evidence is not bound to the supplied authorization.")
    if payload.get("working_installation_authorized") is not False:
        raise InstallerRevisionError("Revision evidence must not authorize working-local installation.")
    return payload


def validate_revision_evidence_file(path_text: str, expected_sha256: str = "", authorization: dict | None = None) -> dict:
    path = Path(path_text)
    require_private_file(path, "Revision evidence")
    actual = sha256_file(path)
    if expected_sha256 and actual != expected_sha256:
        raise InstallerRevisionError("Revision evidence checksum does not match.")
    try:
        payload = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise InstallerRevisionError("Revision evidence is malformed.") from error
    payload["_evidence_sha256"] = actual
    payload["_evidence_path"] = str(path)
    return validate_revision_evidence_payload(payload, authorization=authorization)


def activate_validated_revision(evidence: dict, authorization: dict) -> dict:
    global _ACTIVATED_REVISION
    if evidence.get("approved_revision_sha256") != APPROVED_REVISION_SHA256:
        raise InstallerRevisionError("Activated revision checksum is unexpected.")
    if authorization.get("approved_revision_sha256") != APPROVED_REVISION_SHA256:
        raise InstallerRevisionError("Activated revision authorization checksum is unexpected.")
    _ACTIVATED_REVISION = {
        "evidence": evidence,
        "authorization": authorization,
        "historical_installer_sha256": HISTORICAL_INSTALLER_SHA256,
        "execution_installer_sha256": APPROVED_REVISION_SHA256,
    }
    return _ACTIVATED_REVISION


def activated_revision() -> dict | None:
    return _ACTIVATED_REVISION


def clear_activated_revision() -> None:
    global _ACTIVATED_REVISION
    _ACTIVATED_REVISION = None


def resolve_live_installer_identity(live_path: Path = INSTALLER_PATH) -> dict:
    if live_path.is_symlink() or not live_path.is_file():
        raise InstallerRevisionError("Live installer file is missing.")
    live_sha = sha256_file(live_path)
    if live_sha == HISTORICAL_INSTALLER_SHA256:
        return {
            "historical_installer_sha256": HISTORICAL_INSTALLER_SHA256,
            "execution_installer_sha256": HISTORICAL_INSTALLER_SHA256,
            "revision_required": False,
        }
    if live_sha == APPROVED_REVISION_SHA256:
        verify_approved_revision_bytes(live_path=live_path)
        return {
            "historical_installer_sha256": HISTORICAL_INSTALLER_SHA256,
            "execution_installer_sha256": APPROVED_REVISION_SHA256,
            "revision_required": True,
        }
    raise InstallerRevisionError("Installer checksum is not an approved historical or revision identity.")


def require_revision_for_execution(evidence_path: str, authorization_path: str) -> dict:
    identity = resolve_live_installer_identity()
    if identity["execution_installer_sha256"] != APPROVED_REVISION_SHA256:
        raise InstallerRevisionError("Isolated rehearsal of this revision requires the approved R2 installer bytes.")
    authorization = validate_revision_authorization(authorization_path)
    evidence = validate_revision_evidence_file(evidence_path, authorization=authorization)
    historical_artifact_hashes()
    return activate_validated_revision(evidence, authorization)


def wrapper_still_requires_historical_checksum() -> None:
    text = WRAPPER_PATH.read_text(encoding="utf-8")
    match = re.search(r'APPROVED_INSTALLER_SHA256\s*=\s*"([0-9a-f]{64})"', text)
    if not match or match.group(1) != HISTORICAL_INSTALLER_SHA256:
        raise InstallerRevisionError("Working-local installation wrapper historical checksum changed.")
    if "validate_backup_evidence" not in text or "APPROVED_INSTALLER_SHA256" not in text:
        raise InstallerRevisionError("Working-local installation wrapper no longer binds historical backup evidence.")
    if APPROVED_REVISION_SHA256 in text:
        if "APPROVED_REVISION_SHA256" not in text:
            raise InstallerRevisionError("Working-local installation wrapper revision checksum binding is missing.")
        if "working-local revision" not in text.lower() and "revision_authorization" not in text:
            raise InstallerRevisionError("Working-local R2 execution requires separate revision approval.")
        if "FAILURE_DERIVATIVE" not in text and "failure derivative" not in text.lower():
            raise InstallerRevisionError("Working-local installation wrapper must reject the failure derivative.")


def write_private_json(path: Path, payload: dict) -> dict:
    if path.exists() or path.is_symlink():
        raise InstallerRevisionError("Revision evidence overwrite is not allowed.")
    path.write_text(canonical_json(payload), encoding="utf-8")
    os.chmod(path, FILE_MODE)
    return {"path": str(path), "sha256": sha256_file(path), "size_bytes": path.stat().st_size}


def write_private_text(path: Path, text: str) -> dict:
    if path.exists() or path.is_symlink():
        raise InstallerRevisionError("Authorization overwrite is not allowed.")
    path.write_text(text, encoding="utf-8")
    os.chmod(path, FILE_MODE)
    return {"path": str(path), "sha256": sha256_file(path)}
