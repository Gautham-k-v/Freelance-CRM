#!/usr/bin/env python3
"""Independent read-only verifier for the working-local atomic-save rollout.

This verifier classifies the local Docker database postgres as postgres.
It never installs the rollout, never modifies database state, and never
accepts an alternate or rehearsal target.

Classifications:
- BASELINE PRESERVED
- FINAL STATE VERIFIED
- UNEXPECTED STATE
- INSPECTION FAILED

A baseline classification is not installation success.

Wrapper integration notes
-------------------------
install_working_local_atomic_save.py invokes this script as:
  python3 verify_working_local_atomic_save_postinstall.py
    --expected-state baseline|final|inspect
    --backup-evidence PATH
    --evidence-sha256 HEX
    --install-application-name NAME
    [--install-backend-pid PID]
    [--install-backend-start TIMESTAMP]

The wrapper treats exit code 0 as verification success and any nonzero exit
as verification failure. This verifier preserves that contract:
  0  requested expected state was exactly verified
  1  INSPECTION FAILED
  2  UNEXPECTED STATE, or the verified classification does not match --expected-state

The authoritative backup evidence schema is EVIDENCE_SCHEMA_VERSION.
Missing evidence, an unsupported schema version, or a changed evidence file
fails closed.
"""

from __future__ import annotations

import hashlib
import importlib.util
import json
import os
import re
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
SCRIPT_DIR = Path(__file__).resolve().parent
INSTALLER_FILENAME = "working_local_atomic_save_install.sql"
INSTALLER_PATH = SCRIPT_DIR / INSTALLER_FILENAME
WRAPPER_PATH = SCRIPT_DIR / "install_working_local_atomic_save.py"
REPORTED_INSTALLER_SHA256 = "c43e3b4957e53f97cc7314c25c11bfe32c33e5736ee71627498071ff53fdd558"
INSTALL_APP_NAME = "working_local_atomic_save_install"
INSTALL_APP_PREFIX = "wlasi_"
VERIFY_APP_NAME = "working_local_atomic_save_verify"
BACKUP_HEADER = "WORKING-LOCAL-BACKUP-EVIDENCE"
EVIDENCE_SCHEMA_VERSION = "working-local-backup-evidence/v2"
PENDING_SCHEMA_VERSION = "working-local-backup-pending/v2"
APPLICATION_NAME_MAX_LENGTH = 63
CATALOG_SNAPSHOT_KEYS = (
    "functions",
    "triggers",
    "policies",
    "rls",
    "columns",
    "constraints",
    "indexes",
    "table_acls",
    "column_acls",
    "sequences",
)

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

EXIT_VERIFIED = 0
EXIT_INSPECTION_FAILED = 1
EXIT_UNEXPECTED_STATE = 2

BASELINE_PRESERVED = "BASELINE PRESERVED"
FINAL_STATE_VERIFIED = "FINAL STATE VERIFIED"
UNEXPECTED_STATE = "UNEXPECTED STATE"
INSPECTION_FAILED = "INSPECTION FAILED"

REQUIRED_EVIDENCE_FIELDS = (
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
WRAPPER_BACKUP_REQUIRED_FIELDS = REQUIRED_EVIDENCE_FIELDS
REQUIRED_VERIFIER_EVIDENCE_FIELDS = REQUIRED_EVIDENCE_FIELDS
STORAGE_BACKUP_MODES = (
    "file_bytes_backed_up",
    "verified_absence_of_stored_files",
)

BASELINE_SIGNATURES = (
    "public.reassign_project_client(text,uuid)",
    "public.reassign_project_client_expected(text,uuid,uuid)",
    "public.clear_project_client(text,uuid)",
    "public.revoke_project_access(text,uuid,boolean)",
    "public.projects_guard_client_eligibility()",
)
FINAL_SIGNATURES = BASELINE_SIGNATURES + (
    "public.save_project_atomic(text,uuid,text,uuid,uuid,text,uuid,text,integer,numeric,text,text,date,date,text)",
)
APPROVED_FUNCTION_NAMES = (
    "reassign_project_client",
    "reassign_project_client_expected",
    "clear_project_client",
    "revoke_project_access",
    "projects_guard_client_eligibility",
    "save_project_atomic",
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
    "public.save_project_atomic(text,uuid,text,uuid,uuid,text,uuid,text,integer,numeric,text,text,date,date,text)": [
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
    ],
}
FINAL_COMMENTS = {
    "public.projects_guard_client_eligibility()":
        "Allows a null or unchanged project client. A new client must be a visible profile with role client and status active. The target profile is locked FOR SHARE until the transaction ends.",
    "public.reassign_project_client(text,uuid)":
        "Moves one project client in a single transaction. Locks the project, then the involved profiles FOR SHARE in ascending UUID order. Deletes the previous client project grant, deletes that user's assignment only when the locked role is client, and clears developer_user_id only when it is the previous client. A same-client request keeps a historical association and restores a missing grant only for an active client.",
    "public.reassign_project_client_expected(text,uuid,uuid)":
        "Reassigns one project client when the locked client matches the expected id. A mismatch raises before any change. A match calls reassign_project_client in the same transaction.",
    "public.clear_project_client(text,uuid)":
        "Clears one project client in a single transaction when the locked client matches the expected id. Locks the previous profile FOR SHARE, deletes that user's project grant, deletes the assignment only when the locked role is client, and clears developer_user_id only when it is that client.",
    "public.revoke_project_access(text,uuid,boolean)":
        "Active admin revocation of one user on one project. When remove_assignment is true, that user's assignment is removed and only that user's tasks on that project are unassigned.",
    "public.save_project_atomic(text,uuid,text,uuid,uuid,text,uuid,text,integer,numeric,text,text,date,date,text)":
        "Active-admin atomic project save. Unchanged client or employer intents keep the locked database association. Intentional client changes compare the expected client, then call reassign_project_client_expected or clear_project_client. Intentional employer changes compare the expected employer and require an active employer account for a new association. Ordinary fields are allowlisted. The function does not write client_user_id, progress, developer_user_id, assigned_to, id, or created_at, and it does not delete leftover employer grants.",
}
EXPECTED_TRIGGER_DEFINITIONS = (
    "CREATE TRIGGER projects_guard_client_eligibility BEFORE INSERT OR UPDATE OF client_user_id ON public.projects FOR EACH ROW EXECUTE FUNCTION public.projects_guard_client_eligibility()",
    "CREATE TRIGGER projects_guard_client_eligibility BEFORE INSERT OR UPDATE OF client_user_id ON public.projects FOR EACH ROW EXECUTE PROCEDURE public.projects_guard_client_eligibility()",
    "CREATE TRIGGER projects_guard_client_eligibility BEFORE INSERT OR UPDATE OF client_user_id ON projects FOR EACH ROW EXECUTE FUNCTION projects_guard_client_eligibility()",
    "CREATE TRIGGER projects_guard_client_eligibility BEFORE INSERT OR UPDATE OF client_user_id ON projects FOR EACH ROW EXECUTE PROCEDURE projects_guard_client_eligibility()",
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
REQUIRED_RELATIONS = (
    "auth.users",
    "auth.identities",
    "auth.sessions",
    "auth.refresh_tokens",
    "public.users",
    "public.profiles",
    "public.projects",
    "public.access_grants",
    "public.project_assignments",
    "public.tasks",
    "public.clients",
    "public.employees",
    "public.employers",
    "public.leads",
    "public.project_milestones",
    "public.project_updates",
    "public.project_messages",
    "public.project_message_reads",
    "public.task_updates",
    "public.invoices",
    "public.invoice_items",
    "public.invoice_payments",
    "public.expenses",
    "public.salary_records",
    "public.payments",
    "public.notifications",
    "public.notification_email_status",
    "public.email_outbox",
    "public.workspace_settings",
    "public.rate_limit_counters",
    "public.project_github_connections",
    "public.project_github_activity",
    "storage.buckets",
    "storage.objects",
)
OPTIONAL_RELATIONS = (
    "auth.mfa_amr_claims",
    "auth.mfa_challenges",
    "auth.mfa_factors",
    "auth.mfa_recovery_code_sets",
    "auth.mfa_recovery_codes",
    "auth.oauth_authorizations",
    "auth.oauth_consents",
    "auth.one_time_tokens",
    "auth.audit_log_entries",
    "auth.webauthn_challenges",
    "auth.webauthn_credentials",
    "auth.scim_users",
    "auth.flow_state",
    "storage.s3_multipart_uploads",
    "storage.s3_multipart_uploads_parts",
    "storage.prefixes",
    "storage.migrations",
)
AUTH_RELATIONS = tuple(name for name in REQUIRED_RELATIONS + OPTIONAL_RELATIONS if name.startswith("auth."))
STORAGE_RELATIONS = tuple(name for name in REQUIRED_RELATIONS + OPTIONAL_RELATIONS if name.startswith("storage."))
APPLICATION_RELATIONS = tuple(
    name for name in REQUIRED_RELATIONS + OPTIONAL_RELATIONS if name.startswith("public.")
)
PROFILE_FK_NAME = "access_grants_profile_user_id_fkey"
PROFILE_FK_DEFINITION = "FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE"
PROFILE_FK_TYPE = "f"
PROFILE_FK_SOURCE_SCHEMA = "public"
PROFILE_FK_SOURCE_TABLE = "access_grants"
PROFILE_FK_SOURCE_COLUMN = "user_id"
PROFILE_FK_REFERENCED_SCHEMA = "public"
PROFILE_FK_REFERENCED_TABLE = "profiles"
PROFILE_FK_REFERENCED_COLUMN = "id"
PROFILE_FK_MATCH_TYPE = "s"
PROFILE_FK_DELETE_ACTION = "c"
PROFILE_FK_UPDATE_ACTION = "a"
PROFILE_FK_STRUCTURED_FIELDS = (
    "constraint_type",
    "source_schema",
    "source_table",
    "referenced_schema",
    "referenced_table",
    "source_column_count",
    "referenced_column_count",
    "match_type",
)


class VerificationError(Exception):
    def __init__(self, message: str, classification: str = INSPECTION_FAILED):
        super().__init__(message)
        self.classification = classification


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


def sql_literal(value: str) -> str:
    return "'" + str(value).replace("'", "''") + "'"


TRUSTED_RELATION_RE = re.compile(r"^[a-z_][a-z0-9_]*\.[a-z_][a-z0-9_]*$")
TRUSTED_IDENT_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*$")


def quote_ident(name: str) -> str:
    if not TRUSTED_IDENT_RE.fullmatch(name or ""):
        raise VerificationError("Inspection refused: unsafe SQL identifier.")
    return '"' + name.replace('"', '""') + '"'


def trusted_relation_name(name: str) -> str:
    if name not in REQUIRED_RELATIONS and name not in OPTIONAL_RELATIONS:
        raise VerificationError("Inspection refused: relation identifier is not in the trusted manifest.")
    if not TRUSTED_RELATION_RE.fullmatch(name):
        raise VerificationError("Inspection refused: unsafe SQL identifier.")
    return name


def quote_relation(name: str) -> str:
    trusted_relation_name(name)
    schema_name, table_name = name.split(".", 1)
    return quote_ident(schema_name) + "." + quote_ident(table_name)


def validate_application_name(value: str, *, required: bool = False) -> str:
    name = str(value or "")
    if not name:
        if required:
            raise VerificationError("Inspection refused: --install-application-name is required.")
        return ""
    if len(name) > APPLICATION_NAME_MAX_LENGTH:
        raise VerificationError("Inspection refused: installation application_name exceeds the PostgreSQL limit.")
    if not re.fullmatch(r"[A-Za-z0-9_]+", name):
        raise VerificationError("Inspection refused: installation application_name is malformed.")
    return name


def parse_arguments(argv: list[str]) -> dict[str, str]:
    parsed = {
        "expected_state": "",
        "backup_evidence": "",
        "evidence_sha256": "",
        "install_application_name": "",
        "install_backend_pid": "",
        "install_backend_start": "",
    }
    allowed = {
        "--expected-state",
        "--backup-evidence",
        "--evidence-sha256",
        "--install-application-name",
        "--install-backend-pid",
        "--install-backend-start",
    }
    forbidden = {
        "--container", "--host", "--database", "--user", "--db", "--target",
        "--rehearsal", "--socket", "-h", "-d", "-U", "-p",
    }
    index = 0
    while index < len(argv):
        token = argv[index]
        option = token.split("=", 1)[0]
        if token in forbidden or option in forbidden:
            raise VerificationError("Inspection refused: container, host, database, and user overrides are not accepted.")
        if option in allowed:
            if "=" in token:
                value = token.split("=", 1)[1]
            else:
                index += 1
                if index >= len(argv):
                    raise VerificationError(f"Inspection refused: {option} requires a value.")
                value = argv[index]
            if not value or value.startswith("-"):
                raise VerificationError(f"Inspection refused: {option} requires a value.")
            parsed[option[2:].replace("-", "_")] = value
            index += 1
            continue
        raise VerificationError("Inspection refused: unrecognized argument. Target overrides are not accepted.")
    if parsed["expected_state"] not in {"baseline", "final", "inspect"}:
        raise VerificationError("Inspection refused: --expected-state must be baseline, final, or inspect.")
    if not parsed["backup_evidence"]:
        raise VerificationError("Inspection refused: --backup-evidence is required.")
    parsed["install_application_name"] = validate_application_name(
        parsed["install_application_name"],
        required=True,
    )
    if parsed["install_backend_pid"] and not re.fullmatch(r"[0-9]+", parsed["install_backend_pid"]):
        raise VerificationError("Inspection refused: installation backend PID is malformed.")
    return parsed


def reject_connection_overrides(environ: dict[str, str]) -> None:
    present = [name for name in CONNECTION_OVERRIDE_VARS if environ.get(name)]
    if present:
        raise VerificationError(
            "Inspection refused: connection override environment variables are set: " + ", ".join(present)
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
    env["PGAPPNAME"] = VERIFY_APP_NAME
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


def verify_local_docker_target(run=subprocess.run, environ=None) -> dict[str, str]:
    env = os.environ if environ is None else environ
    docker_host = env.get("DOCKER_HOST", "")
    if docker_host and not docker_endpoint_is_local(docker_host):
        raise VerificationError("Inspection refused: DOCKER_HOST is not a local Docker endpoint.")
    if DATABASE == FORBIDDEN_DATABASE:
        raise VerificationError("Inspection refused: disposable database target is forbidden.")
    try:
        context = run_command(
            ["docker", "context", "inspect", "--format", "{{.Endpoints.docker.Host}}"],
            run=run,
            timeout=DOCKER_TIMEOUT_SECONDS,
            environ=environ,
        )
    except subprocess.TimeoutExpired as error:
        raise VerificationError("Docker context inspection timed out.") from error
    except OSError as error:
        raise VerificationError("Docker context inspection could not start.") from error
    if context.returncode != 0:
        raise VerificationError("Docker context inspection failed.")
    endpoint = decode_output(context.stdout).strip()
    if not docker_endpoint_is_local(endpoint):
        raise VerificationError("Inspection refused: the active Docker context is not local.")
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
        raise VerificationError("Docker container inspection timed out.") from error
    except OSError as error:
        raise VerificationError("Docker container inspection could not start.") from error
    if inspected.returncode != 0:
        raise VerificationError("The required local Docker container is not available.")
    parts = decode_output(inspected.stdout).strip().split("|")
    if len(parts) != 5:
        raise VerificationError("Docker container identity could not be verified.")
    name, container_id, running, status, image = parts
    if name.lstrip("/") != CONTAINER or not container_id.strip():
        raise VerificationError("Inspection refused: Docker container identity did not match.")
    if running.strip().lower() != "true":
        raise VerificationError("Inspection refused: the expected PostgreSQL container is not running.")
    image_lower = image.lower()
    if "postgres" not in image_lower and "supabase" not in image_lower:
        raise VerificationError("Inspection refused: the container image is not the expected PostgreSQL image.")
    return {"container": CONTAINER, "container_id": container_id.strip(), "status": status.strip(), "image": image.strip()}


def wrapper_approved_checksum() -> str:
    if not WRAPPER_PATH.is_file():
        raise VerificationError("The execution wrapper source is missing.")
    text = WRAPPER_PATH.read_text(encoding="utf-8")
    match = re.search(r'APPROVED_INSTALLER_SHA256\s*=\s*"([0-9a-f]{64})"', text)
    if not match:
        raise VerificationError("The execution wrapper does not declare an approved installer checksum.")
    checksum = match.group(1)
    if checksum != REPORTED_INSTALLER_SHA256:
        raise VerificationError("The wrapper installer checksum does not match the reported approved checksum.")
    return checksum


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


def load_revision_module():
    path = SCRIPT_DIR / "installer_revision.py"
    spec = importlib.util.spec_from_file_location("installer_revision", path)
    if spec is None or spec.loader is None:
        raise VerificationError("The installer revision validator could not be loaded.")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def load_verified_installer() -> tuple[bytes, str, dict[str, dict[str, str]]]:
    approved = wrapper_approved_checksum()
    if approved != REPORTED_INSTALLER_SHA256:
        raise VerificationError("The wrapper installer checksum does not match the reported approved checksum.")
    if not INSTALLER_PATH.is_file() or INSTALLER_PATH.name != INSTALLER_FILENAME:
        raise VerificationError("The approved installer file is missing.")
    installer_bytes = INSTALLER_PATH.read_bytes()
    checksum = sha256_bytes(installer_bytes)
    if checksum != approved:
        revision = load_revision_module()
        try:
            identity = revision.resolve_live_installer_identity(INSTALLER_PATH)
        except revision.InstallerRevisionError as error:
            raise VerificationError(str(error)) from error
        if identity["execution_installer_sha256"] != checksum:
            raise VerificationError("Installer checksum does not match the approved checksum.")
        if identity["historical_installer_sha256"] != approved:
            raise VerificationError("Historical installer checksum does not match the approved installer.")
    text = installer_bytes.decode("utf-8")
    bodies = {
        "baseline": extract_installer_bodies(text, "baseline"),
        "final": extract_installer_bodies(text, "final"),
    }
    missing_baseline = [signature for signature in BASELINE_SIGNATURES if signature not in bodies["baseline"]]
    missing_final = [signature for signature in FINAL_SIGNATURES if signature not in bodies["final"]]
    if missing_baseline or missing_final:
        raise VerificationError("The approved installer is missing expected function bodies.")
    return installer_bytes, checksum, bodies


def parse_timestamp(value: str, label: str) -> datetime:
    try:
        parsed = datetime.fromisoformat(str(value).replace("Z", "+00:00"))
    except ValueError as error:
        raise VerificationError(f"{label} is malformed.") from error
    if parsed.tzinfo is None:
        raise VerificationError(f"{label} must include a timezone.")
    return parsed


def validate_artifact(path_text: str, expected_sha256: str, expected_size: str, label: str) -> None:
    path = Path(path_text)
    if not path.is_file():
        raise VerificationError(f"{label} artifact is missing.")
    size = path.stat().st_size
    if size <= 0:
        raise VerificationError(f"{label} artifact is empty.")
    try:
        declared_size = int(expected_size)
    except ValueError as error:
        raise VerificationError(f"{label} size is malformed.") from error
    if size != declared_size:
        raise VerificationError(f"{label} size does not match the evidence.")
    if sha256_file(path) != str(expected_sha256).lower():
        raise VerificationError(f"{label} checksum does not match the evidence.")


def relation_group(relation_name: str) -> str:
    if relation_name.startswith("auth."):
        return "auth"
    if relation_name.startswith("storage."):
        return "storage"
    if relation_name.startswith("public."):
        return "application"
    raise VerificationError(f"Relation identifier is not in an approved group: {relation_name}")


def group_fingerprints(fingerprints: dict, group: str) -> dict:
    return {name: fingerprints[name] for name in sorted(fingerprints) if relation_group(name) == group}


def split_fingerprint(fingerprints: dict, prefixes: tuple[str, ...]) -> str:
    subset = {name: fingerprints[name] for name in sorted(fingerprints) if name.startswith(prefixes)}
    return canonical_sha256(subset)


def catalog_fingerprint_from_snapshot(snapshot: dict) -> str:
    return canonical_sha256(snapshot)


def data_fingerprint_from_relations(fingerprints: dict) -> str:
    return canonical_sha256(fingerprints)


def validate_relation_fingerprint_entry(name: str, entry: object) -> None:
    if not isinstance(entry, dict):
        raise VerificationError(f"Relation fingerprint for {name} is malformed.")
    if not isinstance(entry.get("row_count"), int) or entry.get("row_count") < 0:
        raise VerificationError(f"Relation row count for {name} is malformed.")
    fingerprint = entry.get("fingerprint")
    if not isinstance(fingerprint, str) or not re.fullmatch(r"[0-9a-f]{32}", fingerprint):
        raise VerificationError(f"Relation fingerprint for {name} is malformed.")


def validate_sequence_state(sequence_state: object) -> None:
    if not isinstance(sequence_state, dict) or not sequence_state:
        raise VerificationError("Backup sequence state is malformed.")
    for name, entry in sequence_state.items():
        if not isinstance(name, str) or "." not in name:
            raise VerificationError("Backup sequence identifier is malformed.")
        if not isinstance(entry, dict):
            raise VerificationError(f"Sequence state for {name} is malformed.")
        if not isinstance(entry.get("last_value"), int) or not isinstance(entry.get("is_called"), bool):
            raise VerificationError(f"Sequence state for {name} is malformed.")


DATABASE_METADATA_CORE_KEYS = (
    "database", "owner", "encoding", "collate", "ctype", "locale_provider",
    "locale", "icu_locale", "icu_rules", "collversion", "tablespace", "connection_limit",
    "privileges", "database_privileges", "database_settings", "role_database_settings",
)


def database_metadata_core(metadata: dict) -> dict:
    return {key: metadata.get(key) for key in DATABASE_METADATA_CORE_KEYS}


def database_metadata_fingerprint(metadata: object) -> str:
    if not isinstance(metadata, dict):
        raise VerificationError("Database metadata is malformed.")
    return canonical_sha256(database_metadata_core(metadata))


def extension_fingerprint(inventory: object) -> str:
    validate_extension_inventory(inventory)
    return canonical_sha256(inventory)


def validate_extension_inventory(inventory: object) -> list[dict]:
    if not isinstance(inventory, list) or not inventory:
        raise VerificationError("Extension inventory is missing or malformed.")
    names = []
    for entry in inventory:
        if not isinstance(entry, dict):
            raise VerificationError("Extension inventory entry is malformed.")
        for key in ("name", "version", "schema", "owner"):
            if not entry.get(key):
                raise VerificationError("Extension inventory entry is incomplete.")
        names.append(entry["name"])
    if names != sorted(names) or len(names) != len(set(names)):
        raise VerificationError("Extension inventory is not uniquely ordered.")
    return inventory


def load_database_metadata_artifact(
    path_text: str,
    *,
    evidence_id: str = "",
    maintenance_window_id: str = "",
) -> dict:
    path = Path(path_text)
    if path.is_symlink() or not path.is_file():
        raise VerificationError("Database metadata artifact is missing.")
    mode = path.stat().st_mode & 0o777
    if mode != 0o600:
        raise VerificationError("Database metadata artifact permissions are not 0600.")
    try:
        payload = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise VerificationError("Database metadata artifact is malformed.") from error
    if not isinstance(payload, dict):
        raise VerificationError("Database metadata artifact is malformed.")
    required = (
        "database", "owner", "encoding", "collate", "ctype", "locale_provider",
        "database_settings", "role_database_settings",
        "source_container", "source_database", "maintenance_window_id", "evidence_id",
    )
    missing = [name for name in required if payload.get(name) in (None, "")]
    if missing:
        raise VerificationError("Database metadata artifact is incomplete: " + ", ".join(missing))
    if payload.get("database") != DATABASE or payload.get("source_database") != DATABASE:
        raise VerificationError("Database metadata artifact is not for postgres.")
    if payload.get("source_container") != CONTAINER:
        raise VerificationError("Database metadata artifact is not for the working-local database.")
    if evidence_id and payload.get("evidence_id") != evidence_id:
        raise VerificationError("Database metadata artifact is not bound to the backup identity.")
    if maintenance_window_id and payload.get("maintenance_window_id") != maintenance_window_id:
        raise VerificationError("Database metadata artifact is not bound to the maintenance window.")
    if not isinstance(payload.get("database_settings"), list) or not isinstance(payload.get("role_database_settings"), list):
        raise VerificationError("Database metadata settings are malformed.")
    return payload


def public_database_metadata_summary(metadata: dict) -> dict:
    settings = metadata.get("database_settings") or []
    names = []
    for item in settings:
        text = str(item)
        names.append(text.split("=", 1)[0])
    role_settings = []
    for entry in metadata.get("role_database_settings") or []:
        role_settings.append({
            "role": entry.get("role"),
            "setting_names": [str(item).split("=", 1)[0] for item in (entry.get("settings") or [])],
        })
    return {
        "database": metadata.get("database"),
        "owner": metadata.get("owner"),
        "encoding": metadata.get("encoding"),
        "collate": metadata.get("collate"),
        "ctype": metadata.get("ctype"),
        "locale_provider": metadata.get("locale_provider"),
        "locale": metadata.get("locale"),
        "setting_names": names,
        "role_database_setting_names": role_settings,
    }


def validate_catalog_snapshot(snapshot: object) -> None:
    if not isinstance(snapshot, dict):
        raise VerificationError("Backup catalog snapshot is malformed.")
    missing = [key for key in CATALOG_SNAPSHOT_KEYS if key not in snapshot]
    if missing:
        raise VerificationError("Backup catalog snapshot is incomplete: " + ", ".join(missing))
    for key in CATALOG_SNAPSHOT_KEYS:
        if not isinstance(snapshot.get(key), list):
            raise VerificationError(f"Backup catalog snapshot field {key} is malformed.")


def validate_manifest(manifest: object, fingerprints: dict) -> list[str]:
    if not isinstance(manifest, list) or not manifest:
        raise VerificationError("Backup table manifest is malformed.")
    if any(not isinstance(name, str) or "." not in name for name in manifest):
        raise VerificationError("Backup table manifest contains a malformed relation identifier.")
    if len(manifest) != len(set(manifest)):
        raise VerificationError("Backup table manifest contains duplicate relation identifiers.")
    allowed = set(REQUIRED_RELATIONS) | set(OPTIONAL_RELATIONS)
    unknown = [name for name in manifest if name not in allowed]
    if unknown:
        raise VerificationError("Backup table manifest contains an unexpected relation: " + ", ".join(unknown))
    missing_required = [name for name in REQUIRED_RELATIONS if name not in manifest]
    if missing_required:
        raise VerificationError("Backup table manifest is missing required relations: " + ", ".join(missing_required))
    if sorted(fingerprints) != sorted(manifest):
        raise VerificationError("Backup relation fingerprints do not match the backup table manifest.")
    groups = {"application": [], "auth": [], "storage": []}
    for name in manifest:
        groups[relation_group(name)].append(name)
    if set(groups["application"]) & set(groups["auth"]) or set(groups["application"]) & set(groups["storage"]) or set(groups["auth"]) & set(groups["storage"]):
        raise VerificationError("Required relation groups overlap incorrectly.")
    return list(manifest)


def load_semantic_evidence_module():
    path = SCRIPT_DIR / "restore_semantic_evidence.py"
    spec = importlib.util.spec_from_file_location("restore_semantic_evidence", path)
    if spec is None or spec.loader is None:
        raise VerificationError("Restore semantic evidence validator is missing.")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def load_evidence_bytes(path_text: str, expected_sha256: str = "") -> tuple[bytes, str]:
    if not path_text:
        raise VerificationError("Verified backup evidence is required for classification.")
    evidence_path = Path(path_text)
    if evidence_path.is_symlink() or not evidence_path.is_file():
        raise VerificationError("Backup evidence file is missing.")
    evidence_bytes = evidence_path.read_bytes()
    actual = sha256_bytes(evidence_bytes)
    if expected_sha256 and actual != expected_sha256.lower():
        raise VerificationError("Backup evidence file changed after validation.")
    return evidence_bytes, actual


def validate_backup_evidence(
    path_text: str,
    installer_checksum: str,
    expected_sha256: str = "",
    maintenance_window_id: str = "",
) -> dict:
    evidence_bytes, actual_sha256 = load_evidence_bytes(path_text, expected_sha256)
    try:
        payload = json.loads(evidence_bytes.decode("utf-8"))
    except (UnicodeDecodeError, json.JSONDecodeError) as error:
        raise VerificationError("Backup evidence is malformed.") from error
    if not isinstance(payload, dict) or payload.get("header") != BACKUP_HEADER:
        raise VerificationError("Backup evidence header is missing or malformed.")
    if payload.get("schema_version") != EVIDENCE_SCHEMA_VERSION:
        raise VerificationError("Backup evidence schema version is unsupported.")
    if payload.get("backup_verified") is True and not payload.get("database_backup_sha256"):
        raise VerificationError("backup_verified=true is not sufficient evidence.")
    missing = [name for name in REQUIRED_EVIDENCE_FIELDS if payload.get(name) in (None, "", [], {})]
    if missing:
        raise VerificationError("Backup evidence is incomplete: " + ", ".join(missing))
    if (
        payload["source_container"] != CONTAINER
        or payload["source_database"] != DATABASE
        or payload["source_user"] != DB_USER
    ):
        raise VerificationError("Backup evidence is not for the working-local database.")
    if payload["source_database"] == FORBIDDEN_DATABASE:
        raise VerificationError("Disposable database backup evidence is forbidden.")
    if maintenance_window_id and payload["maintenance_window_id"] != maintenance_window_id:
        raise VerificationError("Backup evidence does not match the maintenance window.")
    if payload["installer_sha256"] != installer_checksum:
        raise VerificationError("Backup evidence installer checksum does not match the approved installer.")
    source_identity = payload.get("source_identity")
    if source_identity is not None:
        if not isinstance(source_identity, dict):
            raise VerificationError("Backup source identity is malformed.")
        if (
            source_identity.get("container") != payload["source_container"]
            or source_identity.get("database") != payload["source_database"]
            or source_identity.get("user") != payload["source_user"]
        ):
            raise VerificationError("Backup source identity does not agree across evidence fields.")
    if payload.get("maintenance_window_identity") not in (None, payload["maintenance_window_id"]):
        raise VerificationError("Maintenance-window identity does not agree across evidence fields.")
    if payload["storage_backup_mode"] not in STORAGE_BACKUP_MODES:
        raise VerificationError("Storage backup mode is missing or invalid.")
    if payload["storage_integrity_verified"] is not True:
        raise VerificationError("Storage backup integrity was not verified.")
    if payload["restore_verification_status"] != "PASS" or payload["restore_verification_isolated"] is not True:
        raise VerificationError("Isolated restore verification is missing or failed.")
    created_at = parse_timestamp(str(payload["created_at"]), "Backup timestamp")
    restore_completed_at = parse_timestamp(str(payload["restore_completed_at"]), "Restore verification timestamp")
    restore = payload.get("restore_verification")
    if not isinstance(restore, dict):
        raise VerificationError("Isolated restore verification evidence is malformed.")
    if restore.get("status") != "PASS" or restore.get("isolated") is not True:
        raise VerificationError("Isolated restore verification evidence is incomplete or failed.")
    if restore.get("database_backup_sha256") != payload.get("database_backup_sha256"):
        raise VerificationError("Restore verification is not bound to the database backup artifact.")
    if restore.get("baseline_catalog_fingerprint") != payload.get("baseline_catalog_fingerprint"):
        raise VerificationError("Restore verification catalog fingerprint does not match the backup baseline.")
    if restore.get("baseline_data_fingerprint") != payload.get("baseline_data_fingerprint"):
        raise VerificationError("Restore verification data fingerprint does not match the backup baseline.")
    if restore.get("role_ownership_sha256") != payload.get("role_ownership_sha256"):
        raise VerificationError("Restore verification is not bound to the role and ownership artifact.")
    restored_database = str(restore.get("restored_database") or "")
    restored_container = str(restore.get("restored_container") or "")
    if not restored_database or not restored_container:
        raise VerificationError("Restore verification is missing the isolated restore identity.")
    if restored_database == DATABASE and restored_container == CONTAINER:
        raise VerificationError("Restore verification was not isolated from the working-local database.")
    if restored_database == FORBIDDEN_DATABASE:
        raise VerificationError("Disposable database restore verification is forbidden.")
    restore_completed_nested = parse_timestamp(str(restore.get("completed_at") or ""), "Restore verification timestamp")
    if restore_completed_nested != restore_completed_at:
        raise VerificationError("Restore verification timestamps do not agree.")
    now = datetime.now(timezone.utc)
    if created_at > now or restore_completed_at > now:
        raise VerificationError("Backup evidence timestamp is in the future.")
    if restore_completed_at < created_at:
        raise VerificationError("Restore verification predates backup creation.")
    validate_artifact(
        str(payload["database_backup_path"]),
        str(payload["database_backup_sha256"]),
        str(payload["database_backup_size_bytes"]),
        "database backup",
    )
    role_path = Path(str(payload["role_ownership_artifact_path"]))
    if not role_path.is_file() or role_path.stat().st_size <= 0:
        raise VerificationError("Role and ownership restoration artifact is missing.")
    if sha256_file(role_path) != str(payload["role_ownership_sha256"]).lower():
        raise VerificationError("Role and ownership artifact checksum does not match.")
    if payload["storage_backup_mode"] == "file_bytes_backed_up":
        for key in ("storage_backup_path", "storage_backup_sha256", "storage_backup_size_bytes"):
            if not payload.get(key):
                raise VerificationError("Storage backup evidence is incomplete.")
        validate_artifact(
            str(payload["storage_backup_path"]),
            str(payload["storage_backup_sha256"]),
            str(payload["storage_backup_size_bytes"]),
            "storage backup",
        )
    else:
        absence = payload.get("storage_absence_evidence")
        if not isinstance(absence, dict):
            raise VerificationError("Verified absence of stored files is not documented.")
        if absence.get("verified_absence") is not True or absence.get("object_count") != 0:
            raise VerificationError("Storage absence evidence is incomplete or unverified.")
        parse_timestamp(str(absence.get("verified_at") or ""), "Storage absence verification timestamp")
    fingerprints = payload["baseline_relation_fingerprints"]
    if not isinstance(fingerprints, dict):
        raise VerificationError("Backup relation fingerprints are malformed.")
    for name, entry in fingerprints.items():
        validate_relation_fingerprint_entry(name, entry)
    validate_manifest(payload["baseline_table_manifest"], fingerprints)
    validate_sequence_state(payload["baseline_sequence_state"])
    validate_catalog_snapshot(payload["baseline_catalog_snapshot"])
    if payload["baseline_catalog_fingerprint"] != catalog_fingerprint_from_snapshot(payload["baseline_catalog_snapshot"]):
        raise VerificationError("Catalog fingerprint does not match the catalog snapshot.")
    if payload["baseline_data_fingerprint"] != data_fingerprint_from_relations(fingerprints):
        raise VerificationError("Data fingerprint does not match the complete relation fingerprints.")
    if payload["baseline_application_fingerprint"] != canonical_sha256(group_fingerprints(fingerprints, "application")):
        raise VerificationError("Application fingerprint does not match the application relation group.")
    if payload["baseline_auth_fingerprint"] != canonical_sha256(group_fingerprints(fingerprints, "auth")):
        raise VerificationError("Auth fingerprint does not match the Auth relation group.")
    if payload["baseline_storage_fingerprint"] != canonical_sha256(group_fingerprints(fingerprints, "storage")):
        raise VerificationError("Storage fingerprint does not match the storage relation group.")
    validate_artifact(
        str(payload["database_metadata_artifact_path"]),
        str(payload["database_metadata_sha256"]),
        str(payload["database_metadata_size_bytes"]),
        "database metadata",
    )
    metadata = load_database_metadata_artifact(
        str(payload["database_metadata_artifact_path"]),
        evidence_id=str(payload.get("evidence_id") or ""),
        maintenance_window_id=str(payload.get("maintenance_window_id") or ""),
    )
    if database_metadata_fingerprint(metadata) != payload.get("baseline_database_metadata_fingerprint"):
        raise VerificationError("Database metadata fingerprint does not match the metadata artifact.")
    restore_metadata_sha = (payload.get("restore_verification") or {}).get("database_metadata_sha256")
    if restore_metadata_sha != payload.get("database_metadata_sha256"):
        raise VerificationError("Restore verification is not bound to the database metadata artifact.")
    validate_extension_inventory(payload["baseline_extension_inventory"])
    if payload["baseline_extension_fingerprint"] != extension_fingerprint(payload["baseline_extension_inventory"]):
        raise VerificationError("Extension fingerprint does not match the captured extension inventory.")
    semantic_path = Path(str(payload["restore_semantic_evidence_path"]))
    if semantic_path.is_symlink() or not semantic_path.is_file():
        raise VerificationError("Restore semantic evidence is missing.")
    if semantic_path.stat().st_size != int(payload["restore_semantic_evidence_size_bytes"]):
        raise VerificationError("Restore semantic evidence size does not match.")
    semantic_module = load_semantic_evidence_module()
    try:
        semantic_module.validate_semantic_evidence_file(
            str(semantic_path),
            str(payload["restore_semantic_evidence_sha256"]),
            payload,
        )
    except semantic_module.SemanticEvidenceError as error:
        raise VerificationError("Restore semantic evidence is invalid: " + str(error)) from error
    restore_raw_catalog = restore.get("restored_raw_catalog_fingerprint")
    restore_raw_metadata = restore.get("restored_raw_database_metadata_fingerprint")
    if not restore_raw_catalog or not restore_raw_metadata:
        raise VerificationError("Restore verification is missing restored raw fingerprints.")
    if restore.get("raw_catalog_fingerprint_match") not in (True, False) or restore.get("raw_database_metadata_fingerprint_match") not in (True, False):
        raise VerificationError("Restore verification raw match flags are missing.")
    if restore_raw_catalog == payload.get("baseline_catalog_fingerprint"):
        if restore.get("raw_catalog_fingerprint_match") is not True:
            raise VerificationError("Restore verification raw catalog match flag is inconsistent.")
    elif restore.get("raw_catalog_fingerprint_match") is not False:
        raise VerificationError("Restore verification reported a raw catalog mismatch as an exact match.")
    if restore_raw_metadata == payload.get("baseline_database_metadata_fingerprint"):
        if restore.get("raw_database_metadata_fingerprint_match") is not True:
            raise VerificationError("Restore verification raw metadata match flag is inconsistent.")
    elif restore.get("raw_database_metadata_fingerprint_match") is not False:
        raise VerificationError("Restore verification reported a raw metadata mismatch as an exact match.")
    payload["_evidence_sha256"] = actual_sha256
    return payload


def fingerprint_select(relation_name: str) -> str:
    quoted = quote_relation(relation_name)
    return (
        "SELECT '{relation}' AS relation_name, count(*)::bigint AS row_count, "
        "md5(coalesce(string_agg(md5(pg_catalog.row_to_json(src)::text), '' "
        "ORDER BY md5(pg_catalog.row_to_json(src)::text), pg_catalog.row_to_json(src)::text), '')) AS fingerprint "
        "FROM {quoted} AS src"
    ).format(relation=relation_name, quoted=quoted)


def discovery_sql() -> str:
    required = ", ".join(sql_literal(name) for name in REQUIRED_RELATIONS)
    optional = ", ".join(sql_literal(name) for name in OPTIONAL_RELATIONS)
    return f"""
SELECT json_build_object(
  'required', (
    SELECT json_object_agg(relation_name, pg_catalog.to_regclass(relation_name) IS NOT NULL)
    FROM unnest(ARRAY[{required}]) AS relation_name
  ),
  'optional', (
    SELECT json_object_agg(relation_name, pg_catalog.to_regclass(relation_name) IS NOT NULL)
    FROM unnest(ARRAY[{optional}]) AS relation_name
  )
);
"""


def parse_discovery_payload(payload: object) -> tuple[list[str], list[str]]:
    if not isinstance(payload, dict):
        raise VerificationError("Relation discovery returned an unexpected payload.")
    required = payload.get("required") or {}
    optional = payload.get("optional") or {}
    if not isinstance(required, dict) or not isinstance(optional, dict):
        raise VerificationError("Relation discovery returned a malformed payload.")
    missing_required = [name for name in REQUIRED_RELATIONS if required.get(name) is not True]
    if missing_required:
        raise VerificationError("Required relation is missing: " + ", ".join(missing_required))
    present_optional = [name for name in OPTIONAL_RELATIONS if optional.get(name) is True]
    for name in list(required) + list(optional):
        trusted_relation_name(name)
    return list(REQUIRED_RELATIONS), present_optional


def inspection_sql(
    install_application_name: str = "",
    present_optional: list[str] | tuple[str, ...] | None = None,
    *,
    wrap_transaction: bool = True,
) -> str:
    required_union = " UNION ALL ".join(fingerprint_select(name) for name in REQUIRED_RELATIONS)
    present = tuple(present_optional or ())
    for name in present:
        if name not in OPTIONAL_RELATIONS:
            raise VerificationError("Inspection refused: optional relation is not in the trusted manifest.")
        trusted_relation_name(name)
    optional_parts = []
    for relation_name in OPTIONAL_RELATIONS:
        if relation_name in present:
            optional_parts.append(
                "SELECT '{relation}' AS relation_name, src.row_count, src.fingerprint, true AS present "
                "FROM ({fingerprint}) AS src".format(
                    relation=relation_name,
                    fingerprint=fingerprint_select(relation_name),
                )
            )
        else:
            optional_parts.append(
                "SELECT '{relation}' AS relation_name, NULL::bigint AS row_count, NULL::text AS fingerprint, false AS present".format(
                    relation=relation_name
                )
            )
    optional_union = " UNION ALL ".join(optional_parts)
    signatures = ", ".join("'" + signature + "'" for signature in FINAL_SIGNATURES)
    session_name = validate_application_name(install_application_name)
    session_name_sql = sql_literal(session_name or INSTALL_APP_NAME)
    prefix_sql = sql_literal(INSTALL_APP_PREFIX + "%")
    legacy_sql = sql_literal(INSTALL_APP_NAME)
    body = f"""
SELECT json_build_object(
  'identity', json_build_object(
    'database', current_database(),
    'current_user', current_user,
    'session_user', session_user,
    'transaction_read_only', current_setting('transaction_read_only'),
    'transaction_isolation', current_setting('transaction_isolation'),
    'unix_socket', pg_catalog.inet_server_addr() IS NULL AND pg_catalog.inet_client_addr() IS NULL,
    'in_recovery', pg_catalog.pg_is_in_recovery(),
    'writable_primary', NOT pg_catalog.pg_is_in_recovery()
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
        application_name = {session_name_sql}
        OR application_name LIKE {prefix_sql}
        OR application_name = {legacy_sql}
      )
  ),
  'required_relations_present', (
    SELECT json_object_agg(relation_name, pg_catalog.to_regclass(relation_name) IS NOT NULL)
    FROM unnest(ARRAY[{", ".join("'" + name + "'" for name in REQUIRED_RELATIONS)}]) AS relation_name
  ),
  'functions', (
    SELECT coalesce(json_agg(json_build_object(
      'signature', n.nspname || '.' || p.proname || '(' || pg_catalog.replace(pg_catalog.oidvectortypes(p.proargtypes), ' ', '') || ')',
      'name', n.nspname || '.' || p.proname,
      'owner', pg_catalog.pg_get_userbyid(p.proowner),
      'argument_names', p.proargnames,
      'return_type', pg_catalog.pg_get_function_result(p.oid),
      'prosrc', p.prosrc,
      'definition', pg_catalog.pg_get_functiondef(p.oid),
      'comment', pg_catalog.obj_description(p.oid, 'pg_proc'),
      'security_definer', p.prosecdef,
      'volatility', p.provolatile,
      'config', p.proconfig,
      'search_path', (
        SELECT pg_catalog.btrim(pg_catalog.split_part(config_item, '=', 2))
        FROM pg_catalog.unnest(p.proconfig) AS config_item
        WHERE pg_catalog.split_part(config_item, '=', 1) = 'search_path'
        LIMIT 1
      ),
      'execute_authenticated', pg_catalog.has_function_privilege('authenticated', p.oid, 'EXECUTE'),
      'execute_anon', pg_catalog.has_function_privilege('anon', p.oid, 'EXECUTE'),
      'execute_service_role', pg_catalog.has_function_privilege('service_role', p.oid, 'EXECUTE'),
      'execute_postgres', pg_catalog.has_function_privilege('postgres', p.oid, 'EXECUTE'),
      'execute_public', EXISTS (
        SELECT 1
        FROM pg_catalog.aclexplode(COALESCE(p.proacl, pg_catalog.acldefault('f', p.proowner))) AS acl
        WHERE acl.grantee = 0 AND acl.privilege_type = 'EXECUTE'
      )
    ) ORDER BY 1), '[]'::json)
    FROM pg_catalog.pg_proc AS p
    JOIN pg_catalog.pg_namespace AS n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
  ),
  'approved_overloads', (
    SELECT count(*)
    FROM pg_catalog.pg_proc AS p
    JOIN pg_catalog.pg_namespace AS n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.proname IN (
        'reassign_project_client', 'reassign_project_client_expected', 'clear_project_client',
        'revoke_project_access', 'projects_guard_client_eligibility', 'save_project_atomic'
      )
  ),
  'save_project_atomic_overloads', (
    SELECT count(*)
    FROM pg_catalog.pg_proc AS p
    JOIN pg_catalog.pg_namespace AS n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public' AND p.proname = 'save_project_atomic'
  ),
  'progress_helpers', json_build_object(
    'apply_project_progress', EXISTS (
      SELECT 1 FROM pg_catalog.pg_proc
      WHERE oid = pg_catalog.to_regprocedure('public.apply_project_progress(integer)')
        AND prosecdef
        AND pg_catalog.pg_get_function_result(oid) = 'void'
        AND proargnames IS NOT DISTINCT FROM ARRAY['target_project_id']::text[]
    ),
    'tasks_sync_project_progress', EXISTS (
      SELECT 1 FROM pg_catalog.pg_proc
      WHERE oid = pg_catalog.to_regprocedure('public.tasks_sync_project_progress()')
        AND prosecdef
        AND pg_catalog.pg_get_function_result(oid) = 'trigger'
    ),
    'projects_guard_progress', EXISTS (
      SELECT 1 FROM pg_catalog.pg_proc
      WHERE oid = pg_catalog.to_regprocedure('public.projects_guard_progress()')
        AND pg_catalog.pg_get_function_result(oid) = 'trigger'
    ),
    'projects_guard_progress_trigger', EXISTS (
      SELECT 1 FROM pg_catalog.pg_trigger
      WHERE tgrelid = pg_catalog.to_regclass('public.projects')
        AND tgname = 'projects_guard_progress'
        AND NOT tgisinternal
        AND tgenabled <> 'D'
    )
  ),
  'eligibility_trigger', (
    SELECT json_build_object(
      'enabled', t.tgenabled,
      'definition', pg_catalog.regexp_replace(pg_catalog.btrim(pg_catalog.pg_get_triggerdef(t.oid, true)), '[[:space:]]+', ' ', 'g'),
      'nargs', t.tgnargs,
      'qual', t.tgqual::text,
      'function', fn_nsp.nspname || '.' || fn.proname,
      'tgtype', t.tgtype
    )
    FROM pg_catalog.pg_trigger AS t
    JOIN pg_catalog.pg_proc AS fn ON fn.oid = t.tgfoid
    JOIN pg_catalog.pg_namespace AS fn_nsp ON fn_nsp.oid = fn.pronamespace
    WHERE t.tgrelid = pg_catalog.to_regclass('public.projects')
      AND t.tgname = 'projects_guard_client_eligibility'
      AND NOT t.tgisinternal
  ),
  'project_columns', (
    SELECT coalesce(json_agg(a.attname ORDER BY a.attnum), '[]'::json)
    FROM pg_catalog.pg_attribute AS a
    WHERE a.attrelid = pg_catalog.to_regclass('public.projects')
      AND a.attnum > 0 AND NOT a.attisdropped
  ),
  'project_privileges', json_build_object(
    'authenticated_table_update', pg_catalog.has_table_privilege('authenticated', 'public.projects', 'UPDATE'),
    'anon_table_update', pg_catalog.has_table_privilege('anon', 'public.projects', 'UPDATE'),
    'service_role_table_update', pg_catalog.has_table_privilege('service_role', 'public.projects', 'UPDATE'),
    'public_table_update', EXISTS (
      SELECT 1 FROM pg_catalog.pg_class AS c
      CROSS JOIN LATERAL pg_catalog.aclexplode(COALESCE(c.relacl, pg_catalog.acldefault('r', c.relowner))) AS acl
      WHERE c.oid = pg_catalog.to_regclass('public.projects')
        AND acl.grantee = 0 AND acl.privilege_type = 'UPDATE'
    ),
    'public_column_update', EXISTS (
      SELECT 1 FROM pg_catalog.pg_attribute AS a
      CROSS JOIN LATERAL pg_catalog.aclexplode(a.attacl) AS acl
      WHERE a.attrelid = pg_catalog.to_regclass('public.projects')
        AND a.attacl IS NOT NULL AND acl.grantee = 0 AND acl.privilege_type = 'UPDATE'
    ),
    'anon_any_column_update', pg_catalog.has_any_column_privilege('anon', 'public.projects', 'UPDATE'),
    'service_role_any_column_update', pg_catalog.has_any_column_privilege('service_role', 'public.projects', 'UPDATE'),
    'authenticated_table_select', pg_catalog.has_table_privilege('authenticated', 'public.projects', 'SELECT'),
    'authenticated_table_insert', pg_catalog.has_table_privilege('authenticated', 'public.projects', 'INSERT'),
    'authenticated_table_delete', pg_catalog.has_table_privilege('authenticated', 'public.projects', 'DELETE'),
    'authenticated_select_name', pg_catalog.has_column_privilege('authenticated', 'public.projects', 'name', 'SELECT'),
    'authenticated_select_client_user_id', pg_catalog.has_column_privilege('authenticated', 'public.projects', 'client_user_id', 'SELECT'),
    'authenticated_select_budget', pg_catalog.has_column_privilege('authenticated', 'public.projects', 'budget', 'SELECT'),
    'authenticated_select_lead_id', pg_catalog.has_column_privilege('authenticated', 'public.projects', 'lead_id', 'SELECT'),
    'postgres_table_update', pg_catalog.has_table_privilege('postgres', 'public.projects', 'UPDATE')
  ),
  'project_column_update', (
    SELECT coalesce(json_object_agg(a.attname, pg_catalog.has_column_privilege('authenticated', 'public.projects', a.attname, 'UPDATE')), '{{}}'::json)
    FROM pg_catalog.pg_attribute AS a
    WHERE a.attrelid = pg_catalog.to_regclass('public.projects')
      AND a.attnum > 0 AND NOT a.attisdropped
  ),
  'auth_fk', (
    SELECT coalesce(json_agg(json_build_object(
      'name', con.conname,
      'validated', con.convalidated,
      'delete_action', con.confdeltype,
      'update_action', con.confupdtype,
      'definition', pg_catalog.pg_get_constraintdef(con.oid, true)
    )), '[]'::json)
    FROM pg_catalog.pg_constraint AS con
    WHERE con.conrelid = pg_catalog.to_regclass('public.access_grants')
      AND con.contype = 'f'
      AND con.confrelid = pg_catalog.to_regclass('auth.users')
  ),
  'profile_fk', (
    SELECT json_build_object(
      'name', con.conname,
      'constraint_type', con.contype,
      'validated', con.convalidated,
      'deferrable', con.condeferrable,
      'deferred', con.condeferred,
      'match_type', con.confmatchtype,
      'delete_action', con.confdeltype,
      'update_action', con.confupdtype,
      'source_schema', src_ns.nspname,
      'source_table', src_rel.relname,
      'referenced_schema', ref_ns.nspname,
      'referenced_table', ref_rel.relname,
      'source_column_count', coalesce(pg_catalog.array_length(con.conkey, 1), 0),
      'referenced_column_count', coalesce(pg_catalog.array_length(con.confkey, 1), 0),
      'source_column', (
        SELECT att.attname FROM pg_catalog.pg_attribute AS att
        WHERE att.attrelid = con.conrelid AND att.attnum = con.conkey[1]
      ),
      'referenced_column', (
        SELECT att.attname FROM pg_catalog.pg_attribute AS att
        WHERE att.attrelid = con.confrelid AND att.attnum = con.confkey[1]
      ),
      'definition', pg_catalog.pg_get_constraintdef(con.oid, true)
    )
    FROM pg_catalog.pg_constraint AS con
    JOIN pg_catalog.pg_class AS src_rel ON src_rel.oid = con.conrelid
    JOIN pg_catalog.pg_namespace AS src_ns ON src_ns.oid = src_rel.relnamespace
    LEFT JOIN pg_catalog.pg_class AS ref_rel ON ref_rel.oid = con.confrelid
    LEFT JOIN pg_catalog.pg_namespace AS ref_ns ON ref_ns.oid = ref_rel.relnamespace
    WHERE con.conname = '{PROFILE_FK_NAME}'
      AND con.conrelid = pg_catalog.to_regclass('public.access_grants')
  ),
  'profile_fk_named_count', (
    SELECT count(*)
    FROM pg_catalog.pg_constraint AS con
    WHERE con.conname = '{PROFILE_FK_NAME}'
  ),
  'profile_fk_count', (
    SELECT count(*)
    FROM pg_catalog.pg_constraint AS con
    WHERE con.conrelid = pg_catalog.to_regclass('public.access_grants')
      AND con.contype = 'f'
      AND con.confrelid = pg_catalog.to_regclass('public.profiles')
  ),
  'project_fks', json_build_object(
    'client', EXISTS (
      SELECT 1 FROM pg_catalog.pg_constraint
      WHERE conname = 'projects_client_user_id_fkey'
        AND conrelid = pg_catalog.to_regclass('public.projects')
        AND contype = 'f' AND confdeltype = 'n'
    ),
    'employer', EXISTS (
      SELECT 1 FROM pg_catalog.pg_constraint
      WHERE conname = 'projects_employer_user_id_fkey'
        AND conrelid = pg_catalog.to_regclass('public.projects')
        AND contype = 'f' AND confdeltype = 'n'
    ),
    'developer', EXISTS (
      SELECT 1 FROM pg_catalog.pg_constraint
      WHERE conname = 'projects_developer_user_id_fkey'
        AND conrelid = pg_catalog.to_regclass('public.projects')
        AND contype = 'f' AND confdeltype = 'n'
    )
  ),
  'triggers', (
    SELECT coalesce(json_agg(json_build_object(
      'schema', n.nspname,
      'table', c.relname,
      'name', t.tgname,
      'enabled', t.tgenabled,
      'internal', t.tgisinternal,
      'constraint_name', con.conname,
      'definition', pg_catalog.pg_get_triggerdef(t.oid, true)
    ) ORDER BY n.nspname, c.relname, t.tgname), '[]'::json)
    FROM pg_catalog.pg_trigger AS t
    JOIN pg_catalog.pg_class AS c ON c.oid = t.tgrelid
    JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace
    LEFT JOIN pg_catalog.pg_constraint AS con ON con.oid = t.tgconstraint
    WHERE n.nspname IN ('public', 'auth', 'storage')
  ),
  'policies', (
    SELECT coalesce(json_agg(json_build_object(
      'schema', policy_row.schemaname,
      'table', policy_row.tablename,
      'name', policy_row.policyname,
      'permissive', policy_row.permissive,
      'roles', policy_row.roles,
      'cmd', policy_row.cmd,
      'qual', policy_row.qual,
      'with_check', policy_row.with_check
    ) ORDER BY policy_row.schemaname, policy_row.tablename, policy_row.policyname), '[]'::json)
    FROM pg_catalog.pg_policies AS policy_row
    WHERE policy_row.schemaname IN ('public', 'auth', 'storage')
  ),
  'rls', (
    SELECT coalesce(json_agg(json_build_object(
      'schema', n.nspname,
      'table', c.relname,
      'rls_enabled', c.relrowsecurity,
      'rls_forced', c.relforcerowsecurity,
      'owner', pg_catalog.pg_get_userbyid(c.relowner)
    ) ORDER BY n.nspname, c.relname), '[]'::json)
    FROM pg_catalog.pg_class AS c
    JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace
    WHERE n.nspname IN ('public', 'auth', 'storage') AND c.relkind = 'r'
  ),
  'columns', (
    SELECT coalesce(json_agg(json_build_object(
      'schema', n.nspname,
      'table', c.relname,
      'column', a.attname,
      'number', a.attnum,
      'type', pg_catalog.format_type(a.atttypid, a.atttypmod),
      'not_null', a.attnotnull
    ) ORDER BY n.nspname, c.relname, a.attnum), '[]'::json)
    FROM pg_catalog.pg_attribute AS a
    JOIN pg_catalog.pg_class AS c ON c.oid = a.attrelid
    JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace
    WHERE n.nspname IN ('public', 'auth', 'storage')
      AND c.relkind = 'r' AND a.attnum > 0 AND NOT a.attisdropped
  ),
  'constraints', (
    SELECT coalesce(json_agg(json_build_object(
      'schema', n.nspname,
      'table', c.relname,
      'name', con.conname,
      'type', con.contype,
      'validated', con.convalidated,
      'deferrable', con.condeferrable,
      'deferred', con.condeferred,
      'delete_action', con.confdeltype,
      'update_action', con.confupdtype,
      'definition', pg_catalog.pg_get_constraintdef(con.oid, true)
    ) ORDER BY n.nspname, c.relname, con.conname), '[]'::json)
    FROM pg_catalog.pg_constraint AS con
    JOIN pg_catalog.pg_class AS c ON c.oid = con.conrelid
    JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace
    WHERE n.nspname IN ('public', 'auth', 'storage')
  ),
  'indexes', (
    SELECT coalesce(json_agg(json_build_object(
      'schema', n.nspname,
      'table', t.relname,
      'name', idx.relname,
      'unique', i.indisunique,
      'primary', i.indisprimary,
      'valid', i.indisvalid,
      'definition', pg_catalog.pg_get_indexdef(i.indexrelid)
    ) ORDER BY n.nspname, t.relname, idx.relname), '[]'::json)
    FROM pg_catalog.pg_index AS i
    JOIN pg_catalog.pg_class AS idx ON idx.oid = i.indexrelid
    JOIN pg_catalog.pg_class AS t ON t.oid = i.indrelid
    JOIN pg_catalog.pg_namespace AS n ON n.oid = t.relnamespace
    WHERE n.nspname IN ('public', 'auth', 'storage')
  ),
  'table_acls', (
    SELECT coalesce(json_agg(json_build_object(
      'schema', n.nspname,
      'table', c.relname,
      'acl', c.relacl::text
    ) ORDER BY n.nspname, c.relname), '[]'::json)
    FROM pg_catalog.pg_class AS c
    JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace
    WHERE n.nspname IN ('public', 'auth', 'storage') AND c.relkind = 'r'
  ),
  'column_acls', (
    SELECT coalesce(json_agg(json_build_object(
      'schema', n.nspname,
      'table', c.relname,
      'column', a.attname,
      'acl', a.attacl::text
    ) ORDER BY n.nspname, c.relname, a.attname), '[]'::json)
    FROM pg_catalog.pg_attribute AS a
    JOIN pg_catalog.pg_class AS c ON c.oid = a.attrelid
    JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace
    WHERE n.nspname IN ('public', 'auth', 'storage')
      AND c.relkind = 'r' AND a.attnum > 0 AND NOT a.attisdropped
  ),
  'sequences', (
    SELECT coalesce(json_agg(json_build_object(
      'schema', n.nspname,
      'name', c.relname,
      'last_value', (
        xpath(
          '/row/last_value/text()',
          query_to_xml(format('SELECT last_value FROM %I.%I', n.nspname, c.relname), false, true, '')
        )
      )[1]::text::bigint,
      'start_value', seq.start_value,
      'increment_by', seq.increment_by,
      'max_value', seq.max_value,
      'min_value', seq.min_value,
      'cache_size', seq.cache_size,
      'cycle', seq.cycle,
      'is_called', (
        xpath(
          '/row/is_called/text()',
          query_to_xml(format('SELECT is_called FROM %I.%I', n.nspname, c.relname), false, true, '')
        )
      )[1]::text::boolean
    ) ORDER BY n.nspname, c.relname), '[]'::json)
    FROM pg_catalog.pg_class AS c
    JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace
    JOIN pg_catalog.pg_sequences AS seq
      ON seq.schemaname = n.nspname AND seq.sequencename = c.relname
    WHERE c.relkind = 'S' AND n.nspname IN ('public', 'auth', 'storage')
  ),
  'required_fingerprints', (
    SELECT coalesce(json_object_agg(relation_name, json_build_object(
      'row_count', row_count, 'fingerprint', fingerprint
    ) ORDER BY relation_name), '{{}}'::json)
    FROM ({required_union}) AS fingerprints
  ),
  'optional_fingerprints', (
    SELECT coalesce(json_object_agg(relation_name, json_build_object(
      'present', present, 'row_count', row_count, 'fingerprint', fingerprint
    ) ORDER BY relation_name), '{{}}'::json)
    FROM ({optional_union}) AS fingerprints
  ),
  'database_metadata', (
    SELECT json_build_object(
      'database', d.datname,
      'owner', pg_catalog.pg_get_userbyid(d.datdba),
      'encoding', pg_catalog.pg_encoding_to_char(d.encoding),
      'collate', d.datcollate,
      'ctype', d.datctype,
      'locale_provider', d.datlocprovider::text,
      'locale', d.datlocale,
      'icu_locale', CASE WHEN d.datlocprovider = 'i' THEN d.datlocale ELSE NULL END,
      'icu_rules', d.daticurules,
      'collversion', d.datcollversion,
      'tablespace', t.spcname,
      'connection_limit', d.datconnlimit,
      'privileges', d.datacl::text,
      'database_privileges', (
        SELECT coalesce(json_agg(json_build_object(
          'grantee', CASE WHEN acl.grantee = 0 THEN 'PUBLIC' ELSE pg_catalog.pg_get_userbyid(acl.grantee) END,
          'privilege', acl.privilege_type,
          'grantable', acl.is_grantable
        ) ORDER BY CASE WHEN acl.grantee = 0 THEN 'PUBLIC' ELSE pg_catalog.pg_get_userbyid(acl.grantee) END, acl.privilege_type), '[]'::json)
        FROM pg_catalog.aclexplode(coalesce(d.datacl, pg_catalog.acldefault('d', d.datdba))) AS acl
      ),
      'database_settings', (
        SELECT coalesce(json_agg(cfg ORDER BY cfg), '[]'::json)
        FROM pg_catalog.pg_db_role_setting s
        CROSS JOIN LATERAL unnest(s.setconfig) AS cfg
        WHERE s.setdatabase = d.oid AND s.setrole = 0
      ),
      'role_database_settings', (
        SELECT coalesce(json_agg(json_build_object(
          'role', pg_catalog.pg_get_userbyid(s.setrole),
          'settings', s.setconfig
        ) ORDER BY pg_catalog.pg_get_userbyid(s.setrole)), '[]'::json)
        FROM pg_catalog.pg_db_role_setting s
        WHERE s.setdatabase = d.oid AND s.setrole <> 0
      )
    )
    FROM pg_catalog.pg_database d
    JOIN pg_catalog.pg_tablespace t ON t.oid = d.dattablespace
    WHERE d.datname = current_database()
  ),
  'extensions', (
    SELECT coalesce(json_agg(json_build_object(
      'name', e.extname,
      'version', e.extversion,
      'schema', n.nspname,
      'owner', pg_catalog.pg_get_userbyid(e.extowner)
    ) ORDER BY e.extname), '[]'::json)
    FROM pg_catalog.pg_extension e
    JOIN pg_catalog.pg_namespace n ON n.oid = e.extnamespace
  )
);
"""
    if not wrap_transaction:
        return body
    return (
        "BEGIN TRANSACTION ISOLATION LEVEL REPEATABLE READ READ ONLY;\n"
        "SET LOCAL statement_timeout = '30s';\n"
        "SET LOCAL lock_timeout = '5s';\n"
        + body
        + "ROLLBACK;\n"
    )


def psql_command() -> list[str]:
    return [
        "docker", "exec", "-i",
        "-e", f"PGHOST={SOCKET_DIR}",
        "-e", "PGPORT=5432",
        "-e", f"PGDATABASE={DATABASE}",
        "-e", f"PGUSER={DB_USER}",
        "-e", f"PGAPPNAME={VERIFY_APP_NAME}",
        CONTAINER,
        "psql", "-X", "-U", DB_USER, "-d", DATABASE, "-h", SOCKET_DIR,
        "-v", "ON_ERROR_STOP=1", "-v", "VERBOSITY=verbose", "-A", "-t", "-q",
    ]


def assert_read_only_sql(sql_text: str) -> None:
    if re.search(r"\b(INSERT|UPDATE|DELETE|ALTER|DROP|CREATE|TRUNCATE|GRANT|REVOKE|nextval|setval)\b", sql_text, re.I):
        for line in sql_text.splitlines():
            stripped = line.strip().upper()
            if stripped.startswith(("INSERT ", "UPDATE ", "DELETE ", "ALTER ", "DROP ", "CREATE ", "TRUNCATE ", "GRANT ", "REVOKE ")):
                raise VerificationError("Inspection SQL contains a mutating statement.")


def parse_postgres_diagnostics(stderr: str) -> dict[str, str]:
    text = sanitize_text(stderr or "")
    error = ""
    hint = ""
    detail = ""
    sqlstate = ""
    for line in text.splitlines():
        stripped = line.strip()
        upper = stripped.upper()
        if upper.startswith("ERROR:"):
            error = stripped.split(":", 1)[1].strip()
        elif upper.startswith("HINT:"):
            hint = stripped.split(":", 1)[1].strip()
        elif upper.startswith("DETAIL:"):
            detail = stripped.split(":", 1)[1].strip()
        elif "SQLSTATE" in upper:
            match = re.search(r"SQLSTATE:\s*([0-9A-Z]{5})", stripped, re.I)
            if match:
                sqlstate = match.group(1)
        elif re.fullmatch(r"[0-9A-Z]{5}", stripped):
            sqlstate = stripped
    if not error:
        lines = [line.strip() for line in text.splitlines() if line.strip()]
        error = lines[0] if lines else "inspection failed"
    return {
        "error": error,
        "hint": hint,
        "detail": detail,
        "sqlstate": sqlstate,
    }


def inspection_session_settled(run=subprocess.run, environ=None) -> bool | None:
    sql_text = (
        "BEGIN TRANSACTION ISOLATION LEVEL REPEATABLE READ READ ONLY;\n"
        "SELECT count(*) FROM pg_catalog.pg_stat_activity "
        "WHERE datname = current_database() "
        "AND application_name = " + sql_literal(VERIFY_APP_NAME) + " "
        "AND pid <> pg_catalog.pg_backend_pid();\n"
        "ROLLBACK;\n"
    )
    try:
        completed = run_command(
            psql_command(),
            run=run,
            timeout=DOCKER_TIMEOUT_SECONDS,
            input_bytes=sql_text.encode("utf-8"),
            environ=environ,
        )
    except Exception:
        return None
    if completed.returncode != 0:
        return None
    payload = decode_output(completed.stdout).strip()
    return payload == "0"


def format_inspection_failure(
    stage: str,
    stderr: str,
    *,
    rolled_back: bool,
    connection_closed: bool,
    session_settled: bool | None,
) -> str:
    diagnostics = parse_postgres_diagnostics(stderr)
    settled = "unknown" if session_settled is None else ("yes" if session_settled else "no")
    parts = [
        f"Inspection failed during {stage}.",
        f"PostgreSQL error: {diagnostics['error']}.",
        f"SQLSTATE: {diagnostics['sqlstate'] or 'unavailable'}.",
        f"Hint: {diagnostics['hint'] or 'none'}.",
    ]
    if diagnostics["detail"]:
        parts.append(f"Detail: {diagnostics['detail']}.")
    parts.extend([
        f"Transaction rollback: {'yes' if rolled_back else 'no'}.",
        f"Connection closed: {'yes' if connection_closed else 'no'}.",
        f"Inspection session settled: {settled}.",
    ])
    return " ".join(parts)


def parse_json_payload(payload: str, label: str) -> dict:
    try:
        data = json.loads(payload)
    except json.JSONDecodeError as error:
        raise VerificationError(f"{label} returned malformed output.") from error
    if not isinstance(data, dict):
        raise VerificationError(f"{label} returned an unexpected payload.")
    return data


def run_snapshot_session(
    command: list[str],
    *,
    run=subprocess.run,
    popen=subprocess.Popen,
    environ=None,
    install_application_name: str = "",
    timeout: int = INSPECT_TIMEOUT_SECONDS,
) -> dict:
    discovery = discovery_sql()
    assert_read_only_sql(discovery)
    completed = run_command(command, run=run, timeout=timeout, input_bytes=discovery.encode("utf-8"), environ=environ)
    if completed.returncode != 0:
        raise VerificationError(format_inspection_failure(
            "relation discovery",
            decode_output(completed.stderr) or decode_output(completed.stdout),
            rolled_back=True,
            connection_closed=True,
            session_settled=inspection_session_settled(run=run, environ=environ) if run is subprocess.run else None,
        ))
    first = parse_json_payload(decode_output(completed.stdout).strip(), "Relation discovery")
    if "required_fingerprints" in first:
        return first
    _, present_optional = parse_discovery_payload(first)
    sql_text = inspection_sql(install_application_name, present_optional)
    if "READ ONLY" not in sql_text or not sql_text.strip().endswith("ROLLBACK;"):
        raise VerificationError("Inspection SQL is not read-only.")
    assert_read_only_sql(sql_text)
    completed = run_command(command, run=run, timeout=timeout, input_bytes=sql_text.encode("utf-8"), environ=environ)
    if completed.returncode != 0:
        raise VerificationError(format_inspection_failure(
            "snapshot collection",
            decode_output(completed.stderr) or decode_output(completed.stdout),
            rolled_back=True,
            connection_closed=True,
            session_settled=inspection_session_settled(run=run, environ=environ) if run is subprocess.run else None,
        ))
    return parse_json_payload(decode_output(completed.stdout).strip(), "Read-only verification")


def run_interactive_snapshot_session(
    command: list[str],
    *,
    popen=subprocess.Popen,
    environ=None,
    install_application_name: str = "",
    timeout: int = INSPECT_TIMEOUT_SECONDS,
) -> dict:
    process = popen(
        command,
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        env=sanitized_environment(environ),
        bufsize=0,
    )
    if process.stdin is None or process.stdout is None:
        raise VerificationError("Read-only verification could not start.")

    def write_sql(sql_text: str) -> None:
        process.stdin.write(sql_text.encode("utf-8"))
        process.stdin.flush()

    stage = "transaction start"

    def read_json_line() -> dict:
        while True:
            line = process.stdout.readline()
            if not line:
                stderr = decode_output(process.stderr.read() if process.stderr else b"")
                raise VerificationError(stderr or "inspection failed")
            text = decode_output(line).strip()
            if text:
                return parse_json_payload(text, "Read-only verification")

    rolled_back = False
    connection_closed = False
    try:
        write_sql(
            "BEGIN TRANSACTION ISOLATION LEVEL REPEATABLE READ READ ONLY;\n"
            "SET LOCAL statement_timeout = '30s';\n"
            "SET LOCAL lock_timeout = '5s';\n"
        )
        stage = "relation discovery"
        discovery_text = discovery_sql()
        assert_read_only_sql(discovery_text)
        write_sql(discovery_text)
        discovery = read_json_line()
        _, present_optional = parse_discovery_payload(discovery)
        stage = "snapshot collection"
        snapshot_sql = inspection_sql(install_application_name, present_optional, wrap_transaction=False)
        assert_read_only_sql(snapshot_sql)
        for name in OPTIONAL_RELATIONS:
            if name not in present_optional and f"FROM {quote_relation(name)}" in snapshot_sql:
                raise VerificationError("Inspection SQL referenced an absent optional relation.")
        write_sql(snapshot_sql)
        catalog = read_json_line()
        stage = "transaction rollback"
        write_sql("ROLLBACK;\n")
        rolled_back = True
        process.stdin.close()
        connection_closed = True
        try:
            process.wait(timeout=timeout)
        except subprocess.TimeoutExpired as error:
            process.kill()
            raise VerificationError("Read-only verification timed out.") from error
        if process.returncode not in (0, None):
            stderr = decode_output(process.stderr.read() if process.stderr else b"")
            raise VerificationError(stderr or "inspection failed")
        return catalog
    except Exception as error:
        stderr = ""
        if isinstance(error, VerificationError):
            stderr = str(error)
        try:
            if process.stdin and not process.stdin.closed:
                process.stdin.write(b"ROLLBACK;\n")
                process.stdin.flush()
                rolled_back = True
        except Exception:
            pass
        try:
            process.kill()
            connection_closed = True
        except Exception:
            pass
        try:
            extra = decode_output(process.stderr.read() if process.stderr else b"")
            if extra:
                stderr = extra
        except Exception:
            pass
        settled = inspection_session_settled(environ=environ) if popen is subprocess.Popen else None
        if isinstance(error, VerificationError) and str(error).startswith("Inspection SQL"):
            raise
        raise VerificationError(format_inspection_failure(
            stage,
            stderr,
            rolled_back=rolled_back,
            connection_closed=connection_closed,
            session_settled=settled,
        )) from error


def run_read_only_inspection(
    run=subprocess.run,
    environ=None,
    install_application_name: str = "",
    popen=subprocess.Popen,
    command: list[str] | None = None,
) -> dict:
    sql_command = command or psql_command()
    if run is subprocess.run:
        return run_interactive_snapshot_session(
            sql_command,
            popen=popen,
            environ=environ,
            install_application_name=install_application_name,
        )
    return run_snapshot_session(
        sql_command,
        run=run,
        popen=popen,
        environ=environ,
        install_application_name=install_application_name,
    )


def add_finding(findings: list[dict], area: str, message: str) -> None:
    findings.append({"area": area, "message": message})


def function_map(rows: list[dict]) -> dict[str, dict]:
    return {row.get("signature"): row for row in rows or [] if row.get("signature")}


def evaluate_identity(catalog: dict, findings: list[dict]) -> bool:
    identity = catalog.get("identity") or {}
    ok = True
    checks = (
        (identity.get("database") == DATABASE, "current_database() is not postgres."),
        (identity.get("database") != FORBIDDEN_DATABASE, "The disposable database was inspected."),
        (identity.get("current_user") == DB_USER and identity.get("session_user") == DB_USER, "Database user identity is not postgres."),
        (identity.get("transaction_read_only") == "on", "The inspection transaction was not read-only."),
        (identity.get("transaction_isolation") == "repeatable read", "The inspection isolation level was not repeatable read."),
        (identity.get("unix_socket") is True, "The inspection connection was not a local Unix-domain socket."),
        (identity.get("writable_primary") is True and identity.get("in_recovery") is False, "The inspected database is not a writable primary."),
    )
    for passed, message in checks:
        if not passed:
            add_finding(findings, "identity", message)
            ok = False
    return ok


def evaluate_session_settlement(catalog: dict, findings: list[dict], session_identity: dict | None = None) -> bool:
    sessions = catalog.get("install_sessions")
    if sessions is None:
        add_finding(findings, "session", "Installation session settlement could not be established.")
        return False
    identity = session_identity or {}
    expected_name = identity.get("application_name") or ""
    expected_pid = identity.get("backend_pid")
    expected_start = identity.get("backend_start") or ""
    for session in sessions:
        name = session.get("application_name") or ""
        pid = session.get("pid")
        start = str(session.get("backend_start") or "")
        if expected_name and name == expected_name:
            add_finding(
                findings,
                "session",
                "The original installation session is still active. Rollback or final state cannot be confirmed.",
            )
            return False
        if expected_pid and str(pid) == str(expected_pid):
            if expected_start and start and start != expected_start:
                continue
            if expected_start and not start:
                add_finding(
                    findings,
                    "session",
                    "Installation session settlement could not be established from backend start identity.",
                )
                return False
            add_finding(
                findings,
                "session",
                "The original installation backend PID is still active. Rollback or final state cannot be confirmed.",
            )
            return False
        if not expected_name and (name == INSTALL_APP_NAME or name.startswith(INSTALL_APP_PREFIX)):
            add_finding(
                findings,
                "session",
                "An installation session is still active. Rollback or final state cannot be confirmed.",
            )
            return False
    return True


def evaluate_required_tables(catalog: dict, findings: list[dict]) -> bool:
    present = catalog.get("required_relations_present") or {}
    missing = [name for name in REQUIRED_RELATIONS if present.get(name) is not True]
    if missing:
        add_finding(findings, "schema", "Required table is missing: " + ", ".join(missing))
        return False
    return True


def current_relation_fingerprints(catalog: dict) -> dict:
    fingerprints = dict(catalog.get("required_fingerprints") or {})
    for name, row in (catalog.get("optional_fingerprints") or {}).items():
        if row and row.get("present") is True:
            fingerprints[name] = {"row_count": row.get("row_count"), "fingerprint": row.get("fingerprint")}
    return fingerprints


def evaluate_eligibility_trigger(catalog: dict, findings: list[dict]) -> bool:
    trigger = catalog.get("eligibility_trigger") or {}
    if (
        trigger.get("enabled") != "O"
        or trigger.get("definition") not in EXPECTED_TRIGGER_DEFINITIONS
        or trigger.get("function") != "public.projects_guard_client_eligibility"
        or trigger.get("nargs") != 0
        or trigger.get("qual") is not None
    ):
        add_finding(findings, "trigger", "Eligibility trigger definition or enabled state is unexpected.")
        return False
    return True


def evaluate_progress_helpers(catalog: dict, findings: list[dict]) -> bool:
    helpers = catalog.get("progress_helpers") or {}
    required = (
        "apply_project_progress",
        "tasks_sync_project_progress",
        "projects_guard_progress",
        "projects_guard_progress_trigger",
    )
    missing = [name for name in required if helpers.get(name) is not True]
    if missing:
        add_finding(findings, "progress", "Progress helper prerequisite is missing: " + ", ".join(missing))
        return False
    return True


def evaluate_project_relationships(catalog: dict, findings: list[dict]) -> bool:
    project_fks = catalog.get("project_fks") or {}
    if not all(project_fks.get(name) is True for name in ("client", "employer", "developer")):
        add_finding(findings, "relationships", "A required project relationship foreign key is missing.")
        return False
    return True


def evaluate_auth_fk(catalog: dict, findings: list[dict]) -> bool:
    rows = catalog.get("auth_fk") or []
    valid = [
        row for row in rows
        if row.get("validated") is True and row.get("delete_action") == "c"
    ]
    if len(valid) != 1:
        add_finding(findings, "foreign_key", "The original Auth-user foreign key is missing or changed.")
        return False
    return True


def evaluate_baseline_functions(catalog: dict, bodies: dict, findings: list[dict]) -> bool:
    functions = function_map(catalog.get("functions") or [])
    ok = True
    if int(catalog.get("save_project_atomic_overloads") or 0) != 0:
        add_finding(findings, "baseline_functions", "save_project_atomic is present.")
        ok = False
    if int(catalog.get("approved_overloads") or 0) != 5:
        add_finding(findings, "baseline_functions", "Unexpected relationship or eligibility overload count.")
        ok = False
    for signature in BASELINE_SIGNATURES:
        row = functions.get(signature)
        if not row:
            add_finding(findings, "baseline_functions", f"{signature} is missing.")
            ok = False
            continue
        if not bodies_match(row.get("prosrc") or "", bodies["baseline"][signature]):
            add_finding(findings, "baseline_functions", f"{signature} does not match the approved original-case baseline body.")
            ok = False
        if signature in bodies["final"] and bodies_match(row.get("prosrc") or "", bodies["final"][signature]) and not bodies_match(bodies["baseline"][signature], bodies["final"][signature]):
            add_finding(findings, "baseline_functions", f"{signature} already matches the approved final body.")
            ok = False
        if row.get("owner") != "postgres" or row.get("security_definer") is not False or row.get("search_path") != "public" or row.get("volatility") != "v":
            add_finding(findings, "baseline_functions", f"{signature} metadata is not the reviewed baseline.")
            ok = False
        if signature == "public.projects_guard_client_eligibility()":
            if row.get("return_type") != "trigger":
                add_finding(findings, "baseline_functions", "Eligibility return type is unexpected.")
                ok = False
        else:
            if row.get("return_type") != "void" or list(row.get("argument_names") or []) != RPC_ARGUMENT_NAMES[signature]:
                add_finding(findings, "baseline_functions", f"{signature} signature or argument names are unexpected.")
                ok = False
            if row.get("execute_authenticated") is not True or row.get("execute_anon") or row.get("execute_service_role") or row.get("execute_public"):
                add_finding(findings, "baseline_functions", f"{signature} EXECUTE privileges are not the reviewed baseline.")
                ok = False
    return ok


def evaluate_final_functions(catalog: dict, bodies: dict, findings: list[dict]) -> bool:
    functions = function_map(catalog.get("functions") or [])
    ok = True
    if int(catalog.get("approved_overloads") or 0) != 6 or int(catalog.get("save_project_atomic_overloads") or 0) != 1:
        add_finding(findings, "final_functions", "Unexpected approved function overload count.")
        ok = False
    for signature in FINAL_SIGNATURES:
        row = functions.get(signature)
        if not row:
            add_finding(findings, "final_functions", f"{signature} is missing.")
            ok = False
            continue
        if not bodies_match(row.get("prosrc") or "", bodies["final"][signature]):
            add_finding(findings, "final_functions", f"{signature} does not match the approved original-case final body.")
            ok = False
        if row.get("owner") != "postgres" or row.get("volatility") != "v":
            add_finding(findings, "final_functions", f"{signature} owner or volatility is unexpected.")
            ok = False
        if signature == "public.projects_guard_client_eligibility()":
            if row.get("return_type") != "trigger" or row.get("security_definer") is not False or row.get("search_path") != "public":
                add_finding(findings, "final_functions", "Eligibility final metadata is unexpected.")
                ok = False
            if row.get("execute_authenticated") is not True or row.get("execute_postgres") is not True or row.get("execute_anon") or row.get("execute_service_role"):
                add_finding(findings, "final_functions", "Eligibility EXECUTE privileges are unexpected.")
                ok = False
        else:
            expected_return = "integer" if signature.startswith("public.save_project_atomic(") else "void"
            if row.get("return_type") != expected_return or row.get("security_definer") is not True or row.get("search_path") != "pg_catalog, public, pg_temp":
                add_finding(findings, "final_functions", f"{signature} final metadata is unexpected.")
                ok = False
            if list(row.get("argument_names") or []) != RPC_ARGUMENT_NAMES[signature]:
                add_finding(findings, "final_functions", f"{signature} argument names are unexpected.")
                ok = False
            if row.get("execute_authenticated") is not True or row.get("execute_anon") or row.get("execute_service_role") or row.get("execute_public"):
                add_finding(findings, "final_functions", f"{signature} EXECUTE privileges are unexpected.")
                ok = False
        if (row.get("comment") or "") != FINAL_COMMENTS[signature]:
            add_finding(findings, "final_functions", f"{signature} comment is not the approved comment.")
            ok = False
    return ok


def evaluate_baseline_privileges(catalog: dict, findings: list[dict]) -> bool:
    privileges = catalog.get("project_privileges") or {}
    ok = True
    if privileges.get("authenticated_table_update") is not True:
        add_finding(findings, "privileges", "authenticated is missing the baseline table-level UPDATE privilege.")
        ok = False
    if privileges.get("authenticated_table_insert") is not True or privileges.get("authenticated_table_delete") is not True:
        add_finding(findings, "privileges", "authenticated is missing baseline INSERT or DELETE on public.projects.")
        ok = False
    if privileges.get("authenticated_select_name") is not True or privileges.get("authenticated_select_client_user_id") is not True:
        add_finding(findings, "privileges", "authenticated is missing required project SELECT privileges.")
        ok = False
    if privileges.get("authenticated_select_budget") is True or privileges.get("authenticated_select_lead_id") is True:
        add_finding(findings, "privileges", "authenticated can SELECT budget or lead_id directly.")
        ok = False
    return ok


def evaluate_final_privileges(catalog: dict, findings: list[dict]) -> bool:
    privileges = catalog.get("project_privileges") or {}
    column_update = catalog.get("project_column_update") or {}
    columns = catalog.get("project_columns") or []
    ok = True
    if any(privileges.get(name) is True for name in (
        "authenticated_table_update", "anon_table_update", "service_role_table_update", "public_table_update", "public_column_update"
    )):
        add_finding(findings, "privileges", "A table-level or PUBLIC UPDATE privilege remains on public.projects.")
        ok = False
    if privileges.get("anon_any_column_update") is True or privileges.get("service_role_any_column_update") is True:
        add_finding(findings, "privileges", "anon or service_role can UPDATE public.projects.")
        ok = False
    if not columns:
        add_finding(findings, "privileges", "Project columns could not be inspected.")
        return False
    for column_name in columns:
        allowed = column_name in APPROVED_UPDATE_COLUMNS
        actual = column_update.get(column_name) is True
        if allowed and not actual:
            add_finding(findings, "privileges", f"authenticated cannot UPDATE public.projects.{column_name}.")
            ok = False
        if not allowed and actual:
            add_finding(findings, "privileges", f"authenticated can still UPDATE public.projects.{column_name}.")
            ok = False
    if privileges.get("authenticated_table_insert") is not True or privileges.get("authenticated_table_delete") is not True:
        add_finding(findings, "privileges", "Existing INSERT or DELETE privileges were not preserved.")
        ok = False
    if privileges.get("authenticated_select_budget") is True or privileges.get("authenticated_select_lead_id") is True:
        add_finding(findings, "privileges", "authenticated can SELECT budget or lead_id directly.")
        ok = False
    return ok


def evaluate_profile_fk_absent(catalog: dict, findings: list[dict]) -> bool:
    named_count = catalog.get("profile_fk_named_count")
    if (
        int(catalog.get("profile_fk_count") or 0) != 0
        or catalog.get("profile_fk")
        or (named_count is not None and int(named_count) != 0)
    ):
        add_finding(findings, "foreign_key", "The profile-grant foreign key is present.")
        return False
    return True


def evaluate_profile_fk_present(catalog: dict, findings: list[dict]) -> bool:
    row = catalog.get("profile_fk") or {}
    ok = True
    if int(catalog.get("profile_fk_count") or 0) != 1:
        add_finding(findings, "foreign_key", "The profile-grant foreign key count is unexpected.")
        ok = False
    named_count = catalog.get("profile_fk_named_count")
    if named_count is None or int(named_count) != 1:
        add_finding(findings, "foreign_key", "The profile-grant foreign key identity multiplicity is unexpected.")
        ok = False
    if not row:
        add_finding(findings, "foreign_key", "The profile-grant foreign key is missing.")
        return False
    missing_structured = [name for name in PROFILE_FK_STRUCTURED_FIELDS if name not in row]
    if missing_structured:
        add_finding(findings, "foreign_key", "The profile-grant foreign key catalog identity is incomplete.")
        ok = False
    checks = (
        (row.get("name") == PROFILE_FK_NAME, "Profile-grant foreign key name is unexpected."),
        (row.get("constraint_type") == PROFILE_FK_TYPE, "Profile-grant constraint type is unexpected."),
        (row.get("source_schema") == PROFILE_FK_SOURCE_SCHEMA, "Profile-grant foreign key source schema is unexpected."),
        (row.get("source_table") == PROFILE_FK_SOURCE_TABLE, "Profile-grant foreign key source table is unexpected."),
        (row.get("source_column") == PROFILE_FK_SOURCE_COLUMN, "Profile-grant foreign key source column is unexpected."),
        (row.get("referenced_schema") == PROFILE_FK_REFERENCED_SCHEMA, "Profile-grant foreign key referenced schema is unexpected."),
        (row.get("referenced_table") == PROFILE_FK_REFERENCED_TABLE, "Profile-grant foreign key referenced table is unexpected."),
        (row.get("referenced_column") == PROFILE_FK_REFERENCED_COLUMN, "Profile-grant foreign key referenced column is unexpected."),
        (
            int(row.get("source_column_count") or 0) == 1 and int(row.get("referenced_column_count") or 0) == 1,
            "Profile-grant foreign key is not a single-column constraint.",
        ),
        (row.get("validated") is True, "Profile-grant foreign key is not validated."),
        (row.get("deferrable") is False, "Profile-grant foreign key is deferrable."),
        (row.get("deferred") is False, "Profile-grant foreign key is initially deferred."),
        (row.get("match_type") == PROFILE_FK_MATCH_TYPE, "Profile-grant foreign key match type is unexpected."),
        (row.get("delete_action") == PROFILE_FK_DELETE_ACTION, "Profile-grant foreign key is not ON DELETE CASCADE."),
        (row.get("update_action") == PROFILE_FK_UPDATE_ACTION, "Profile-grant foreign key is not ON UPDATE NO ACTION."),
    )
    for passed, message in checks:
        if not passed:
            add_finding(findings, "foreign_key", message)
            ok = False
    internal = [
        trigger for trigger in catalog.get("triggers") or []
        if trigger.get("internal") is True and trigger.get("constraint_name") == PROFILE_FK_NAME
    ]
    tables = {(trigger.get("schema"), trigger.get("table")) for trigger in internal}
    if ("public", "access_grants") not in tables or ("public", "profiles") not in tables:
        add_finding(findings, "foreign_key", "Expected profile-grant referential-integrity triggers are missing.")
        ok = False
    unexpected_ri = [
        trigger for trigger in internal
        if trigger.get("schema") != "public" or trigger.get("table") not in {"access_grants", "profiles"}
    ]
    if unexpected_ri:
        add_finding(findings, "foreign_key", "Unexpected profile-grant referential-integrity trigger identity.")
        ok = False
    return ok


def catalog_snapshot_from_inspection(catalog: dict) -> dict:
    functions = []
    for row in catalog.get("functions") or []:
        functions.append({
            "signature": row.get("signature"),
            "name": row.get("name"),
            "owner": row.get("owner"),
            "argument_names": row.get("argument_names"),
            "return_type": row.get("return_type"),
            "prosrc": row.get("prosrc"),
            "comment": row.get("comment"),
            "security_definer": row.get("security_definer"),
            "volatility": row.get("volatility"),
            "search_path": row.get("search_path"),
            "execute_authenticated": row.get("execute_authenticated"),
            "execute_anon": row.get("execute_anon"),
            "execute_service_role": row.get("execute_service_role"),
            "execute_public": row.get("execute_public"),
        })
    return {
        "functions": sorted(functions, key=lambda item: item.get("signature") or ""),
        "triggers": catalog.get("triggers") or [],
        "policies": catalog.get("policies") or [],
        "rls": catalog.get("rls") or [],
        "columns": catalog.get("columns") or [],
        "constraints": catalog.get("constraints") or [],
        "indexes": catalog.get("indexes") or [],
        "table_acls": catalog.get("table_acls") or [],
        "column_acls": catalog.get("column_acls") or [],
        "sequences": [
            {
                "schema": row.get("schema"),
                "name": row.get("name"),
                "start_value": row.get("start_value"),
                "increment_by": row.get("increment_by"),
                "max_value": row.get("max_value"),
                "min_value": row.get("min_value"),
                "cache_size": row.get("cache_size"),
                "cycle": row.get("cycle"),
            }
            for row in catalog.get("sequences") or []
        ],
    }


def index_rows(rows: list[dict], keys: tuple[str, ...]) -> dict:
    indexed = {}
    for row in rows or []:
        indexed[tuple(row.get(key) for key in keys)] = row
    return indexed


def evaluate_catalog_against_baseline(current: dict, baseline: dict, *, final_state: bool, findings: list[dict]) -> bool:
    ok = True
    current_functions = index_rows(current.get("functions") or [], ("signature",))
    baseline_functions = index_rows(baseline.get("functions") or [], ("signature",))
    for key, before in baseline_functions.items():
        signature = key[0]
        after = current_functions.get(key)
        if signature in BASELINE_SIGNATURES and final_state:
            continue
        if after is None:
            add_finding(findings, "catalog", f"Unrelated function disappeared: {signature}.")
            ok = False
            continue
        comparable_before = {field: before.get(field) for field in before if field != "definition"}
        comparable_after = {field: after.get(field) for field in comparable_before}
        if comparable_before != comparable_after:
            add_finding(findings, "catalog", f"Unrelated function changed: {signature}.")
            ok = False
    for key, after in current_functions.items():
        signature = key[0]
        name = (after.get("name") or "").split(".")[-1]
        if key not in baseline_functions:
            if not (final_state and signature == FINAL_SIGNATURES[-1]):
                add_finding(findings, "catalog", f"Unexpected function appeared: {signature}.")
                ok = False
        elif name in APPROVED_FUNCTION_NAMES and not final_state:
            before = baseline_functions[key]
            if before.get("prosrc") != after.get("prosrc") or before.get("comment") != after.get("comment"):
                add_finding(findings, "catalog", f"Approved baseline function changed: {signature}.")
                ok = False

    def compare_named(area: str, current_rows, baseline_rows, keys, allowed_new=None):
        nonlocal ok
        current_index = index_rows(current_rows, keys)
        baseline_index = index_rows(baseline_rows, keys)
        for key, before in baseline_index.items():
            after = current_index.get(key)
            if after is None or after != before:
                add_finding(findings, "catalog", f"Preserved {area} changed: {key}.")
                ok = False
        for key, after in current_index.items():
            if key not in baseline_index:
                if allowed_new and allowed_new(after):
                    continue
                add_finding(findings, "catalog", f"Unexpected {area} appeared: {key}.")
                ok = False

    compare_named("policy", current.get("policies"), baseline.get("policies"), ("schema", "table", "name"))
    compare_named("RLS or owner state", current.get("rls"), baseline.get("rls"), ("schema", "table"))
    compare_named("column", current.get("columns"), baseline.get("columns"), ("schema", "table", "column"))
    compare_named("index", current.get("indexes"), baseline.get("indexes"), ("schema", "table", "name"))
    compare_named(
        "constraint",
        current.get("constraints"),
        baseline.get("constraints"),
        ("schema", "table", "name"),
        allowed_new=(lambda row: final_state and row.get("name") == PROFILE_FK_NAME),
    )

    def allowed_trigger(row):
        return (
            final_state
            and row.get("internal") is True
            and row.get("constraint_name") == PROFILE_FK_NAME
            and row.get("schema") == "public"
            and row.get("table") in {"access_grants", "profiles"}
        )

    compare_named("trigger", current.get("triggers"), baseline.get("triggers"), ("schema", "table", "name"), allowed_new=allowed_trigger)

    current_table_acls = index_rows(current.get("table_acls") or [], ("schema", "table"))
    baseline_table_acls = index_rows(baseline.get("table_acls") or [], ("schema", "table"))
    for key, before in baseline_table_acls.items():
        after = current_table_acls.get(key)
        if after is None:
            add_finding(findings, "catalog", f"Table privilege disappeared: {key}.")
            ok = False
        elif key != ("public", "projects") and after != before:
            add_finding(findings, "catalog", f"Unrelated table privilege changed: {key}.")
            ok = False
        elif key == ("public", "projects") and not final_state and after != before:
            add_finding(findings, "catalog", "Baseline project table privileges changed.")
            ok = False
    current_column_acls = index_rows(current.get("column_acls") or [], ("schema", "table", "column"))
    baseline_column_acls = index_rows(baseline.get("column_acls") or [], ("schema", "table", "column"))
    for key, before in baseline_column_acls.items():
        after = current_column_acls.get(key)
        if after is None:
            add_finding(findings, "catalog", f"Column privilege disappeared: {key}.")
            ok = False
        elif key[0:2] != ("public", "projects") and after != before:
            add_finding(findings, "catalog", f"Unrelated column privilege changed: {key}.")
            ok = False
        elif key[0:2] == ("public", "projects") and not final_state and after != before:
            add_finding(findings, "catalog", f"Baseline project column privilege changed: {key}.")
            ok = False

    current_sequences = index_rows(current.get("sequences") or [], ("schema", "name"))
    baseline_sequences = index_rows(baseline.get("sequences") or [], ("schema", "name"))
    if set(current_sequences) != set(baseline_sequences):
        add_finding(findings, "catalog", "Sequence definitions changed.")
        ok = False
    else:
        for key, before in baseline_sequences.items():
            after = current_sequences[key]
            for field in ("start_value", "increment_by", "max_value", "min_value", "cache_size", "cycle"):
                if before.get(field) != after.get(field):
                    add_finding(findings, "catalog", f"Sequence definition changed: {key}.")
                    ok = False
                    break
    return ok


def evaluate_preservation(catalog: dict, evidence: dict, findings: list[dict]) -> dict[str, bool]:
    fingerprints = current_relation_fingerprints(catalog)
    manifest = list(evidence.get("baseline_table_manifest") or [])
    baseline_fps = evidence.get("baseline_relation_fingerprints") or {}
    result = {
        "application": True,
        "auth": True,
        "storage": True,
        "manifest": True,
        "sequences": True,
    }
    if sorted(manifest) != sorted(fingerprints):
        add_finding(findings, "manifest", "Current table manifest does not match the backup baseline manifest.")
        result["manifest"] = False
    if sorted(baseline_fps) != sorted(manifest):
        add_finding(findings, "manifest", "Backup relation fingerprints do not match the backup table manifest.")
        result["manifest"] = False
    for name in REQUIRED_RELATIONS:
        if name not in fingerprints:
            add_finding(findings, "manifest", f"Required table fingerprint is missing: {name}.")
            result["manifest"] = False
    for name, expected in baseline_fps.items():
        actual = fingerprints.get(name)
        if actual != expected:
            area = "auth" if name.startswith("auth.") else "storage" if name.startswith("storage.") else "application"
            add_finding(findings, area, f"Fingerprint mismatch for {name}.")
            result[area] = False
    if canonical_sha256(group_fingerprints(fingerprints, "application")) != evidence.get("baseline_application_fingerprint"):
        add_finding(findings, "application", "Application data fingerprint does not match the backup baseline.")
        result["application"] = False
    if canonical_sha256(group_fingerprints(fingerprints, "auth")) != evidence.get("baseline_auth_fingerprint"):
        add_finding(findings, "auth", "Auth metadata fingerprint does not match the backup baseline.")
        result["auth"] = False
    if canonical_sha256(group_fingerprints(fingerprints, "storage")) != evidence.get("baseline_storage_fingerprint"):
        add_finding(findings, "storage", "Storage metadata fingerprint does not match the backup baseline.")
        result["storage"] = False
    if canonical_sha256(fingerprints) != evidence.get("baseline_data_fingerprint"):
        add_finding(findings, "application", "Aggregate data fingerprint does not match the complete relation fingerprints.")
        result["application"] = False
    current_sequences = {
        f"{row.get('schema')}.{row.get('name')}": {
            "last_value": int(row.get("last_value")) if row.get("last_value") is not None else None,
            "is_called": row.get("is_called"),
        }
        for row in catalog.get("sequences") or []
    }
    if current_sequences != evidence.get("baseline_sequence_state"):
        add_finding(findings, "sequences", "Sequence last_value or is_called does not match the backup baseline.")
        result["sequences"] = False
    result["database_metadata"] = True
    result["extensions"] = True
    expected_metadata = evidence.get("baseline_database_metadata_fingerprint")
    if expected_metadata:
        current_metadata = catalog.get("database_metadata")
        if not isinstance(current_metadata, dict) or database_metadata_fingerprint(current_metadata) != expected_metadata:
            add_finding(findings, "database_metadata", "Database metadata does not match the captured baseline.")
            result["database_metadata"] = False
    elif evidence.get("schema_version") == EVIDENCE_SCHEMA_VERSION:
        add_finding(findings, "database_metadata", "Database metadata baseline is missing from the evidence.")
        result["database_metadata"] = False
    expected_extensions = evidence.get("baseline_extension_inventory")
    if expected_extensions:
        current_extensions = catalog.get("extensions") or []
        if current_extensions != expected_extensions:
            add_finding(findings, "extensions", "Extension inventory does not match the captured baseline.")
            result["extensions"] = False
    elif evidence.get("schema_version") == EVIDENCE_SCHEMA_VERSION:
        add_finding(findings, "extensions", "Extension inventory baseline is missing from the evidence.")
        result["extensions"] = False
    return result


def classify_inspection(catalog: dict, bodies: dict, evidence: dict, session_identity: dict | None = None) -> dict:
    findings: list[dict] = []
    identity_ok = evaluate_identity(catalog, findings)
    if not identity_ok:
        return result_payload(INSPECTION_FAILED, catalog, evidence, findings, {})
    session_ok = evaluate_session_settlement(catalog, findings, session_identity)
    tables_ok = evaluate_required_tables(catalog, findings)
    if not tables_ok:
        return result_payload(INSPECTION_FAILED, catalog, evidence, findings, {})

    trigger_ok = evaluate_eligibility_trigger(catalog, findings)
    progress_ok = evaluate_progress_helpers(catalog, findings)
    relationships_ok = evaluate_project_relationships(catalog, findings)
    auth_fk_ok = evaluate_auth_fk(catalog, findings)
    preservation = evaluate_preservation(catalog, evidence, findings)
    current_snapshot = catalog_snapshot_from_inspection(catalog)
    baseline_snapshot = evidence.get("baseline_catalog_snapshot") or {}
    if catalog_fingerprint_from_snapshot(current_snapshot) and evidence.get("baseline_catalog_fingerprint"):
        if evidence.get("baseline_catalog_fingerprint") != catalog_fingerprint_from_snapshot(baseline_snapshot):
            add_finding(findings, "catalog", "Backup catalog fingerprint does not match the catalog snapshot.")
            return result_payload(INSPECTION_FAILED, catalog, evidence, findings, {})

    baseline_functions_ok = evaluate_baseline_functions(catalog, bodies, findings)
    baseline_privileges_ok = evaluate_baseline_privileges(catalog, findings)
    baseline_fk_ok = evaluate_profile_fk_absent(catalog, findings)
    baseline_catalog_ok = evaluate_catalog_against_baseline(
        current_snapshot, baseline_snapshot, final_state=False, findings=findings
    )
    baseline_ok = all((
        session_ok, trigger_ok, progress_ok, relationships_ok, auth_fk_ok,
        baseline_functions_ok, baseline_privileges_ok, baseline_fk_ok, baseline_catalog_ok,
        preservation["application"], preservation["auth"], preservation["storage"],
        preservation["manifest"], preservation["sequences"],
        preservation.get("database_metadata", True), preservation.get("extensions", True),
    ))

    final_findings: list[dict] = []
    final_functions_ok = evaluate_final_functions(catalog, bodies, final_findings)
    final_privileges_ok = evaluate_final_privileges(catalog, final_findings)
    final_fk_ok = evaluate_profile_fk_present(catalog, final_findings)
    final_catalog_ok = evaluate_catalog_against_baseline(
        current_snapshot, baseline_snapshot, final_state=True, findings=final_findings
    )
    final_ok = all((
        session_ok, trigger_ok, progress_ok, relationships_ok, auth_fk_ok,
        final_functions_ok, final_privileges_ok, final_fk_ok, final_catalog_ok,
        preservation["application"], preservation["auth"], preservation["storage"],
        preservation["manifest"], preservation["sequences"],
        preservation.get("database_metadata", True), preservation.get("extensions", True),
    ))

    checks = {
        "baseline_functions": baseline_functions_ok,
        "final_functions": final_functions_ok,
        "baseline_privileges": baseline_privileges_ok,
        "final_privileges": final_privileges_ok,
        "baseline_foreign_key": baseline_fk_ok,
        "final_foreign_key": final_fk_ok,
        "trigger": trigger_ok,
        "progress_helpers": progress_ok,
        "project_relationships": relationships_ok,
        "auth_foreign_key": auth_fk_ok,
        "preservation": preservation,
        "session_settled": session_ok,
    }
    if not session_ok:
        return result_payload(INSPECTION_FAILED, catalog, evidence, findings, checks)
    if baseline_ok and not final_ok:
        return result_payload(BASELINE_PRESERVED, catalog, evidence, [], checks)
    if final_ok and not baseline_ok:
        return result_payload(FINAL_STATE_VERIFIED, catalog, evidence, [], checks)
    combined = findings + final_findings
    if baseline_ok and final_ok:
        add_finding(combined, "classification", "The database matched both baseline and final state.")
    return result_payload(UNEXPECTED_STATE, catalog, evidence, combined, checks)


def result_payload(classification: str, catalog: dict, evidence: dict, findings: list[dict], checks: dict) -> dict:
    identity = catalog.get("identity") or {}
    return {
        "classification": classification,
        "database": identity.get("database"),
        "current_user": identity.get("current_user"),
        "session_user": identity.get("session_user"),
        "transaction_read_only": identity.get("transaction_read_only"),
        "transaction_isolation": identity.get("transaction_isolation"),
        "unix_socket": identity.get("unix_socket"),
        "backup_evidence_id": evidence.get("evidence_id"),
        "installer_checksum_verified": True,
        "checks": checks,
        "findings": findings,
        "install_sessions": catalog.get("install_sessions") or [],
        "storage_file_bytes_verified_by_this_tool": False,
        "sequence_verification_depends_on_write_freeze": True,
        "write_freeze_released": False,
    }


def render_report(result: dict) -> str:
    lines = [
        "Working-local atomic-save independent verification",
        f"Database identity: {result.get('database')} user={result.get('current_user')} session={result.get('session_user')}",
        f"Read-only transaction: {result.get('transaction_read_only')} isolation={result.get('transaction_isolation')}",
        f"Unix socket: {result.get('unix_socket')}",
        f"Backup evidence identity: {result.get('backup_evidence_id')}",
        f"Installer checksum verification: {result.get('installer_checksum_verified')}",
        f"Baseline function comparison: {((result.get('checks') or {}).get('baseline_functions'))}",
        f"Final function comparison: {((result.get('checks') or {}).get('final_functions'))}",
        f"Privilege comparison: baseline={((result.get('checks') or {}).get('baseline_privileges'))} final={((result.get('checks') or {}).get('final_privileges'))}",
        f"Foreign key comparison: auth={((result.get('checks') or {}).get('auth_foreign_key'))} baseline_profile={((result.get('checks') or {}).get('baseline_foreign_key'))} final_profile={((result.get('checks') or {}).get('final_foreign_key'))}",
        f"Application data preservation: {(((result.get('checks') or {}).get('preservation') or {}).get('application'))}",
        f"Auth metadata preservation: {(((result.get('checks') or {}).get('preservation') or {}).get('auth'))}",
        f"Storage metadata preservation: {(((result.get('checks') or {}).get('preservation') or {}).get('storage'))}",
        f"Sequence preservation: {(((result.get('checks') or {}).get('preservation') or {}).get('sequences'))}",
        f"Original installation session settled: {((result.get('checks') or {}).get('session_settled'))}",
        "Storage file-byte integrity is not proven by database metadata fingerprints.",
        "Sequence verification depends on the maintenance-window write freeze.",
        "The write freeze was not released.",
        f"Overall classification: {result.get('classification')}",
        "A baseline classification is not installation success.",
    ]
    for finding in result.get("findings") or []:
        lines.append(f"FINDING: [{finding['area']}] {finding['message']}")
    lines.append("MACHINE_READABLE " + json.dumps({
        "classification": result.get("classification"),
        "database": result.get("database"),
        "backup_evidence_id": result.get("backup_evidence_id"),
        "installer_checksum_verified": result.get("installer_checksum_verified"),
    }, sort_keys=True))
    return "\n".join(lines)


def exit_code_for(classification: str, expected_state: str) -> int:
    if classification == INSPECTION_FAILED:
        return EXIT_INSPECTION_FAILED
    if expected_state == "inspect":
        return EXIT_VERIFIED if classification in {BASELINE_PRESERVED, FINAL_STATE_VERIFIED} else EXIT_UNEXPECTED_STATE
    if expected_state == "baseline" and classification == BASELINE_PRESERVED:
        return EXIT_VERIFIED
    if expected_state == "final" and classification == FINAL_STATE_VERIFIED:
        return EXIT_VERIFIED
    return EXIT_UNEXPECTED_STATE


def session_identity_from_args(parsed: dict[str, str]) -> dict:
    return {
        "application_name": parsed.get("install_application_name") or "",
        "backend_pid": parsed.get("install_backend_pid") or "",
        "backend_start": parsed.get("install_backend_start") or "",
    }


def verify(argv=None, run=subprocess.run, environ=None) -> int:
    parsed = parse_arguments(sys.argv[1:] if argv is None else argv)
    reject_connection_overrides(os.environ if environ is None else environ)
    _, checksum, bodies = load_verified_installer()
    evidence = validate_backup_evidence(
        parsed.get("backup_evidence") or "",
        REPORTED_INSTALLER_SHA256,
        expected_sha256=parsed.get("evidence_sha256") or "",
    )
    verify_local_docker_target(run=run, environ=environ)
    catalog = run_read_only_inspection(
        run=run,
        environ=environ,
        install_application_name=parsed.get("install_application_name") or "",
    )
    result = classify_inspection(catalog, bodies, evidence, session_identity_from_args(parsed))
    print(render_report(result))
    return exit_code_for(result["classification"], parsed["expected_state"])


def main(argv=None, run=subprocess.run, environ=None) -> int:
    try:
        return verify(argv=argv, run=run, environ=environ)
    except VerificationError as error:
        print(error.classification)
        print(sanitize_text(str(error)))
        return EXIT_INSPECTION_FAILED if error.classification == INSPECTION_FAILED else EXIT_UNEXPECTED_STATE


if __name__ == "__main__":
    sys.exit(main())
