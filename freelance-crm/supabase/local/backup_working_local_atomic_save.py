#!/usr/bin/env python3
"""Fail-closed working-local backup tooling for the atomic-save rollout.

Default execution is validation-only. It does not create database or storage
backup artifacts and it does not authorize installation.

Backup capture requires an explicit backup action, maintenance-window
identity, write-freeze evidence, a verified local target, the approved
installer checksum, and working-local baseline readiness.

This tool pins the local Docker database postgres as postgres. It never
reads environment files or hosted credentials, and it never accepts an
alternate or rehearsal target.

A captured backup is not restore-verified. This tool writes a pending
manifest only. It does not write WORKING-LOCAL-BACKUP-EVIDENCE and it does
not set restore_verification_status to PASS.

Backups contain sensitive Auth, application, role, and storage data. Store
them only in the private backup directory. Filesystem permissions are not
encryption.

Exit codes
----------
0  validation-only success
10 authorization or prerequisite failure
20 backup capture failure
30 backup integrity failure
40 baseline changed during capture
50 backup candidate captured, pending isolated restore verification
"""

from __future__ import annotations

import hashlib
import importlib.util
import io
import json
import os
import re
import secrets
import stat
import subprocess
import sys
import tarfile
from datetime import datetime, timezone
from pathlib import Path

CONTAINER = "supabase_db_freelance-crm-local"
DATABASE = "postgres"
DB_USER = "postgres"
FORBIDDEN_DATABASE = "freelance_crm_concurrency_test"
SOCKET_DIR = "/var/run/postgresql"
PROJECT_ID = "freelance-crm-local"
DOCKER_TIMEOUT_SECONDS = 15
INSPECT_TIMEOUT_SECONDS = 90
DUMP_TIMEOUT_SECONDS = 600
STORAGE_TIMEOUT_SECONDS = 300
SCRIPT_DIR = Path(__file__).resolve().parent
REPO_ROOT = SCRIPT_DIR.parent.parent
WORKSPACE_ROOT = REPO_ROOT.parent
INSTALLER_FILENAME = "working_local_atomic_save_install.sql"
INSTALLER_PATH = SCRIPT_DIR / INSTALLER_FILENAME
APPROVED_INSTALLER_SHA256 = "c43e3b4957e53f97cc7314c25c11bfe32c33e5736ee71627498071ff53fdd558"
READINESS_SCRIPT = SCRIPT_DIR / "inspect_working_local_rollout.py"
HISTORICAL_SCRIPT = SCRIPT_DIR / "verify_working_eligibility_baseline.py"
VERIFIER_PATH = SCRIPT_DIR / "verify_working_local_atomic_save_postinstall.py"
WRAPPER_PATH = SCRIPT_DIR / "install_working_local_atomic_save.py"
BACKUP_APP_NAME = "working_local_atomic_save_backup"
DOCUMENTED_BACKUP_DIR = Path.home() / "FreelanceCRM-working-local-backups"
PENDING_HEADER = "WORKING-LOCAL-BACKUP-PENDING"
PENDING_SCHEMA_VERSION = "working-local-backup-pending/v2"
FINAL_HEADER = "WORKING-LOCAL-BACKUP-EVIDENCE"
FINAL_SCHEMA_VERSION = "working-local-backup-evidence/v2"
AUTHORIZATION_HEADER = "WORKING-LOCAL-BACKUP-AUTHORIZATION"
AUTHORIZATION_PHRASE = "AUTHORIZE WORKING LOCAL ATOMIC SAVE BACKUP"
FREEZE_HEADER = "WORKING-LOCAL-WRITE-FREEZE"
FREEZE_PHRASE = "WRITE FREEZE ACTIVE FOR WORKING LOCAL INSTALL"
INCOMPLETE_PREFIX = ".incomplete-"
DIR_MODE = 0o700
FILE_MODE = 0o600
_VERIFIER_MODULE = None

CONNECTION_OVERRIDE_VARS = (
    "PGDATABASE",
    "PGHOST",
    "PGHOSTADDR",
    "PGPORT",
    "PGUSER",
    "PGSERVICE",
    "PGSERVICEFILE",
    "DATABASE_URL",
    "SUPABASE_DB_URL",
)
SENSITIVE_MARKERS = (
    "jwt",
    "secret",
    "password",
    "token",
    "credential",
    "apikey",
    "api_key",
    "refresh_token",
    "encrypted_password",
)
PERSONAL_MARKERS = (
    "email",
    "phone",
    "full_name",
    "encrypted_password",
)
REQUIRED_FREEZE_COVERAGES = (
    "frontend_api_writes",
    "auth_operations",
    "edge_functions",
    "background_jobs",
    "email_processing",
    "storage_uploads_and_deletions",
    "sequence_consuming_operations",
    "concurrent_schema_changes",
)

EXIT_VALIDATION_OK = 0
EXIT_PREREQUISITE = 10
EXIT_CAPTURE_FAILED = 20
EXIT_INTEGRITY_FAILED = 30
EXIT_BASELINE_CHANGED = 40
EXIT_PENDING_RESTORE = 50


class BackupError(Exception):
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


def canonical_sha256(payload: object) -> str:
    encoded = json.dumps(payload, sort_keys=True, separators=(",", ":")).encode("utf-8")
    return sha256_bytes(encoded)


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
        raise BackupError(f"{label} is malformed.") from error
    if parsed.tzinfo is None:
        raise BackupError(f"{label} must include a timezone.")
    return parsed


def load_verifier_module():
    spec = importlib.util.spec_from_file_location(
        "verify_working_local_atomic_save_postinstall",
        VERIFIER_PATH,
    )
    if spec is None or spec.loader is None:
        raise BackupError("The independent verifier module could not be loaded.")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def get_verifier():
    global _VERIFIER_MODULE
    if _VERIFIER_MODULE is None:
        if not VERIFIER_PATH.is_file():
            raise BackupError("The independent verifier is missing.")
        _VERIFIER_MODULE = load_verifier_module()
        if _VERIFIER_MODULE.EVIDENCE_SCHEMA_VERSION != FINAL_SCHEMA_VERSION:
            raise BackupError("Backup tooling and verifier evidence schema versions disagree.")
        if _VERIFIER_MODULE.PENDING_SCHEMA_VERSION != PENDING_SCHEMA_VERSION:
            raise BackupError("Backup tooling and verifier pending schema versions disagree.")
        if _VERIFIER_MODULE.REPORTED_INSTALLER_SHA256 != APPROVED_INSTALLER_SHA256:
            raise BackupError("Backup tooling and verifier installer checksums disagree.")
    return _VERIFIER_MODULE


def parse_arguments(argv: list[str]) -> dict[str, str | bool]:
    allowed_flags = {"--validate", "--backup"}
    allowed_options = {
        "--authorization-file",
        "--freeze-evidence",
        "--maintenance-window-id",
        "--backup-dir",
    }
    forbidden = {
        "--container", "--host", "--database", "--user", "--db", "--target",
        "--rehearsal", "--socket", "-h", "-d", "-U", "-p",
    }
    parsed: dict[str, str | bool] = {
        "mode": "validate",
        "authorization_file": "",
        "freeze_evidence": "",
        "maintenance_window_id": "",
        "backup_dir": "",
    }
    saw_validate = False
    saw_backup = False
    index = 0
    while index < len(argv):
        token = argv[index]
        option = token.split("=", 1)[0]
        if token in forbidden or option in forbidden:
            raise BackupError("Backup refused: container, host, database, and user overrides are not accepted.")
        if token in allowed_flags:
            if token == "--validate":
                saw_validate = True
            if token == "--backup":
                saw_backup = True
            index += 1
            continue
        if option in allowed_options:
            if "=" in token:
                value = token.split("=", 1)[1]
            else:
                index += 1
                if index >= len(argv):
                    raise BackupError(f"Backup refused: {option} requires a value.")
                value = argv[index]
            if not value or value.startswith("-"):
                raise BackupError(f"Backup refused: {option} requires a value.")
            parsed[option[2:].replace("-", "_")] = value
            index += 1
            continue
        raise BackupError("Backup refused: unrecognized argument. Target overrides are not accepted.")
    if saw_validate and saw_backup:
        raise BackupError("Backup refused: validation-only and backup modes cannot be combined.")
    if saw_backup:
        parsed["mode"] = "backup"
    return parsed


def reject_connection_overrides(environ: dict[str, str]) -> None:
    present = [name for name in CONNECTION_OVERRIDE_VARS if environ.get(name)]
    if present:
        raise BackupError(
            "Backup refused: connection override environment variables are set: " + ", ".join(present)
        )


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
    env["PGAPPNAME"] = BACKUP_APP_NAME
    return env


def inspector_environment(base: dict[str, str] | None = None) -> dict[str, str]:
    env = dict(os.environ if base is None else base)
    for name in CONNECTION_OVERRIDE_VARS:
        env.pop(name, None)
    return env


def run_command(
    command: list[str],
    *,
    run=subprocess.run,
    timeout: int,
    input_bytes: bytes | None = None,
    environ: dict[str, str] | None = None,
) -> subprocess.CompletedProcess:
    return run(
        command,
        input=input_bytes,
        capture_output=True,
        timeout=timeout,
        check=False,
        env=sanitized_environment(environ),
    )


def verify_local_docker_target(run=subprocess.run, environ: dict[str, str] | None = None) -> dict[str, str]:
    env = os.environ if environ is None else environ
    docker_host = env.get("DOCKER_HOST", "")
    if docker_host and not docker_endpoint_is_local(docker_host):
        raise BackupError("Backup refused: DOCKER_HOST is not a local Docker endpoint.")
    if DATABASE == FORBIDDEN_DATABASE:
        raise BackupError("Backup refused: disposable database target is forbidden.")
    try:
        context = run_command(
            ["docker", "context", "inspect", "--format", "{{.Endpoints.docker.Host}}"],
            run=run,
            timeout=DOCKER_TIMEOUT_SECONDS,
            environ=environ,
        )
    except subprocess.TimeoutExpired as error:
        raise BackupError("Docker context inspection timed out.") from error
    except OSError as error:
        raise BackupError("Docker context inspection could not start.") from error
    if context.returncode != 0:
        raise BackupError("Docker context inspection failed.")
    endpoint = decode_output(context.stdout).strip()
    if not docker_endpoint_is_local(endpoint):
        raise BackupError("Backup refused: the active Docker context is not local.")
    try:
        inspected = run_command(
            [
                "docker", "inspect", "--format",
                "{{.Name}}|{{.Id}}|{{.State.Running}}|{{.State.Status}}|{{.Config.Image}}",
                CONTAINER,
            ],
            run=run,
            timeout=DOCKER_TIMEOUT_SECONDS,
            environ=environ,
        )
    except subprocess.TimeoutExpired as error:
        raise BackupError("Docker container inspection timed out.") from error
    except OSError as error:
        raise BackupError("Docker container inspection could not start.") from error
    if inspected.returncode != 0:
        raise BackupError("The required local Docker container is not available.")
    parts = decode_output(inspected.stdout).strip().split("|")
    if len(parts) != 5:
        raise BackupError("Docker container identity could not be verified.")
    name, container_id, running, status, image = parts
    if name.lstrip("/") != CONTAINER or not container_id.strip():
        raise BackupError("Backup refused: Docker container identity did not match.")
    if running.strip().lower() != "true":
        raise BackupError("Backup refused: the expected PostgreSQL container is not running.")
    image_lower = image.lower()
    if "postgres" not in image_lower and "supabase" not in image_lower:
        raise BackupError("Backup refused: the container image is not the expected PostgreSQL image.")
    return {
        "container": CONTAINER,
        "container_id": container_id.strip(),
        "status": status.strip(),
        "image": image.strip(),
        "project_id": PROJECT_ID,
    }


def load_revision_module():
    path = SCRIPT_DIR / "installer_revision.py"
    spec = importlib.util.spec_from_file_location("installer_revision", path)
    if spec is None or spec.loader is None:
        raise BackupError("Backup refused: installer revision validator could not be loaded.")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def load_verified_installer_checksum() -> str:
    if not INSTALLER_PATH.is_file():
        raise BackupError("Backup refused: installer file is missing.")
    checksum = sha256_file(INSTALLER_PATH)
    if checksum == APPROVED_INSTALLER_SHA256:
        return checksum
    revision = load_revision_module()
    try:
        identity = revision.resolve_live_installer_identity(INSTALLER_PATH)
    except revision.InstallerRevisionError as error:
        raise BackupError("Backup refused: " + str(error)) from error
    if identity["historical_installer_sha256"] != APPROVED_INSTALLER_SHA256:
        raise BackupError("Backup refused: historical installer checksum does not match.")
    return APPROVED_INSTALLER_SHA256


def parse_key_value_file(path: Path, expected_header: str) -> dict[str, str]:
    if not path.is_file():
        raise BackupError(f"Backup refused: required evidence file is missing: {path.name}")
    try:
        text = path.read_text(encoding="utf-8")
    except OSError as error:
        raise BackupError("Backup refused: evidence file could not be read.") from error
    lines = [line.strip() for line in text.splitlines() if line.strip() and not line.strip().startswith("#")]
    if not lines or lines[0] != expected_header:
        raise BackupError("Backup refused: evidence header is missing or malformed.")
    values: dict[str, str] = {}
    for line in lines[1:]:
        if "=" not in line:
            raise BackupError("Backup refused: evidence file contains a malformed line.")
        key, value = line.split("=", 1)
        values[key.strip()] = value.strip()
    return values


def require_fields(values: dict[str, str], required: tuple[str, ...], label: str) -> None:
    missing = [name for name in required if not values.get(name)]
    if missing:
        raise BackupError(f"Backup refused: {label} is incomplete: " + ", ".join(missing))


def validate_backup_authorization(path_text: str, installer_checksum: str, maintenance_window_id: str) -> dict[str, str]:
    if not path_text:
        raise BackupError("Backup refused: explicit backup authorization is required.")
    values = parse_key_value_file(Path(path_text), AUTHORIZATION_HEADER)
    require_fields(
        values,
        (
            "container",
            "database",
            "db_user",
            "installer_sha256",
            "maintenance_window_id",
            "authorization_phrase",
        ),
        "backup authorization",
    )
    if values["container"] != CONTAINER or values["database"] != DATABASE or values["db_user"] != DB_USER:
        raise BackupError("Backup refused: authorization target is not the working-local database.")
    if values["database"] == FORBIDDEN_DATABASE:
        raise BackupError("Backup refused: disposable database target is forbidden.")
    if values["installer_sha256"] != installer_checksum:
        raise BackupError("Backup refused: authorization checksum does not match the verified installer.")
    if values["authorization_phrase"] != AUTHORIZATION_PHRASE:
        raise BackupError("Backup refused: backup authorization phrase is missing or incorrect.")
    if values["maintenance_window_id"] != maintenance_window_id:
        raise BackupError("Backup refused: authorization does not match the maintenance window.")
    return values


def validate_freeze_evidence(path_text: str, maintenance_window_id: str) -> dict[str, str]:
    if not path_text:
        raise BackupError("Backup refused: write-freeze evidence is required.")
    values = parse_key_value_file(Path(path_text), FREEZE_HEADER)
    require_fields(
        values,
        (
            "maintenance_window_id",
            "confirmed_at",
            "operator_confirmation",
            "pg_stat_activity_is_insufficient",
        )
        + REQUIRED_FREEZE_COVERAGES,
        "write-freeze evidence",
    )
    if values["maintenance_window_id"] != maintenance_window_id:
        raise BackupError("Backup refused: write-freeze evidence does not match the maintenance window.")
    if values["operator_confirmation"] != FREEZE_PHRASE:
        raise BackupError("Backup refused: operator write-freeze confirmation is missing.")
    if values["pg_stat_activity_is_insufficient"] != "true":
        raise BackupError("Backup refused: freeze evidence must acknowledge that pg_stat_activity is insufficient.")
    parse_timestamp(values["confirmed_at"], "write-freeze confirmation timestamp")
    for coverage in REQUIRED_FREEZE_COVERAGES:
        if values[coverage] != "frozen":
            raise BackupError(f"Backup refused: write freeze does not cover {coverage}.")
    return values


def path_is_within(path: Path, root: Path) -> bool:
    try:
        path.resolve().relative_to(root.resolve())
        return True
    except ValueError:
        return False


def reject_symlink_components(path: Path) -> None:
    if path.exists() and path.is_symlink():
        raise BackupError("Backup refused: backup path contains a symbolic link.")
    if path.parent.exists() and path.parent.is_symlink():
        resolved_parent = path.parent.resolve()
        if path_is_within(resolved_parent, REPO_ROOT) or path_is_within(resolved_parent, WORKSPACE_ROOT):
            raise BackupError("Backup refused: backup path contains a symbolic link.")


def validate_backup_destination(path_text: str) -> Path:
    if not path_text:
        raise BackupError("Backup refused: an explicit backup directory is required.")
    destination = Path(path_text).expanduser()
    if not destination.is_absolute():
        raise BackupError("Backup refused: backup directory must be an absolute path.")
    reject_symlink_components(destination)
    resolved = destination.resolve()
    if path_is_within(resolved, REPO_ROOT) or path_is_within(resolved, WORKSPACE_ROOT):
        raise BackupError("Backup refused: backup directory must be outside the tracked repository.")
    if resolved.exists() and not resolved.is_dir():
        raise BackupError("Backup refused: backup destination is not a directory.")
    return resolved


def ensure_private_directory(path: Path) -> None:
    path.mkdir(parents=True, exist_ok=True)
    os.chmod(path, DIR_MODE)
    mode = stat.S_IMODE(path.stat().st_mode)
    if mode != DIR_MODE:
        raise BackupError("Backup refused: backup directory permissions are not 0700.")


def publish_private_file(path: Path) -> None:
    os.chmod(path, FILE_MODE)
    mode = stat.S_IMODE(path.stat().st_mode)
    if mode != FILE_MODE:
        raise BackupError("Backup integrity failed: artifact permissions are not 0600.", EXIT_INTEGRITY_FAILED)


def reject_existing_artifact(path: Path) -> None:
    if path.exists() or path.is_symlink():
        raise BackupError("Backup refused: existing backup artifact overwrite is not allowed.")


def new_backup_id() -> str:
    stamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%SZ")
    return f"wlb_{stamp}_{secrets.token_hex(8)}"


def run_existing_inspector(script: Path, expected_success: str, run=subprocess.run, environ=None) -> None:
    if not script.is_file():
        raise BackupError(f"Backup refused: required inspector is missing: {script.name}")
    try:
        completed = run(
            [sys.executable, str(script)],
            capture_output=True,
            timeout=INSPECT_TIMEOUT_SECONDS,
            check=False,
            env=inspector_environment(environ),
            text=True,
        )
    except subprocess.TimeoutExpired as error:
        raise BackupError(f"{script.name} timed out.") from error
    except OSError as error:
        raise BackupError(f"{script.name} could not start.") from error
    stdout = decode_output(completed.stdout)
    if completed.returncode != 0 or expected_success not in stdout:
        raise BackupError(f"Backup refused: {script.name} did not pass.")


def psql_command() -> list[str]:
    return [
        "docker", "exec", "-i",
        "-e", f"PGHOST={SOCKET_DIR}",
        "-e", "PGPORT=5432",
        "-e", f"PGDATABASE={DATABASE}",
        "-e", f"PGUSER={DB_USER}",
        "-e", f"PGAPPNAME={BACKUP_APP_NAME}",
        CONTAINER, "psql", "-X", "-U", DB_USER, "-d", DATABASE, "-h", SOCKET_DIR,
        "-v", "ON_ERROR_STOP=1", "-A", "-t", "-q",
    ]


def run_read_only_json(sql_text: str, run=subprocess.run, environ=None) -> dict:
    if "READ ONLY" not in sql_text or not sql_text.strip().endswith("ROLLBACK;"):
        raise BackupError("Backup refused: inspection SQL is not a read-only transaction.")
    try:
        completed = run_command(
            psql_command(),
            run=run,
            timeout=INSPECT_TIMEOUT_SECONDS,
            input_bytes=sql_text.encode("utf-8"),
            environ=environ,
        )
    except subprocess.TimeoutExpired as error:
        raise BackupError("Read-only working-local inspection timed out.") from error
    except OSError as error:
        raise BackupError("Read-only working-local inspection could not start.") from error
    if completed.returncode != 0:
        raise BackupError("Read-only working-local inspection failed.")
    try:
        payload = json.loads(decode_output(completed.stdout).strip())
    except json.JSONDecodeError as error:
        raise BackupError("Read-only working-local inspection returned malformed output.") from error
    if not isinstance(payload, dict):
        raise BackupError("Read-only working-local inspection returned an unexpected payload.")
    return payload


def activity_sql() -> str:
    return """
BEGIN TRANSACTION ISOLATION LEVEL READ COMMITTED READ ONLY;
SELECT json_build_object(
  'database', current_database(),
  'unix_socket', pg_catalog.inet_server_addr() IS NULL AND pg_catalog.inet_client_addr() IS NULL,
  'active_transactions', (
    SELECT count(*)
    FROM pg_catalog.pg_stat_activity
    WHERE datname = current_database()
      AND pid <> pg_catalog.pg_backend_pid()
      AND state IS DISTINCT FROM 'idle'
      AND backend_type = 'client backend'
  )
);
ROLLBACK;
"""


def storage_metadata_sql() -> str:
    return """
BEGIN TRANSACTION ISOLATION LEVEL REPEATABLE READ READ ONLY;
SELECT json_build_object(
  'database', current_database(),
  'unix_socket', pg_catalog.inet_server_addr() IS NULL AND pg_catalog.inet_client_addr() IS NULL,
  'object_count', (SELECT count(*) FROM storage.objects),
  'bucket_count', (SELECT count(*) FROM storage.buckets)
);
ROLLBACK;
"""


def check_unexpected_activity(run=subprocess.run, environ=None) -> dict:
    data = run_read_only_json(activity_sql(), run=run, environ=environ)
    if data.get("database") != DATABASE or data.get("unix_socket") is not True:
        raise BackupError("Backup refused: session inspection identity did not match the working-local target.")
    if int(data.get("active_transactions") or 0) > 0:
        raise BackupError("Backup refused: unexpected active transactions are present. Sessions were not terminated.")
    return data


def sequence_state_from_catalog(catalog: dict) -> dict:
    state = {}
    for row in catalog.get("sequences") or []:
        name = f"{row.get('schema')}.{row.get('name')}"
        last_value = row.get("last_value")
        state[name] = {
            "last_value": int(last_value) if last_value is not None else None,
            "is_called": row.get("is_called"),
        }
    if not state:
        raise BackupError("Backup refused: sequence state could not be captured.")
    return state


def collect_baseline_snapshot(run=subprocess.run, environ=None) -> dict:
    verifier = get_verifier()
    catalog = verifier.run_read_only_inspection(run=run, environ=environ, install_application_name="")
    findings: list[dict] = []
    if not verifier.evaluate_identity(catalog, findings):
        raise BackupError("Backup refused: baseline inspection identity did not match the working-local target.")
    if not verifier.evaluate_required_tables(catalog, findings):
        raise BackupError("Backup refused: a required table is missing from the baseline snapshot.")
    _, _, bodies = verifier.load_verified_installer()
    if not verifier.evaluate_baseline_functions(catalog, bodies, findings):
        raise BackupError("Backup refused: working-local baseline functions are not ready.")
    fingerprints = verifier.current_relation_fingerprints(catalog)
    manifest = sorted(fingerprints)
    missing_required = [name for name in verifier.REQUIRED_RELATIONS if name not in fingerprints]
    if missing_required:
        raise BackupError("Backup refused: required relation fingerprint is missing.")
    snapshot = verifier.catalog_snapshot_from_inspection(catalog)
    verifier.validate_catalog_snapshot(snapshot)
    sequence_state = sequence_state_from_catalog(catalog)
    verifier.validate_sequence_state(sequence_state)
    metadata = catalog.get("database_metadata")
    if not isinstance(metadata, dict):
        raise BackupError("Backup refused: database metadata could not be captured.")
    try:
        metadata_fingerprint = verifier.database_metadata_fingerprint(metadata)
        extension_inventory = verifier.validate_extension_inventory(catalog.get("extensions"))
        extension_fp = verifier.extension_fingerprint(extension_inventory)
    except verifier.VerificationError as error:
        raise BackupError("Backup refused: " + str(error)) from error
    return {
        "catalog": catalog,
        "baseline_table_manifest": manifest,
        "baseline_relation_fingerprints": fingerprints,
        "baseline_application_fingerprint": verifier.canonical_sha256(
            verifier.group_fingerprints(fingerprints, "application")
        ),
        "baseline_auth_fingerprint": verifier.canonical_sha256(
            verifier.group_fingerprints(fingerprints, "auth")
        ),
        "baseline_storage_fingerprint": verifier.canonical_sha256(
            verifier.group_fingerprints(fingerprints, "storage")
        ),
        "baseline_data_fingerprint": verifier.data_fingerprint_from_relations(fingerprints),
        "baseline_catalog_snapshot": snapshot,
        "baseline_catalog_fingerprint": verifier.catalog_fingerprint_from_snapshot(snapshot),
        "baseline_sequence_state": sequence_state,
        "baseline_database_metadata": verifier.database_metadata_core(metadata),
        "baseline_database_metadata_fingerprint": metadata_fingerprint,
        "baseline_extension_inventory": extension_inventory,
        "baseline_extension_fingerprint": extension_fp,
        "source_container": CONTAINER,
        "source_database": DATABASE,
        "source_user": DB_USER,
        "installer_sha256": APPROVED_INSTALLER_SHA256,
    }


def compare_baseline_snapshots(before: dict, after: dict) -> None:
    checks = (
        ("baseline_catalog_fingerprint", "catalog"),
        ("baseline_data_fingerprint", "data"),
        ("baseline_table_manifest", "table manifest"),
        ("baseline_sequence_state", "sequence state"),
        ("baseline_application_fingerprint", "application fingerprint"),
        ("baseline_auth_fingerprint", "Auth fingerprint"),
        ("baseline_storage_fingerprint", "storage fingerprint"),
        ("baseline_database_metadata_fingerprint", "database metadata"),
        ("baseline_extension_fingerprint", "extension inventory"),
        ("baseline_extension_inventory", "extension inventory"),
    )
    for field, label in checks:
        if before.get(field) != after.get(field):
            raise BackupError(
                f"Backup candidate rejected: baseline {label} changed during backup creation.",
                EXIT_BASELINE_CHANGED,
            )


def dump_command() -> list[str]:
    command = [
        "docker", "exec",
        "-e", f"PGHOST={SOCKET_DIR}",
        "-e", "PGPORT=5432",
        "-e", f"PGDATABASE={DATABASE}",
        "-e", f"PGUSER={DB_USER}",
        CONTAINER,
        "pg_dump",
        "-U", DB_USER,
        "-d", DATABASE,
        "-h", SOCKET_DIR,
        "-Fc",
        "--blobs",
    ]
    forbidden = {"--no-owner", "--no-acl", "--schema-only", "--data-only"}
    if forbidden.intersection(command):
        raise BackupError("Backup refused: dump command omitted required ownership, privileges, schema, or data.")
    return command


def roles_command() -> list[str]:
    return [
        "docker", "exec",
        "-e", f"PGHOST={SOCKET_DIR}",
        "-e", "PGPORT=5432",
        "-e", f"PGUSER={DB_USER}",
        CONTAINER,
        "pg_dumpall",
        "-U", DB_USER,
        "-h", SOCKET_DIR,
        "--roles-only",
    ]


def stream_command_to_file(
    command: list[str],
    destination: Path,
    *,
    popen=subprocess.Popen,
    timeout: int,
    environ: dict[str, str] | None = None,
) -> dict:
    reject_existing_artifact(destination)
    partial = destination.with_name(destination.name + ".partial")
    reject_existing_artifact(partial)
    digest = hashlib.sha256()
    size = 0
    try:
        process = popen(
            command,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            env=sanitized_environment(environ),
        )
    except OSError as error:
        raise BackupError("Backup capture failed: dump process could not start.", EXIT_CAPTURE_FAILED) from error
    try:
        with partial.open("wb") as handle:
            while True:
                chunk = process.stdout.read(1024 * 1024) if process.stdout else b""
                if not chunk:
                    break
                handle.write(chunk)
                digest.update(chunk)
                size += len(chunk)
        try:
            returncode = process.wait(timeout=timeout)
        except subprocess.TimeoutExpired as error:
            process.kill()
            raise BackupError("Backup capture failed: dump process timed out.", EXIT_CAPTURE_FAILED) from error
    finally:
        if process.stdout:
            process.stdout.close()
        if process.stderr:
            process.stderr.close()
    if returncode != 0:
        if partial.exists():
            partial.unlink()
        raise BackupError("Backup capture failed: dump process did not succeed.", EXIT_CAPTURE_FAILED)
    if size <= 0:
        if partial.exists():
            partial.unlink()
        raise BackupError("Backup integrity failed: dump artifact is empty.", EXIT_INTEGRITY_FAILED)
    os.replace(partial, destination)
    publish_private_file(destination)
    return {"path": str(destination), "size_bytes": size, "sha256": digest.hexdigest()}


def inspect_dump_archive(path: Path, run=subprocess.run, environ=None) -> None:
    # Archive listing uses the dump file as stdin so the complete backup is not loaded into argv.
    try:
        with path.open("rb") as handle:
            completed = run(
                ["docker", "exec", "-i", CONTAINER, "pg_restore", "-l"],
                stdin=handle,
                capture_output=True,
                timeout=INSPECT_TIMEOUT_SECONDS,
                check=False,
                env=sanitized_environment(environ),
            )
    except subprocess.TimeoutExpired as error:
        raise BackupError("Backup integrity failed: archive inspection timed out.", EXIT_INTEGRITY_FAILED) from error
    except OSError as error:
        raise BackupError("Backup integrity failed: archive inspection could not start.", EXIT_INTEGRITY_FAILED) from error
    listing = decode_output(completed.stdout)
    if completed.returncode != 0 or not listing.strip():
        raise BackupError("Backup integrity failed: archive listing inspection failed.", EXIT_INTEGRITY_FAILED)


def verify_artifact(path: Path, expected_sha256: str, expected_size: int) -> None:
    if not path.is_file() or path.is_symlink():
        raise BackupError("Backup integrity failed: artifact is missing or is a symbolic link.", EXIT_INTEGRITY_FAILED)
    size = path.stat().st_size
    if size <= 0 or size != expected_size:
        raise BackupError("Backup integrity failed: artifact size does not match.", EXIT_INTEGRITY_FAILED)
    if sha256_file(path) != expected_sha256:
        raise BackupError("Backup integrity failed: artifact checksum does not match.", EXIT_INTEGRITY_FAILED)
    publish_private_file(path)


def discover_storage_container(run=subprocess.run, environ=None) -> dict:
    try:
        listed = run_command(
            ["docker", "ps", "--format", "{{.Names}}"],
            run=run,
            timeout=DOCKER_TIMEOUT_SECONDS,
            environ=environ,
        )
    except subprocess.TimeoutExpired as error:
        raise BackupError("Storage container listing timed out.") from error
    except OSError as error:
        raise BackupError("Storage container listing could not start.") from error
    if listed.returncode != 0:
        raise BackupError("Storage backend identification failed: container listing failed.")
    names = [line.strip() for line in decode_output(listed.stdout).splitlines() if line.strip()]
    matches = []
    for name in names:
        try:
            inspected = run_command(
                ["docker", "inspect", name],
                run=run,
                timeout=DOCKER_TIMEOUT_SECONDS,
                environ=environ,
            )
        except (subprocess.TimeoutExpired, OSError) as error:
            raise BackupError("Storage backend identification failed: container inspection failed.") from error
        if inspected.returncode != 0:
            continue
        try:
            payload = json.loads(decode_output(inspected.stdout))
        except json.JSONDecodeError:
            continue
        if not isinstance(payload, list) or not payload:
            continue
        info = payload[0]
        container_name = str(info.get("Name") or "").lstrip("/")
        labels = ((info.get("Config") or {}).get("Labels") or {})
        image = str(((info.get("Config") or {}).get("Image") or "")).lower()
        project_values = " ".join(str(value) for value in labels.values()) + " " + container_name
        if PROJECT_ID not in project_values and not container_name.endswith(PROJECT_ID):
            continue
        if "storage" not in image and "storage" not in container_name:
            continue
        if info.get("State", {}).get("Running") is not True:
            raise BackupError("Storage backend identification failed: storage container is not running.")
        matches.append(info)
    if len(matches) != 1:
        raise BackupError("Storage backend identification failed: storage container identity is not unique.")
    info = matches[0]
    env_list = ((info.get("Config") or {}).get("Env") or [])
    env_map = {}
    for item in env_list:
        if "=" in item:
            key, value = item.split("=", 1)
            env_map[key] = value
    backend = (env_map.get("STORAGE_BACKEND") or env_map.get("STORAGE_BACKEND_TYPE") or "").strip().lower()
    file_path = (env_map.get("FILE_STORAGE_BACKEND_PATH") or env_map.get("STORAGE_FILE_PATH") or "").strip()
    mounts = info.get("Mounts") or []
    return {
        "container": str(info.get("Name") or "").lstrip("/"),
        "container_id": str(info.get("Id") or ""),
        "image": str(((info.get("Config") or {}).get("Image") or "")),
        "backend": backend,
        "file_path": file_path,
        "mounts": mounts,
        "project_id": PROJECT_ID,
    }


def inspect_storage_bytes(storage: dict, run=subprocess.run, environ=None) -> dict:
    backend = storage.get("backend") or ""
    if backend not in {"file", "filesystem"}:
        raise BackupError("Storage backend identification failed: configured backend cannot be inspected safely.")
    file_path = storage.get("file_path") or ""
    if not file_path.startswith("/"):
        raise BackupError("Storage backend identification failed: storage file path is missing or unsafe.")
    if ".." in Path(file_path).parts:
        raise BackupError("Storage backend identification failed: storage file path is unsafe.")
    command = [
        "docker", "exec", storage["container"],
        "sh", "-c",
        'find "$1" -xdev -type l -print; find "$1" -xdev -type f -print',
        "storage-find",
        file_path,
    ]
    try:
        completed = run_command(
            command,
            run=run,
            timeout=STORAGE_TIMEOUT_SECONDS,
            environ=environ,
        )
    except subprocess.TimeoutExpired as error:
        raise BackupError("Storage inspection timed out.") from error
    except OSError as error:
        raise BackupError("Storage inspection could not start.") from error
    if completed.returncode != 0:
        raise BackupError("Storage backend identification failed: storage files could not be inspected.")
    entries = [line.strip() for line in decode_output(completed.stdout).splitlines() if line.strip()]
    files = []
    for entry in entries:
        if not entry.startswith(file_path.rstrip("/") + "/") and entry != file_path:
            raise BackupError("Storage inspection refused an unrelated host or container path.")
        files.append(entry)
    # A second inspection distinguishes links from regular files.
    link_command = [
        "docker", "exec", storage["container"],
        "sh", "-c",
        'find "$1" -xdev -type l -print',
        "storage-links",
        file_path,
    ]
    try:
        links = run_command(
            link_command,
            run=run,
            timeout=STORAGE_TIMEOUT_SECONDS,
            environ=environ,
        )
    except (subprocess.TimeoutExpired, OSError) as error:
        raise BackupError("Storage inspection could not verify symbolic links.") from error
    if links.returncode != 0:
        raise BackupError("Storage backend identification failed: storage links could not be inspected.")
    if decode_output(links.stdout).strip():
        raise BackupError("Storage inspection refused symbolic links in the storage backend.")
    regular = [
        "docker", "exec", storage["container"],
        "sh", "-c",
        'find "$1" -xdev -type f -print',
        "storage-files",
        file_path,
    ]
    try:
        regular_completed = run_command(
            regular,
            run=run,
            timeout=STORAGE_TIMEOUT_SECONDS,
            environ=environ,
        )
    except (subprocess.TimeoutExpired, OSError) as error:
        raise BackupError("Storage inspection could not list stored files.") from error
    if regular_completed.returncode != 0:
        raise BackupError("Storage backend identification failed: storage files could not be inspected.")
    files = []
    for entry in [line.strip() for line in decode_output(regular_completed.stdout).splitlines() if line.strip()]:
        if not entry.startswith(file_path.rstrip("/") + "/") and entry != file_path:
            raise BackupError("Storage inspection refused an unrelated host or container path.")
        files.append(entry)
    return {"file_count": len(files), "files": files, "root": file_path}


def safe_archive_name(name: str) -> str:
    path = Path(name)
    if path.is_absolute() or ".." in path.parts or name.startswith("/"):
        raise BackupError("Backup integrity failed: storage archive contains an unsafe path.", EXIT_INTEGRITY_FAILED)
    return name


def create_storage_archive(
    storage: dict,
    inspection: dict,
    destination: Path,
    *,
    run=subprocess.run,
    popen=subprocess.Popen,
    environ=None,
) -> dict:
    reject_existing_artifact(destination)
    if inspection["file_count"] == 0:
        raise BackupError("Backup capture failed: storage archive requested without stored bytes.", EXIT_CAPTURE_FAILED)
    partial = destination.with_name(destination.name + ".partial")
    reject_existing_artifact(partial)
    manifest = []
    try:
        with tarfile.open(partial, "w") as archive:
            for remote_path in sorted(inspection["files"]):
                relative = str(Path(remote_path).relative_to(inspection["root"]))
                safe_archive_name(relative)
                completed = run_command(
                    ["docker", "exec", storage["container"], "cat", remote_path],
                    run=run,
                    timeout=STORAGE_TIMEOUT_SECONDS,
                    environ=environ,
                )
                if completed.returncode != 0:
                    raise BackupError("Backup capture failed: a storage object could not be read.", EXIT_CAPTURE_FAILED)
                payload = completed.stdout if isinstance(completed.stdout, bytes) else decode_output(completed.stdout).encode("utf-8")
                info = tarfile.TarInfo(name=relative)
                info.size = len(payload)
                info.mtime = 0
                info.mode = FILE_MODE
                archive.addfile(info, fileobj=io.BytesIO(payload))
                manifest.append({
                    "path": relative,
                    "size_bytes": len(payload),
                    "sha256": sha256_bytes(payload),
                })
    except BackupError:
        if partial.exists():
            partial.unlink()
        raise
    except (OSError, tarfile.TarError) as error:
        if partial.exists():
            partial.unlink()
        raise BackupError("Backup capture failed: storage archive could not be created.", EXIT_CAPTURE_FAILED) from error
    os.replace(partial, destination)
    publish_private_file(destination)
    verify_storage_archive(destination, manifest)
    return {
        "path": str(destination),
        "size_bytes": destination.stat().st_size,
        "sha256": sha256_file(destination),
        "manifest": manifest,
    }


def verify_storage_archive(path: Path, manifest: list[dict]) -> None:
    expected = {row["path"]: row for row in manifest}
    seen = set()
    try:
        with tarfile.open(path, "r") as archive:
            for member in archive.getmembers():
                safe_archive_name(member.name)
                if member.issym() or member.islnk():
                    raise BackupError("Backup integrity failed: storage archive contains a link.", EXIT_INTEGRITY_FAILED)
                if not member.isfile():
                    continue
                extracted = archive.extractfile(member)
                if extracted is None:
                    raise BackupError("Backup integrity failed: storage archive member could not be read.", EXIT_INTEGRITY_FAILED)
                payload = extracted.read()
                row = expected.get(member.name)
                if row is None or row["size_bytes"] != len(payload) or row["sha256"] != sha256_bytes(payload):
                    raise BackupError("Backup integrity failed: storage archive integrity check failed.", EXIT_INTEGRITY_FAILED)
                seen.add(member.name)
    except (OSError, tarfile.TarError) as error:
        raise BackupError("Backup integrity failed: storage archive could not be inspected.", EXIT_INTEGRITY_FAILED) from error
    if seen != set(expected):
        raise BackupError("Backup integrity failed: storage archive manifest does not match.", EXIT_INTEGRITY_FAILED)


def write_database_metadata_artifact(
    destination: Path,
    *,
    baseline: dict,
    backup_id: str,
    maintenance_window_id: str,
) -> dict:
    reject_existing_artifact(destination)
    verifier = get_verifier()
    payload = dict(baseline["baseline_database_metadata"])
    payload.update({
        "source_container": CONTAINER,
        "source_database": DATABASE,
        "source_user": DB_USER,
        "maintenance_window_id": maintenance_window_id,
        "evidence_id": backup_id,
    })
    encoded = json.dumps(payload, indent=2, sort_keys=True) + "\n"
    partial = destination.with_name(destination.name + ".partial")
    reject_existing_artifact(partial)
    partial.write_text(encoded, encoding="utf-8")
    publish_private_file(partial)
    os.replace(partial, destination)
    publish_private_file(destination)
    loaded = verifier.load_database_metadata_artifact(
        str(destination),
        evidence_id=backup_id,
        maintenance_window_id=maintenance_window_id,
    )
    if verifier.database_metadata_fingerprint(loaded) != baseline["baseline_database_metadata_fingerprint"]:
        raise BackupError("Backup integrity failed: database metadata artifact does not match the baseline.", EXIT_INTEGRITY_FAILED)
    return {
        "path": str(destination),
        "sha256": sha256_file(destination),
        "size_bytes": destination.stat().st_size,
    }


def pending_manifest_payload(
    *,
    backup_id: str,
    maintenance_window_id: str,
    created_at: str,
    baseline: dict,
    database_artifact: dict,
    role_artifact: dict,
    metadata_artifact: dict,
    storage_mode: str,
    storage_artifact: dict | None,
    storage_absence: dict | None,
    storage_identity: dict,
) -> dict:
    payload = {
        "schema_version": PENDING_SCHEMA_VERSION,
        "header": PENDING_HEADER,
        "status": "backup_captured_pending_restore_verification",
        "backup_captured": True,
        "backup_integrity_checked": True,
        "backup_restore_verified": False,
        "final_installation_evidence": False,
        "evidence_id": backup_id,
        "created_at": created_at,
        "maintenance_window_id": maintenance_window_id,
        "source_container": CONTAINER,
        "source_database": DATABASE,
        "source_user": DB_USER,
        "source_identity": {
            "container": CONTAINER,
            "database": DATABASE,
            "user": DB_USER,
            "project_id": PROJECT_ID,
        },
        "maintenance_window_identity": maintenance_window_id,
        "installer_sha256": APPROVED_INSTALLER_SHA256,
        "database_backup_path": database_artifact["path"],
        "database_backup_sha256": database_artifact["sha256"],
        "database_backup_size_bytes": database_artifact["size_bytes"],
        "role_ownership_artifact_path": role_artifact["path"],
        "role_ownership_sha256": role_artifact["sha256"],
        "role_ownership_size_bytes": role_artifact["size_bytes"],
        "database_metadata_artifact_path": metadata_artifact["path"],
        "database_metadata_sha256": metadata_artifact["sha256"],
        "database_metadata_size_bytes": metadata_artifact["size_bytes"],
        "baseline_database_metadata_fingerprint": baseline["baseline_database_metadata_fingerprint"],
        "baseline_extension_inventory": baseline["baseline_extension_inventory"],
        "baseline_extension_fingerprint": baseline["baseline_extension_fingerprint"],
        "storage_backup_mode": storage_mode,
        "storage_integrity_verified": True,
        "storage_container": storage_identity.get("container"),
        "storage_backend": storage_identity.get("backend") or "file",
        "restore_verification_status": "PENDING",
        "restore_verification_isolated": False,
        "baseline_table_manifest": baseline["baseline_table_manifest"],
        "baseline_relation_fingerprints": baseline["baseline_relation_fingerprints"],
        "baseline_application_fingerprint": baseline["baseline_application_fingerprint"],
        "baseline_auth_fingerprint": baseline["baseline_auth_fingerprint"],
        "baseline_storage_fingerprint": baseline["baseline_storage_fingerprint"],
        "baseline_sequence_state": baseline["baseline_sequence_state"],
        "baseline_catalog_snapshot": baseline["baseline_catalog_snapshot"],
        "baseline_catalog_fingerprint": baseline["baseline_catalog_fingerprint"],
        "baseline_data_fingerprint": baseline["baseline_data_fingerprint"],
        "known_preserved_mismatch": "project-client / converted-lead mismatch is preserved and is not repaired by backup.",
        "installation_authorized": False,
    }
    if storage_mode == "file_bytes_backed_up" and storage_artifact:
        payload["storage_backup_path"] = storage_artifact["path"]
        payload["storage_backup_sha256"] = storage_artifact["sha256"]
        payload["storage_backup_size_bytes"] = storage_artifact["size_bytes"]
        payload["storage_integrity_manifest"] = storage_artifact["manifest"]
    if storage_mode == "verified_absence_of_stored_files" and storage_absence:
        payload["storage_absence_evidence"] = storage_absence
    if payload["restore_verification_status"] == "PASS" or payload["header"] == FINAL_HEADER:
        raise BackupError("Backup refused: pending manifest must not claim restore verification.")
    return payload


def write_pending_manifest(path: Path, payload: dict) -> None:
    reject_existing_artifact(path)
    partial = path.with_name(path.name + ".partial")
    reject_existing_artifact(partial)
    encoded = json.dumps(payload, indent=2, sort_keys=True) + "\n"
    partial.write_text(encoded, encoding="utf-8")
    publish_private_file(partial)
    os.replace(partial, path)
    publish_private_file(path)


def write_log(path: Path, record: dict) -> None:
    safe = {
        "timestamp": record.get("timestamp") or utc_now(),
        "mode": record.get("mode"),
        "backup_id": record.get("backup_id"),
        "maintenance_window_id": record.get("maintenance_window_id"),
        "installer_sha256": record.get("installer_sha256"),
        "outcome": record.get("outcome"),
        "restore_verified": False,
        "installation_authorized": False,
    }
    ensure_private_directory(path.parent)
    with path.open("a", encoding="utf-8") as handle:
        handle.write(json.dumps(safe, sort_keys=True) + "\n")
    os.chmod(path, FILE_MODE)


def validate_only(run=subprocess.run, environ=None) -> int:
    reject_connection_overrides(os.environ if environ is None else environ)
    checksum = load_verified_installer_checksum()
    identity = verify_local_docker_target(run=run, environ=environ)
    print("Working-local backup validation-only")
    print(f"Target container: {identity['container']}")
    print(f"Installer checksum: {checksum}")
    print(f"Documented backup directory: {DOCUMENTED_BACKUP_DIR}")
    print("Backup artifacts were not created.")
    print("Validation-only success is not backup capture, restore verification, or installation authorization.")
    return EXIT_VALIDATION_OK


def backup_mode(
    parsed: dict[str, str | bool],
    run=subprocess.run,
    popen=subprocess.Popen,
    environ=None,
) -> int:
    reject_connection_overrides(os.environ if environ is None else environ)
    maintenance_window_id = str(parsed.get("maintenance_window_id") or "")
    if not maintenance_window_id:
        raise BackupError("Backup refused: maintenance-window identifier is required.")
    checksum = load_verified_installer_checksum()
    identity = verify_local_docker_target(run=run, environ=environ)
    validate_backup_authorization(
        str(parsed.get("authorization_file") or ""),
        checksum,
        maintenance_window_id,
    )
    validate_freeze_evidence(str(parsed.get("freeze_evidence") or ""), maintenance_window_id)
    destination_root = validate_backup_destination(str(parsed.get("backup_dir") or ""))
    ensure_private_directory(destination_root)
    run_existing_inspector(READINESS_SCRIPT, "READY FOR INSTALLER PREPARATION", run=run, environ=environ)
    run_existing_inspector(HISTORICAL_SCRIPT, "HISTORICAL BASELINE MATCH", run=run, environ=environ)
    check_unexpected_activity(run=run, environ=environ)
    before = collect_baseline_snapshot(run=run, environ=environ)
    storage_identity = discover_storage_container(run=run, environ=environ)
    metadata = run_read_only_json(storage_metadata_sql(), run=run, environ=environ)
    physical = inspect_storage_bytes(storage_identity, run=run, environ=environ)
    object_count = int(metadata.get("object_count") or 0)
    if object_count == 0 and physical["file_count"] > 0:
        raise BackupError(
            "Backup refused: storage metadata is empty but physical stored bytes exist.",
            EXIT_CAPTURE_FAILED,
        )

    backup_id = new_backup_id()
    incomplete_dir = destination_root / f"{INCOMPLETE_PREFIX}{backup_id}"
    final_dir = destination_root / backup_id
    if final_dir.exists() or incomplete_dir.exists():
        raise BackupError("Backup refused: backup identifier already exists.")
    ensure_private_directory(incomplete_dir)
    created_at = utc_now()
    log_path = destination_root / "backup_working_local_atomic_save.log"

    try:
        database_artifact = stream_command_to_file(
            dump_command(),
            incomplete_dir / "database.dump",
            popen=popen,
            timeout=DUMP_TIMEOUT_SECONDS,
            environ=environ,
        )
        inspect_dump_archive(Path(database_artifact["path"]), run=run, environ=environ)
        verify_artifact(
            Path(database_artifact["path"]),
            database_artifact["sha256"],
            database_artifact["size_bytes"],
        )
        role_artifact = stream_command_to_file(
            roles_command(),
            incomplete_dir / "roles.sql",
            popen=popen,
            timeout=DUMP_TIMEOUT_SECONDS,
            environ=environ,
        )
        verify_artifact(Path(role_artifact["path"]), role_artifact["sha256"], role_artifact["size_bytes"])
        metadata_artifact = write_database_metadata_artifact(
            incomplete_dir / "database-metadata.json",
            baseline=before,
            backup_id=backup_id,
            maintenance_window_id=maintenance_window_id,
        )
        verify_artifact(
            Path(metadata_artifact["path"]),
            metadata_artifact["sha256"],
            metadata_artifact["size_bytes"],
        )

        storage_artifact = None
        storage_absence = None
        if physical["file_count"] == 0 and object_count == 0:
            storage_mode = "verified_absence_of_stored_files"
            storage_absence = {
                "verified_absence": True,
                "object_count": 0,
                "physical_file_count": 0,
                "verified_at": utc_now(),
                "storage_container": storage_identity["container"],
                "storage_backend": storage_identity.get("backend") or "file",
            }
        elif physical["file_count"] > 0:
            storage_mode = "file_bytes_backed_up"
            storage_artifact = create_storage_archive(
                storage_identity,
                physical,
                incomplete_dir / "storage-files.tar",
                run=run,
                popen=popen,
                environ=environ,
            )
        else:
            raise BackupError(
                "Backup refused: storage metadata and physical bytes disagree.",
                EXIT_CAPTURE_FAILED,
            )

        after = collect_baseline_snapshot(run=run, environ=environ)
        compare_baseline_snapshots(before, after)
        pending = pending_manifest_payload(
            backup_id=backup_id,
            maintenance_window_id=maintenance_window_id,
            created_at=created_at,
            baseline=before,
            database_artifact={
                **database_artifact,
                "path": str(final_dir / "database.dump"),
            },
            role_artifact={
                **role_artifact,
                "path": str(final_dir / "roles.sql"),
            },
            metadata_artifact={
                **metadata_artifact,
                "path": str(final_dir / "database-metadata.json"),
            },
            storage_mode=storage_mode,
            storage_artifact=(
                {**storage_artifact, "path": str(final_dir / "storage-files.tar")}
                if storage_artifact
                else None
            ),
            storage_absence=storage_absence,
            storage_identity=storage_identity,
        )
        write_pending_manifest(incomplete_dir / "pending-manifest.json", pending)
        os.replace(incomplete_dir, final_dir)
        os.chmod(final_dir, DIR_MODE)
    except BackupError as error:
        write_log(
            log_path,
            {
                "mode": "backup",
                "backup_id": backup_id,
                "maintenance_window_id": maintenance_window_id,
                "installer_sha256": checksum,
                "outcome": "failed",
            },
        )
        raise error
    except Exception as error:
        write_log(
            log_path,
            {
                "mode": "backup",
                "backup_id": backup_id,
                "maintenance_window_id": maintenance_window_id,
                "installer_sha256": checksum,
                "outcome": "failed",
            },
        )
        raise BackupError("Backup capture failed.", EXIT_CAPTURE_FAILED) from error

    write_log(
        log_path,
        {
            "mode": "backup",
            "backup_id": backup_id,
            "maintenance_window_id": maintenance_window_id,
            "installer_sha256": checksum,
            "outcome": "pending_restore_verification",
        },
    )
    print("Working-local backup candidate captured.")
    print(f"Backup identifier: {backup_id}")
    print(f"Pending manifest: {final_dir / 'pending-manifest.json'}")
    print("Backup captured: yes")
    print("Backup integrity checked: yes")
    print("Backup restore verified: no")
    print("Final installation-compatible evidence: no")
    print("This backup is not verified recoverable.")
    print("Installation was not authorized.")
    print("The write freeze was not released.")
    print(f"Target container: {identity['container']}")
    return EXIT_PENDING_RESTORE


def main(argv=None, run=subprocess.run, popen=subprocess.Popen, environ=None) -> int:
    try:
        parsed = parse_arguments(sys.argv[1:] if argv is None else argv)
        if parsed["mode"] != "backup":
            return validate_only(run=run, environ=environ)
        return backup_mode(parsed, run=run, popen=popen, environ=environ)
    except BackupError as error:
        print("BACKUP NOT STARTED" if error.exit_code == EXIT_PREREQUISITE else "BACKUP FAILED")
        print(sanitize_text(str(error)))
        return error.exit_code


if __name__ == "__main__":
    sys.exit(main())
