#!/usr/bin/env python3
"""Fail-closed execution wrapper for the working-local atomic-save installer.

Default execution is validation-only and never runs the installer.
Installation remains unauthorized until backup evidence, write-freeze
evidence, live baseline re-verification, and an independent post-install
verifier are all present and valid.

This wrapper pins the local Docker database postgres as postgres. It never
reads environment files or hosted credentials, and it never accepts an
alternate or rehearsal target.

Lexical inspection of the installer is a fail-closed source check. It is not
a complete SQL security sandbox. The installer still performs its own
transaction-level identity, lock, readiness, and fingerprint preflight.

Backup evidence contract
------------------------
The authoritative schema is working-local-backup-evidence/v2, shared with
verify_working_local_atomic_save_postinstall.py. A boolean such as
backup_verified=true is not sufficient. A checksum alone does not prove
backup restorability. Incomplete older evidence schemas are rejected.

Schema version: working-local-backup-evidence/v2
Canonical serialization: json.dumps(payload, sort_keys=True, separators=(",", ":"))
Evidence file SHA-256 binds the exact validated bytes for one installation attempt.

Required top-level fields:
- schema_version: string, exactly working-local-backup-evidence/v2
- header: string, exactly WORKING-LOCAL-BACKUP-EVIDENCE
- evidence_id: non-empty string
- created_at: timezone-aware ISO-8601 string
- maintenance_window_id: non-empty string
- source_container: supabase_db_freelance-crm-local
- source_database: postgres
- source_user: postgres
- installer_sha256: approved installer checksum
- database_backup_path, database_backup_sha256, database_backup_size_bytes
- role_ownership_artifact_path, role_ownership_sha256
- storage_backup_mode: file_bytes_backed_up | verified_absence_of_stored_files
- storage_integrity_verified: true, plus artifact or structured absence evidence
- restore_verification_status: PASS
- restore_verification_isolated: true
- restore_completed_at: timezone-aware ISO-8601 string
- restore_verification: object with status, isolated, completed_at,
  restored_container, restored_database, database_backup_sha256,
  baseline_catalog_fingerprint, baseline_data_fingerprint, role_ownership_sha256
- baseline_table_manifest: list of unique schema.table identifiers
- baseline_relation_fingerprints: object mapping relation -> {row_count:int, fingerprint:32 hex}
- baseline_application_fingerprint, baseline_auth_fingerprint, baseline_storage_fingerprint
- baseline_sequence_state: object mapping schema.sequence -> {last_value:int, is_called:bool}
- baseline_catalog_snapshot: object with functions, triggers, policies, rls, columns,
  constraints, indexes, table_acls, column_acls, sequences
- baseline_catalog_fingerprint: SHA-256 of the catalog snapshot
- baseline_data_fingerprint: SHA-256 of the complete relation fingerprint map
- database_metadata_artifact_path, database_metadata_sha256, database_metadata_size_bytes
- baseline_database_metadata_fingerprint
- baseline_extension_inventory, baseline_extension_fingerprint

A boolean such as backup_verified=true or restore_verified=true is not sufficient.
A checksum alone does not prove backup restorability.

This wrapper does not create backups. Missing, malformed, stale, inconsistent,
or incomplete evidence fails closed.

Independent verifier contract
-----------------------------
The verifier lives at:
supabase/local/verify_working_local_atomic_save_postinstall.py

It must open a new Unix-socket connection and accept:
--expected-state baseline|final|inspect
--backup-evidence PATH
--evidence-sha256 HEX
--install-application-name NAME
[--install-backend-pid PID]
[--install-backend-start TIMESTAMP]

It must verify the six final function definitions and metadata, exact project
UPDATE privileges, the validated profile-grant foreign key, the preserved Auth
foreign key, eligibility trigger configuration, approved catalog differences
only, application/Auth/storage fingerprints, sequence last_value and
is_called, and preservation of existing project relationships.

After an ambiguous execution outcome it must distinguish a preserved baseline
from the expected final state. The current catalog comparator is not a
working-database post-install verifier. Installation mode fails closed while
this verifier is absent. No bypass is provided.

Exit codes
----------
0  validation-only success
10 authorization or prerequisite failure
20 confirmed installation and independent verification success
30 confirmed installation failure with independently verified rollback
40 ambiguous installation outcome
50 verification failure after acknowledged COMMIT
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
from datetime import datetime, timezone
from pathlib import Path

CONTAINER = "supabase_db_freelance-crm-local"
DATABASE = "postgres"
DB_USER = "postgres"
FORBIDDEN_DATABASE = "freelance_crm_concurrency_test"
SOCKET_DIR = "/var/run/postgresql"
DOCKER_TIMEOUT_SECONDS = 15
INSPECT_TIMEOUT_SECONDS = 90
INSTALL_TIMEOUT_SECONDS = 300
SCRIPT_DIR = Path(__file__).resolve().parent
INSTALLER_FILENAME = "working_local_atomic_save_install.sql"
INSTALLER_PATH = SCRIPT_DIR / INSTALLER_FILENAME
APPROVED_INSTALLER_SHA256 = "c43e3b4957e53f97cc7314c25c11bfe32c33e5736ee71627498071ff53fdd558"
APPROVED_REVISION_SHA256 = "03077bec155d9b5ec75ef5ea0d5189f6d79f62c7aa4033a8a6ea06067954e683"
FAILURE_DERIVATIVE_SHA256 = "3dd5f15d0ba0bdce714d1ea9ef7493821a11c438897a325c141b8d07d907d13f"
EXPECTED_CONTAINER_ID = "f9be47cb190f793203d581b864a569a9d207719628f27388786c431d039564fc"
READINESS_SCRIPT = SCRIPT_DIR / "inspect_working_local_rollout.py"
HISTORICAL_SCRIPT = SCRIPT_DIR / "verify_working_eligibility_baseline.py"
INDEPENDENT_VERIFIER = SCRIPT_DIR / "verify_working_local_atomic_save_postinstall.py"
LIFECYCLE_VERIFIER = SCRIPT_DIR / "verify_working_local_r2_lifecycle.py"
ROLLOUT_REVISION = SCRIPT_DIR / "working_local_rollout_revision.py"
LOG_PATH = SCRIPT_DIR / "install_working_local_atomic_save.log"
INSTALL_APP_NAME = "working_local_atomic_save_install"
INSTALL_APP_PREFIX = "wlasi_"
WRAPPER_APP_NAME = "working_local_atomic_save_wrapper"
APPLICATION_NAME_MAX_LENGTH = 63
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

EXIT_VALIDATION_OK = 0
EXIT_PREREQUISITE = 10
EXIT_INSTALL_VERIFIED = 20
EXIT_INSTALL_FAILED = 30
EXIT_INSTALL_AMBIGUOUS = 40
EXIT_VERIFY_AFTER_COMMIT = 50

AUTHORIZATION_HEADER = "WORKING-LOCAL-INSTALL-AUTHORIZATION"
AUTHORIZATION_PHRASE = "AUTHORIZE WORKING LOCAL ATOMIC SAVE INSTALL"
FREEZE_HEADER = "WORKING-LOCAL-WRITE-FREEZE"
FREEZE_PHRASE = "WRITE FREEZE ACTIVE FOR WORKING LOCAL INSTALL"
BACKUP_HEADER = "WORKING-LOCAL-BACKUP-EVIDENCE"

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

BASELINE_SIGNATURES = (
    "public.reassign_project_client(text,uuid)",
    "public.reassign_project_client_expected(text,uuid,uuid)",
    "public.clear_project_client(text,uuid)",
    "public.revoke_project_access(text,uuid,boolean)",
    "public.projects_guard_client_eligibility()",
)
RPC_ARGUMENT_NAMES = {
    "public.reassign_project_client(text,uuid)": ["target_project_id", "target_client_id"],
    "public.reassign_project_client_expected(text,uuid,uuid)": [
        "target_project_id",
        "expected_client_id",
        "target_client_id",
    ],
    "public.clear_project_client(text,uuid)": ["target_project_id", "expected_client_id"],
    "public.revoke_project_access(text,uuid,boolean)": [
        "target_project_id",
        "target_user_id",
        "remove_assignment",
    ],
}
EXPECTED_TRIGGER_DEFINITIONS = (
    "CREATE TRIGGER projects_guard_client_eligibility BEFORE INSERT OR UPDATE OF client_user_id ON public.projects FOR EACH ROW EXECUTE FUNCTION public.projects_guard_client_eligibility()",
    "CREATE TRIGGER projects_guard_client_eligibility BEFORE INSERT OR UPDATE OF client_user_id ON public.projects FOR EACH ROW EXECUTE PROCEDURE public.projects_guard_client_eligibility()",
    "CREATE TRIGGER projects_guard_client_eligibility BEFORE INSERT OR UPDATE OF client_user_id ON projects FOR EACH ROW EXECUTE FUNCTION projects_guard_client_eligibility()",
    "CREATE TRIGGER projects_guard_client_eligibility BEFORE INSERT OR UPDATE OF client_user_id ON projects FOR EACH ROW EXECUTE PROCEDURE projects_guard_client_eligibility()",
)
def load_verifier_module():
    spec = importlib.util.spec_from_file_location(
        "verify_working_local_atomic_save_postinstall",
        INDEPENDENT_VERIFIER,
    )
    if spec is None or spec.loader is None:
        raise RuntimeError("The independent verifier module could not be loaded.")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def get_verifier():
    global _VERIFIER_MODULE
    if _VERIFIER_MODULE is None:
        if not INDEPENDENT_VERIFIER.is_file():
            raise WrapperError(
                "Installation refused: the independent post-installation verifier is not implemented."
            )
        _VERIFIER_MODULE = load_verifier_module()
        if tuple(_VERIFIER_MODULE.REQUIRED_EVIDENCE_FIELDS) != UNIFIED_REQUIRED_EVIDENCE_FIELDS:
            raise WrapperError("Installation refused: wrapper and verifier evidence contracts disagree.")
        if _VERIFIER_MODULE.EVIDENCE_SCHEMA_VERSION != EVIDENCE_SCHEMA_VERSION:
            raise WrapperError("Installation refused: wrapper and verifier evidence schema versions disagree.")
    return _VERIFIER_MODULE


EVIDENCE_SCHEMA_VERSION = "working-local-backup-evidence/v2"
UNIFIED_REQUIRED_EVIDENCE_FIELDS = (
    "schema_version",
    "header",
    "evidence_id",
    "created_at",
    "maintenance_window_id",
    "source_container",
    "source_database",
    "source_user",
    "installer_sha256",
    "database_backup_path",
    "database_backup_sha256",
    "database_backup_size_bytes",
    "role_ownership_artifact_path",
    "role_ownership_sha256",
    "storage_backup_mode",
    "storage_integrity_verified",
    "restore_verification_status",
    "restore_verification_isolated",
    "restore_completed_at",
    "restore_verification",
    "baseline_table_manifest",
    "baseline_relation_fingerprints",
    "baseline_application_fingerprint",
    "baseline_auth_fingerprint",
    "baseline_storage_fingerprint",
    "baseline_sequence_state",
    "baseline_catalog_snapshot",
    "baseline_catalog_fingerprint",
    "baseline_data_fingerprint",
    "database_metadata_artifact_path",
    "database_metadata_sha256",
    "database_metadata_size_bytes",
    "baseline_database_metadata_fingerprint",
    "baseline_extension_inventory",
    "baseline_extension_fingerprint",
    "restore_semantic_evidence_path",
    "restore_semantic_evidence_sha256",
    "restore_semantic_evidence_size_bytes",
)
BACKUP_EVIDENCE_CONTRACT = {
    "schema_version": EVIDENCE_SCHEMA_VERSION,
    "header": BACKUP_HEADER,
    "required_fields": UNIFIED_REQUIRED_EVIDENCE_FIELDS,
    "storage_backup_modes": (
        "file_bytes_backed_up",
        "verified_absence_of_stored_files",
    ),
}
BACKUP_TOOLING_HANDOFF = {
    "schema_version": EVIDENCE_SCHEMA_VERSION,
    "header": BACKUP_HEADER,
    "canonical_serialization": "json.dumps(payload, sort_keys=True, separators=(',', ':')) then SHA-256",
    "row_fingerprint_sql": (
        "SELECT count(*)::bigint, md5(coalesce(string_agg(md5(pg_catalog.row_to_json(src)::text), '' "
        "ORDER BY md5(pg_catalog.row_to_json(src)::text), pg_catalog.row_to_json(src)::text), '')) "
        "FROM schema.table AS src"
    ),
    "required_relations": (
        "auth.users", "auth.identities", "auth.sessions", "auth.refresh_tokens",
        "public.users", "public.profiles", "public.projects", "public.access_grants",
        "public.project_assignments", "public.tasks", "public.clients", "public.employees",
        "public.employers", "public.leads", "public.project_milestones", "public.project_updates",
        "public.project_messages", "public.project_message_reads", "public.task_updates",
        "public.invoices", "public.invoice_items", "public.invoice_payments", "public.expenses",
        "public.salary_records", "public.payments", "public.notifications",
        "public.notification_email_status", "public.email_outbox", "public.workspace_settings",
        "public.rate_limit_counters", "public.project_github_connections",
        "public.project_github_activity", "storage.buckets", "storage.objects",
    ),
    "optional_relations": (
        "auth.mfa_amr_claims", "auth.mfa_challenges", "auth.mfa_factors",
        "auth.mfa_recovery_code_sets", "auth.mfa_recovery_codes", "auth.oauth_authorizations",
        "auth.oauth_consents", "auth.one_time_tokens", "auth.audit_log_entries",
        "auth.webauthn_challenges", "auth.webauthn_credentials", "auth.scim_users",
        "auth.flow_state", "storage.s3_multipart_uploads", "storage.s3_multipart_uploads_parts",
        "storage.prefixes", "storage.migrations",
    ),
    "independently_produced_by_backup_tooling": (
        "database dump artifact and checksum",
        "role and ownership restoration artifact and checksum",
        "storage byte backup or structured absence evidence",
        "isolated restore identity and restored fingerprints",
        "baseline catalog snapshot and derived catalog fingerprint",
        "baseline relation manifest, relation fingerprints, and group fingerprints",
        "baseline sequence last_value and is_called",
        "database metadata artifact and derived metadata fingerprint",
        "complete extension inventory and derived extension fingerprint",
        "source identity and maintenance-window binding",
    ),
    "notes": (
        "Backup tooling must independently create artifacts and evidence.",
        "A checksum alone does not prove backup restorability.",
        "Restore verification must be isolated from the working database.",
        "Optional relations are included only when present at snapshot time.",
        "This wrapper does not create evidence files or backup artifacts.",
    ),
}
PRESERVED_RELATIONS = tuple(BACKUP_TOOLING_HANDOFF["required_relations"])
OPTIONAL_RELATIONS = tuple(BACKUP_TOOLING_HANDOFF["optional_relations"])

INDEPENDENT_VERIFIER_CONTRACT = {
    "script": INDEPENDENT_VERIFIER.name,
    "connection": "new Unix-socket connection to postgres as postgres",
    "required_checks": (
        "six final function definitions and metadata",
        "exact project UPDATE privileges",
        "validated profile-grant foreign key",
        "preserved original Auth foreign key",
        "eligibility trigger configuration",
        "approved catalog differences only",
        "application data fingerprints",
        "Auth and storage metadata fingerprints",
        "sequence last_value and is_called",
        "preservation of existing project relationships",
        "baseline versus final state after an ambiguous outcome",
    ),
}


class WrapperError(Exception):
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
        raise WrapperError(f"Installation refused: {label} is malformed.") from error
    if parsed.tzinfo is None:
        raise WrapperError(f"Installation refused: {label} must include a timezone.")
    return parsed


def parse_arguments(argv: list[str]) -> dict[str, str | bool]:
    allowed_flags = {"--validate", "--install"}
    allowed_options = {
        "--authorization-file",
        "--backup-evidence",
        "--freeze-evidence",
        "--revision-authorization-file",
        "--revision-evidence",
        "--state-b-evidence",
        "--preparation-evidence",
    }
    forbidden_overrides = {
        "--container",
        "--host",
        "--database",
        "--user",
        "--db",
        "--target",
        "--rehearsal",
        "--socket",
        "-h",
        "-d",
        "-U",
        "-p",
    }
    parsed: dict[str, str | bool] = {
        "mode": "validate",
        "authorization_file": "",
        "backup_evidence": "",
        "freeze_evidence": "",
        "revision_authorization_file": "",
        "revision_evidence": "",
        "state_b_evidence": "",
        "preparation_evidence": "",
    }
    index = 0
    saw_validate = False
    saw_install = False
    while index < len(argv):
        token = argv[index]
        option = token.split("=", 1)[0]
        if token in forbidden_overrides or option in forbidden_overrides:
            raise WrapperError(
                "Installation refused: container, host, database, and user overrides are not accepted."
            )
        if token in allowed_flags:
            if token == "--validate":
                saw_validate = True
            if token == "--install":
                saw_install = True
            index += 1
            continue
        if option in allowed_options:
            if "=" in token:
                value = token.split("=", 1)[1]
            else:
                index += 1
                if index >= len(argv):
                    raise WrapperError(f"Installation refused: {option} requires a path.")
                value = argv[index]
            if not value or value.startswith("-"):
                raise WrapperError(f"Installation refused: {option} requires a path.")
            parsed[option[2:].replace("-", "_")] = value
            index += 1
            continue
        raise WrapperError(
            "Installation refused: unrecognized argument. Target overrides are not accepted."
        )
    if saw_validate and saw_install:
        raise WrapperError(
            "Installation refused: validation-only and installation modes cannot be combined."
        )
    if saw_install:
        parsed["mode"] = "install"
    return parsed


def reject_connection_overrides(environ: dict[str, str]) -> None:
    present = [name for name in CONNECTION_OVERRIDE_VARS if environ.get(name)]
    if present:
        raise WrapperError(
            "Installation refused: connection override environment variables are set: "
            + ", ".join(present)
        )


def docker_endpoint_is_local(endpoint: str) -> bool:
    value = (endpoint or "").strip().lower()
    if not value:
        return True
    return value.startswith("unix://") or value.startswith("npipe://")


def sanitized_environment(
    base: dict[str, str] | None = None,
    application_name: str = WRAPPER_APP_NAME,
) -> dict[str, str]:
    env = dict(os.environ if base is None else base)
    for name in CONNECTION_OVERRIDE_VARS:
        env.pop(name, None)
    env["PGHOST"] = SOCKET_DIR
    env["PGPORT"] = "5432"
    env["PGDATABASE"] = DATABASE
    env["PGUSER"] = DB_USER
    env["PGAPPNAME"] = application_name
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
    application_name: str = WRAPPER_APP_NAME,
) -> subprocess.CompletedProcess:
    return run(
        command,
        input=input_bytes,
        capture_output=True,
        timeout=timeout,
        check=False,
        env=sanitized_environment(environ, application_name=application_name),
    )


def verify_local_docker_target(run=subprocess.run, environ: dict[str, str] | None = None) -> dict[str, str]:
    env = os.environ if environ is None else environ
    docker_host = env.get("DOCKER_HOST", "")
    if docker_host and not docker_endpoint_is_local(docker_host):
        raise WrapperError("Installation refused: DOCKER_HOST is not a local Docker endpoint.")
    if DATABASE == FORBIDDEN_DATABASE:
        raise WrapperError("Installation refused: disposable database target is forbidden.")

    try:
        context = run_command(
            ["docker", "context", "inspect", "--format", "{{.Endpoints.docker.Host}}"],
            run=run,
            timeout=DOCKER_TIMEOUT_SECONDS,
            environ=environ,
        )
    except subprocess.TimeoutExpired as error:
        raise WrapperError("Docker context inspection timed out.") from error
    except OSError as error:
        raise WrapperError("Docker context inspection could not start.") from error
    if context.returncode != 0:
        raise WrapperError("Docker context inspection failed.")
    endpoint = decode_output(context.stdout).strip()
    if not docker_endpoint_is_local(endpoint):
        raise WrapperError("Installation refused: the active Docker context is not local.")

    try:
        inspected = run_command(
            [
                "docker",
                "inspect",
                "--format",
                "{{.Name}}|{{.Id}}|{{.State.Running}}|{{.State.Status}}|{{.Config.Image}}",
                CONTAINER,
            ],
            run=run,
            timeout=DOCKER_TIMEOUT_SECONDS,
            environ=environ,
        )
    except subprocess.TimeoutExpired as error:
        raise WrapperError("Docker container inspection timed out.") from error
    except OSError as error:
        raise WrapperError("Docker container inspection could not start.") from error
    if inspected.returncode != 0:
        raise WrapperError("The required local Docker container is not available.")
    raw = decode_output(inspected.stdout).strip()
    parts = raw.split("|")
    if len(parts) != 5:
        raise WrapperError("Docker container identity could not be verified.")
    container_name = parts[0].lstrip("/")
    container_id = parts[1].strip()
    running = parts[2].strip().lower()
    status = parts[3].strip()
    image = parts[4].strip()
    if container_name != CONTAINER:
        raise WrapperError("Installation refused: Docker container identity did not match.")
    if not container_id:
        raise WrapperError("Installation refused: Docker container identity is missing.")
    if container_id != EXPECTED_CONTAINER_ID:
        raise WrapperError("Installation refused: working-local container identity is unexpected.")
    if running != "true":
        raise WrapperError("Installation refused: the expected PostgreSQL container is not running.")
    image_lower = image.lower()
    if "postgres" not in image_lower and "supabase" not in image_lower:
        raise WrapperError("Installation refused: the container image is not the expected PostgreSQL image.")
    return {
        "container": container_name,
        "container_id": container_id,
        "running": running,
        "status": status,
        "image": image,
        "endpoint": endpoint or "local-default",
    }


def resolve_installer_path() -> Path:
    expected = (SCRIPT_DIR / INSTALLER_FILENAME).resolve()
    actual = INSTALLER_PATH.resolve()
    if actual != expected or actual.name != INSTALLER_FILENAME:
        raise WrapperError("Installation refused: unexpected installer path.")
    if actual.parent != SCRIPT_DIR.resolve():
        raise WrapperError("Installation refused: installer path is not relative to this wrapper.")
    return actual


def extract_quoted_chunks(text: str, quote: str) -> list[str]:
    chunks: list[str] = []
    index = 0
    while index < len(text):
        if text[index] != quote:
            index += 1
            continue
        index += 1
        chunk = []
        while index < len(text):
            if text[index] == quote and index + 1 < len(text) and text[index + 1] == quote:
                chunk.append(quote)
                index += 2
                continue
            if text[index] == quote:
                index += 1
                break
            chunk.append(text[index])
            index += 1
        chunks.append("".join(chunk))
    return chunks


def collapse_ws_preserving_quotes(text: str) -> str:
    pieces: list[str] = []
    index = 0
    pending_space = False
    while index < len(text):
        char = text[index]
        if char.isspace():
            pending_space = True
            index += 1
            continue
        if pending_space and pieces:
            pieces.append(" ")
        pending_space = False
        if char in ("'", '"'):
            start = index
            quote = char
            index += 1
            while index < len(text):
                if text[index] == quote and index + 1 < len(text) and text[index + 1] == quote:
                    index += 2
                    continue
                if text[index] == quote:
                    index += 1
                    break
                index += 1
            pieces.append(text[start:index])
            continue
        pieces.append(char)
        index += 1
    return "".join(pieces).strip()


def bodies_match(live_body: str, expected_body: str) -> bool:
    if not (live_body or "").strip() or not (expected_body or "").strip():
        return False
    if live_body.strip() == expected_body.strip():
        return True
    if collapse_ws_preserving_quotes(live_body) != collapse_ws_preserving_quotes(expected_body):
        return False
    if extract_quoted_chunks(live_body, "'") != extract_quoted_chunks(expected_body, "'"):
        return False
    if extract_quoted_chunks(live_body, '"') != extract_quoted_chunks(expected_body, '"'):
        return False
    return True


def extract_installer_bodies(installer_text: str, phase: str) -> dict[str, str]:
    bodies: dict[str, str] = {}
    pattern = re.compile(
        r"INSERT INTO working_local_expected_body \(phase, signature, exact_body\) VALUES \('"
        + re.escape(phase)
        + r"', '([^']+)', \$expected_body\$(.*?)\$expected_body\$\);",
        flags=re.DOTALL,
    )
    for match in pattern.finditer(installer_text):
        bodies[match.group(1)] = match.group(2)
    return bodies


def inspect_installer_source(installer_bytes: bytes) -> dict[str, dict[str, str]]:
    try:
        text = installer_bytes.decode("utf-8")
    except UnicodeDecodeError as error:
        raise WrapperError("Installation refused: installer is not valid UTF-8.") from error
    lowered = text.lower()
    if "\\connect" in lowered or re.search(r"(?im)^\\c\s", text) or "\\!" in text:
        raise WrapperError(
            "Installation refused: installer contains connection switching or shell execution."
        )
    if re.search(r"(?im)^\s*COPY\s+.+\s+PROGRAM\b", text):
        raise WrapperError("Installation refused: installer contains shell COPY execution.")
    begin_matches = re.findall(r"(?im)^BEGIN TRANSACTION ISOLATION LEVEL READ COMMITTED;\s*$", text)
    commit_matches = re.findall(r"(?im)^COMMIT;\s*$", text)
    if len(begin_matches) != 1 or len(commit_matches) != 1:
        raise WrapperError("Installation refused: installer transaction boundaries are unexpected.")
    if text.strip().splitlines()[-1].strip() != "COMMIT;":
        raise WrapperError("Installation refused: installer does not end with a single COMMIT.")
    required_safeguards = (
        "current_database() IS DISTINCT FROM 'postgres'",
        "freelance_crm_concurrency_test",
        "current_user IS DISTINCT FROM 'postgres'",
        "session_user IS DISTINCT FROM 'postgres'",
        "pg_catalog.inet_server_addr()",
        "pg_catalog.inet_client_addr()",
        "pg_catalog.pg_is_in_recovery()",
        "A caller-supplied custom GUC is not a security boundary",
        "Working database only: postgres.",
    )
    missing = [item for item in required_safeguards if item not in text]
    if missing:
        raise WrapperError("Installation refused: required identity safeguards are missing.")
    baseline_bodies = extract_installer_bodies(text, "baseline")
    final_bodies = extract_installer_bodies(text, "final")
    missing_baseline = [signature for signature in BASELINE_SIGNATURES if signature not in baseline_bodies]
    if missing_baseline:
        raise WrapperError("Installation refused: installer is missing approved baseline function bodies.")
    if "public.save_project_atomic(text,uuid,text,uuid,uuid,text,uuid,text,integer,numeric,text,text,date,date,text)" not in final_bodies:
        raise WrapperError("Installation refused: installer is missing the approved final save_project_atomic body.")
    return {"baseline": baseline_bodies, "final": final_bodies}


def load_verified_installer_bytes() -> tuple[Path, bytes, str, dict[str, dict[str, str]]]:
    path = resolve_installer_path()
    if not path.is_file():
        raise WrapperError("Installation refused: installer file is missing.")
    installer_bytes = path.read_bytes()
    checksum = sha256_bytes(installer_bytes)
    if checksum == FAILURE_DERIVATIVE_SHA256 or b"WORKING_LOCAL_REHEARSAL_INJECTED_FAILURE" in installer_bytes:
        raise WrapperError("Installation refused: failure derivative is rejected for working-local installation.")
    if checksum != APPROVED_REVISION_SHA256:
        raise WrapperError("Installation refused: installer checksum does not match the approved R2 checksum.")
    revision = load_rollout_revision()
    try:
        revision.require_r2_execution_bytes(installer_bytes)
    except revision.RolloutRevisionError as error:
        raise WrapperError("Installation refused: " + str(error)) from error
    bodies = inspect_installer_source(installer_bytes)
    return path, installer_bytes, checksum, bodies


def load_rollout_revision():
    spec = importlib.util.spec_from_file_location("working_local_rollout_revision", ROLLOUT_REVISION)
    if spec is None or spec.loader is None:
        raise WrapperError("Installation refused: working-local revision validator could not be loaded.")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def parse_key_value_file(path: Path, expected_header: str) -> dict[str, str]:
    if not path.is_file():
        raise WrapperError(f"Installation refused: required evidence file is missing: {path.name}")
    try:
        text = path.read_text(encoding="utf-8")
    except OSError as error:
        raise WrapperError("Installation refused: evidence file could not be read.") from error
    lines = [line.strip() for line in text.splitlines() if line.strip() and not line.strip().startswith("#")]
    if not lines or lines[0] != expected_header:
        raise WrapperError("Installation refused: evidence header is missing or malformed.")
    values: dict[str, str] = {}
    for line in lines[1:]:
        if "=" not in line:
            raise WrapperError("Installation refused: evidence file contains a malformed line.")
        key, value = line.split("=", 1)
        values[key.strip()] = value.strip()
    return values


def require_fields(values: dict[str, str], required: tuple[str, ...], label: str) -> None:
    missing = [name for name in required if not values.get(name)]
    if missing:
        raise WrapperError(f"Installation refused: {label} is incomplete: " + ", ".join(missing))


def validate_authorization(path_text: str, installer_checksum: str) -> dict[str, str]:
    if not path_text:
        raise WrapperError("Installation refused: explicit installation authorization is required.")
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
        "installation authorization",
    )
    if values["container"] != CONTAINER or values["database"] != DATABASE or values["db_user"] != DB_USER:
        raise WrapperError("Installation refused: authorization target is not the working-local database.")
    if values["database"] == FORBIDDEN_DATABASE:
        raise WrapperError("Installation refused: disposable database target is forbidden.")
    if values["installer_sha256"] != installer_checksum:
        raise WrapperError("Installation refused: authorization checksum does not match the verified installer.")
    if values["installer_sha256"] != APPROVED_REVISION_SHA256:
        raise WrapperError("Installation refused: installation authorization must bind the approved R2 checksum.")
    if values["authorization_phrase"] != AUTHORIZATION_PHRASE:
        raise WrapperError("Installation refused: authorization phrase is missing or incorrect.")
    if values.get("container_id") and values.get("container_id") != EXPECTED_CONTAINER_ID:
        raise WrapperError("Installation refused: authorization container identity is unexpected.")
    return values


def validate_artifact(path_text: str, expected_sha256: str, expected_size: str, label: str) -> Path:
    path = Path(path_text)
    if not path.is_file():
        raise WrapperError(f"Installation refused: {label} artifact is missing.")
    size = path.stat().st_size
    if size <= 0:
        raise WrapperError(f"Installation refused: {label} artifact is empty.")
    try:
        declared_size = int(expected_size)
    except ValueError as error:
        raise WrapperError(f"Installation refused: {label} size is malformed.") from error
    if size != declared_size:
        raise WrapperError(f"Installation refused: {label} size does not match the evidence.")
    actual = sha256_file(path)
    if actual != expected_sha256.lower():
        raise WrapperError(f"Installation refused: {label} checksum does not match the evidence.")
    return path


def evidence_file_sha256(path_text: str) -> str:
    evidence_path = Path(path_text)
    if not evidence_path.is_file():
        raise WrapperError("Installation refused: backup evidence file is missing.")
    return sha256_file(evidence_path)


def assert_evidence_unchanged(path_text: str, expected_sha256: str) -> None:
    actual = evidence_file_sha256(path_text)
    if actual != expected_sha256:
        raise WrapperError("Installation refused: backup evidence file changed after validation.")


def validate_backup_evidence(path_text: str, maintenance_window_id: str) -> dict:
    if not path_text:
        raise WrapperError("Installation refused: verified backup evidence is required.")
    verifier = get_verifier()
    try:
        payload = verifier.validate_backup_evidence(
            path_text,
            APPROVED_INSTALLER_SHA256,
            maintenance_window_id=maintenance_window_id,
        )
        if payload.get("installer_sha256") != APPROVED_INSTALLER_SHA256:
            raise WrapperError("Installation refused: historical backup evidence is not bound to R1.")
    except verifier.VerificationError as error:
        raise WrapperError("Installation refused: " + str(error)) from error
    payload["_evidence_path"] = str(Path(path_text))
    payload["_evidence_sha256"] = payload.get("_evidence_sha256") or evidence_file_sha256(path_text)
    return payload


def validate_freeze_evidence(path_text: str, maintenance_window_id: str, backup_evidence_id: str) -> dict[str, str]:
    if not path_text:
        raise WrapperError("Installation refused: write-freeze evidence is required.")
    values = parse_key_value_file(Path(path_text), FREEZE_HEADER)
    require_fields(
        values,
        (
            "maintenance_window_id",
            "backup_evidence_id",
            "confirmed_at",
            "operator_confirmation",
            "pg_stat_activity_is_insufficient",
        )
        + REQUIRED_FREEZE_COVERAGES,
        "write-freeze evidence",
    )
    if values["maintenance_window_id"] != maintenance_window_id:
        raise WrapperError("Installation refused: write-freeze evidence does not match the maintenance window.")
    if values["backup_evidence_id"] != backup_evidence_id:
        raise WrapperError("Installation refused: write-freeze evidence does not match the backup evidence.")
    if values["operator_confirmation"] != FREEZE_PHRASE:
        raise WrapperError("Installation refused: operator write-freeze confirmation is missing.")
    if values["pg_stat_activity_is_insufficient"] != "true":
        raise WrapperError(
            "Installation refused: freeze evidence must acknowledge that pg_stat_activity is insufficient."
        )
    parse_timestamp(values["confirmed_at"], "write-freeze confirmation timestamp")
    for coverage in REQUIRED_FREEZE_COVERAGES:
        if values[coverage] != "frozen":
            raise WrapperError(f"Installation refused: write freeze does not cover {coverage}.")
    return values


def require_independent_verifier() -> Path:
    if not INDEPENDENT_VERIFIER.is_file():
        raise WrapperError(
            "Installation refused: the independent post-installation verifier is not implemented."
        )
    return INDEPENDENT_VERIFIER


def installation_application_name(attempt_id: str | None = None) -> str:
    token = (attempt_id or secrets.token_hex(16)).lower()
    if not re.fullmatch(r"[0-9a-f]+", token):
        raise WrapperError("Installation refused: installation attempt identifier is malformed.")
    name = INSTALL_APP_PREFIX + token
    if len(name) > APPLICATION_NAME_MAX_LENGTH:
        raise WrapperError("Installation refused: installation application_name exceeds the PostgreSQL limit.")
    return name


def psql_command(*, tuples_only: bool, application_name: str = WRAPPER_APP_NAME) -> list[str]:
    command = [
        "docker",
        "exec",
        "-i",
        "-e",
        f"PGHOST={SOCKET_DIR}",
        "-e",
        "PGPORT=5432",
        "-e",
        f"PGDATABASE={DATABASE}",
        "-e",
        f"PGUSER={DB_USER}",
        "-e",
        f"PGAPPNAME={application_name}",
        CONTAINER,
        "psql",
        "-X",
        "-U",
        DB_USER,
        "-d",
        DATABASE,
        "-h",
        SOCKET_DIR,
        "-v",
        "ON_ERROR_STOP=1",
        "-v",
        "VERBOSITY=verbose",
    ]
    if tuples_only:
        command.extend(["-A", "-t", "-q"])
    return command


def run_existing_inspector(
    script: Path,
    expected_success: str,
    run=subprocess.run,
    environ: dict[str, str] | None = None,
) -> str:
    if not script.is_file():
        raise WrapperError(f"Installation refused: required inspector is missing: {script.name}")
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
        raise WrapperError(f"{script.name} timed out.") from error
    except OSError as error:
        raise WrapperError(f"{script.name} could not start.") from error
    stdout = decode_output(completed.stdout)
    if completed.returncode != 0 or expected_success not in stdout:
        raise WrapperError(f"Installation refused: {script.name} did not pass.")
    return sanitize_text(stdout)


def baseline_catalog_sql() -> str:
    return get_verifier().inspection_sql()


def data_fingerprint_sql() -> str:
    verifier = get_verifier()
    if tuple(verifier.REQUIRED_RELATIONS) != PRESERVED_RELATIONS or tuple(verifier.OPTIONAL_RELATIONS) != OPTIONAL_RELATIONS:
        raise WrapperError("Installation refused: wrapper and verifier relation manifests disagree.")
    return verifier.inspection_sql()


def collect_working_local_snapshot(run=subprocess.run, environ: dict[str, str] | None = None, popen=subprocess.Popen) -> dict:
    verifier = get_verifier()
    if tuple(verifier.REQUIRED_RELATIONS) != PRESERVED_RELATIONS or tuple(verifier.OPTIONAL_RELATIONS) != OPTIONAL_RELATIONS:
        raise WrapperError("Installation refused: wrapper and verifier relation manifests disagree.")
    try:
        return verifier.run_read_only_inspection(
            run=run,
            environ=environ,
            install_application_name="",
            popen=popen,
        )
    except verifier.VerificationError as error:
        raise WrapperError("Installation refused: " + str(error)) from error


def run_read_only_json(sql_text: str, run=subprocess.run, environ: dict[str, str] | None = None) -> dict:
    try:
        completed = run_command(
            psql_command(tuples_only=True),
            run=run,
            timeout=INSPECT_TIMEOUT_SECONDS,
            input_bytes=sql_text.encode("utf-8"),
            environ=environ,
            application_name=WRAPPER_APP_NAME,
        )
    except subprocess.TimeoutExpired as error:
        raise WrapperError("Read-only working-local inspection timed out.") from error
    except OSError as error:
        raise WrapperError("Read-only working-local inspection could not start.") from error
    if completed.returncode != 0:
        detail = sanitize_text(decode_output(completed.stderr) or decode_output(completed.stdout) or "inspection failed")
        last_line = detail.splitlines()[-1] if detail else "inspection failed"
        raise WrapperError(last_line)
    payload = decode_output(completed.stdout).strip()
    try:
        data = json.loads(payload)
    except json.JSONDecodeError as error:
        raise WrapperError("Read-only working-local inspection returned malformed output.") from error
    if not isinstance(data, dict):
        raise WrapperError("Read-only working-local inspection returned an unexpected payload.")
    return data


def evaluate_baseline_catalog(catalog: dict, expected_bodies: dict[str, dict[str, str]]) -> str:
    if catalog.get("database") != DATABASE or catalog.get("current_user") != DB_USER:
        raise WrapperError("Installation refused: baseline inspection identity did not match the working-local target.")
    if catalog.get("unix_socket") is not True or catalog.get("in_recovery") is True:
        raise WrapperError("Installation refused: baseline inspection was not a local writable primary.")
    if int(catalog.get("save_project_atomic_overloads") or 0) != 0:
        raise WrapperError("Installation refused: a save_project_atomic overload is already present.")
    functions = {row.get("signature"): row for row in catalog.get("functions") or []}
    for signature in BASELINE_SIGNATURES:
        row = functions.get(signature)
        if not row:
            raise WrapperError(f"Installation refused: baseline function {signature} is missing.")
        live_body = row.get("prosrc") or ""
        if not bodies_match(live_body, expected_bodies["baseline"][signature]):
            raise WrapperError(f"Installation refused: {signature} does not match the approved original-case baseline body.")
        if signature in expected_bodies["final"] and bodies_match(live_body, expected_bodies["final"][signature]):
            raise WrapperError(f"Installation refused: {signature} already matches the approved final definition.")
        if row.get("owner") != "postgres" or row.get("security_definer") is not False:
            raise WrapperError(f"Installation refused: {signature} is not the reviewed baseline invoker definition.")
        if row.get("search_path") != "public" or row.get("volatility") != "v":
            raise WrapperError(f"Installation refused: {signature} metadata is not the reviewed baseline.")
        if signature == "public.projects_guard_client_eligibility()":
            if row.get("return_type") != "trigger":
                raise WrapperError("Installation refused: eligibility function return type is unexpected.")
            if row.get("execute_authenticated") is not True or row.get("execute_postgres") is not True:
                raise WrapperError("Installation refused: eligibility EXECUTE privileges are not the reviewed baseline.")
            if row.get("execute_anon") or row.get("execute_service_role"):
                raise WrapperError("Installation refused: eligibility EXECUTE privileges are not the reviewed baseline.")
        else:
            if row.get("return_type") != "void":
                raise WrapperError(f"Installation refused: {signature} return type is unexpected.")
            if list(row.get("argument_names") or []) != RPC_ARGUMENT_NAMES[signature]:
                raise WrapperError(f"Installation refused: {signature} argument names are unexpected.")
            if row.get("execute_authenticated") is not True:
                raise WrapperError(f"Installation refused: {signature} EXECUTE privileges are not the reviewed baseline.")
            if row.get("execute_anon") or row.get("execute_service_role") or row.get("execute_public"):
                raise WrapperError(f"Installation refused: {signature} EXECUTE privileges are not the reviewed baseline.")
    trigger = catalog.get("trigger") or {}
    if trigger.get("enabled") != "O" or trigger.get("definition") not in EXPECTED_TRIGGER_DEFINITIONS:
        raise WrapperError("Installation refused: eligibility trigger definition is unexpected.")
    if trigger.get("function") != "public.projects_guard_client_eligibility" or trigger.get("nargs") != 0:
        raise WrapperError("Installation refused: eligibility trigger metadata is unexpected.")
    privileges = catalog.get("project_privileges") or {}
    if privileges.get("authenticated_table_update") is not True:
        raise WrapperError("Installation refused: authenticated is missing the baseline table-level UPDATE privilege.")
    if privileges.get("authenticated_table_insert") is not True or privileges.get("authenticated_table_delete") is not True:
        raise WrapperError("Installation refused: authenticated is missing baseline INSERT or DELETE on public.projects.")
    if privileges.get("authenticated_select_name") is not True or privileges.get("authenticated_select_client_user_id") is not True:
        raise WrapperError("Installation refused: authenticated is missing required project SELECT privileges.")
    if privileges.get("authenticated_select_budget") is True or privileges.get("authenticated_select_lead_id") is True:
        raise WrapperError("Installation refused: authenticated can SELECT budget or lead_id directly.")
    if privileges.get("postgres_table_update") is not True:
        raise WrapperError("Installation refused: postgres cannot UPDATE public.projects.")
    if int(catalog.get("auth_fk_count") or 0) != 1:
        raise WrapperError("Installation refused: the validated Auth-user foreign key is missing or not unique.")
    if int(catalog.get("profile_fk_count") or 0) != 0 or catalog.get("profile_fk_named") is True:
        raise WrapperError("Installation refused: the profile-grant foreign key is already present.")
    project_fks = catalog.get("project_fks") or {}
    if not all(project_fks.get(name) is True for name in ("client", "employer", "developer")):
        raise WrapperError("Installation refused: a required project relationship foreign key is missing.")
    fingerprint_payload = {
        "functions": [
            {
                "signature": signature,
                "prosrc": functions[signature].get("prosrc"),
                "owner": functions[signature].get("owner"),
                "argument_names": functions[signature].get("argument_names"),
                "return_type": functions[signature].get("return_type"),
                "security_definer": functions[signature].get("security_definer"),
                "search_path": functions[signature].get("search_path"),
                "volatility": functions[signature].get("volatility"),
                "execute_authenticated": functions[signature].get("execute_authenticated"),
                "execute_anon": functions[signature].get("execute_anon"),
                "execute_service_role": functions[signature].get("execute_service_role"),
                "execute_public": functions[signature].get("execute_public"),
            }
            for signature in BASELINE_SIGNATURES
        ],
        "trigger": trigger,
        "project_privileges": privileges,
        "auth_fk_count": catalog.get("auth_fk_count"),
        "profile_fk_count": catalog.get("profile_fk_count"),
        "project_fks": project_fks,
        "save_project_atomic_overloads": catalog.get("save_project_atomic_overloads"),
    }
    return canonical_sha256(fingerprint_payload)


def compare_backup_fingerprints(backup: dict, catalog_fingerprint: str, data_fingerprint: str) -> None:
    if backup.get("baseline_catalog_fingerprint") != catalog_fingerprint:
        raise WrapperError("Installation refused: the database catalog changed after backup creation.")
    if backup.get("baseline_data_fingerprint") != data_fingerprint:
        raise WrapperError("Installation refused: the database data changed after backup creation.")


def sql_literal(value: str) -> str:
    return "'" + str(value).replace("'", "''") + "'"


def read_only_activity_sql(application_name: str = "") -> str:
    session_name = application_name or INSTALL_APP_NAME
    if not re.fullmatch(r"[A-Za-z0-9_]+", session_name):
        raise WrapperError("Installation refused: installation application_name is malformed.")
    session_sql = sql_literal(session_name)
    prefix_sql = sql_literal(INSTALL_APP_PREFIX + "%")
    legacy_sql = sql_literal(INSTALL_APP_NAME)
    return f"""
BEGIN TRANSACTION ISOLATION LEVEL READ COMMITTED READ ONLY;
SELECT json_build_object(
  'database', current_database(),
  'current_user', current_user,
  'unix_socket', pg_catalog.inet_server_addr() IS NULL AND pg_catalog.inet_client_addr() IS NULL,
  'other_sessions', (
    SELECT count(*)
    FROM pg_catalog.pg_stat_activity
    WHERE datname = current_database()
      AND pid <> pg_catalog.pg_backend_pid()
      AND backend_type = 'client backend'
  ),
  'active_transactions', (
    SELECT count(*)
    FROM pg_catalog.pg_stat_activity
    WHERE datname = current_database()
      AND pid <> pg_catalog.pg_backend_pid()
      AND state IS DISTINCT FROM 'idle'
      AND backend_type = 'client backend'
  ),
  'install_sessions', (
    SELECT coalesce(json_agg(json_build_object(
      'pid', pid,
      'state', state,
      'application_name', application_name,
      'backend_start', backend_start,
      'xact_start', xact_start
    )), '[]'::json)
    FROM pg_catalog.pg_stat_activity
    WHERE datname = current_database()
      AND pid <> pg_catalog.pg_backend_pid()
      AND (
        application_name = {session_sql}
        OR application_name LIKE {prefix_sql}
        OR application_name = {legacy_sql}
      )
  )
);
ROLLBACK;
"""


def check_unexpected_activity(
    run=subprocess.run,
    environ: dict[str, str] | None = None,
    application_name: str = "",
) -> dict:
    data = run_read_only_json(read_only_activity_sql(application_name), run=run, environ=environ)
    if data.get("database") != DATABASE or data.get("unix_socket") is not True:
        raise WrapperError("Installation refused: session inspection identity did not match the working-local target.")
    if int(data.get("active_transactions") or 0) > 0:
        raise WrapperError(
            "Installation refused: unexpected active transactions are present. Sessions were not terminated."
        )
    return data


def matching_install_sessions(sessions: object, session_identity: dict) -> list[dict]:
    if not isinstance(sessions, list):
        raise WrapperError("Installation session settlement could not be established.", EXIT_INSTALL_AMBIGUOUS)
    expected_name = session_identity.get("application_name") or ""
    expected_pid = str(session_identity.get("backend_pid") or "")
    expected_start = str(session_identity.get("backend_start") or "")
    matches = []
    for session in sessions:
        name = session.get("application_name") or ""
        pid = str(session.get("pid") or "")
        start = str(session.get("backend_start") or "")
        if expected_name and name == expected_name:
            matches.append(session)
            continue
        if expected_pid and pid == expected_pid:
            if expected_start and start and start != expected_start:
                continue
            matches.append(session)
    return matches


def inspect_install_session(
    session_identity: dict,
    run=subprocess.run,
    environ: dict[str, str] | None = None,
) -> dict:
    try:
        data = run_read_only_json(
            read_only_activity_sql(str(session_identity.get("application_name") or "")),
            run=run,
            environ=environ,
        )
    except WrapperError as error:
        raise WrapperError(
            "Installation session settlement could not be established.",
            EXIT_INSTALL_AMBIGUOUS,
        ) from error
    sessions = data.get("install_sessions")
    matches = matching_install_sessions(sessions, session_identity)
    if matches:
        first = matches[0]
        session_identity["backend_pid"] = str(first.get("pid") or session_identity.get("backend_pid") or "")
        session_identity["backend_start"] = str(first.get("backend_start") or session_identity.get("backend_start") or "")
        return {"settled": False, "sessions": matches, "identity": session_identity}
    return {"settled": True, "sessions": [], "identity": session_identity}


def original_install_session_active(
    run=subprocess.run,
    environ: dict[str, str] | None = None,
    session_identity: dict | None = None,
) -> bool | None:
    try:
        result = inspect_install_session(session_identity or {}, run=run, environ=environ)
    except WrapperError:
        return None
    return result["settled"] is False


def classify_install_result(
    *,
    started: bool,
    timed_out: bool,
    interrupted: bool,
    returncode: int | None,
    stdout: str,
    stderr: str,
) -> str:
    if not started:
        return "not_started"
    combined = f"{stdout}\n{stderr}"
    if timed_out or interrupted or returncode is None:
        return "ambiguous"
    acknowledged_commit = bool(re.search(r"(?m)^COMMIT\s*$", combined))
    saw_error = "ERROR:" in combined
    saw_rollback = bool(re.search(r"(?m)^ROLLBACK\s*$", combined))
    if acknowledged_commit and returncode == 0 and not saw_error and not saw_rollback:
        return "acknowledged_commit"
    if returncode != 0 and saw_error and not acknowledged_commit:
        return "failed_before_commit"
    return "ambiguous"


def execute_verified_installer(
    installer_bytes: bytes,
    expected_checksum: str,
    run=subprocess.run,
    environ: dict[str, str] | None = None,
    application_name: str = INSTALL_APP_NAME,
) -> dict:
    if sha256_bytes(installer_bytes) != expected_checksum:
        raise WrapperError("Installation refused: verified installer bytes no longer match the approved checksum.")
    command = psql_command(tuples_only=False, application_name=application_name)
    if "--single-transaction" in command:
        raise WrapperError("Installation refused: wrapper must not wrap the installer in another transaction.")
    try:
        completed = run_command(
            command,
            run=run,
            timeout=INSTALL_TIMEOUT_SECONDS,
            input_bytes=installer_bytes,
            environ=environ,
            application_name=application_name,
        )
    except subprocess.TimeoutExpired as error:
        stdout = sanitize_text(decode_output(error.stdout))
        stderr = sanitize_text(decode_output(error.stderr))
        return {
            "started": True,
            "timed_out": True,
            "interrupted": False,
            "returncode": None,
            "stdout": stdout,
            "stderr": stderr,
            "classification": "ambiguous",
        }
    except OSError:
        return {
            "started": True,
            "timed_out": False,
            "interrupted": True,
            "returncode": None,
            "stdout": "",
            "stderr": "Installer process could not start or was interrupted.",
            "classification": "ambiguous",
        }
    stdout = sanitize_text(decode_output(completed.stdout))
    stderr = sanitize_text(decode_output(completed.stderr))
    classification = classify_install_result(
        started=True,
        timed_out=False,
        interrupted=False,
        returncode=completed.returncode,
        stdout=decode_output(completed.stdout),
        stderr=decode_output(completed.stderr),
    )
    return {
        "started": True,
        "timed_out": False,
        "interrupted": False,
        "returncode": completed.returncode,
        "stdout": stdout,
        "stderr": stderr,
        "classification": classification,
    }


def parse_verifier_classification(stdout: str) -> str:
    for line in (stdout or "").splitlines():
        if line.startswith("MACHINE_READABLE "):
            try:
                payload = json.loads(line[len("MACHINE_READABLE "):])
            except json.JSONDecodeError:
                return ""
            return str(payload.get("classification") or "")
    return ""


def run_lifecycle_verifier(
    state: str,
    evidence_path: str,
    evidence_sha256: str,
    state_b_evidence: str,
    run=subprocess.run,
    environ: dict[str, str] | None = None,
    failure_exit: int = EXIT_VERIFY_AFTER_COMMIT,
) -> str:
    if not LIFECYCLE_VERIFIER.is_file():
        raise WrapperError("Installation refused: the State A/B/C lifecycle verifier is not implemented.")
    assert_evidence_unchanged(evidence_path, evidence_sha256)
    command = [
        sys.executable,
        str(LIFECYCLE_VERIFIER),
        "--state",
        state,
        "--backup-evidence",
        evidence_path,
        "--evidence-sha256",
        evidence_sha256,
    ]
    if state_b_evidence:
        command.extend(["--state-b-evidence", state_b_evidence])
    try:
        completed = run(
            command,
            capture_output=True,
            timeout=INSPECT_TIMEOUT_SECONDS,
            check=False,
            env=sanitized_environment(environ, application_name=WRAPPER_APP_NAME),
            text=True,
        )
    except subprocess.TimeoutExpired as error:
        raise WrapperError("Independent lifecycle verification timed out.", EXIT_INSTALL_AMBIGUOUS) from error
    except OSError as error:
        raise WrapperError("Independent lifecycle verification could not start.", failure_exit) from error
    assert_evidence_unchanged(evidence_path, evidence_sha256)
    stdout = sanitize_text(decode_output(completed.stdout))
    if completed.returncode != 0:
        raise WrapperError("Independent lifecycle verification failed.", failure_exit)
    return stdout


def run_independent_verifier(
    expected_state: str,
    evidence_path: str,
    evidence_sha256: str,
    session_identity: dict,
    run=subprocess.run,
    environ: dict[str, str] | None = None,
    failure_exit: int = EXIT_VERIFY_AFTER_COMMIT,
    allow_classified_mismatch: bool = False,
) -> str:
    if not evidence_path:
        raise WrapperError("Installation refused: verified backup evidence is required.")
    assert_evidence_unchanged(evidence_path, evidence_sha256)
    verifier = require_independent_verifier()
    command = [
        sys.executable,
        str(verifier),
        "--expected-state",
        expected_state,
        "--backup-evidence",
        evidence_path,
        "--evidence-sha256",
        evidence_sha256,
        "--install-application-name",
        str(session_identity.get("application_name") or ""),
    ]
    if session_identity.get("backend_pid"):
        command.extend(["--install-backend-pid", str(session_identity["backend_pid"])])
    if session_identity.get("backend_start"):
        command.extend(["--install-backend-start", str(session_identity["backend_start"])])
    try:
        completed = run(
            command,
            capture_output=True,
            timeout=INSPECT_TIMEOUT_SECONDS,
            check=False,
            env=sanitized_environment(environ, application_name=WRAPPER_APP_NAME),
            text=True,
        )
    except subprocess.TimeoutExpired as error:
        raise WrapperError("Independent verification timed out.", EXIT_INSTALL_AMBIGUOUS) from error
    except OSError as error:
        raise WrapperError("Independent verification could not start.", failure_exit) from error
    assert_evidence_unchanged(evidence_path, evidence_sha256)
    stdout = sanitize_text(decode_output(completed.stdout))
    if completed.returncode != 0:
        if allow_classified_mismatch and parse_verifier_classification(stdout):
            return stdout
        raise WrapperError("Independent verification failed.", failure_exit)
    return stdout


def write_log(record: dict, log_path: Path | None = None) -> None:
    path = LOG_PATH if log_path is None else log_path
    safe_record = {
        "timestamp": record.get("timestamp") or utc_now(),
        "container": CONTAINER,
        "database": DATABASE,
        "installer_sha256": record.get("installer_sha256"),
        "backup_evidence_id": record.get("backup_evidence_id"),
        "preflight_result": record.get("preflight_result"),
        "execution_outcome": record.get("execution_outcome"),
        "independent_verification": record.get("independent_verification"),
        "mode": record.get("mode"),
    }
    line = json.dumps(safe_record, sort_keys=True) + "\n"
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("a", encoding="utf-8") as handle:
        handle.write(line)
    os.chmod(path, stat.S_IRUSR | stat.S_IWUSR)


def validate_only(
    run=subprocess.run,
    environ: dict[str, str] | None = None,
    log_path: Path | None = None,
    backup_evidence: str = "",
) -> int:
    reject_connection_overrides(os.environ if environ is None else environ)
    _, _, checksum, _ = load_verified_installer_bytes()
    identity = verify_local_docker_target(run=run, environ=environ)
    evidence_sha256 = ""
    if backup_evidence:
        backup = validate_backup_evidence(backup_evidence, "")
        evidence_sha256 = str(backup.get("_evidence_sha256") or "")
        print("Backup evidence validation succeeded.")
        print(f"Backup evidence SHA-256: {evidence_sha256}")
    write_log(
        {
            "mode": "validate",
            "installer_sha256": checksum,
            "preflight_result": "validation-only",
            "execution_outcome": "installation_not_started",
            "independent_verification": "evidence_validated" if backup_evidence else "not_run",
            "backup_evidence_sha256": evidence_sha256,
        },
        log_path=log_path,
    )
    print("Working-local installer validation-only")
    print(f"Target container: {identity['container']}")
    print(f"Installer checksum: {checksum}")
    print("Installation was not started.")
    print("Validation-only success is not installation authorization.")
    return EXIT_VALIDATION_OK


def install_mode(
    parsed: dict[str, str | bool],
    run=subprocess.run,
    environ: dict[str, str] | None = None,
    log_path: Path | None = None,
) -> int:
    reject_connection_overrides(os.environ if environ is None else environ)
    _, installer_bytes, checksum, bodies = load_verified_installer_bytes()
    identity = verify_local_docker_target(run=run, environ=environ)
    revision = load_rollout_revision()
    authorization_path = str(parsed.get("authorization_file") or "")
    try:
        revision.refuse_preparation_as_installation_authorization(authorization_path)
        revision.refuse_preparation_as_installation_authorization(str(parsed.get("preparation_evidence") or ""))
    except revision.RolloutRevisionError as error:
        raise WrapperError("Installation refused: " + str(error)) from error
    if parsed.get("preparation_evidence") and not authorization_path:
        raise WrapperError("Installation refused: preparation evidence cannot authorize execution.")
    authorization = validate_authorization(authorization_path, checksum)
    try:
        revision.validate_revision_authorization(str(parsed.get("revision_authorization_file") or ""))
        revision.validate_revision_evidence_file(str(parsed.get("revision_evidence") or ""))
        revision.historical_and_rehearsal_hashes()
    except revision.RolloutRevisionError as error:
        raise WrapperError("Installation refused: " + str(error)) from error
    evidence_path = str(parsed.get("backup_evidence") or "")
    backup = validate_backup_evidence(
        evidence_path,
        authorization["maintenance_window_id"],
    )
    if backup.get("evidence_id") != revision.BACKUP_ID:
        raise WrapperError("Installation refused: backup identity does not match the working-local revision.")
    if authorization["maintenance_window_id"] != revision.MAINTENANCE_WINDOW_ID:
        raise WrapperError("Installation refused: maintenance window does not match the working-local revision.")
    evidence_sha256 = str(backup.get("_evidence_sha256") or "")
    validate_freeze_evidence(
        str(parsed.get("freeze_evidence") or ""),
        authorization["maintenance_window_id"],
        str(backup.get("evidence_id") or ""),
    )
    state_b_path = str(parsed.get("state_b_evidence") or "")
    if not state_b_path:
        raise WrapperError("Installation refused: temporary privilege evidence is required before installer execution.")
    require_independent_verifier()
    verifier = get_verifier()
    if tuple(verifier.REQUIRED_RELATIONS) != PRESERVED_RELATIONS or tuple(verifier.OPTIONAL_RELATIONS) != OPTIONAL_RELATIONS:
        raise WrapperError("Installation refused: wrapper and verifier relation manifests disagree.")
    session_identity = {
        "application_name": installation_application_name(),
        "backend_pid": "",
        "backend_start": "",
    }
    run_existing_inspector(READINESS_SCRIPT, "READY FOR INSTALLER PREPARATION", run=run, environ=environ)
    run_existing_inspector(HISTORICAL_SCRIPT, "HISTORICAL BASELINE MATCH", run=run, environ=environ)
    try:
        run_lifecycle_verifier(
            "b",
            evidence_path,
            evidence_sha256,
            state_b_path,
            run=run,
            environ=environ,
            failure_exit=EXIT_PREREQUISITE,
        )
    except WrapperError as error:
        raise WrapperError(
            "Installation refused: live State B was not independently verified.",
            EXIT_PREREQUISITE,
        ) from error
    activity = check_unexpected_activity(
        run=run,
        environ=environ,
        application_name=session_identity["application_name"],
    )

    result = execute_verified_installer(
        installer_bytes,
        checksum,
        run=run,
        environ=environ,
        application_name=session_identity["application_name"],
    )
    classification = result["classification"]
    write_log(
        {
            "mode": "install",
            "installer_sha256": checksum,
            "backup_evidence_id": backup.get("evidence_id"),
            "preflight_result": "passed",
            "execution_outcome": classification,
            "independent_verification": "pending",
        },
        log_path=log_path,
    )
    try:
        session_state = inspect_install_session(session_identity, run=run, environ=environ)
        session_identity = session_state["identity"]
    except WrapperError:
        session_state = {"settled": False, "sessions": None, "identity": session_identity}
    if classification == "ambiguous":
        print("Installation outcome is ambiguous.")
        print("Do not retry. Do not restore automatically. Keep the maintenance window active.")
        print("Independent inspection of database state is required.")
        if session_state.get("sessions") is None:
            print("The original installation session could not be inspected.")
            return EXIT_INSTALL_AMBIGUOUS
        if session_state.get("settled") is not True:
            print("The original installation session still appears active.")
            print("The transaction outcome remains unclassified because the original session may still commit.")
            return EXIT_INSTALL_AMBIGUOUS
        print("The original installation session is no longer visible.")
        try:
            inspection = run_lifecycle_verifier(
                "inspect-b",
                evidence_path,
                evidence_sha256,
                state_b_path,
                run=run,
                environ=environ,
                failure_exit=EXIT_INSTALL_AMBIGUOUS,
            )
        except WrapperError:
            print("Independent inspection did not classify a stable State B or final state.")
            return EXIT_INSTALL_AMBIGUOUS
        discovered = inspection.splitlines()[0] if inspection else ""
        if discovered == "STATE B VERIFIED":
            print("Independently verified preserved State B after an ambiguous execution outcome.")
            print("This is not a confirmed rollback of an acknowledged failed installation.")
        elif discovered == "FINAL STATE VERIFIED":
            print("Independently verified final state after an ambiguous execution outcome.")
            print("This is not an acknowledged COMMIT.")
        else:
            print("Unexpected or mixed database state requires investigation.")
        return EXIT_INSTALL_AMBIGUOUS
    if classification == "failed_before_commit":
        if session_state.get("settled") is not True:
            print("Installation failed, but the original session is not confirmed settled.")
            print("Treat the outcome as ambiguous. Do not retry.")
            return EXIT_INSTALL_AMBIGUOUS
        try:
            run_lifecycle_verifier(
                "b",
                evidence_path,
                evidence_sha256,
                state_b_path,
                run=run,
                environ=environ,
                failure_exit=EXIT_INSTALL_AMBIGUOUS,
            )
        except WrapperError:
            print("Installation failed and rollback was not independently verified.")
            print("Treat the outcome as ambiguous. Do not retry.")
            return EXIT_INSTALL_AMBIGUOUS
        print("Installation failed before COMMIT. Rollback was independently verified against State B.")
        print("Do not retry. Do not restore automatically. Keep the maintenance window active.")
        return EXIT_INSTALL_FAILED
    if classification != "acknowledged_commit":
        print("Installation outcome is ambiguous.")
        return EXIT_INSTALL_AMBIGUOUS
    if session_state.get("settled") is not True:
        print("COMMIT was acknowledged, but the original installation session is not confirmed settled.")
        print("Do not report installation success. Keep the maintenance window active.")
        return EXIT_VERIFY_AFTER_COMMIT
    try:
        run_lifecycle_verifier(
            "installed-b",
            evidence_path,
            evidence_sha256,
            state_b_path,
            run=run,
            environ=environ,
            failure_exit=EXIT_VERIFY_AFTER_COMMIT,
        )
    except WrapperError as error:
        print("COMMIT was acknowledged, but independent verification failed or is missing.")
        print("Do not report installation success. Keep the maintenance window active.")
        write_log(
            {
                "mode": "install",
                "installer_sha256": checksum,
                "backup_evidence_id": backup.get("evidence_id"),
                "preflight_result": "passed",
                "execution_outcome": "acknowledged_commit",
                "independent_verification": "failed",
            },
            log_path=log_path,
        )
        return error.exit_code if error.exit_code != EXIT_PREREQUISITE else EXIT_VERIFY_AFTER_COMMIT
    write_log(
        {
            "mode": "install",
            "installer_sha256": checksum,
            "backup_evidence_id": backup.get("evidence_id"),
            "preflight_result": "passed",
            "execution_outcome": "acknowledged_commit",
            "independent_verification": "passed",
        },
        log_path=log_path,
    )
    print("Installation and independent verification succeeded against State B.")
    print("Temporary privilege cleanup remains a separate authorized step.")
    print("The write freeze was not released automatically.")
    print("Do not retry. Do not restore automatically. Do not resume services.")
    print(f"Other client sessions observed before install: {activity.get('other_sessions')}")
    print(f"Target container: {identity['container']}")
    return EXIT_INSTALL_VERIFIED


def main(
    argv: list[str] | None = None,
    run=subprocess.run,
    environ: dict[str, str] | None = None,
    log_path: Path | None = None,
) -> int:
    try:
        parsed = parse_arguments(sys.argv[1:] if argv is None else argv)
        if parsed["mode"] != "install":
            return validate_only(
                run=run,
                environ=environ,
                log_path=log_path,
                backup_evidence=str(parsed.get("backup_evidence") or ""),
            )
        return install_mode(parsed, run=run, environ=environ, log_path=log_path)
    except WrapperError as error:
        print("INSTALLATION NOT STARTED" if error.exit_code == EXIT_PREREQUISITE else "WRAPPER FAILED")
        print(sanitize_text(str(error)))
        return error.exit_code


if __name__ == "__main__":
    sys.exit(main())
