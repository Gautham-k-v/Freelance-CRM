#!/usr/bin/env python3
"""Working-local R2 rollout revision and preparation evidence contract.

Preparation evidence binds the approved R2 installer to verified isolated
rehearsal outcomes. It never authorizes database mutations.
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
SCHEMA_VERSION = "working-local-r2-rollout-revision/v1"
PREPARATION_SCHEMA = "working-local-r2-rollout-preparation/v1"
HEADER = "WORKING-LOCAL-R2-ROLLOUT-REVISION"
PREPARATION_HEADER = "WORKING-LOCAL-R2-ROLLOUT-PREPARATION"
REVISION_EVIDENCE_HEADER = "WORKING-LOCAL-R2-ROLLOUT-REVISION-EVIDENCE"
AUTH_HEADER = "WORKING-LOCAL-R2-ROLLOUT-REVISION-AUTHORIZATION"
AUTH_PHRASE = "AUTHORIZE EXACT INSTALLER REVISION FOR WORKING LOCAL ROLLOUT PREPARATION"
FILE_MODE = 0o600
WORKING_CONTAINER = "supabase_db_freelance-crm-local"
WORKING_CONTAINER_ID = "f9be47cb190f793203d581b864a569a9d207719628f27388786c431d039564fc"
WORKING_VOLUME = "supabase_db_freelance-crm-local"
DATABASE = "postgres"
DB_USER = "postgres"
FORBIDDEN_DATABASE = "freelance_crm_concurrency_test"
HISTORICAL_INSTALLER_SHA256 = "c43e3b4957e53f97cc7314c25c11bfe32c33e5736ee71627498071ff53fdd558"
APPROVED_REVISION_SHA256 = "03077bec155d9b5ec75ef5ea0d5189f6d79f62c7aa4033a8a6ea06067954e683"
FAILURE_DERIVATIVE_SHA256 = "3dd5f15d0ba0bdce714d1ea9ef7493821a11c438897a325c141b8d07d907d13f"
BACKUP_ID = "wlb_20261223T173833Z_12139d0c697d10f9"
MAINTENANCE_WINDOW_ID = "wlmw_20261223T173608Z_86e8890d454d316c"
DUMP_SHA256 = "d4167901a19f219aa1aa37cc9375404e559aea36450b22b918cadb15226530c8"
ROLES_SHA256 = "8d94e3673817097a10dc1336f1bd0029e3953ff72cc0bb8c879584e043e1726a"
METADATA_SHA256 = "8b73f5fdf07b314736900ddb38acb63094bdd95232dd48853f1af03e2b25d2a6"
PENDING_SHA256 = "c3d7229ec7730d37f318d678af3ec2c3981008a934e526076227403e9d54abc7"
FINAL_EVIDENCE_SHA256 = "06304516cf321b2d4c5d58994578060ec0bd99ec42152bccb87b49e3c34e362d"
SEMANTIC_EVIDENCE_SHA256 = "630acc34e0541a662eab77b1b611aa871fc9b3c8268a58eaa024bedf48f5ddab"
SUCCESS_REHEARSAL_ID = "wlr_20261223T174557Z_4e80450564eb"
SUCCESS_RESULT_SHA256 = "47167deeafc07c29ada1ecf7417b72881b7d9cc57565e3046df6bfc4ae2222ba"
SUCCESS_LOG_SHA256 = "23d336a5d4b245247e58222f7f895f908c8f52eb500f7835f8231912e5e39885"
SUCCESS_VERIFY_SHA256 = "999b574a33c7d2799085ee613302eb898ea4838bef2b87673816d15f31f49ee6"
SUCCESS_CLEANUP_SHA256 = "d0e01cd9fac408bef528413e10abdbcb0754f903b85fa007e8bf13f96b7d162a"
SUCCESS_CATALOG = "14545c166664540c5ff907f8fcfcc227acaaed21127b812f806002e21c8ebbb3"
ROLLBACK_REHEARSAL_ID = "wlr_20261224T061950Z_2e157303e820"
ROLLBACK_CONTAINER_ID = "e67b43eb2479ebb2b5fc19b8a8e5273d1cf1a599a5b96ac0268f84803229ba02"
ROLLBACK_RESTORE_SHA256 = "564b614dea22b3ce8ebe47adf00c2730a2b8bb9aa345d4b9529562758f74fcb7"
ROLLBACK_PRIVILEGE_SHA256 = "1e9b9a14f8e86aea9ff7aaa0c32a09de47454a293b1c0e17203594495439cfdb"
ROLLBACK_REVISION_SHA256 = "5d7e6c8f72f9c85c62d3dad0adfdb18089c51b2406159f445e9e76ef63d27d6d"
ROLLBACK_BASELINE_SHA256 = "5419d0ddab419cdb7625d0c1ade93b19c10636f4b0ce277c8c3468b870a83e3a"
ROLLBACK_RESULT_SHA256 = "99cb5f919cb30ffcfb4efbaf26833b1d4a026ca7d2f4d50d5647a3f8ebc59e07"
ROLLBACK_CLEANUP_SHA256 = "d272bd7b19814d462c27fafa631bf2b62ffb19e472fdbdf1b0557db032bbffad"
ROLLBACK_CATALOG = "03580d02d4bad6c0da5b33ad11dbaede236f1f55b912b93e376bc11eafc61f1b"
STATE_A_CATALOG = "4cdb2e516b0978795f9a2387e3a18fbc90f498f53ab722e6627a0edf051b57a5"
STATE_A_METADATA = "2d445e125ae7dde5ca2b809c5c7521325ca8ac6754aabb62f1057c25b0d3a1c2"
ISOLATED_REVISION_AUTH_PHRASE = "AUTHORIZE EXACT INSTALLER REVISION FOR ISOLATED REHEARSAL"
ISOLATED_ROLLBACK_AUTH_PHRASE = "AUTHORIZE EXACT INSTALLER REVISION FOR CONTROLLED ROLLBACK REHEARSAL"

BACKUP_DIR = Path("/Users/gautham/FreelanceCRM-working-local-backups") / BACKUP_ID
FINAL_EVIDENCE_PATH = Path(
    "/Users/gautham/FreelanceCRM-working-local-rehearsals/finalize-" + BACKUP_ID + "/" + BACKUP_ID + "-backup-evidence.json"
)
SEMANTIC_EVIDENCE_PATH = Path(
    "/Users/gautham/FreelanceCRM-working-local-rehearsals/finalize-" + BACKUP_ID + "/" + BACKUP_ID + "-restore-semantic-evidence.json"
)
SUCCESS_RESULT_PATH = Path(
    "/Users/gautham/FreelanceCRM-working-local-rehearsals/restore-retry-" + BACKUP_ID + "/"
    + SUCCESS_REHEARSAL_ID + "-resources-rehearsal-result-1e1f72f9387cd896.json"
)
SUCCESS_LOG_PATH = Path(
    "/Users/gautham/FreelanceCRM-working-local-rehearsals/installer-revision-" + BACKUP_ID
    + "/success-rehearsal-" + SUCCESS_REHEARSAL_ID + "-r2.log"
)
SUCCESS_VERIFY_PATH = Path(
    "/Users/gautham/FreelanceCRM-working-local-rehearsals/installer-revision-" + BACKUP_ID + "/"
    + SUCCESS_REHEARSAL_ID + "-r2-post-rehearsal-verification.json"
)
SUCCESS_CLEANUP_PATH = Path(
    "/Users/gautham/FreelanceCRM-working-local-rehearsals/privilege-cleanup-" + SUCCESS_REHEARSAL_ID
    + "/" + BACKUP_ID + "-isolated-privilege-cleanup.json"
)
ROLLBACK_RESTORE_PATH = Path(
    "/Users/gautham/FreelanceCRM-working-local-rehearsals/restore-rollback-" + BACKUP_ID + "/"
    + ROLLBACK_REHEARSAL_ID + "-restoration-verification.json"
)
ROLLBACK_PRIVILEGE_PATH = Path(
    "/Users/gautham/FreelanceCRM-working-local-rehearsals/privilege-correction-" + ROLLBACK_REHEARSAL_ID
    + "/" + BACKUP_ID + "-isolated-privilege-correction.json"
)
ROLLBACK_REVISION_PATH = Path(
    "/Users/gautham/FreelanceCRM-working-local-rehearsals/rollback-rehearsal-" + ROLLBACK_REHEARSAL_ID
    + "/" + BACKUP_ID + "-installer-rollback-revision.json"
)
ROLLBACK_BASELINE_PATH = Path(
    "/Users/gautham/FreelanceCRM-working-local-rehearsals/rollback-rehearsal-" + ROLLBACK_REHEARSAL_ID
    + "/" + ROLLBACK_REHEARSAL_ID + "-corrected-pre-rehearsal-baseline.json"
)
ROLLBACK_DERIVATIVE_PATH = Path(
    "/Users/gautham/FreelanceCRM-working-local-rehearsals/rollback-rehearsal-" + ROLLBACK_REHEARSAL_ID
    + "/working_local_atomic_save_install.sql.failure-derivative"
)
ROLLBACK_RESULT_PATH = Path(
    "/Users/gautham/FreelanceCRM-working-local-rehearsals/rollback-rehearsal-" + ROLLBACK_REHEARSAL_ID
    + "/" + ROLLBACK_REHEARSAL_ID + "-controlled-rollback-result.json"
)
ROLLBACK_CLEANUP_PATH = Path(
    "/Users/gautham/FreelanceCRM-working-local-rehearsals/privilege-cleanup-" + ROLLBACK_REHEARSAL_ID
    + "/" + BACKUP_ID + "-isolated-privilege-cleanup.json"
)

REQUIRED_AUTH_FIELDS = (
    "original_installer_sha256",
    "approved_revision_sha256",
    "backup_id",
    "maintenance_window_id",
    "container",
    "container_id",
    "database",
    "db_user",
    "final_evidence_sha256",
    "semantic_evidence_sha256",
    "success_result_sha256",
    "rollback_result_sha256",
    "authorization_phrase",
    "working_installation_authorized",
)


class RolloutRevisionError(ValueError):
    """Raised when working-local R2 rollout evidence cannot be verified."""


def load_revision():
    spec = importlib.util.spec_from_file_location("installer_revision", SCRIPT_DIR / "installer_revision.py")
    if spec is None or spec.loader is None:
        raise RolloutRevisionError("The installer revision validator could not be loaded.")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def utc_now() -> str:
    return datetime.now(timezone.utc).replace(microsecond=0).isoformat()


def sha256_file(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def require_private_file(path: Path, label: str) -> None:
    if path.is_symlink() or not path.is_file():
        raise RolloutRevisionError(label + " is missing.")
    if stat.S_IMODE(path.stat().st_mode) != FILE_MODE:
        raise RolloutRevisionError(label + " permissions are not private.")


def parse_key_value_file(path: Path, expected_header: str) -> dict[str, str]:
    require_private_file(path, "Authorization file")
    lines = [line.strip() for line in path.read_text(encoding="utf-8").splitlines() if line.strip() and not line.strip().startswith("#")]
    if not lines or lines[0] != expected_header:
        raise RolloutRevisionError("Working-local revision authorization header is missing or malformed.")
    values: dict[str, str] = {}
    for line in lines[1:]:
        if "=" not in line:
            raise RolloutRevisionError("Working-local revision authorization contains a malformed line.")
        key, value = line.split("=", 1)
        values[key.strip()] = value.strip()
    return values


def refuse_forbidden_target(identity: dict) -> None:
    container = identity.get("container") or ""
    database = identity.get("database") or DATABASE
    if database == FORBIDDEN_DATABASE or container == FORBIDDEN_DATABASE:
        raise RolloutRevisionError("Working-local rollout cannot target the disposable concurrency database.")
    if "supabase.co" in container or container.startswith("db.") or "hosted" in container:
        raise RolloutRevisionError("Working-local rollout cannot target hosted Supabase.")
    if container and container != WORKING_CONTAINER:
        raise RolloutRevisionError("Working-local rollout requires the working-local container.")
    if identity.get("container_id") and identity.get("container_id") != WORKING_CONTAINER_ID:
        raise RolloutRevisionError("Working-local container identity is unexpected.")


def historical_and_rehearsal_hashes() -> dict:
    mapping = {
        "database_backup_sha256": (BACKUP_DIR / "database.dump", DUMP_SHA256),
        "role_ownership_sha256": (BACKUP_DIR / "roles.sql", ROLES_SHA256),
        "database_metadata_sha256": (BACKUP_DIR / "database-metadata.json", METADATA_SHA256),
        "pending_manifest_sha256": (BACKUP_DIR / "pending-manifest.json", PENDING_SHA256),
        "final_evidence_sha256": (FINAL_EVIDENCE_PATH, FINAL_EVIDENCE_SHA256),
        "semantic_evidence_sha256": (SEMANTIC_EVIDENCE_PATH, SEMANTIC_EVIDENCE_SHA256),
        "success_result_sha256": (SUCCESS_RESULT_PATH, SUCCESS_RESULT_SHA256),
        "success_log_sha256": (SUCCESS_LOG_PATH, SUCCESS_LOG_SHA256),
        "success_verify_sha256": (SUCCESS_VERIFY_PATH, SUCCESS_VERIFY_SHA256),
        "success_cleanup_sha256": (SUCCESS_CLEANUP_PATH, SUCCESS_CLEANUP_SHA256),
        "rollback_restore_sha256": (ROLLBACK_RESTORE_PATH, ROLLBACK_RESTORE_SHA256),
        "rollback_privilege_sha256": (ROLLBACK_PRIVILEGE_PATH, ROLLBACK_PRIVILEGE_SHA256),
        "rollback_revision_sha256": (ROLLBACK_REVISION_PATH, ROLLBACK_REVISION_SHA256),
        "rollback_baseline_sha256": (ROLLBACK_BASELINE_PATH, ROLLBACK_BASELINE_SHA256),
        "rollback_derivative_sha256": (ROLLBACK_DERIVATIVE_PATH, FAILURE_DERIVATIVE_SHA256),
        "rollback_result_sha256": (ROLLBACK_RESULT_PATH, ROLLBACK_RESULT_SHA256),
        "rollback_cleanup_sha256": (ROLLBACK_CLEANUP_PATH, ROLLBACK_CLEANUP_SHA256),
    }
    actual = {}
    for key, (path, expected) in mapping.items():
        if path.is_symlink() or not path.is_file():
            raise RolloutRevisionError("Required evidence is missing: " + path.name)
        digest = sha256_file(path)
        if digest != expected:
            raise RolloutRevisionError("Evidence hash mismatch: " + key)
        actual[key] = digest
    pending = json.loads((BACKUP_DIR / "pending-manifest.json").read_text(encoding="utf-8"))
    final_evidence = json.loads(FINAL_EVIDENCE_PATH.read_text(encoding="utf-8"))
    if pending.get("installer_sha256") != HISTORICAL_INSTALLER_SHA256:
        raise RolloutRevisionError("Pending manifest historical installer checksum changed.")
    if final_evidence.get("installer_sha256") != HISTORICAL_INSTALLER_SHA256:
        raise RolloutRevisionError("Final evidence historical installer checksum changed.")
    success_result = json.loads(SUCCESS_RESULT_PATH.read_text(encoding="utf-8"))
    success_verify = json.loads(SUCCESS_VERIFY_PATH.read_text(encoding="utf-8"))
    success_cleanup = json.loads(SUCCESS_CLEANUP_PATH.read_text(encoding="utf-8"))
    rollback_result = json.loads(ROLLBACK_RESULT_PATH.read_text(encoding="utf-8"))
    rollback_cleanup = json.loads(ROLLBACK_CLEANUP_PATH.read_text(encoding="utf-8"))
    if success_result.get("installer_classification") != "acknowledged_commit":
        raise RolloutRevisionError("Successful rehearsal evidence does not record an acknowledged COMMIT.")
    if success_result.get("classification") != "commit_verification_failed":
        raise RolloutRevisionError("Historical successful rehearsal classification is unexpected.")
    success_log = SUCCESS_LOG_PATH.read_text(encoding="utf-8")
    if "COMMIT was acknowledged" not in success_log:
        raise RolloutRevisionError("Successful rehearsal log does not record an acknowledged COMMIT.")
    if success_verify.get("independent_verification_result") != "FINAL STATE VERIFIED":
        raise RolloutRevisionError("Successful rehearsal subsequent verification is not FINAL STATE VERIFIED.")
    if success_verify.get("historical_rehearsal_exit_code") != 30:
        raise RolloutRevisionError("Historical rehearsal exit code 30 was not preserved.")
    if success_cleanup.get("verification_result") != "PRIVILEGE CLEANUP VERIFIED":
        raise RolloutRevisionError("Successful isolated privilege cleanup is not verified.")
    if rollback_result.get("injected_failure_marker") != "WORKING_LOCAL_REHEARSAL_INJECTED_FAILURE":
        raise RolloutRevisionError("Controlled rollback evidence is missing the injected failure marker.")
    if rollback_result.get("injected_sqlstate") != "P0001":
        raise RolloutRevisionError("Controlled rollback evidence SQLSTATE is unexpected.")
    if rollback_result.get("commit_acknowledged") is not False:
        raise RolloutRevisionError("Controlled rollback evidence acknowledged COMMIT.")
    if rollback_result.get("installer_process_returncode") != 3:
        raise RolloutRevisionError("Controlled rollback installer return code is unexpected.")
    if rollback_result.get("rehearsal_tool_exit_code") != 60:
        raise RolloutRevisionError("Controlled rollback rehearsal exit code is unexpected.")
    if rollback_result.get("session_settled") is not True:
        raise RolloutRevisionError("Controlled rollback session was not settled.")
    if rollback_result.get("independent_verification") != "BASELINE PRESERVED":
        raise RolloutRevisionError("Controlled rollback independent verification is unexpected.")
    if rollback_cleanup.get("verification_result") != "PRIVILEGE CLEANUP VERIFIED":
        raise RolloutRevisionError("Rollback isolated privilege cleanup is not verified.")
    actual["final_evidence"] = final_evidence
    actual["success_result"] = success_result
    actual["success_verify"] = success_verify
    actual["rollback_result"] = rollback_result
    return actual


def validate_revision_authorization(path_text: str) -> dict:
    if not path_text:
        raise RolloutRevisionError("Working-local revision authorization is required.")
    path = Path(path_text)
    values = parse_key_value_file(path, AUTH_HEADER)
    missing = [name for name in REQUIRED_AUTH_FIELDS if not values.get(name)]
    if missing:
        raise RolloutRevisionError("Working-local revision authorization is incomplete: " + ", ".join(missing))
    expected = {
        "original_installer_sha256": HISTORICAL_INSTALLER_SHA256,
        "approved_revision_sha256": APPROVED_REVISION_SHA256,
        "backup_id": BACKUP_ID,
        "maintenance_window_id": MAINTENANCE_WINDOW_ID,
        "container": WORKING_CONTAINER,
        "container_id": WORKING_CONTAINER_ID,
        "database": DATABASE,
        "db_user": DB_USER,
        "final_evidence_sha256": FINAL_EVIDENCE_SHA256,
        "semantic_evidence_sha256": SEMANTIC_EVIDENCE_SHA256,
        "success_result_sha256": SUCCESS_RESULT_SHA256,
        "rollback_result_sha256": ROLLBACK_RESULT_SHA256,
        "authorization_phrase": AUTH_PHRASE,
        "working_installation_authorized": "false",
    }
    for key, value in expected.items():
        if values.get(key) != value:
            raise RolloutRevisionError("Working-local revision authorization binding failed for " + key + ".")
    if values.get("authorization_phrase") in {ISOLATED_REVISION_AUTH_PHRASE, ISOLATED_ROLLBACK_AUTH_PHRASE}:
        raise RolloutRevisionError("Isolated revision authorization cannot authorize working-local rollout.")
    if "AUTHORIZE WORKING LOCAL ATOMIC SAVE INSTALL" in values.get("authorization_phrase", ""):
        raise RolloutRevisionError("Installation authorization is not a revision authorization.")
    refuse_forbidden_target(values)
    values["_authorization_sha256"] = sha256_file(path)
    values["_authorization_path"] = str(path)
    return values


def validate_revision_evidence_payload(payload: dict) -> dict:
    if not isinstance(payload, dict) or payload.get("header") != REVISION_EVIDENCE_HEADER:
        raise RolloutRevisionError("Working-local revision evidence header is missing or malformed.")
    if payload.get("schema_version") != SCHEMA_VERSION:
        raise RolloutRevisionError("Working-local revision evidence schema is unsupported.")
    if payload.get("working_installation_authorized") is not False:
        raise RolloutRevisionError("Working-local revision evidence must not authorize installation.")
    if payload.get("privilege_mutation_authorized") is not False:
        raise RolloutRevisionError("Working-local revision evidence must not authorize privilege mutation.")
    expected = {
        "historical_installer_sha256": HISTORICAL_INSTALLER_SHA256,
        "execution_installer_sha256": APPROVED_REVISION_SHA256,
        "backup_id": BACKUP_ID,
        "maintenance_window_id": MAINTENANCE_WINDOW_ID,
        "final_evidence_sha256": FINAL_EVIDENCE_SHA256,
        "semantic_evidence_sha256": SEMANTIC_EVIDENCE_SHA256,
        "success_result_sha256": SUCCESS_RESULT_SHA256,
        "success_verify_sha256": SUCCESS_VERIFY_SHA256,
        "success_cleanup_sha256": SUCCESS_CLEANUP_SHA256,
        "rollback_result_sha256": ROLLBACK_RESULT_SHA256,
        "rollback_cleanup_sha256": ROLLBACK_CLEANUP_SHA256,
        "state_a_catalog_fingerprint": STATE_A_CATALOG,
        "state_a_metadata_fingerprint": STATE_A_METADATA,
        "database": DATABASE,
        "db_user": DB_USER,
    }
    for key, value in expected.items():
        if payload.get(key) != value:
            raise RolloutRevisionError("Working-local revision evidence binding failed for " + key + ".")
    identity = payload.get("working_local_identity") or {}
    refuse_forbidden_target(identity)
    if identity.get("container") != WORKING_CONTAINER or identity.get("container_id") != WORKING_CONTAINER_ID:
        raise RolloutRevisionError("Working-local revision evidence identity is unexpected.")
    if payload.get("execution_installer_sha256") == FAILURE_DERIVATIVE_SHA256:
        raise RolloutRevisionError("Failure derivative is rejected for working-local installation.")
    return payload


def validate_revision_evidence_file(path_text: str, expected_sha256: str = "") -> dict:
    if not path_text:
        raise RolloutRevisionError("Working-local revision evidence is required.")
    path = Path(path_text)
    require_private_file(path, "Working-local revision evidence")
    actual = sha256_file(path)
    if expected_sha256 and actual != expected_sha256:
        raise RolloutRevisionError("Working-local revision evidence checksum does not match.")
    payload = json.loads(path.read_text(encoding="utf-8"))
    payload["_evidence_sha256"] = actual
    payload["_evidence_path"] = str(path)
    return validate_revision_evidence_payload(payload)


def validate_preparation_evidence_payload(payload: dict) -> dict:
    if not isinstance(payload, dict) or payload.get("header") != PREPARATION_HEADER:
        raise RolloutRevisionError("Preparation evidence header is missing or malformed.")
    if payload.get("schema_version") != PREPARATION_SCHEMA:
        raise RolloutRevisionError("Preparation evidence schema is unsupported.")
    if payload.get("working_installation_authorized") is not False:
        raise RolloutRevisionError("Preparation evidence must not authorize working-local installation.")
    if payload.get("privilege_mutation_authorized") is not False:
        raise RolloutRevisionError("Preparation evidence must not authorize privilege mutation.")
    if payload.get("execution_installer_sha256") != APPROVED_REVISION_SHA256:
        raise RolloutRevisionError("Preparation evidence execution checksum is unexpected.")
    if payload.get("historical_installer_sha256") != HISTORICAL_INSTALLER_SHA256:
        raise RolloutRevisionError("Preparation evidence historical checksum is unexpected.")
    refuse_forbidden_target(payload.get("working_local_identity") or {})
    return payload


def validate_preparation_evidence_file(path_text: str, expected_sha256: str = "") -> dict:
    path = Path(path_text)
    require_private_file(path, "Preparation evidence")
    actual = sha256_file(path)
    if expected_sha256 and actual != expected_sha256:
        raise RolloutRevisionError("Preparation evidence checksum does not match.")
    payload = json.loads(path.read_text(encoding="utf-8"))
    payload["_evidence_sha256"] = actual
    payload["_evidence_path"] = str(path)
    return validate_preparation_evidence_payload(payload)


def refuse_preparation_as_installation_authorization(path_text: str) -> None:
    if not path_text:
        return
    path = Path(path_text)
    if not path.is_file():
        return
    text = path.read_text(encoding="utf-8")
    if PREPARATION_HEADER in text or '"header": "WORKING-LOCAL-R2-ROLLOUT-PREPARATION"' in text:
        raise RolloutRevisionError("Preparation evidence cannot authorize installation.")


def require_r2_execution_bytes(installer_bytes: bytes) -> str:
    checksum = hashlib.sha256(installer_bytes).hexdigest()
    if checksum == FAILURE_DERIVATIVE_SHA256 or b"WORKING_LOCAL_REHEARSAL_INJECTED_FAILURE" in installer_bytes:
        raise RolloutRevisionError("Failure derivative is rejected for working-local installation.")
    if checksum != APPROVED_REVISION_SHA256:
        raise RolloutRevisionError("Working-local R2 execution requires the exact approved revision bytes.")
    revision = load_revision()
    revision.verify_approved_revision_bytes()
    return checksum


def write_private_json(path: Path, payload: dict) -> dict:
    if path.exists() or path.is_symlink():
        raise RolloutRevisionError("Evidence overwrite is not allowed.")
    path.write_text(json.dumps(payload, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    os.chmod(path, FILE_MODE)
    return {"path": str(path), "sha256": sha256_file(path)}
