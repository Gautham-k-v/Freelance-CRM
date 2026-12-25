#!/usr/bin/env python3
"""Fail-closed isolated restore verification for working-local backups.

Default execution is validation-only. It does not create containers, volumes,
restore artifacts, or final backup evidence, and it does not authorize
installation against the working database.

Isolated restore requires explicit restore authorization, a validated pending
manifest, and a separately identified disposable local environment.

The working-local verifier remains hardcoded to the working container. This
tool reuses its pure snapshot and comparison helpers through a separately
guarded rehearsal connection layer. Production target constants are not
monkeypatched.

A successful isolated restore may write working-local-backup-evidence/v2.
That evidence is not installation authorization. Incomplete older evidence
schemas are rejected.

Exit codes
----------
0  validation-only success
10 authorization or prerequisite failure
20 restore environment or capture failure
30 restore integrity or baseline verification failure
40 ambiguous restore outcome
50 isolated restore verified and final evidence written
"""

from __future__ import annotations

import hashlib
import importlib.util
import json
import os
import re
import secrets
import stat
import subprocess
import sys
import tarfile
import time
from datetime import datetime, timezone
from pathlib import Path

WORKING_CONTAINER = "supabase_db_freelance-crm-local"
DATABASE = "postgres"
DB_USER = "postgres"
ADMIN_DB_USER = "supabase_admin"
FORBIDDEN_DATABASE = "freelance_crm_concurrency_test"
FORBIDDEN_CONTAINERS = {
    WORKING_CONTAINER,
    "supabase_db_freelance-crm-local",
}
SOCKET_DIR = "/var/run/postgresql"
PROJECT_ID = "freelance-crm-local"
DOCKER_TIMEOUT_SECONDS = 15
INSPECT_TIMEOUT_SECONDS = 90
RESTORE_TIMEOUT_SECONDS = 600
READY_TIMEOUT_SECONDS = 90
READY_POLL_SECONDS = 2
SCRIPT_DIR = Path(__file__).resolve().parent
REPO_ROOT = SCRIPT_DIR.parent.parent
WORKSPACE_ROOT = REPO_ROOT.parent
INSTALLER_PATH = SCRIPT_DIR / "working_local_atomic_save_install.sql"
APPROVED_INSTALLER_SHA256 = "c43e3b4957e53f97cc7314c25c11bfe32c33e5736ee71627498071ff53fdd558"
VERIFIER_PATH = SCRIPT_DIR / "verify_working_local_atomic_save_postinstall.py"
SEMANTIC_COMPARE_PATH = SCRIPT_DIR / "restore_semantic_compare.py"
SEMANTIC_EVIDENCE_PATH = SCRIPT_DIR / "restore_semantic_evidence.py"
PENDING_HEADER = "WORKING-LOCAL-BACKUP-PENDING"
PENDING_SCHEMA_VERSION = "working-local-backup-pending/v2"
FINAL_HEADER = "WORKING-LOCAL-BACKUP-EVIDENCE"
FINAL_SCHEMA_VERSION = "working-local-backup-evidence/v2"
RESTORE_AUTH_HEADER = "WORKING-LOCAL-RESTORE-AUTHORIZATION"
RESTORE_AUTH_PHRASE = "AUTHORIZE WORKING LOCAL ISOLATED RESTORE"
FINALIZE_AUTH_HEADER = "WORKING-LOCAL-EVIDENCE-FINALIZATION-AUTHORIZATION"
FINALIZE_AUTH_PHRASE = "AUTHORIZE WORKING LOCAL BACKUP EVIDENCE FINALIZATION"
CLEANUP_AUTH_HEADER = "WORKING-LOCAL-REHEARSAL-CLEANUP-AUTHORIZATION"
CLEANUP_AUTH_PHRASE = "AUTHORIZE WORKING LOCAL REHEARSAL CLEANUP"
RESOURCE_HEADER = "WORKING-LOCAL-REHEARSAL-RESOURCES"
OWNERSHIP_LABEL = "freelance.crm.rehearsal"
OWNERSHIP_VALUE = "owned"
REHEARSAL_ID_LABEL = "freelance.crm.rehearsal.id"
RESTORE_APP_NAME = "working_local_atomic_save_restore"
DIR_MODE = 0o700
FILE_MODE = 0o600
RESTRICT_KEY_RE = re.compile(r"^[A-Za-z0-9]{16,128}$")
RESTRICT_LINE_RE = re.compile(r"^\\restrict ([A-Za-z0-9]{16,128})$")
UNRESTRICT_LINE_RE = re.compile(r"^\\unrestrict ([A-Za-z0-9]{16,128})$")
GUC_NAME_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_.]*$")
LOCALE_PROVIDER_MAP = {"c": "libc", "i": "icu", "b": "builtin", "libc": "libc", "icu": "icu", "builtin": "builtin"}
_VERIFIER_MODULE = None
_SEMANTIC_COMPARE_MODULE = None
_SEMANTIC_EVIDENCE_MODULE = None

CONNECTION_OVERRIDE_VARS = (
    "PGDATABASE", "PGHOST", "PGHOSTADDR", "PGPORT", "PGUSER",
    "PGSERVICE", "PGSERVICEFILE", "DATABASE_URL", "SUPABASE_DB_URL",
)
SENSITIVE_MARKERS = (
    "jwt", "secret", "password", "token", "credential", "apikey",
    "api_key", "refresh_token", "encrypted_password",
)
PERSONAL_MARKERS = ("email", "phone", "full_name", "encrypted_password")

EXIT_VALIDATION_OK = 0
EXIT_PREREQUISITE = 10
EXIT_RESTORE_FAILED = 20
EXIT_VERIFY_FAILED = 30
EXIT_AMBIGUOUS = 40
EXIT_RESTORE_VERIFIED = 50

PENDING_REQUIRED_FIELDS = (
    "schema_version", "header", "backup_captured", "backup_integrity_checked",
    "backup_restore_verified", "final_installation_evidence", "evidence_id",
    "created_at", "maintenance_window_id", "source_container", "source_database",
    "source_user", "installer_sha256", "database_backup_path",
    "database_backup_sha256", "database_backup_size_bytes",
    "role_ownership_artifact_path", "role_ownership_sha256",
    "role_ownership_size_bytes",
    "storage_backup_mode", "storage_integrity_verified",
    "restore_verification_status", "baseline_table_manifest",
    "baseline_relation_fingerprints", "baseline_application_fingerprint",
    "baseline_auth_fingerprint", "baseline_storage_fingerprint",
    "baseline_sequence_state", "baseline_catalog_snapshot",
    "baseline_catalog_fingerprint", "baseline_data_fingerprint",
    "source_identity", "maintenance_window_identity",
    "database_metadata_artifact_path", "database_metadata_sha256",
    "database_metadata_size_bytes", "baseline_database_metadata_fingerprint",
    "baseline_extension_inventory", "baseline_extension_fingerprint",
)
WORKING_VOLUME_MARKERS = (
    WORKING_CONTAINER,
    "freelance-crm-local",
    "freelance_crm_concurrency_test",
    "supabase_db_freelance-crm-local",
)


class RestoreError(Exception):
    def __init__(self, message: str, exit_code: int = EXIT_PREREQUISITE):
        super().__init__(message)
        self.exit_code = exit_code


def utc_now() -> str:
    return datetime.now(timezone.utc).replace(microsecond=0).isoformat()


def sanitize_text(text: str) -> str:
    redacted = text or ""
    for marker in SENSITIVE_MARKERS + PERSONAL_MARKERS:
        redacted = re.sub(rf"(?i){re.escape(marker)}\S*", "[redacted]", redacted)
    redacted = re.sub(r"(?i)(postgres(?:ql)?://)\S+", r"\1[redacted]", redacted)
    return redacted


def sha256_bytes(payload: bytes) -> str:
    return hashlib.sha256(payload).hexdigest()


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def decode_output(value: object) -> str:
    if value is None:
        return ""
    if isinstance(value, bytes):
        return value.decode("utf-8", "replace")
    return str(value)


def parse_timestamp(value: str, label: str) -> datetime:
    try:
        parsed = datetime.fromisoformat(str(value).replace("Z", "+00:00"))
    except ValueError as error:
        raise RestoreError(f"{label} is malformed.") from error
    if parsed.tzinfo is None:
        raise RestoreError(f"{label} must include a timezone.")
    return parsed


def load_module(path: Path, name: str):
    spec = importlib.util.spec_from_file_location(name, path)
    if spec is None or spec.loader is None:
        raise RestoreError(f"{path.name} could not be loaded.")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def get_semantic_evidence():
    global _SEMANTIC_EVIDENCE_MODULE
    if _SEMANTIC_EVIDENCE_MODULE is None:
        if not SEMANTIC_EVIDENCE_PATH.is_file():
            raise RestoreError("The restore semantic evidence helper is missing.")
        _SEMANTIC_EVIDENCE_MODULE = load_module(SEMANTIC_EVIDENCE_PATH, "restore_semantic_evidence")
    return _SEMANTIC_EVIDENCE_MODULE


def get_semantic_compare():
    global _SEMANTIC_COMPARE_MODULE
    if _SEMANTIC_COMPARE_MODULE is None:
        if not SEMANTIC_COMPARE_PATH.is_file():
            raise RestoreError("The restore semantic comparison helper is missing.")
        _SEMANTIC_COMPARE_MODULE = load_module(SEMANTIC_COMPARE_PATH, "restore_semantic_compare")
    return _SEMANTIC_COMPARE_MODULE


def get_verifier():
    global _VERIFIER_MODULE
    if _VERIFIER_MODULE is None:
        if not VERIFIER_PATH.is_file():
            raise RestoreError("The independent verifier is missing.")
        _VERIFIER_MODULE = load_module(VERIFIER_PATH, "verify_working_local_atomic_save_postinstall")
        if _VERIFIER_MODULE.CONTAINER != WORKING_CONTAINER:
            raise RestoreError("The independent verifier working-container safeguard is missing.")
        if _VERIFIER_MODULE.EVIDENCE_SCHEMA_VERSION != FINAL_SCHEMA_VERSION:
            raise RestoreError("Restore tooling and verifier evidence schema versions disagree.")
        if _VERIFIER_MODULE.PENDING_SCHEMA_VERSION != PENDING_SCHEMA_VERSION:
            raise RestoreError("Restore tooling and verifier pending schema versions disagree.")
    return _VERIFIER_MODULE


def parse_arguments(argv: list[str]) -> dict[str, str | bool]:
    allowed_flags = {"--validate", "--restore", "--cleanup", "--finalize"}
    allowed_options = {
        "--authorization-file", "--pending-manifest", "--resource-manifest",
        "--maintenance-window-id", "--workspace-dir",
    }
    forbidden = {
        "--container", "--host", "--database", "--user", "--db", "--target",
        "--rehearsal", "--socket", "-h", "-d", "-U", "-p",
    }
    parsed: dict[str, str | bool] = {
        "mode": "validate",
        "authorization_file": "",
        "pending_manifest": "",
        "resource_manifest": "",
        "maintenance_window_id": "",
        "workspace_dir": "",
    }
    saw = {"validate": False, "restore": False, "cleanup": False, "finalize": False}
    index = 0
    while index < len(argv):
        token = argv[index]
        option = token.split("=", 1)[0]
        if token in forbidden or option in forbidden:
            raise RestoreError("Restore refused: container, host, database, and user overrides are not accepted.")
        if token in allowed_flags:
            saw[token[2:]] = True
            index += 1
            continue
        if option in allowed_options:
            if "=" in token:
                value = token.split("=", 1)[1]
            else:
                index += 1
                if index >= len(argv):
                    raise RestoreError(f"Restore refused: {option} requires a value.")
                value = argv[index]
            if not value or value.startswith("-"):
                raise RestoreError(f"Restore refused: {option} requires a value.")
            parsed[option[2:].replace("-", "_")] = value
            index += 1
            continue
        raise RestoreError("Restore refused: unrecognized argument. Target overrides are not accepted.")
    if sum(1 for flag in saw.values() if flag) > 1:
        raise RestoreError("Restore refused: validation, restore, cleanup, and finalization modes cannot be combined.")
    if saw["restore"]:
        parsed["mode"] = "restore"
    elif saw["cleanup"]:
        parsed["mode"] = "cleanup"
    elif saw["finalize"]:
        parsed["mode"] = "finalize"
    return parsed


def reject_connection_overrides(environ: dict[str, str]) -> None:
    present = [name for name in CONNECTION_OVERRIDE_VARS if environ.get(name)]
    if present:
        raise RestoreError("Restore refused: connection override environment variables are set: " + ", ".join(present))


def docker_endpoint_is_local(endpoint: str) -> bool:
    value = (endpoint or "").strip().lower()
    if not value:
        return True
    return value.startswith("unix://") or value.startswith("npipe://")


def sanitized_environment(base: dict[str, str] | None = None) -> dict[str, str]:
    env = dict(os.environ if base is None else base)
    for name in CONNECTION_OVERRIDE_VARS:
        env.pop(name, None)
    env["PGHOST"] = SOCKET_DIR
    env["PGPORT"] = "5432"
    env["PGDATABASE"] = DATABASE
    env["PGUSER"] = DB_USER
    env["PGAPPNAME"] = RESTORE_APP_NAME
    return env


def sanitized_admin_environment(base: dict[str, str] | None = None) -> dict[str, str]:
    env = sanitized_environment(base)
    env["PGUSER"] = ADMIN_DB_USER
    return env


def run_command(command, *, run=subprocess.run, timeout: int, input_bytes=None, environ=None):
    return run(
        command,
        input=input_bytes,
        capture_output=True,
        timeout=timeout,
        check=False,
        env=sanitized_environment(environ),
    )


def run_admin_command(command, *, run=subprocess.run, timeout: int, input_bytes=None, environ=None):
    return run(
        command,
        input=input_bytes,
        capture_output=True,
        timeout=timeout,
        check=False,
        env=sanitized_admin_environment(environ),
    )


def verify_local_docker_endpoint(run=subprocess.run, environ=None) -> str:
    env = os.environ if environ is None else environ
    docker_host = env.get("DOCKER_HOST", "")
    if docker_host and not docker_endpoint_is_local(docker_host):
        raise RestoreError("Restore refused: DOCKER_HOST is not a local Docker endpoint.")
    try:
        context = run_command(
            ["docker", "context", "inspect", "--format", "{{.Endpoints.docker.Host}}"],
            run=run,
            timeout=DOCKER_TIMEOUT_SECONDS,
            environ=environ,
        )
    except subprocess.TimeoutExpired as error:
        raise RestoreError("Docker context inspection timed out.") from error
    except OSError as error:
        raise RestoreError("Docker context inspection could not start.") from error
    if context.returncode != 0:
        raise RestoreError("Docker context inspection failed.")
    endpoint = decode_output(context.stdout).strip()
    if not docker_endpoint_is_local(endpoint):
        raise RestoreError("Restore refused: the active Docker context is not local.")
    return endpoint or "local-default"


def load_revision_module():
    path = SCRIPT_DIR / "installer_revision.py"
    spec = importlib.util.spec_from_file_location("installer_revision", path)
    if spec is None or spec.loader is None:
        raise RestoreError("Restore refused: installer revision validator could not be loaded.")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def load_verified_installer_checksum() -> str:
    if not INSTALLER_PATH.is_file():
        raise RestoreError("Restore refused: installer file is missing.")
    checksum = sha256_file(INSTALLER_PATH)
    if checksum == APPROVED_INSTALLER_SHA256:
        return checksum
    revision = load_revision_module()
    try:
        identity = revision.resolve_live_installer_identity(INSTALLER_PATH)
    except revision.InstallerRevisionError as error:
        raise RestoreError("Restore refused: " + str(error)) from error
    if identity["historical_installer_sha256"] != APPROVED_INSTALLER_SHA256:
        raise RestoreError("Restore refused: historical installer checksum does not match.")
    return APPROVED_INSTALLER_SHA256


def parse_key_value_file(path: Path, expected_header: str) -> dict[str, str]:
    if not path.is_file():
        raise RestoreError(f"Restore refused: required evidence file is missing: {path.name}")
    text = path.read_text(encoding="utf-8")
    lines = [line.strip() for line in text.splitlines() if line.strip() and not line.strip().startswith("#")]
    if not lines or lines[0] != expected_header:
        raise RestoreError("Restore refused: evidence header is missing or malformed.")
    values: dict[str, str] = {}
    for line in lines[1:]:
        if "=" not in line:
            raise RestoreError("Restore refused: evidence file contains a malformed line.")
        key, value = line.split("=", 1)
        values[key.strip()] = value.strip()
    return values


def validate_authorization(path_text: str, header: str, phrase: str, maintenance_window_id: str, installer_checksum: str) -> dict[str, str]:
    if not path_text:
        raise RestoreError("Restore refused: explicit authorization is required.")
    values = parse_key_value_file(Path(path_text), header)
    required = ("maintenance_window_id", "installer_sha256", "authorization_phrase")
    missing = [name for name in required if not values.get(name)]
    if missing:
        raise RestoreError("Restore refused: authorization is incomplete: " + ", ".join(missing))
    if values["authorization_phrase"] != phrase:
        raise RestoreError("Restore refused: authorization phrase is missing or incorrect.")
    if values["installer_sha256"] != installer_checksum:
        raise RestoreError("Restore refused: authorization checksum does not match the verified installer.")
    if maintenance_window_id and values["maintenance_window_id"] != maintenance_window_id:
        raise RestoreError("Restore refused: authorization does not match the maintenance window.")
    if values.get("database") == FORBIDDEN_DATABASE:
        raise RestoreError("Restore refused: disposable concurrency database is forbidden.")
    if values.get("container") == WORKING_CONTAINER and header == RESTORE_AUTH_HEADER:
        # Restore authorization may name the source container, but it must not authorize working installation.
        pass
    if "AUTHORIZE WORKING LOCAL ATOMIC SAVE INSTALL" in values.get("authorization_phrase", ""):
        raise RestoreError("Restore refused: working-local installation authorization is not accepted.")
    return values


def path_is_within(path: Path, root: Path) -> bool:
    try:
        path.resolve().relative_to(root.resolve())
        return True
    except ValueError:
        return False


def validate_workspace(path_text: str) -> Path:
    if not path_text:
        raise RestoreError("Restore refused: an explicit private workspace directory is required.")
    workspace = Path(path_text).expanduser()
    if not workspace.is_absolute():
        raise RestoreError("Restore refused: workspace directory must be an absolute path.")
    if workspace.exists() and workspace.is_symlink():
        raise RestoreError("Restore refused: workspace path contains a symbolic link.")
    resolved = workspace.resolve()
    if path_is_within(resolved, REPO_ROOT) or path_is_within(resolved, WORKSPACE_ROOT):
        raise RestoreError("Restore refused: workspace directory must be outside the tracked repository.")
    return resolved


def ensure_private_directory(path: Path) -> None:
    path.mkdir(parents=True, exist_ok=True)
    os.chmod(path, DIR_MODE)


def publish_private_file(path: Path) -> None:
    os.chmod(path, FILE_MODE)


def verify_artifact(path_text: str, expected_sha256: str, expected_size, label: str) -> Path:
    path = Path(path_text)
    if path.is_symlink():
        raise RestoreError(f"Restore refused: {label} path is a symbolic link.")
    if not path.is_file():
        raise RestoreError(f"Restore refused: {label} artifact is missing.")
    size = path.stat().st_size
    if size <= 0:
        raise RestoreError(f"Restore refused: {label} artifact is empty.")
    if int(expected_size) != size:
        raise RestoreError(f"Restore refused: {label} size does not match the pending manifest.")
    if sha256_file(path) != str(expected_sha256).lower():
        raise RestoreError(f"Restore refused: {label} checksum does not match the pending manifest.")
    return path


def safe_archive_name(name: str) -> str:
    path = Path(name)
    if path.is_absolute() or ".." in path.parts or name.startswith("/"):
        raise RestoreError("Restore refused: storage archive contains an unsafe path.")
    return name


def validate_storage_archive(path: Path, manifest: list[dict]) -> None:
    expected = {row["path"]: row for row in manifest}
    seen = set()
    try:
        with tarfile.open(path, "r") as archive:
            for member in archive.getmembers():
                safe_archive_name(member.name)
                if member.issym() or member.islnk():
                    raise RestoreError("Restore refused: storage archive contains a link.")
                if member.islnk() or member.ischr() or member.isblk() or member.isfifo() or member.isdev():
                    raise RestoreError("Restore refused: storage archive contains an unsafe member type.")
                if not member.isfile():
                    continue
                extracted = archive.extractfile(member)
                if extracted is None:
                    raise RestoreError("Restore refused: storage archive member could not be read.")
                payload = extracted.read()
                row = expected.get(member.name)
                if row is None or int(row["size_bytes"]) != len(payload) or row["sha256"] != sha256_bytes(payload):
                    raise RestoreError("Restore refused: storage archive integrity check failed.")
                seen.add(member.name)
    except (OSError, tarfile.TarError) as error:
        raise RestoreError("Restore refused: storage archive could not be inspected.") from error
    if seen != set(expected):
        raise RestoreError("Restore refused: storage archive manifest does not match.")


def validate_pending_manifest(path_text: str, maintenance_window_id: str = "") -> dict:
    if not path_text:
        raise RestoreError("Restore refused: pending backup manifest is required.")
    path = Path(path_text)
    if path.is_symlink() or not path.is_file():
        raise RestoreError("Restore refused: pending backup manifest is missing.")
    try:
        payload = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise RestoreError("Restore refused: pending backup manifest is malformed.") from error
    if not isinstance(payload, dict):
        raise RestoreError("Restore refused: pending backup manifest is malformed.")
    if payload.get("header") != PENDING_HEADER or payload.get("schema_version") != PENDING_SCHEMA_VERSION:
        raise RestoreError("Restore refused: pending backup manifest header or schema is invalid.")
    missing = [name for name in PENDING_REQUIRED_FIELDS if payload.get(name) in (None, "")]
    if missing:
        raise RestoreError("Restore refused: pending backup manifest is incomplete: " + ", ".join(missing))
    if payload.get("backup_captured") is not True or payload.get("backup_integrity_checked") is not True:
        raise RestoreError("Restore refused: backup capture or integrity check is incomplete.")
    if payload.get("backup_restore_verified") is not False or payload.get("final_installation_evidence") is not False:
        raise RestoreError("Restore refused: pending manifest already claims restore verification.")
    if payload.get("restore_verification_status") != "PENDING":
        raise RestoreError("Restore refused: pending manifest restore status is not PENDING.")
    if payload.get("restore_verified") is True or payload.get("backup_verified") is True:
        raise RestoreError("Restore refused: boolean backup or restore claims are not sufficient.")
    if payload.get("source_container") != WORKING_CONTAINER or payload.get("source_database") != DATABASE or payload.get("source_user") != DB_USER:
        raise RestoreError("Restore refused: pending manifest is not for the working-local database.")
    if payload.get("source_database") == FORBIDDEN_DATABASE:
        raise RestoreError("Restore refused: disposable concurrency database backup is forbidden.")
    source_identity = payload.get("source_identity")
    if not isinstance(source_identity, dict):
        raise RestoreError("Restore refused: pending source identity is malformed.")
    if (
        source_identity.get("container") != payload["source_container"]
        or source_identity.get("database") != payload["source_database"]
        or source_identity.get("user") != payload["source_user"]
    ):
        raise RestoreError("Restore refused: pending source identity does not agree across fields.")
    if payload.get("maintenance_window_identity") != payload.get("maintenance_window_id"):
        raise RestoreError("Restore refused: maintenance-window identity does not agree across fields.")
    if payload.get("storage_integrity_verified") is not True:
        raise RestoreError("Restore refused: pending manifest does not record storage integrity verification.")
    if payload.get("installer_sha256") != APPROVED_INSTALLER_SHA256:
        raise RestoreError("Restore refused: pending manifest installer checksum does not match.")
    if maintenance_window_id and payload.get("maintenance_window_id") != maintenance_window_id:
        raise RestoreError("Restore refused: pending manifest does not match the maintenance window.")
    parse_timestamp(str(payload["created_at"]), "Backup timestamp")
    verifier = get_verifier()
    fingerprints = payload["baseline_relation_fingerprints"]
    if not isinstance(fingerprints, dict):
        raise RestoreError("Restore refused: pending relation fingerprints are malformed.")
    for name, entry in fingerprints.items():
        verifier.validate_relation_fingerprint_entry(name, entry)
    verifier.validate_manifest(payload["baseline_table_manifest"], fingerprints)
    verifier.validate_sequence_state(payload["baseline_sequence_state"])
    verifier.validate_catalog_snapshot(payload["baseline_catalog_snapshot"])
    if payload["baseline_catalog_fingerprint"] != verifier.catalog_fingerprint_from_snapshot(payload["baseline_catalog_snapshot"]):
        raise RestoreError("Restore refused: catalog fingerprint does not match the catalog snapshot.")
    if payload["baseline_data_fingerprint"] != verifier.data_fingerprint_from_relations(fingerprints):
        raise RestoreError("Restore refused: data fingerprint does not match the complete relation fingerprints.")
    if payload["baseline_application_fingerprint"] != verifier.canonical_sha256(verifier.group_fingerprints(fingerprints, "application")):
        raise RestoreError("Restore refused: application fingerprint does not match.")
    if payload["baseline_auth_fingerprint"] != verifier.canonical_sha256(verifier.group_fingerprints(fingerprints, "auth")):
        raise RestoreError("Restore refused: Auth fingerprint does not match.")
    if payload["baseline_storage_fingerprint"] != verifier.canonical_sha256(verifier.group_fingerprints(fingerprints, "storage")):
        raise RestoreError("Restore refused: storage fingerprint does not match.")
    try:
        verifier.validate_extension_inventory(payload["baseline_extension_inventory"])
    except verifier.VerificationError as error:
        raise RestoreError("Restore refused: " + str(error)) from error
    if payload["baseline_extension_fingerprint"] != verifier.extension_fingerprint(payload["baseline_extension_inventory"]):
        raise RestoreError("Restore refused: extension fingerprint does not match the captured inventory.")
    verify_artifact(payload["database_backup_path"], payload["database_backup_sha256"], payload["database_backup_size_bytes"], "database backup")
    verify_artifact(
        payload["role_ownership_artifact_path"],
        payload["role_ownership_sha256"],
        payload["role_ownership_size_bytes"],
        "role and ownership",
    )
    verify_artifact(
        payload["database_metadata_artifact_path"],
        payload["database_metadata_sha256"],
        payload["database_metadata_size_bytes"],
        "database metadata",
    )
    try:
        metadata = verifier.load_database_metadata_artifact(
            payload["database_metadata_artifact_path"],
            evidence_id=str(payload.get("evidence_id") or ""),
            maintenance_window_id=str(payload.get("maintenance_window_id") or ""),
        )
    except verifier.VerificationError as error:
        raise RestoreError("Restore refused: " + str(error)) from error
    if verifier.database_metadata_fingerprint(metadata) != payload.get("baseline_database_metadata_fingerprint"):
        raise RestoreError("Restore refused: database metadata fingerprint does not match the metadata artifact.")
    payload["_database_metadata"] = metadata
    if payload["storage_backup_mode"] == "file_bytes_backed_up":
        for key in ("storage_backup_path", "storage_backup_sha256", "storage_backup_size_bytes", "storage_integrity_manifest"):
            if not payload.get(key):
                raise RestoreError("Restore refused: storage backup evidence is incomplete.")
        archive = verify_artifact(payload["storage_backup_path"], payload["storage_backup_sha256"], payload["storage_backup_size_bytes"], "storage backup")
        validate_storage_archive(archive, payload["storage_integrity_manifest"])
    elif payload["storage_backup_mode"] == "verified_absence_of_stored_files":
        absence = payload.get("storage_absence_evidence")
        if not isinstance(absence, dict) or absence.get("verified_absence") is not True or absence.get("object_count") != 0:
            raise RestoreError("Restore refused: verified absence of stored files is not documented.")
        parse_timestamp(str(absence.get("verified_at") or ""), "Storage absence verification timestamp")
    else:
        raise RestoreError("Restore refused: storage backup mode is missing or invalid.")
    payload["_pending_path"] = str(path)
    payload["_pending_sha256"] = sha256_file(path)
    return payload


def new_rehearsal_id() -> str:
    stamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%SZ")
    return f"wlr_{stamp}_{secrets.token_hex(6)}"


def rehearsal_names(rehearsal_id: str) -> dict[str, str]:
    token = rehearsal_id.replace("_", "-")
    return {
        "container": f"freelance-crm-rehearsal-db-{token}",
        "volume": f"freelance-crm-rehearsal-pgdata-{token}",
        "network": f"freelance-crm-rehearsal-net-{token}",
    }


def docker_json(command, run=subprocess.run, environ=None):
    completed = run_command(command, run=run, timeout=DOCKER_TIMEOUT_SECONDS, environ=environ)
    if completed.returncode != 0:
        return None
    try:
        return json.loads(decode_output(completed.stdout))
    except json.JSONDecodeError:
        return None


def identify_source_image(run=subprocess.run, environ=None) -> dict[str, str]:
    inspected = docker_json(["docker", "inspect", WORKING_CONTAINER], run=run, environ=environ)
    if not inspected:
        raise RestoreError("Restore refused: source container image identity could not be read.")
    info = inspected[0]
    image_id = str(info.get("Image") or "")
    image_name = str(((info.get("Config") or {}).get("Image") or ""))
    if not image_id:
        raise RestoreError("Restore refused: source image identity is missing.")
    local = docker_json(["docker", "image", "inspect", image_id], run=run, environ=environ)
    if not local:
        raise RestoreError("Restore refused: the compatible source image is not available locally.")
    local_id = str(local[0].get("Id") or "")
    if local_id != image_id:
        raise RestoreError("Restore refused: local image identity does not match the source container image.")
    return {"image_id": image_id, "image_name": image_name}


def resource_exists(kind: str, name: str, run=subprocess.run, environ=None) -> bool:
    command = ["docker", kind, "inspect", name]
    completed = run_command(command, run=run, timeout=DOCKER_TIMEOUT_SECONDS, environ=environ)
    return completed.returncode == 0


def refuse_working_or_forbidden_target(name: str) -> None:
    if name in FORBIDDEN_CONTAINERS or name == WORKING_CONTAINER:
        raise RestoreError("Restore refused: working container target is forbidden.")
    if FORBIDDEN_DATABASE in name:
        raise RestoreError("Restore refused: disposable concurrency database is forbidden.")


def provision_commands(rehearsal_id: str, image_id: str) -> list[list[str]]:
    names = rehearsal_names(rehearsal_id)
    labels = [
        "--label", f"{OWNERSHIP_LABEL}={OWNERSHIP_VALUE}",
        "--label", f"{REHEARSAL_ID_LABEL}={rehearsal_id}",
    ]
    return [
        ["docker", "volume", "create", *labels, names["volume"]],
        ["docker", "network", "create", "--internal", *labels, names["network"]],
        [
            "docker", "run", "-d",
            "--pull", "never",
            "--name", names["container"],
            "--network", names["network"],
            "--network-alias", "rehearsal-db",
            "-v", f"{names['volume']}:/var/lib/postgresql/data",
            *labels,
            "-e", "POSTGRES_HOST_AUTH_METHOD=trust",
            image_id,
        ],
    ]


def mount_is_forbidden(mount: dict) -> bool:
    source = str(mount.get("Source") or "")
    name = str(mount.get("Name") or "")
    destination = str(mount.get("Destination") or "")
    haystack = " ".join((source, name, destination))
    if any(marker in haystack for marker in WORKING_VOLUME_MARKERS):
        return True
    if destination == "/var/run/docker.sock" or source.endswith("docker.sock") or name.endswith("docker.sock"):
        return True
    if mount.get("Type") == "bind":
        return True
    return False


def inspect_rehearsal_container(
    container: str,
    expected_image_id: str,
    expected_volume: str,
    run=subprocess.run,
    environ=None,
    expected_rehearsal_id: str = "",
    expected_container_id: str = "",
) -> dict:
    refuse_working_or_forbidden_target(container)
    inspected = docker_json(["docker", "inspect", container], run=run, environ=environ)
    if not inspected:
        raise RestoreError("Restore refused: rehearsal container identity could not be verified.")
    info = inspected[0]
    container_id = str(info.get("Id") or "")
    image_id = str(info.get("Image") or "")
    labels = ((info.get("Config") or {}).get("Labels") or {})
    if expected_container_id and container_id != expected_container_id:
        raise RestoreError("Restore refused: rehearsal container identity differs from the resource manifest.")
    if image_id != expected_image_id:
        raise RestoreError("Restore refused: rehearsal image identity is unexpected.")
    if labels.get(OWNERSHIP_LABEL) != OWNERSHIP_VALUE:
        raise RestoreError("Restore refused: rehearsal container ownership label is missing.")
    if expected_rehearsal_id and labels.get(REHEARSAL_ID_LABEL) != expected_rehearsal_id:
        raise RestoreError("Restore refused: rehearsal identifier label does not match.")
    ports = ((info.get("NetworkSettings") or {}).get("Ports") or {})
    published = [key for key, value in ports.items() if value]
    host_config = info.get("HostConfig") or {}
    host_ports = host_config.get("PortBindings") or {}
    if published or host_ports or host_config.get("PublishAllPorts") is True:
        raise RestoreError("Restore refused: rehearsal container publishes a database port.")
    mounts = info.get("Mounts") or []
    volume_names = []
    for mount in mounts:
        name = str(mount.get("Name") or "")
        volume_names.append(name)
        if mount_is_forbidden(mount):
            if str(mount.get("Destination") or "") == "/var/run/docker.sock" or str(mount.get("Source") or "").endswith("docker.sock"):
                raise RestoreError("Restore refused: Docker socket mount is forbidden.")
            if mount.get("Type") == "bind":
                raise RestoreError("Restore refused: working-container filesystem mounts are forbidden.")
            raise RestoreError("Restore refused: rehearsal container mounts a working or forbidden volume.")
    if expected_volume not in volume_names:
        raise RestoreError("Restore refused: rehearsal database volume identity does not match.")
    volume_info = docker_json(["docker", "volume", "inspect", expected_volume], run=run, environ=environ)
    if not volume_info:
        raise RestoreError("Restore refused: rehearsal volume identity could not be verified.")
    volume_labels = volume_info[0].get("Labels") or {}
    if volume_labels.get(OWNERSHIP_LABEL) != OWNERSHIP_VALUE:
        raise RestoreError("Restore refused: rehearsal volume ownership label is missing.")
    return {
        "container": str(info.get("Name") or "").lstrip("/"),
        "container_id": container_id,
        "image_id": image_id,
        "volume": expected_volume,
        "volume_id": str(volume_info[0].get("Name") or expected_volume),
        "rehearsal_id": labels.get(REHEARSAL_ID_LABEL) or expected_rehearsal_id,
    }


def write_resource_manifest(path: Path, payload: dict) -> None:
    if path.exists():
        raise RestoreError("Restore refused: resource manifest overwrite is not allowed.")
    path.write_text(json.dumps(payload, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    publish_private_file(path)


def load_resource_manifest(path_text: str) -> dict:
    path = Path(path_text)
    if not path.is_file() or path.is_symlink():
        raise RestoreError("Restore refused: rehearsal resource manifest is missing.")
    payload = json.loads(path.read_text(encoding="utf-8"))
    if payload.get("header") != RESOURCE_HEADER:
        raise RestoreError("Restore refused: rehearsal resource manifest header is invalid.")
    required = (
        "rehearsal_id", "container", "container_id", "image_id", "volume",
        "network", "database", "database_user", "ownership_label",
    )
    missing = [name for name in required if not payload.get(name)]
    if missing:
        raise RestoreError("Restore refused: rehearsal resource manifest is incomplete: " + ", ".join(missing))
    refuse_working_or_forbidden_target(str(payload.get("container") or ""))
    refuse_working_or_forbidden_target(str(payload.get("volume") or ""))
    if payload.get("database") != DATABASE or payload.get("database_user") != DB_USER:
        raise RestoreError("Restore refused: rehearsal database identity is invalid.")
    if payload.get("published_ports"):
        raise RestoreError("Restore refused: rehearsal resource manifest records published ports.")
    return payload


def rehearsal_psql_command(container: str, *, tuples_only: bool, application_name: str = RESTORE_APP_NAME) -> list[str]:
    refuse_working_or_forbidden_target(container)
    command = [
        "docker", "exec", "-i",
        "-e", f"PGHOST={SOCKET_DIR}",
        "-e", "PGPORT=5432",
        "-e", f"PGDATABASE={DATABASE}",
        "-e", f"PGUSER={DB_USER}",
        "-e", f"PGAPPNAME={application_name}",
        container, "psql", "-X", "-U", DB_USER, "-d", DATABASE, "-h", SOCKET_DIR,
        "-v", "ON_ERROR_STOP=1",
    ]
    if tuples_only:
        command.extend(["-A", "-t", "-q"])
    return command


def run_rehearsal_sql(container: str, sql_text: str, run=subprocess.run, environ=None, tuples_only: bool = True) -> str:
    completed = run_command(
        rehearsal_psql_command(container, tuples_only=tuples_only),
        run=run,
        timeout=INSPECT_TIMEOUT_SECONDS,
        input_bytes=sql_text.encode("utf-8"),
        environ=environ,
    )
    if completed.returncode != 0:
        raise RestoreError("Isolated restore SQL failed.", EXIT_RESTORE_FAILED)
    return decode_output(completed.stdout)


def isolated_admin_psql_command(
    container: str,
    *,
    tuples_only: bool,
    database: str = DATABASE,
    application_name: str = RESTORE_APP_NAME,
) -> list[str]:
    refuse_working_or_forbidden_target(container)
    if database == FORBIDDEN_DATABASE:
        raise RestoreError("Restore refused: disposable concurrency database is forbidden.")
    command = [
        "docker", "exec", "-i",
        "-e", f"PGHOST={SOCKET_DIR}",
        "-e", "PGPORT=5432",
        "-e", f"PGDATABASE={database}",
        "-e", f"PGUSER={ADMIN_DB_USER}",
        "-e", f"PGAPPNAME={application_name}",
        container, "psql", "-X", "-U", ADMIN_DB_USER, "-d", database, "-h", SOCKET_DIR,
        "-v", "ON_ERROR_STOP=1",
    ]
    if tuples_only:
        command.extend(["-A", "-t", "-q"])
    return command


def verify_isolated_admin_executor(resource: dict, run=subprocess.run, environ=None) -> dict:
    verify_local_docker_endpoint(run=run, environ=environ)
    container = str(resource.get("container") or "")
    refuse_working_or_forbidden_target(container)
    refuse_working_or_forbidden_target(str(resource.get("volume") or ""))
    refuse_working_or_forbidden_target(str(resource.get("network") or ""))
    if resource.get("database") not in (None, "", DATABASE):
        raise RestoreError("Restore refused: isolated administrative executor database is unexpected.")
    if str(resource.get("database") or DATABASE) == FORBIDDEN_DATABASE:
        raise RestoreError("Restore refused: disposable concurrency database is forbidden.")
    identity = inspect_rehearsal_container(
        container,
        str(resource.get("image_id") or ""),
        str(resource.get("volume") or ""),
        run=run,
        environ=environ,
        expected_rehearsal_id=str(resource.get("rehearsal_id") or ""),
        expected_container_id=str(resource.get("container_id") or ""),
    )
    expected_network = str(resource.get("network") or "")
    expected_network_id = str(resource.get("network_id") or "")
    if not expected_network or not expected_network_id:
        raise RestoreError("Restore refused: isolated administrative executor network identity is missing.")
    network_info = docker_json(["docker", "network", "inspect", expected_network], run=run, environ=environ)
    if not network_info:
        raise RestoreError("Restore refused: rehearsal network identity could not be verified.")
    network = network_info[0]
    if str(network.get("Id") or "") != expected_network_id:
        raise RestoreError("Restore refused: rehearsal network identity does not match.")
    if network.get("Internal") is not True:
        raise RestoreError("Restore refused: rehearsal network is not internal.")
    network_labels = network.get("Labels") or {}
    if network_labels.get(OWNERSHIP_LABEL) != OWNERSHIP_VALUE:
        raise RestoreError("Restore refused: rehearsal network ownership label is missing.")
    if resource.get("rehearsal_id") and network_labels.get(REHEARSAL_ID_LABEL) != resource.get("rehearsal_id"):
        raise RestoreError("Restore refused: rehearsal network identifier label does not match.")
    inspected = docker_json(["docker", "inspect", container], run=run, environ=environ)
    if not inspected:
        raise RestoreError("Restore refused: rehearsal container identity could not be verified.")
    attached = ((inspected[0].get("NetworkSettings") or {}).get("Networks") or {})
    attached_ids = {str((payload or {}).get("NetworkID") or "") for payload in attached.values()}
    if expected_network not in attached or expected_network_id not in attached_ids:
        raise RestoreError("Restore refused: rehearsal container is not attached to the expected internal network.")
    identity_sql = """
BEGIN TRANSACTION ISOLATION LEVEL READ COMMITTED READ ONLY;
SELECT json_build_object(
  'current_user', current_user,
  'session_user', session_user,
  'database', current_database(),
  'unix_socket', pg_catalog.inet_server_addr() IS NULL AND pg_catalog.inet_client_addr() IS NULL,
  'rolsuper', r.rolsuper,
  'rolcreaterole', r.rolcreaterole,
  'rolcreatedb', r.rolcreatedb,
  'rolcanlogin', r.rolcanlogin
)
FROM pg_catalog.pg_roles r
WHERE r.rolname = current_user;
ROLLBACK;
"""
    completed = run_admin_command(
        isolated_admin_psql_command(container, tuples_only=True),
        run=run,
        timeout=INSPECT_TIMEOUT_SECONDS,
        input_bytes=identity_sql.encode("utf-8"),
        environ=environ,
    )
    if completed.returncode != 0:
        raise RestoreError("Restore refused: isolated administrative identity could not be verified.")
    try:
        payload = json.loads(decode_output(completed.stdout).strip() or "{}")
    except json.JSONDecodeError as error:
        raise RestoreError("Restore refused: isolated administrative identity is malformed.") from error
    if payload.get("current_user") != ADMIN_DB_USER or payload.get("session_user") != ADMIN_DB_USER:
        raise RestoreError("Restore refused: isolated administrative role identity is unexpected.")
    if payload.get("database") != DATABASE or payload.get("unix_socket") is not True:
        raise RestoreError("Restore refused: isolated administrative connection is not the expected local socket.")
    if payload.get("rolsuper") is not True or payload.get("rolcanlogin") is not True:
        raise RestoreError("Restore refused: isolated administrative role lacks required privileges.")
    if payload.get("rolcreaterole") is not True or payload.get("rolcreatedb") is not True:
        raise RestoreError("Restore refused: isolated administrative role lacks required privileges.")
    identity["admin_user"] = ADMIN_DB_USER
    return identity


def run_isolated_admin_sql(
    resource: dict,
    sql_text: str,
    run=subprocess.run,
    environ=None,
    tuples_only: bool = True,
    database: str = DATABASE,
) -> str:
    verify_isolated_admin_executor(resource, run=run, environ=environ)
    completed = run_admin_command(
        isolated_admin_psql_command(str(resource.get("container") or ""), tuples_only=tuples_only, database=database),
        run=run,
        timeout=INSPECT_TIMEOUT_SECONDS,
        input_bytes=sql_text.encode("utf-8"),
        environ=environ,
    )
    if completed.returncode != 0:
        raise RestoreError("Isolated restore SQL failed.", EXIT_RESTORE_FAILED)
    return decode_output(completed.stdout)


def run_rehearsal_inspection(container: str, run=subprocess.run, environ=None, application_name: str = "") -> dict:
    verifier = get_verifier()
    refuse_working_or_forbidden_target(container)
    command = rehearsal_psql_command(
        container,
        tuples_only=True,
        application_name=application_name or RESTORE_APP_NAME,
    )
    try:
        return verifier.run_read_only_inspection(
            run=run,
            environ=environ,
            install_application_name=application_name,
            command=command,
        )
    except verifier.VerificationError as error:
        raise RestoreError("Isolated baseline inspection failed: " + str(error), EXIT_VERIFY_FAILED) from error


ROLE_NAME_RE = r'(?:"([^"]+)"|([A-Za-z_][A-Za-z0-9_]*))'


def role_name_from_match(match: re.Match[str]) -> str:
    return match.group(1) or match.group(2)


def _role_sql_scan_line_starts(role_sql: str) -> list[tuple[int, str, bool]]:
    """Return (index, line, directive_eligible) for each physical line.

    directive_eligible is true only when the line begins outside SQL strings,
    quoted identifiers, dollar quotes, and comments.
    """
    results = []
    index = 0
    length = len(role_sql)
    in_single = False
    in_double = False
    in_line_comment = False
    in_block_comment = False
    dollar_tag = None
    line_start = 0
    line_eligible = True
    while index <= length:
        at_end = index == length
        char = "" if at_end else role_sql[index]
        newline = at_end or char == "\n"
        if newline:
            line = role_sql[line_start:index]
            results.append((line_start, line, line_eligible))
            line_start = index + 1
            in_line_comment = False
            line_eligible = (
                not in_single
                and not in_double
                and dollar_tag is None
                and not in_block_comment
            )
            index += 1
            continue
        if in_line_comment:
            index += 1
            continue
        if in_block_comment:
            if char == "*" and index + 1 < length and role_sql[index + 1] == "/":
                in_block_comment = False
                index += 2
                continue
            index += 1
            continue
        if dollar_tag is not None:
            if role_sql.startswith(dollar_tag, index):
                index += len(dollar_tag)
                dollar_tag = None
                continue
            index += 1
            continue
        if in_single:
            if char == "'" and index + 1 < length and role_sql[index + 1] == "'":
                index += 2
                continue
            if char == "'":
                in_single = False
            index += 1
            continue
        if in_double:
            if char == '"' and index + 1 < length and role_sql[index + 1] == '"':
                index += 2
                continue
            if char == '"':
                in_double = False
            index += 1
            continue
        if char == "-" and index + 1 < length and role_sql[index + 1] == "-":
            in_line_comment = True
            index += 2
            continue
        if char == "/" and index + 1 < length and role_sql[index + 1] == "*":
            in_block_comment = True
            index += 2
            continue
        if char == "'":
            in_single = True
            index += 1
            continue
        if char == '"':
            in_double = True
            index += 1
            continue
        if char == "$":
            match = re.match(r"\$[A-Za-z0-9_]*\$", role_sql[index:])
            if match:
                dollar_tag = match.group(0)
                index += len(dollar_tag)
                continue
        index += 1
    return results


def extract_role_sql_without_directives(role_sql: str) -> str:
    lines = role_sql.splitlines()
    scanned = _role_sql_scan_line_starts(role_sql)
    restrict_key = None
    unrestricted = False
    saw_sql = False
    kept = []
    for offset, raw_line in enumerate(lines):
        eligible = scanned[offset][2] if offset < len(scanned) else True
        stripped = raw_line.strip()
        if not stripped:
            kept.append(raw_line)
            continue
        if stripped.startswith("--") and eligible:
            kept.append(raw_line)
            continue
        if eligible and stripped.startswith("\\"):
            restrict = RESTRICT_LINE_RE.fullmatch(stripped)
            unrestrict = UNRESTRICT_LINE_RE.fullmatch(stripped)
            if restrict:
                if restrict_key is not None:
                    raise RestoreError("Restore refused: role artifact contains a duplicate or nested restrict directive.")
                if saw_sql or unrestricted:
                    raise RestoreError("Restore refused: role artifact contains a misplaced restrict directive.")
                restrict_key = restrict.group(1)
                if not RESTRICT_KEY_RE.fullmatch(restrict_key):
                    raise RestoreError("Restore refused: role artifact restrict key format is invalid.")
                continue
            if unrestrict:
                if restrict_key is None:
                    raise RestoreError("Restore refused: role artifact contains an unmatched unrestrict directive.")
                if unrestricted:
                    raise RestoreError("Restore refused: role artifact contains a duplicate unrestrict directive.")
                if unrestrict.group(1) != restrict_key:
                    raise RestoreError("Restore refused: role artifact restrict and unrestrict keys do not match.")
                unrestricted = True
                continue
            raise RestoreError("Restore refused: role artifact contains an unsupported client directive.")
        if unrestricted:
            raise RestoreError("Restore refused: role artifact contains SQL after the closing unrestrict directive.")
        if stripped and not stripped.startswith("--"):
            saw_sql = True
        kept.append(raw_line)
    if restrict_key is not None and not unrestricted:
        raise RestoreError("Restore refused: role artifact restrict directive is not closed.")
    return "\n".join(kept) + ("\n" if role_sql.endswith("\n") else "")


def parse_role_statements(role_sql: str) -> list[str]:
    cleaned = extract_role_sql_without_directives(role_sql)
    statements = []
    current = []
    for line in cleaned.splitlines():
        stripped = line.strip()
        if not stripped or stripped.startswith("--"):
            continue
        if stripped.startswith("\\"):
            raise RestoreError(
                "Restore refused: role artifact contains a client directive that requires an exact compatible restore client."
            )
        current.append(line)
        if stripped.endswith(";"):
            statements.append("\n".join(current).strip())
            current = []
    if current:
        raise RestoreError("Restore refused: role artifact contains an incomplete statement.")
    return statements


def plan_role_restoration(statements: list[str], existing_roles: set[str]) -> list[str]:
    planned = []
    skipped_creates = set()
    altered_roles = set()
    for statement in statements:
        upper = statement.upper()
        create = re.match(rf"CREATE ROLE\s+{ROLE_NAME_RE}", statement, re.I)
        if create:
            role = role_name_from_match(create)
            if role in existing_roles:
                skipped_creates.add(role)
                planned.append(f"-- reconcile existing bootstrap role {role}")
                continue
            planned.append(statement)
            continue
        alter = re.match(rf"ALTER ROLE\s+{ROLE_NAME_RE}", statement, re.I)
        if alter:
            altered_roles.add(role_name_from_match(alter))
            planned.append(statement)
            continue
        if (
            upper.startswith("GRANT ")
            or upper.startswith("REVOKE ")
            or upper.startswith("COMMENT ON ROLE")
            or upper.startswith("SET ")
        ):
            planned.append(statement)
            continue
        raise RestoreError("Restore refused: role artifact contains an unsupported statement.")
    missing_alter = sorted(role for role in skipped_creates if role not in altered_roles)
    if missing_alter:
        raise RestoreError(
            "Restore refused: existing bootstrap role conflict cannot be reconciled without ALTER ROLE: "
            + ", ".join(missing_alter)
        )
    return planned


def existing_roles_sql() -> str:
    return """
BEGIN TRANSACTION ISOLATION LEVEL READ COMMITTED READ ONLY;
SELECT coalesce(json_agg(rolname ORDER BY rolname), '[]'::json) FROM pg_catalog.pg_roles;
ROLLBACK;
"""


def extension_sql() -> str:
    return """
BEGIN TRANSACTION ISOLATION LEVEL READ COMMITTED READ ONLY;
SELECT coalesce(json_agg(json_build_object(
  'name', e.extname,
  'version', e.extversion,
  'schema', n.nspname,
  'owner', pg_catalog.pg_get_userbyid(e.extowner)
) ORDER BY e.extname), '[]'::json)
FROM pg_catalog.pg_extension e
JOIN pg_catalog.pg_namespace n ON n.oid = e.extnamespace;
ROLLBACK;
"""


def available_extensions_sql() -> str:
    return """
BEGIN TRANSACTION ISOLATION LEVEL READ COMMITTED READ ONLY;
SELECT coalesce(json_agg(name ORDER BY name), '[]'::json) FROM pg_catalog.pg_available_extensions;
ROLLBACK;
"""


def sql_literal(value: str) -> str:
    return "'" + str(value).replace("'", "''") + "'"


def quote_ident(name: str) -> str:
    if not name or any(char in name for char in "\n\r\0"):
        raise RestoreError("Restore refused: unsafe SQL identifier.")
    if not re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", name) and not re.fullmatch(r"[A-Za-z0-9_]+", name):
        raise RestoreError("Restore refused: unsafe SQL identifier.")
    return '"' + name.replace('"', '""') + '"'


def quote_guc(name: str) -> str:
    if not GUC_NAME_RE.fullmatch(name or ""):
        raise RestoreError("Restore refused: database setting name is malformed.")
    if "." in name:
        return '"' + name.replace('"', '""') + '"'
    return name


def split_setting(entry: str) -> tuple[str, str]:
    text = str(entry)
    if "=" not in text:
        raise RestoreError("Restore refused: database setting entry is malformed.")
    name, value = text.split("=", 1)
    if not name:
        raise RestoreError("Restore refused: database setting name is malformed.")
    return name, value


def locale_provider_sql(value: object) -> str:
    mapped = LOCALE_PROVIDER_MAP.get(str(value or "").strip())
    if not mapped:
        raise RestoreError("Restore refused: database locale provider is unsupported.")
    return mapped


def isolated_create_database_sql(metadata: dict) -> str:
    owner = str(metadata.get("owner") or "")
    encoding = str(metadata.get("encoding") or "")
    collate = str(metadata.get("collate") or "")
    ctype = str(metadata.get("ctype") or "")
    if not owner or not encoding or not collate or not ctype:
        raise RestoreError("Restore refused: database identity metadata is incomplete.")
    tablespace = str(metadata.get("tablespace") or "pg_default")
    if tablespace not in {"pg_default", ""}:
        raise RestoreError("Restore refused: non-default database tablespace cannot be restored automatically.")
    provider = locale_provider_sql(metadata.get("locale_provider"))
    locale_value = metadata.get("locale")
    if locale_value in (None, ""):
        locale_value = metadata.get("icu_locale")
    parts = [
        "CREATE DATABASE postgres",
        "WITH OWNER = " + quote_ident(owner),
        "ENCODING = " + sql_literal(encoding),
        "LC_COLLATE = " + sql_literal(collate),
        "LC_CTYPE = " + sql_literal(ctype),
        "LOCALE_PROVIDER = " + provider,
        "TEMPLATE = template0",
    ]
    if provider == "icu":
        if not locale_value:
            raise RestoreError("Restore refused: ICU locale metadata is missing.")
        parts.append("ICU_LOCALE = " + sql_literal(str(locale_value)))
        if metadata.get("icu_rules"):
            parts.append("ICU_RULES = " + sql_literal(str(metadata.get("icu_rules"))))
    elif provider == "builtin":
        if not locale_value:
            raise RestoreError("Restore refused: builtin locale metadata is missing.")
        parts.append("BUILTIN_LOCALE = " + sql_literal(str(locale_value)))
    elif metadata.get("icu_rules"):
        raise RestoreError("Restore refused: ICU rules cannot be restored for a non-ICU database.")
    connlimit = metadata.get("connection_limit")
    if isinstance(connlimit, int):
        parts.append("CONNECTION LIMIT = " + str(connlimit))
    return " ".join(parts) + ";\n"


def database_settings_restore_sql(metadata: dict) -> str:
    statements = ["REVOKE ALL ON DATABASE postgres FROM PUBLIC;"]
    privileges = metadata.get("database_privileges") or []
    if not isinstance(privileges, list) or not privileges:
        raise RestoreError("Restore refused: database privileges metadata is missing.")
    seen_grantees = set()
    for entry in privileges:
        if not isinstance(entry, dict):
            raise RestoreError("Restore refused: database privilege entry is malformed.")
        grantee = str(entry.get("grantee") or "")
        privilege = str(entry.get("privilege") or "").upper()
        if privilege not in {"CREATE", "CONNECT", "TEMPORARY", "TEMP"}:
            raise RestoreError("Restore refused: database privilege type is unsupported.")
        if privilege == "TEMP":
            privilege = "TEMPORARY"
        if grantee != "PUBLIC":
            quote_ident(grantee)
            target = quote_ident(grantee)
        else:
            target = "PUBLIC"
        grant = f"GRANT {privilege} ON DATABASE postgres TO {target}"
        if entry.get("grantable") is True:
            grant += " WITH GRANT OPTION"
        statements.append(grant + ";")
        seen_grantees.add(grantee)
    for item in metadata.get("database_settings") or []:
        name, value = split_setting(item)
        statements.append(f"ALTER DATABASE postgres SET {quote_guc(name)} TO {sql_literal(value)};")
    for entry in metadata.get("role_database_settings") or []:
        if not isinstance(entry, dict):
            raise RestoreError("Restore refused: role-in-database setting entry is malformed.")
        role = str(entry.get("role") or "")
        quote_ident(role)
        for item in entry.get("settings") or []:
            name, value = split_setting(item)
            statements.append(
                f"ALTER ROLE {quote_ident(role)} IN DATABASE postgres SET {quote_guc(name)} TO {sql_literal(value)};"
            )
    return "\n".join(statements) + "\n"


def expected_role_attributes(statements: list[str]) -> dict[str, dict[str, bool]]:
    expected: dict[str, dict[str, bool]] = {}
    mapping = {
        "SUPERUSER": ("rolsuper", True),
        "NOSUPERUSER": ("rolsuper", False),
        "INHERIT": ("rolinherit", True),
        "NOINHERIT": ("rolinherit", False),
        "CREATEROLE": ("rolcreaterole", True),
        "NOCREATEROLE": ("rolcreaterole", False),
        "CREATEDB": ("rolcreatedb", True),
        "NOCREATEDB": ("rolcreatedb", False),
        "LOGIN": ("rolcanlogin", True),
        "NOLOGIN": ("rolcanlogin", False),
        "REPLICATION": ("rolreplication", True),
        "NOREPLICATION": ("rolreplication", False),
        "BYPASSRLS": ("rolbypassrls", True),
        "NOBYPASSRLS": ("rolbypassrls", False),
    }
    for statement in statements:
        alter = re.match(rf"ALTER ROLE\s+{ROLE_NAME_RE}\s+WITH\s+(.*)$", statement, re.I | re.S)
        if not alter:
            continue
        role = role_name_from_match(alter)
        tokens = re.findall(r"[A-Za-z]+", alter.group(3).split("PASSWORD", 1)[0].upper())
        attrs = expected.setdefault(role, {})
        for token in tokens:
            if token in mapping:
                key, value = mapping[token]
                attrs[key] = value
    return expected


def normalize_role_setting(value: str) -> str:
    text = str(value or "").strip().rstrip(";")
    text = text.replace("E'", "'")
    parts = []
    current = []
    quote = ""
    escape = False
    for char in text:
        if escape:
            current.append(char)
            escape = False
            continue
        if char == "\\":
            escape = True
            continue
        if quote:
            if char == quote:
                quote = ""
            else:
                current.append(char)
            continue
        if char in {"'", '"'}:
            quote = char
            continue
        if char == ",":
            parts.append("".join(current).strip())
            current = []
            continue
        current.append(char)
    if current or text.endswith(","):
        parts.append("".join(current).strip())
    return ",".join(part.replace(" ", "").replace("\\", "") for part in parts if part)


def expected_role_settings(statements: list[str]) -> dict[str, set[str]]:
    expected: dict[str, set[str]] = {}
    for statement in statements:
        match = re.match(
            rf"ALTER ROLE\s+{ROLE_NAME_RE}\s+SET\s+([A-Za-z_][A-Za-z0-9_.]*)\s+TO\s+(.*)$",
            statement,
            re.I | re.S,
        )
        if not match:
            continue
        role = role_name_from_match(match)
        name = match.group(3)
        expected.setdefault(role, set()).add(f"{name}={normalize_role_setting(match.group(4))}")
    return expected


def expected_role_memberships(statements: list[str]) -> set[tuple[str, str]]:
    memberships: set[tuple[str, str]] = set()
    for statement in statements:
        if statement.upper().startswith("GRANT SET ON PARAMETER"):
            continue
        match = re.match(rf"GRANT\s+{ROLE_NAME_RE}\s+TO\s+{ROLE_NAME_RE}\b", statement, re.I)
        if not match:
            continue
        granted = match.group(1) or match.group(2)
        member = match.group(3) or match.group(4)
        memberships.add((member, granted))
    return memberships


def role_state_sql() -> str:
    return """
BEGIN TRANSACTION ISOLATION LEVEL READ COMMITTED READ ONLY;
SELECT json_build_object(
  'roles', (
    SELECT coalesce(json_agg(json_build_object(
      'rolname', rolname,
      'rolsuper', rolsuper,
      'rolinherit', rolinherit,
      'rolcreaterole', rolcreaterole,
      'rolcreatedb', rolcreatedb,
      'rolcanlogin', rolcanlogin,
      'rolreplication', rolreplication,
      'rolbypassrls', rolbypassrls,
      'rolconfig', coalesce(to_json(rolconfig), '[]'::json)
    ) ORDER BY rolname), '[]'::json)
    FROM pg_catalog.pg_roles
  ),
  'memberships', (
    SELECT coalesce(json_agg(json_build_object(
      'member', member.rolname,
      'granted', granted.rolname
    ) ORDER BY member.rolname, granted.rolname), '[]'::json)
    FROM pg_catalog.pg_auth_members m
    JOIN pg_catalog.pg_roles member ON member.oid = m.member
    JOIN pg_catalog.pg_roles granted ON granted.oid = m.roleid
  ),
  'log_min_messages_set', pg_catalog.has_parameter_privilege('supabase_realtime_admin', 'log_min_messages', 'SET')
);
ROLLBACK;
"""


def verify_restored_role_semantics(container: str, statements: list[str], run=subprocess.run, environ=None) -> None:
    raw = run_rehearsal_sql(container, role_state_sql(), run=run, environ=environ)
    try:
        payload = json.loads(raw.strip() or "{}")
    except json.JSONDecodeError as error:
        raise RestoreError("Restore verification failed: restored role state is malformed.", EXIT_VERIFY_FAILED) from error
    roles = {row.get("rolname"): row for row in payload.get("roles") or []}
    postgres = roles.get(DB_USER) or {}
    if postgres.get("rolsuper") is True:
        raise RestoreError("Restore verification failed: isolated postgres became a superuser.", EXIT_VERIFY_FAILED)
    for role, attrs in expected_role_attributes(statements).items():
        live = roles.get(role)
        if not live:
            raise RestoreError("Restore verification failed: required role is missing after restoration.", EXIT_VERIFY_FAILED)
        for key, value in attrs.items():
            if live.get(key) is not value:
                raise RestoreError("Restore verification failed: restored role attributes do not match the captured artifact.", EXIT_VERIFY_FAILED)
    for role, settings in expected_role_settings(statements).items():
        live = roles.get(role) or {}
        live_settings = set()
        for item in live.get("rolconfig") or []:
            text = str(item)
            if "=" not in text:
                continue
            name, value = text.split("=", 1)
            live_settings.add(f"{name}={normalize_role_setting(value)}")
        if not settings.issubset(live_settings):
            raise RestoreError("Restore verification failed: restored role settings do not match the captured artifact.", EXIT_VERIFY_FAILED)
    live_memberships = {
        (row.get("member"), row.get("granted"))
        for row in payload.get("memberships") or []
    }
    missing_memberships = sorted(expected_role_memberships(statements) - live_memberships)
    if missing_memberships:
        raise RestoreError("Restore verification failed: restored role memberships do not match the captured artifact.", EXIT_VERIFY_FAILED)
    if any(statement.upper().startswith("GRANT SET ON PARAMETER LOG_MIN_MESSAGES TO SUPABASE_REALTIME_ADMIN") for statement in statements):
        if payload.get("log_min_messages_set") is not True:
            raise RestoreError("Restore verification failed: restored role parameter privileges do not match the captured artifact.", EXIT_VERIFY_FAILED)


def restore_roles(resource: dict, role_path: Path, run=subprocess.run, environ=None) -> dict:
    container = str(resource.get("container") or "")
    role_sql = role_path.read_text(encoding="utf-8")
    statements = parse_role_statements(role_sql)
    raw = run_rehearsal_sql(container, existing_roles_sql(), run=run, environ=environ)
    existing = set(json.loads(raw.strip() or "[]"))
    planned = plan_role_restoration(statements, existing)
    applied = []
    skipped = []
    verify_isolated_admin_executor(resource, run=run, environ=environ)
    for statement in planned:
        if statement.startswith("-- reconcile existing bootstrap role "):
            skipped.append(statement.split()[-1])
            continue
        try:
            run_isolated_admin_sql(resource, statement + "\n", run=run, environ=environ, tuples_only=False)
        except RestoreError as error:
            raise RestoreError("Restore refused: role restoration conflict or failure.", EXIT_RESTORE_FAILED) from error
        applied.append("applied")
    after = set(json.loads(run_rehearsal_sql(container, existing_roles_sql(), run=run, environ=environ).strip() or "[]"))
    required = set()
    for statement in statements:
        create = re.match(rf"CREATE ROLE\s+{ROLE_NAME_RE}", statement, re.I)
        if create:
            required.add(role_name_from_match(create))
    missing = sorted(role for role in required if role not in after)
    if missing:
        raise RestoreError("Restore verification failed: required role is missing after restoration.", EXIT_VERIFY_FAILED)
    verify_restored_role_semantics(container, statements, run=run, environ=environ)
    return {
        "existing_roles": sorted(existing),
        "skipped_create_for_existing": skipped,
        "applied_count": len(applied),
        "required_roles": sorted(required),
        "admin_user": ADMIN_DB_USER,
    }


def wait_for_isolated_postgres(container: str, run=subprocess.run, environ=None, sleeper=time.sleep) -> None:
    refuse_working_or_forbidden_target(container)
    attempts = max(1, READY_TIMEOUT_SECONDS // READY_POLL_SECONDS)
    for _ in range(attempts):
        completed = run_command(
            ["docker", "exec", container, "pg_isready", "-U", DB_USER, "-d", DATABASE, "-h", SOCKET_DIR],
            run=run,
            timeout=DOCKER_TIMEOUT_SECONDS,
            environ=environ,
        )
        if completed.returncode == 0:
            return
        sleeper(READY_POLL_SECONDS)
    raise RestoreError("Restore environment failed: isolated PostgreSQL did not become ready.", EXIT_RESTORE_FAILED)


def recreate_isolated_database(resource: dict, metadata: dict, run=subprocess.run, environ=None) -> str:
    # Isolated-only transformation: recreate an empty postgres database so bootstrap
    # objects cannot cause silent restore omissions. The working database is never targeted.
    container = str(resource.get("container") or "")
    refuse_working_or_forbidden_target(container)
    create_sql = isolated_create_database_sql(metadata)
    try:
        run_isolated_admin_sql(
            resource,
            (
                "SELECT pg_terminate_backend(pid) FROM pg_stat_activity "
                "WHERE datname = 'postgres' AND pid <> pg_backend_pid();\n"
                "DROP DATABASE IF EXISTS postgres;\n"
                + create_sql
            ),
            run=run,
            environ=environ,
            tuples_only=False,
            database="template1",
        )
    except RestoreError as error:
        raise RestoreError("Isolated database recreation failed.", EXIT_RESTORE_FAILED) from error
    return "isolated postgres database was recreated with captured identity metadata before archive restore"


def restore_database_metadata(resource: dict, metadata: dict, run=subprocess.run, environ=None) -> None:
    container = str(resource.get("container") or "")
    refuse_working_or_forbidden_target(container)
    sql_text = database_settings_restore_sql(metadata)
    run_isolated_admin_sql(resource, sql_text, run=run, environ=environ, tuples_only=False)


def verify_isolated_image_extensions(container: str, inventory: list[dict], run=subprocess.run, environ=None) -> None:
    raw = run_rehearsal_sql(container, available_extensions_sql(), run=run, environ=environ)
    try:
        available = set(json.loads(raw.strip() or "[]"))
    except json.JSONDecodeError as error:
        raise RestoreError("Restore refused: isolated image extension inventory is malformed.") from error
    missing = [entry["name"] for entry in inventory if entry.get("name") not in available]
    if missing:
        raise RestoreError(
            "Restore refused: isolated image does not support required extensions: " + ", ".join(missing)
        )


def restore_database_archive(resource: dict, dump_path: Path, run=subprocess.run, environ=None) -> None:
    container = str(resource.get("container") or "")
    refuse_working_or_forbidden_target(container)
    verify_isolated_admin_executor(resource, run=run, environ=environ)
    command = [
        "docker", "exec", "-i",
        "-e", f"PGHOST={SOCKET_DIR}",
        "-e", "PGPORT=5432",
        "-e", f"PGDATABASE={DATABASE}",
        "-e", f"PGUSER={ADMIN_DB_USER}",
        container,
        "pg_restore", "-U", ADMIN_DB_USER, "-d", DATABASE, "-h", SOCKET_DIR,
        "--exit-on-error",
    ]
    forbidden = {"--no-owner", "--no-acl"}
    if forbidden.intersection(command):
        raise RestoreError("Restore refused: restore command omitted owners or ACLs.")
    try:
        with dump_path.open("rb") as handle:
            completed = run(
                command,
                stdin=handle,
                capture_output=True,
                timeout=RESTORE_TIMEOUT_SECONDS,
                check=False,
                env=sanitized_admin_environment(environ),
            )
    except subprocess.TimeoutExpired as error:
        raise RestoreError("Database restore timed out.", EXIT_AMBIGUOUS) from error
    except OSError as error:
        raise RestoreError("Database restore could not start.", EXIT_RESTORE_FAILED) from error
    if completed.returncode != 0:
        raise RestoreError("Database restore failed.", EXIT_RESTORE_FAILED)


def restore_storage_bytes(pending: dict, destination: Path) -> dict:
    ensure_private_directory(destination)
    if pending["storage_backup_mode"] == "verified_absence_of_stored_files":
        leftover = [path for path in destination.rglob("*") if path.is_file()]
        if leftover:
            raise RestoreError("Restore verification failed: isolated storage destination is not empty.", EXIT_VERIFY_FAILED)
        return {"mode": "verified_absence_of_stored_files", "file_count": 0}
    archive_path = Path(pending["storage_backup_path"])
    manifest = pending["storage_integrity_manifest"]
    validate_storage_archive(archive_path, manifest)
    with tarfile.open(archive_path, "r") as archive:
        for member in archive.getmembers():
            safe_archive_name(member.name)
            if member.issym() or member.islnk() or member.ischr() or member.isblk() or member.isfifo() or member.isdev():
                raise RestoreError("Restore refused: storage archive contains a link or unsafe member type.")
            target = (destination / member.name).resolve()
            if not path_is_within(target, destination):
                raise RestoreError("Restore refused: storage extraction escaped the isolated destination.")
            if member.isdir():
                ensure_private_directory(target)
                continue
            if not member.isfile():
                continue
            target.parent.mkdir(parents=True, exist_ok=True)
            extracted = archive.extractfile(member)
            payload = extracted.read() if extracted else b""
            target.write_bytes(payload)
            publish_private_file(target)
    for row in manifest:
        restored = destination / row["path"]
        if not restored.is_file() or restored.stat().st_size != int(row["size_bytes"]) or sha256_file(restored) != row["sha256"]:
            raise RestoreError("Restore verification failed: restored storage bytes do not match.", EXIT_VERIFY_FAILED)
    return {"mode": "file_bytes_backed_up", "file_count": len(manifest)}


def evidence_from_pending(pending: dict) -> dict:
    return {
        "schema_version": FINAL_SCHEMA_VERSION,
        "baseline_table_manifest": pending["baseline_table_manifest"],
        "baseline_relation_fingerprints": pending["baseline_relation_fingerprints"],
        "baseline_application_fingerprint": pending["baseline_application_fingerprint"],
        "baseline_auth_fingerprint": pending["baseline_auth_fingerprint"],
        "baseline_storage_fingerprint": pending["baseline_storage_fingerprint"],
        "baseline_sequence_state": pending["baseline_sequence_state"],
        "baseline_catalog_snapshot": pending["baseline_catalog_snapshot"],
        "baseline_catalog_fingerprint": pending["baseline_catalog_fingerprint"],
        "baseline_data_fingerprint": pending["baseline_data_fingerprint"],
        "baseline_database_metadata_fingerprint": pending["baseline_database_metadata_fingerprint"],
        "baseline_extension_inventory": pending["baseline_extension_inventory"],
        "baseline_extension_fingerprint": pending["baseline_extension_fingerprint"],
        "evidence_id": pending["evidence_id"],
    }


def verify_restored_baseline(container: str, pending: dict, run=subprocess.run, environ=None) -> dict:
    verifier = get_verifier()
    semantic = get_semantic_compare()
    catalog = run_rehearsal_inspection(container, run=run, environ=environ)
    _, _, bodies = verifier.load_verified_installer()
    evidence = evidence_from_pending(pending)
    findings: list[dict] = []
    if not verifier.evaluate_identity(catalog, findings):
        raise RestoreError("Restore verification failed: restored inspection identity is unexpected.", EXIT_VERIFY_FAILED)
    if not verifier.evaluate_session_settlement(catalog, findings, {"application_name": ""}):
        raise RestoreError("Restore verification failed: restored inspection session is unsettled.", EXIT_VERIFY_FAILED)
    if not verifier.evaluate_required_tables(catalog, findings):
        raise RestoreError("Restore verification failed: restored required tables are incomplete.", EXIT_VERIFY_FAILED)
    baseline_checks = (
        verifier.evaluate_eligibility_trigger(catalog, findings),
        verifier.evaluate_progress_helpers(catalog, findings),
        verifier.evaluate_project_relationships(catalog, findings),
        verifier.evaluate_auth_fk(catalog, findings),
        verifier.evaluate_baseline_functions(catalog, bodies, findings),
        verifier.evaluate_baseline_privileges(catalog, findings),
        verifier.evaluate_profile_fk_absent(catalog, findings),
    )
    preservation = verifier.evaluate_preservation(catalog, evidence, findings)
    current_snapshot = verifier.catalog_snapshot_from_inspection(catalog)
    baseline_snapshot = pending.get("baseline_catalog_snapshot") or {}
    raw_catalog_fingerprint = verifier.catalog_fingerprint_from_snapshot(current_snapshot)
    if pending.get("baseline_catalog_fingerprint") != verifier.catalog_fingerprint_from_snapshot(baseline_snapshot):
        raise RestoreError("Restore verification failed: pending catalog fingerprint does not match the captured snapshot.", EXIT_VERIFY_FAILED)
    current_metadata = catalog.get("database_metadata")
    baseline_metadata = pending.get("_database_metadata") or pending.get("baseline_database_metadata")
    if not isinstance(current_metadata, dict) or not isinstance(baseline_metadata, dict):
        raise RestoreError("Restore verification failed: restored database metadata is missing.", EXIT_VERIFY_FAILED)
    raw_metadata_fingerprint = verifier.database_metadata_fingerprint(current_metadata)
    try:
        semantic.compare_restore_semantics(
            current_snapshot,
            baseline_snapshot,
            current_metadata,
            baseline_metadata,
        )
    except semantic.SemanticCompareError as error:
        raise RestoreError(
            "Restore verification failed: restored catalog or metadata semantics do not match the captured baseline.",
            EXIT_VERIFY_FAILED,
        ) from error
    data_ok = all((
        preservation.get("application"),
        preservation.get("auth"),
        preservation.get("storage"),
        preservation.get("manifest"),
        preservation.get("sequences"),
        preservation.get("extensions", True),
    ))
    if not all(baseline_checks) or not data_ok:
        raise RestoreError("Restore verification failed: restored database is not the captured baseline.", EXIT_VERIFY_FAILED)
    raw = run_rehearsal_sql(container, extension_sql(), run=run, environ=environ)
    try:
        extensions = json.loads(raw.strip() or "[]")
        verifier.validate_extension_inventory(extensions)
    except (json.JSONDecodeError, verifier.VerificationError) as error:
        raise RestoreError("Restore verification failed: restored extension inventory is malformed.", EXIT_VERIFY_FAILED) from error
    if extensions != pending["baseline_extension_inventory"]:
        raise RestoreError("Restore verification failed: restored extension inventory does not match the captured baseline.", EXIT_VERIFY_FAILED)
    return {
        "classification": "RESTORE SEMANTICS VERIFIED",
        "required_extensions": extensions,
        "raw_catalog_fingerprint": raw_catalog_fingerprint,
        "raw_catalog_fingerprint_match": raw_catalog_fingerprint == pending["baseline_catalog_fingerprint"],
        "raw_database_metadata_fingerprint": raw_metadata_fingerprint,
        "raw_database_metadata_fingerprint_match": raw_metadata_fingerprint == pending["baseline_database_metadata_fingerprint"],
        "catalog_semantics_match": True,
        "database_metadata_semantics_match": True,
        "database_metadata_fingerprint": pending["baseline_database_metadata_fingerprint"],
        "storage_file_integrity": "verified_separately",
        "baseline_catalog_fingerprint": pending["baseline_catalog_fingerprint"],
    }


def build_final_evidence(
    pending: dict,
    resource: dict,
    completed_at: str,
    semantic_artifact: dict,
    verification: dict,
    semantic_verified_at: str,
) -> dict:
    if resource.get("container") == WORKING_CONTAINER:
        raise RestoreError("Restore refused: final evidence cannot name the working container as the restore target.")
    payload = {
        "schema_version": FINAL_SCHEMA_VERSION,
        "header": FINAL_HEADER,
        "evidence_id": pending["evidence_id"],
        "created_at": pending["created_at"],
        "maintenance_window_id": pending["maintenance_window_id"],
        "maintenance_window_identity": pending["maintenance_window_id"],
        "source_container": pending["source_container"],
        "source_database": pending["source_database"],
        "source_user": pending["source_user"],
        "source_identity": pending.get("source_identity") or {
            "container": pending["source_container"],
            "database": pending["source_database"],
            "user": pending["source_user"],
        },
        "installer_sha256": pending["installer_sha256"],
        "database_backup_path": pending["database_backup_path"],
        "database_backup_sha256": pending["database_backup_sha256"],
        "database_backup_size_bytes": pending["database_backup_size_bytes"],
        "role_ownership_artifact_path": pending["role_ownership_artifact_path"],
        "role_ownership_sha256": pending["role_ownership_sha256"],
        "storage_backup_mode": pending["storage_backup_mode"],
        "storage_integrity_verified": True,
        "restore_verification_status": "PASS",
        "restore_verification_isolated": True,
        "restore_completed_at": completed_at,
        "restore_verification": {
            "status": "PASS",
            "isolated": True,
            "completed_at": completed_at,
            "restored_container": resource["container"],
            "restored_container_id": resource.get("container_id"),
            "restored_database": DATABASE,
            "restored_image_id": resource.get("image_id"),
            "rehearsal_id": resource.get("rehearsal_id"),
            "database_backup_sha256": pending["database_backup_sha256"],
            "baseline_catalog_fingerprint": pending["baseline_catalog_fingerprint"],
            "baseline_data_fingerprint": pending["baseline_data_fingerprint"],
            "role_ownership_sha256": pending["role_ownership_sha256"],
            "database_metadata_sha256": pending["database_metadata_sha256"],
            "baseline_database_metadata_fingerprint": pending["baseline_database_metadata_fingerprint"],
            "baseline_extension_fingerprint": pending["baseline_extension_fingerprint"],
            "pending_manifest_sha256": pending.get("_pending_sha256"),
            "restored_raw_catalog_fingerprint": verification["raw_catalog_fingerprint"],
            "restored_raw_database_metadata_fingerprint": verification["raw_database_metadata_fingerprint"],
            "raw_catalog_fingerprint_match": verification["raw_catalog_fingerprint_match"],
            "raw_database_metadata_fingerprint_match": verification["raw_database_metadata_fingerprint_match"],
            "semantic_verification_status": "PASS",
            "semantic_verification_at": semantic_verified_at,
            "semantic_classification": verification.get("classification"),
        },
        "restore_semantic_evidence_path": semantic_artifact["path"],
        "restore_semantic_evidence_sha256": semantic_artifact["sha256"],
        "restore_semantic_evidence_size_bytes": semantic_artifact["size_bytes"],
        "database_metadata_artifact_path": pending["database_metadata_artifact_path"],
        "database_metadata_sha256": pending["database_metadata_sha256"],
        "database_metadata_size_bytes": pending["database_metadata_size_bytes"],
        "baseline_database_metadata_fingerprint": pending["baseline_database_metadata_fingerprint"],
        "baseline_extension_inventory": pending["baseline_extension_inventory"],
        "baseline_extension_fingerprint": pending["baseline_extension_fingerprint"],
        "baseline_table_manifest": pending["baseline_table_manifest"],
        "baseline_relation_fingerprints": pending["baseline_relation_fingerprints"],
        "baseline_application_fingerprint": pending["baseline_application_fingerprint"],
        "baseline_auth_fingerprint": pending["baseline_auth_fingerprint"],
        "baseline_storage_fingerprint": pending["baseline_storage_fingerprint"],
        "baseline_sequence_state": pending["baseline_sequence_state"],
        "baseline_catalog_snapshot": pending["baseline_catalog_snapshot"],
        "baseline_catalog_fingerprint": pending["baseline_catalog_fingerprint"],
        "baseline_data_fingerprint": pending["baseline_data_fingerprint"],
        "installation_authorized": False,
    }
    if pending["storage_backup_mode"] == "file_bytes_backed_up":
        payload["storage_backup_path"] = pending["storage_backup_path"]
        payload["storage_backup_sha256"] = pending["storage_backup_sha256"]
        payload["storage_backup_size_bytes"] = pending["storage_backup_size_bytes"]
    else:
        payload["storage_absence_evidence"] = pending["storage_absence_evidence"]
    return payload


def write_private_json(path: Path, payload: dict) -> dict:
    if path.exists() or path.is_symlink():
        raise RestoreError("Restore refused: evidence overwrite is not allowed.")
    partial = path.with_name(path.name + ".partial")
    if partial.exists() or partial.is_symlink():
        raise RestoreError("Restore refused: evidence overwrite is not allowed.")
    partial.write_text(json.dumps(payload, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    publish_private_file(partial)
    os.replace(partial, path)
    publish_private_file(path)
    return {
        "path": str(path),
        "sha256": sha256_file(path),
        "size_bytes": path.stat().st_size,
    }


def write_final_evidence(path: Path, payload: dict, pending_path: Path) -> None:
    if path.resolve() == pending_path.resolve():
        raise RestoreError("Restore refused: final evidence must not overwrite the pending manifest.")
    if path.exists() or path.is_symlink():
        raise RestoreError("Restore refused: final evidence overwrite is not allowed.")
    verifier = get_verifier()
    partial = path.with_name(path.name + ".partial")
    partial.write_text(json.dumps(payload, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    publish_private_file(partial)
    os.replace(partial, path)
    publish_private_file(path)
    verifier.validate_backup_evidence(str(path), APPROVED_INSTALLER_SHA256, maintenance_window_id=payload["maintenance_window_id"])


def provision_environment(workspace: Path, run=subprocess.run, environ=None) -> dict:
    image = identify_source_image(run=run, environ=environ)
    rehearsal_id = new_rehearsal_id()
    names = rehearsal_names(rehearsal_id)
    refuse_working_or_forbidden_target(names["container"])
    if resource_exists("container", names["container"], run=run, environ=environ):
        raise RestoreError("Restore refused: rehearsal container already exists.")
    if resource_exists("volume", names["volume"], run=run, environ=environ):
        raise RestoreError("Restore refused: rehearsal volume already exists.")
    for command in provision_commands(rehearsal_id, image["image_id"]):
        completed = run_command(command, run=run, timeout=DOCKER_TIMEOUT_SECONDS, environ=environ)
        if completed.returncode != 0:
            raise RestoreError("Restore environment provisioning failed.", EXIT_RESTORE_FAILED)
    wait_for_isolated_postgres(names["container"], run=run, environ=environ)
    identity = inspect_rehearsal_container(
        names["container"],
        image["image_id"],
        names["volume"],
        run=run,
        environ=environ,
        expected_rehearsal_id=rehearsal_id,
    )
    network_info = docker_json(["docker", "network", "inspect", names["network"]], run=run, environ=environ)
    if not network_info:
        raise RestoreError("Restore refused: rehearsal network identity could not be verified.")
    network_labels = network_info[0].get("Labels") or {}
    if network_labels.get(OWNERSHIP_LABEL) != OWNERSHIP_VALUE:
        raise RestoreError("Restore refused: rehearsal network ownership label is missing.")
    if network_info[0].get("Internal") is not True:
        raise RestoreError("Restore refused: rehearsal network is not internal.")
    manifest = {
        "header": RESOURCE_HEADER,
        "rehearsal_id": rehearsal_id,
        "container": identity["container"],
        "container_id": identity["container_id"],
        "image_id": identity["image_id"],
        "image_name": image["image_name"],
        "volume": names["volume"],
        "volume_id": identity.get("volume_id") or names["volume"],
        "network": names["network"],
        "network_id": str(network_info[0].get("Id") or ""),
        "database": DATABASE,
        "database_user": DB_USER,
        "socket": SOCKET_DIR,
        "ownership_label": f"{OWNERSHIP_LABEL}={OWNERSHIP_VALUE}",
        "rehearsal_id_label": f"{REHEARSAL_ID_LABEL}={rehearsal_id}",
        "published_ports": [],
        "created_at": utc_now(),
        "working_container_forbidden": WORKING_CONTAINER,
    }
    manifest_path = workspace / f"{rehearsal_id}-resources.json"
    write_resource_manifest(manifest_path, manifest)
    manifest["_manifest_path"] = str(manifest_path)
    return manifest


def cleanup_resources(manifest: dict, run=subprocess.run, environ=None) -> None:
    container = manifest["container"]
    volume = manifest["volume"]
    refuse_working_or_forbidden_target(container)
    inspected = docker_json(["docker", "inspect", container], run=run, environ=environ)
    if not inspected:
        raise RestoreError("Cleanup refused: rehearsal container identity could not be established.")
    info = inspected[0]
    labels = ((info.get("Config") or {}).get("Labels") or {})
    if str(info.get("Id") or "") != manifest.get("container_id"):
        raise RestoreError("Cleanup refused: rehearsal container identity differs.")
    if labels.get(OWNERSHIP_LABEL) != OWNERSHIP_VALUE or labels.get(REHEARSAL_ID_LABEL) != manifest.get("rehearsal_id"):
        raise RestoreError("Cleanup refused: rehearsal resource ownership cannot be established.")
    if WORKING_CONTAINER in container:
        raise RestoreError("Cleanup refused: working stack resource would be affected.")
    removed = run_command(["docker", "rm", "-f", manifest["container_id"]], run=run, timeout=DOCKER_TIMEOUT_SECONDS, environ=environ)
    if removed.returncode != 0:
        raise RestoreError("Cleanup failed: rehearsal container could not be removed.", EXIT_RESTORE_FAILED)
    volume_info = docker_json(["docker", "volume", "inspect", volume], run=run, environ=environ)
    if volume_info:
        labels = volume_info[0].get("Labels") or {}
        volume_name = str(volume_info[0].get("Name") or "")
        if labels.get(OWNERSHIP_LABEL) != OWNERSHIP_VALUE or labels.get(REHEARSAL_ID_LABEL) != manifest.get("rehearsal_id"):
            raise RestoreError("Cleanup refused: rehearsal volume ownership cannot be established.")
        if manifest.get("volume_id") and volume_name not in {manifest.get("volume_id"), volume}:
            raise RestoreError("Cleanup refused: rehearsal volume identity differs.")
        if any(marker in volume_name for marker in WORKING_VOLUME_MARKERS):
            raise RestoreError("Cleanup refused: working stack resource would be affected.")
        removed_volume = run_command(["docker", "volume", "rm", volume], run=run, timeout=DOCKER_TIMEOUT_SECONDS, environ=environ)
        if removed_volume.returncode != 0:
            raise RestoreError("Cleanup failed: rehearsal volume could not be removed.", EXIT_RESTORE_FAILED)
    network = manifest.get("network")
    if network:
        network_info = docker_json(["docker", "network", "inspect", network], run=run, environ=environ)
        if network_info:
            labels = network_info[0].get("Labels") or {}
            if labels.get(OWNERSHIP_LABEL) != OWNERSHIP_VALUE or labels.get(REHEARSAL_ID_LABEL) != manifest.get("rehearsal_id"):
                raise RestoreError("Cleanup refused: rehearsal network ownership cannot be established.")
            if manifest.get("network_id") and str(network_info[0].get("Id") or "") != manifest.get("network_id"):
                raise RestoreError("Cleanup refused: rehearsal network identity differs.")
            removed_network = run_command(["docker", "network", "rm", network], run=run, timeout=DOCKER_TIMEOUT_SECONDS, environ=environ)
            if removed_network.returncode != 0:
                raise RestoreError("Cleanup failed: rehearsal network could not be removed.", EXIT_RESTORE_FAILED)


def validate_only(parsed, run=subprocess.run, environ=None) -> int:
    reject_connection_overrides(os.environ if environ is None else environ)
    checksum = load_verified_installer_checksum()
    verify_local_docker_endpoint(run=run, environ=environ)
    pending_path = str(parsed.get("pending_manifest") or "")
    if pending_path:
        validate_pending_manifest(pending_path, str(parsed.get("maintenance_window_id") or ""))
        print("Pending manifest validation succeeded.")
    print("Working-local isolated restore validation-only")
    print(f"Installer checksum: {checksum}")
    print("No restore environment was created.")
    print("Validation-only success is not restore verification or installation authorization.")
    return EXIT_VALIDATION_OK


def verify_working_local_container_identity(run=subprocess.run, environ=None) -> None:
    inspected = docker_json(["docker", "inspect", WORKING_CONTAINER], run=run, environ=environ)
    if not inspected:
        raise RestoreError("Restore refused: working-local container identity could not be verified.")
    container_id = str(inspected[0].get("Id") or "")
    if container_id != "f9be47cb190f793203d581b864a569a9d207719628f27388786c431d039564fc":
        raise RestoreError("Restore refused: working-local container identity changed.")


def write_semantic_evidence_for_restore(
    pending: dict,
    resource: dict,
    verification: dict,
    workspace: Path,
    verified_at: str,
    original_restore_completed_at: str,
    run=subprocess.run,
) -> dict:
    semantic_evidence = get_semantic_evidence()
    verify_working_local_container_identity(run=run)
    original = semantic_evidence.capture_supplemental_catalog(WORKING_CONTAINER, run=run)
    restored = semantic_evidence.capture_supplemental_catalog(resource["container"], run=run)
    payload = semantic_evidence.build_semantic_evidence(
        pending=pending,
        resource=resource,
        original_supplemental=original,
        restored_supplemental=restored,
        restored_raw_catalog_fingerprint=verification["raw_catalog_fingerprint"],
        restored_raw_metadata_fingerprint=verification["raw_database_metadata_fingerprint"],
        verified_at=verified_at,
        original_restore_completed_at=original_restore_completed_at,
    )
    path = workspace / f"{pending['evidence_id']}-restore-semantic-evidence.json"
    artifact = write_private_json(path, payload)
    semantic_evidence.validate_semantic_evidence_file(artifact["path"], artifact["sha256"])
    return artifact


def validate_finalization_authorization(path_text: str, pending: dict, resource: dict, installer_checksum: str) -> dict[str, str]:
    values = validate_authorization(
        path_text,
        FINALIZE_AUTH_HEADER,
        FINALIZE_AUTH_PHRASE,
        pending["maintenance_window_id"],
        installer_checksum,
    )
    required = {
        "evidence_id": pending["evidence_id"],
        "rehearsal_id": resource["rehearsal_id"],
        "container": resource["container"],
        "container_id": resource["container_id"],
    }
    for key, expected in required.items():
        if values.get(key) != expected:
            raise RestoreError("Restore refused: finalization authorization is not bound to the exact restore identity.")
    return values


def finalize_mode(parsed, run=subprocess.run, environ=None) -> int:
    reject_connection_overrides(os.environ if environ is None else environ)
    checksum = load_verified_installer_checksum()
    verify_local_docker_endpoint(run=run, environ=environ)
    window = str(parsed.get("maintenance_window_id") or "")
    if not window:
        raise RestoreError("Restore refused: maintenance-window identifier is required.")
    pending = validate_pending_manifest(str(parsed.get("pending_manifest") or ""), window)
    resource = load_resource_manifest(str(parsed.get("resource_manifest") or ""))
    resource["_manifest_path"] = str(Path(str(parsed.get("resource_manifest") or "")).resolve())
    validate_finalization_authorization(
        str(parsed.get("authorization_file") or ""),
        pending,
        resource,
        checksum,
    )
    workspace = validate_workspace(str(parsed.get("workspace_dir") or ""))
    ensure_private_directory(workspace)
    inspect_rehearsal_container(
        resource["container"],
        resource["image_id"],
        resource["volume"],
        run=run,
        environ=environ,
        expected_rehearsal_id=resource["rehearsal_id"],
        expected_container_id=resource["container_id"],
    )
    network_info = docker_json(["docker", "network", "inspect", resource["network"]], run=run, environ=environ)
    if not network_info:
        raise RestoreError("Restore refused: rehearsal network identity could not be verified.")
    if resource.get("network_id") and str(network_info[0].get("Id") or "") != resource.get("network_id"):
        raise RestoreError("Restore refused: rehearsal network identity differs from the resource manifest.")
    if network_info[0].get("Internal") is not True:
        raise RestoreError("Restore refused: rehearsal network is not internal.")
    verify_working_local_container_identity(run=run)
    role_sql = Path(pending["role_ownership_artifact_path"]).read_text(encoding="utf-8")
    statements = parse_role_statements(role_sql)
    verify_restored_role_semantics(resource["container"], statements, run=run, environ=environ)
    verification = verify_restored_baseline(resource["container"], pending, run=run, environ=environ)
    if verification.get("classification") != "RESTORE SEMANTICS VERIFIED":
        raise RestoreError("Restore verification failed: restored database is not the captured baseline.", EXIT_VERIFY_FAILED)
    original_restore_completed_at = str(resource.get("created_at") or "")
    if not original_restore_completed_at:
        raise RestoreError("Restore refused: original restoration timestamp is missing.")
    verified_at = utc_now()
    semantic_artifact = write_semantic_evidence_for_restore(
        pending,
        resource,
        verification,
        workspace,
        verified_at,
        original_restore_completed_at,
        run=run,
    )
    evidence = build_final_evidence(
        pending,
        resource,
        original_restore_completed_at,
        semantic_artifact,
        verification,
        verified_at,
    )
    evidence_path = workspace / f"{pending['evidence_id']}-backup-evidence.json"
    write_final_evidence(evidence_path, evidence, Path(pending["_pending_path"]))
    print("Backup evidence finalization succeeded.")
    print("A new restoration was not executed.")
    print(f"Rehearsal identifier: {resource['rehearsal_id']}")
    print(f"Final evidence: {evidence_path}")
    print(f"Semantic evidence: {semantic_artifact['path']}")
    print("Final backup evidence is not installation authorization.")
    print("The working database was not modified.")
    return EXIT_RESTORE_VERIFIED


def restore_mode(parsed, run=subprocess.run, environ=None) -> int:
    reject_connection_overrides(os.environ if environ is None else environ)
    checksum = load_verified_installer_checksum()
    verify_local_docker_endpoint(run=run, environ=environ)
    window = str(parsed.get("maintenance_window_id") or "")
    if not window:
        raise RestoreError("Restore refused: maintenance-window identifier is required.")
    validate_authorization(
        str(parsed.get("authorization_file") or ""),
        RESTORE_AUTH_HEADER,
        RESTORE_AUTH_PHRASE,
        window,
        checksum,
    )
    pending = validate_pending_manifest(str(parsed.get("pending_manifest") or ""), window)
    workspace = validate_workspace(str(parsed.get("workspace_dir") or ""))
    ensure_private_directory(workspace)
    resource = provision_environment(workspace, run=run, environ=environ)
    inspect_rehearsal_container(
        resource["container"],
        resource["image_id"],
        resource["volume"],
        run=run,
        environ=environ,
        expected_rehearsal_id=resource["rehearsal_id"],
        expected_container_id=resource["container_id"],
    )
    metadata = pending.get("_database_metadata") or {}
    verify_isolated_image_extensions(
        resource["container"],
        pending["baseline_extension_inventory"],
        run=run,
        environ=environ,
    )
    restore_roles(resource, Path(pending["role_ownership_artifact_path"]), run=run, environ=environ)
    transformation = recreate_isolated_database(resource, metadata, run=run, environ=environ)
    restore_database_archive(resource, Path(pending["database_backup_path"]), run=run, environ=environ)
    restore_database_metadata(resource, metadata, run=run, environ=environ)
    storage_dir = workspace / resource["rehearsal_id"] / "storage"
    restore_storage_bytes(pending, storage_dir)
    verification = verify_restored_baseline(resource["container"], pending, run=run, environ=environ)
    completed_at = utc_now()
    semantic_artifact = write_semantic_evidence_for_restore(
        pending,
        resource,
        verification,
        workspace,
        completed_at,
        completed_at,
        run=run,
    )
    evidence = build_final_evidence(
        pending,
        resource,
        completed_at,
        semantic_artifact,
        verification,
        completed_at,
    )
    evidence_path = workspace / f"{pending['evidence_id']}-backup-evidence.json"
    write_final_evidence(evidence_path, evidence, Path(pending["_pending_path"]))
    print("Isolated restore verification succeeded.")
    print(f"Rehearsal identifier: {resource['rehearsal_id']}")
    print(f"Resource manifest: {resource['_manifest_path']}")
    print(f"Final evidence: {evidence_path}")
    print(f"Restore transformation: {transformation}")
    print("Final backup evidence is not installation authorization.")
    print("The working database was not modified.")
    return EXIT_RESTORE_VERIFIED


def cleanup_mode(parsed, run=subprocess.run, environ=None) -> int:
    reject_connection_overrides(os.environ if environ is None else environ)
    checksum = load_verified_installer_checksum()
    verify_local_docker_endpoint(run=run, environ=environ)
    validate_authorization(
        str(parsed.get("authorization_file") or ""),
        CLEANUP_AUTH_HEADER,
        CLEANUP_AUTH_PHRASE,
        str(parsed.get("maintenance_window_id") or ""),
        checksum,
    )
    manifest = load_resource_manifest(str(parsed.get("resource_manifest") or ""))
    cleanup_resources(manifest, run=run, environ=environ)
    print("Authorized rehearsal resource cleanup completed.")
    print("Original backup artifacts and evidence were not deleted.")
    return EXIT_VALIDATION_OK


def main(argv=None, run=subprocess.run, environ=None) -> int:
    try:
        parsed = parse_arguments(sys.argv[1:] if argv is None else argv)
        if parsed["mode"] == "restore":
            return restore_mode(parsed, run=run, environ=environ)
        if parsed["mode"] == "finalize":
            return finalize_mode(parsed, run=run, environ=environ)
        if parsed["mode"] == "cleanup":
            return cleanup_mode(parsed, run=run, environ=environ)
        return validate_only(parsed, run=run, environ=environ)
    except RestoreError as error:
        print("RESTORE NOT STARTED" if error.exit_code == EXIT_PREREQUISITE else "RESTORE FAILED")
        print(sanitize_text(str(error)))
        return error.exit_code


if __name__ == "__main__":
    sys.exit(main())
