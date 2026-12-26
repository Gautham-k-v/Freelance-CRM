#!/usr/bin/env python3
"""Read-only working-local rollout readiness inspector.

This wrapper inspects only the local Docker database postgres as postgres.
It never reads environment files or hosted credentials, and it never installs
the rollout.
"""

from __future__ import annotations

import json
import os
import re
import subprocess
import sys
from pathlib import Path

CONTAINER = "supabase_db_freelance-crm-local"
DATABASE = "postgres"
DB_USER = "postgres"
FORBIDDEN_DATABASE = "freelance_crm_concurrency_test"
SOCKET_DIR = "/var/run/postgresql"
DOCKER_TIMEOUT_SECONDS = 15
INSPECT_TIMEOUT_SECONDS = 90
SCRIPT_DIR = Path(__file__).resolve().parent
SQL_PATH = SCRIPT_DIR / "working_local_rollout_readiness.sql"
SUPABASE_DIR = SCRIPT_DIR.parent

BASELINE_RPC_SOURCES = {
    "public.reassign_project_client(text,uuid)": SCRIPT_DIR / "reassign_project_client.sql",
    "public.reassign_project_client_expected(text,uuid,uuid)": SCRIPT_DIR / "reassign_project_client_expected.sql",
    "public.clear_project_client(text,uuid)": SCRIPT_DIR / "clear_project_client.sql",
    "public.revoke_project_access(text,uuid,boolean)": SUPABASE_DIR / "migrations" / "project_relationship_integrity.sql",
}
FINAL_RPC_SOURCE = SCRIPT_DIR / "project_client_write_security.sql"
ELIGIBILITY_SOURCE = SCRIPT_DIR / "project_client_eligibility.sql"
ATOMIC_SAVE_SOURCE = SCRIPT_DIR / "save_project_atomic.sql"

RPC_SIGNATURES = (
    "public.reassign_project_client(text,uuid)",
    "public.reassign_project_client_expected(text,uuid,uuid)",
    "public.clear_project_client(text,uuid)",
    "public.revoke_project_access(text,uuid,boolean)",
)
ELIGIBILITY_SIGNATURE = "public.projects_guard_client_eligibility()"
ATOMIC_SAVE_NAME = "public.save_project_atomic"

REQUIRED_CHECKS = (
    "identity",
    "catalog",
    "schema",
    "security",
    "data",
    "historical",
    "storage",
)
REQUIRED_PROJECT_COLUMNS = {
    "id": "integer",
    "lead_id": "integer",
    "name": None,
    "description": None,
    "budget": "numeric",
    "status": None,
    "start_date": "date",
    "deadline": "date",
    "assigned_to": None,
    "created_at": None,
    "updated_at": None,
    "client_user_id": "uuid",
    "employer_user_id": "uuid",
    "developer_user_id": "uuid",
    "scope": "text",
    "progress": "integer",
}
APPROVED_MIME_TYPES = (
    "application/pdf",
    "image/jpeg",
    "image/png",
    "image/webp",
    "image/gif",
    "application/msword",
    "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
    "application/vnd.ms-excel",
    "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
    "application/vnd.ms-powerpoint",
    "application/vnd.openxmlformats-officedocument.presentationml.presentation",
    "application/zip",
    "application/x-zip-compressed",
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
    "authorization",
)
PERSONAL_MARKERS = (
    "email",
    "phone",
    "full_name",
    "encrypted_password",
)

READY_RESULT = "READY FOR INSTALLER PREPARATION"
BLOCKED_RESULT = "BLOCKED"
FAILED_RESULT = "INSPECTION FAILED"


class InspectionError(Exception):
    pass


def normalize_sql(text: str) -> str:
    return " ".join((text or "").split())


def extract_function_body(definition: str) -> str:
    match = re.search(
        r"AS\s+(\$[A-Za-z0-9_]*\$)(.*?)\1",
        definition or "",
        flags=re.IGNORECASE | re.DOTALL,
    )
    if not match:
        return ""
    return normalize_sql(match.group(2))


def extract_named_function_body(sql: str, pattern: str) -> str:
    match = re.search(pattern, sql, flags=re.IGNORECASE)
    if not match:
        raise InspectionError(f"Reviewed SQL is missing pattern {pattern}.")
    body = extract_function_body(sql[match.start() :])
    if not body:
        raise InspectionError(f"Reviewed SQL body could not be extracted for {pattern}.")
    return body


def normalized_signature(signature: str) -> str:
    name, _, arguments = (signature or "").partition("(")
    parts = []
    for raw_part in arguments.rstrip(")").split(","):
        token = raw_part.strip()
        if not token:
            continue
        parts.append(token.split()[-1])
    return name + "(" + ",".join(parts) + ")"


def search_path_setting(config) -> str:
    if not config:
        return ""
    if isinstance(config, str):
        items = [config]
    else:
        items = list(config)
    for item in items:
        if str(item).startswith("search_path="):
            return str(item).split("=", 1)[1]
    return ""


def reject_command_line_arguments(argv: list[str]) -> None:
    if argv:
        raise InspectionError("This inspector does not accept command-line arguments.")


def reject_connection_overrides(environ: dict[str, str]) -> None:
    present = [name for name in CONNECTION_OVERRIDE_VARS if environ.get(name)]
    if present:
        raise InspectionError(
            "Inspection refused: connection override environment variables are set: "
            + ", ".join(present)
        )


def docker_endpoint_is_local(endpoint: str) -> bool:
    value = (endpoint or "").strip().lower()
    if not value:
        return True
    return value.startswith("unix://") or value.startswith("npipe://")


def verify_local_docker_context(run=subprocess.run, environ: dict[str, str] | None = None) -> None:
    env = os.environ if environ is None else environ
    docker_host = env.get("DOCKER_HOST", "")
    if docker_host and not docker_endpoint_is_local(docker_host):
        raise InspectionError("Inspection refused: DOCKER_HOST is not a local Docker endpoint.")

    try:
        completed = run(
            ["docker", "context", "inspect", "--format", "{{.Endpoints.docker.Host}}"],
            text=True,
            capture_output=True,
            timeout=DOCKER_TIMEOUT_SECONDS,
            check=False,
        )
    except subprocess.TimeoutExpired as error:
        raise InspectionError("Docker context inspection timed out.") from error
    except OSError as error:
        raise InspectionError("Docker context inspection could not start.") from error

    if completed.returncode != 0:
        raise InspectionError("Docker context inspection failed.")
    endpoint = (completed.stdout or "").strip()
    if not docker_endpoint_is_local(endpoint):
        raise InspectionError("Inspection refused: the active Docker context is not local.")

    try:
        inspected = run(
            ["docker", "inspect", "--format", "{{.Name}}", CONTAINER],
            text=True,
            capture_output=True,
            timeout=DOCKER_TIMEOUT_SECONDS,
            check=False,
        )
    except subprocess.TimeoutExpired as error:
        raise InspectionError("Docker container inspection timed out.") from error
    except OSError as error:
        raise InspectionError("Docker container inspection could not start.") from error

    if inspected.returncode != 0:
        raise InspectionError("The required local Docker container is not available.")
    container_name = (inspected.stdout or "").strip().lstrip("/")
    if container_name != CONTAINER:
        raise InspectionError("Inspection refused: Docker container identity did not match.")


def inspector_environment(base: dict[str, str] | None = None) -> dict[str, str]:
    env = dict(os.environ if base is None else base)
    for name in CONNECTION_OVERRIDE_VARS:
        env.pop(name, None)
    env["PGHOST"] = SOCKET_DIR
    env["PGPORT"] = "5432"
    env["PGDATABASE"] = DATABASE
    env["PGUSER"] = DB_USER
    return env


def psql_command() -> list[str]:
    return [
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
        "-A",
        "-t",
        "-q",
    ]


def run_sql_inspection(sql_text: str, run=subprocess.run) -> str:
    try:
        completed = run(
            psql_command(),
            input=sql_text,
            text=True,
            capture_output=True,
            timeout=INSPECT_TIMEOUT_SECONDS,
            check=False,
            env=inspector_environment(),
        )
    except subprocess.TimeoutExpired as error:
        raise InspectionError("Working-local readiness inspection timed out.") from error
    except OSError as error:
        raise InspectionError("Working-local readiness inspection could not start.") from error

    if completed.returncode != 0:
        detail = sanitize_text((completed.stderr or completed.stdout or "inspection query failed").strip())
        last_line = detail.splitlines()[-1] if detail else "inspection query failed"
        raise InspectionError(last_line)
    payload = (completed.stdout or "").strip()
    if not payload:
        raise InspectionError("Working-local readiness inspection returned no rows.")
    return payload


def sanitize_text(text: str) -> str:
    redacted = text or ""
    for marker in SENSITIVE_MARKERS:
        redacted = re.sub(rf"(?i){re.escape(marker)}\S*", "[redacted]", redacted)
    return redacted


def parse_inspection_payload(payload: str) -> dict:
    try:
        catalog = json.loads(payload)
    except json.JSONDecodeError as error:
        raise InspectionError("Working-local readiness inspection did not return JSON.") from error
    if not isinstance(catalog, dict):
        raise InspectionError("Working-local readiness inspection returned an unexpected payload.")
    return catalog


def load_reviewed_bodies() -> dict[str, dict[str, str]]:
    bodies = {"baseline": {}, "final": {}}
    patterns = {
        "public.reassign_project_client(text,uuid)": r"create or replace function public\.reassign_project_client\(",
        "public.reassign_project_client_expected(text,uuid,uuid)": r"create or replace function public\.reassign_project_client_expected\(",
        "public.clear_project_client(text,uuid)": r"create or replace function public\.clear_project_client\(",
        "public.revoke_project_access(text,uuid,boolean)": r"create or replace function public\.revoke_project_access\(",
    }
    for signature, path in BASELINE_RPC_SOURCES.items():
        sql = path.read_text(encoding="utf-8")
        bodies["baseline"][signature] = extract_named_function_body(sql, patterns[signature])
    final_sql = FINAL_RPC_SOURCE.read_text(encoding="utf-8")
    for signature, pattern in patterns.items():
        bodies["final"][signature] = extract_named_function_body(final_sql, pattern)
    eligibility_sql = ELIGIBILITY_SOURCE.read_text(encoding="utf-8")
    bodies["baseline"][ELIGIBILITY_SIGNATURE] = extract_named_function_body(
        eligibility_sql,
        r"create or replace function public\.projects_guard_client_eligibility\(\)",
    )
    bodies["final"][ELIGIBILITY_SIGNATURE] = bodies["baseline"][ELIGIBILITY_SIGNATURE]
    atomic_sql = ATOMIC_SAVE_SOURCE.read_text(encoding="utf-8")
    bodies["final"][ATOMIC_SAVE_NAME] = extract_named_function_body(
        atomic_sql,
        r"CREATE FUNCTION public\.save_project_atomic\(",
    )
    return bodies


def add_finding(findings: list[dict], classification: str, area: str, message: str) -> None:
    findings.append(
        {
            "classification": classification,
            "area": area,
            "message": message,
        }
    )


def function_map(rows: list[dict]) -> dict[str, list[dict]]:
    grouped: dict[str, list[dict]] = {}
    for row in rows or []:
        signature = normalized_signature(row.get("signature") or "")
        grouped.setdefault(signature, []).append(row)
        grouped.setdefault(row.get("name") or "", []).append(row)
    return grouped


def body_matches(live_definition: str, reviewed_body: str) -> bool:
    live_body = extract_function_body(live_definition)
    return bool(live_body) and live_body.lower() == (reviewed_body or "").lower()


def evaluate_identity(catalog: dict, findings: list[dict]) -> str:
    identity = catalog.get("identity") or {}
    status = "PASS"
    if identity.get("database") != DATABASE:
        add_finding(findings, "BLOCKER", "identity", "current_database() is not postgres.")
        status = "FAIL"
    if identity.get("database") == FORBIDDEN_DATABASE:
        add_finding(findings, "BLOCKER", "identity", "The disposable database was inspected.")
        status = "FAIL"
    if identity.get("current_user") != DB_USER or identity.get("session_user") != DB_USER:
        add_finding(findings, "BLOCKER", "identity", "Database user identity is not postgres.")
        status = "FAIL"
    if identity.get("transaction_read_only") != "on":
        add_finding(findings, "BLOCKER", "identity", "The inspection transaction was not read-only.")
        status = "FAIL"
    if identity.get("transaction_isolation") != "repeatable read":
        add_finding(findings, "BLOCKER", "identity", "The inspection isolation level was not repeatable read.")
        status = "FAIL"
    if identity.get("unix_socket") is not True:
        add_finding(findings, "BLOCKER", "identity", "The inspection connection was not a local Unix-domain socket.")
        status = "FAIL"
    if identity.get("writable_primary") is not True or identity.get("in_recovery") is True:
        add_finding(findings, "BLOCKER", "identity", "The inspected database is not a writable primary.")
        status = "FAIL"
    return status


def evaluate_catalog(catalog: dict, reviewed: dict[str, dict[str, str]], findings: list[dict]) -> str:
    functions = catalog.get("functions") or []
    grouped = function_map(functions)
    status = "PASS"

    atomic_rows = [row for row in functions if row.get("name") == ATOMIC_SAVE_NAME]
    if atomic_rows:
        add_finding(
            findings,
            "BLOCKER",
            "catalog",
            f"The working baseline must have no save_project_atomic overload; found {len(atomic_rows)}.",
        )
        status = "BLOCKED"

    baseline_matches = 0
    final_matches = 0
    for signature in RPC_SIGNATURES:
        rows = [row for row in functions if normalized_signature(row.get("signature") or "") == signature]
        if len(rows) != 1:
            add_finding(findings, "BLOCKER", "catalog", f"{signature} is missing or has an unexpected overload count.")
            status = "BLOCKED"
            continue
        row = rows[0]
        live_body = extract_function_body(row.get("definition") or "")
        matches_baseline = body_matches(row.get("definition") or "", reviewed["baseline"][signature])
        matches_final = body_matches(row.get("definition") or "", reviewed["final"][signature])
        if matches_baseline:
            baseline_matches += 1
        if matches_final:
            final_matches += 1
        if not matches_baseline:
            add_finding(
                findings,
                "BLOCKER",
                "catalog",
                f"{signature} does not match the reviewed pre-rollout baseline definition.",
            )
            status = "BLOCKED"
        if matches_final and not matches_baseline:
            add_finding(
                findings,
                "BLOCKER",
                "catalog",
                f"{signature} already matches the approved final definition.",
            )
            status = "BLOCKED"
        if row.get("owner") != "postgres":
            add_finding(findings, "BLOCKER", "catalog", f"{signature} is not owned by postgres.")
            status = "BLOCKED"
        if row.get("security_definer") is not False:
            add_finding(findings, "BLOCKER", "catalog", f"{signature} is not SECURITY INVOKER on the expected baseline.")
            status = "BLOCKED"
        if (row.get("search_path") or search_path_setting(row.get("config"))) != "public":
            add_finding(findings, "BLOCKER", "catalog", f"{signature} search_path is not public on the expected baseline.")
            status = "BLOCKED"
        execute = row.get("execute") or {}
        if execute.get("authenticated") is not True or execute.get("anon") or execute.get("service_role") or execute.get("public"):
            add_finding(findings, "BLOCKER", "catalog", f"{signature} EXECUTE privileges are not the reviewed baseline grants.")
            status = "BLOCKED"
        if "for update" not in live_body.lower():
            add_finding(findings, "BLOCKER", "catalog", f"{signature} does not lock the project FOR UPDATE.")
            status = "BLOCKED"
        if signature in (
            "public.reassign_project_client(text,uuid)",
            "public.clear_project_client(text,uuid)",
        ) and "for share" in live_body.lower():
            add_finding(findings, "BLOCKER", "catalog", f"{signature} already locks profiles FOR SHARE.")
            status = "BLOCKED"

    eligibility_rows = [
        row for row in functions if normalized_signature(row.get("signature") or "") == ELIGIBILITY_SIGNATURE
    ]
    if len(eligibility_rows) != 1:
        add_finding(findings, "BLOCKER", "catalog", "projects_guard_client_eligibility() is missing or overloaded.")
        status = "BLOCKED"
    else:
        row = eligibility_rows[0]
        live_body = extract_function_body(row.get("definition") or "")
        matches_current = body_matches(row.get("definition") or "", reviewed["baseline"][ELIGIBILITY_SIGNATURE])
        if row.get("owner") != "postgres" or row.get("security_definer") is not False:
            add_finding(findings, "BLOCKER", "catalog", "projects_guard_client_eligibility() is not the expected invoker function.")
            status = "BLOCKED"
        if (row.get("search_path") or "") != "public":
            add_finding(findings, "BLOCKER", "catalog", "projects_guard_client_eligibility() search_path is not public.")
            status = "BLOCKED"
        if matches_current:
            baseline_matches += 1
        elif "for share" not in live_body.lower() and "only active clients can be newly assigned" in live_body.lower():
            add_finding(
                findings,
                "WARNING",
                "catalog",
                "Eligibility uses an older unlocked definition. Later installer preparation must install the locking eligibility body.",
            )
        else:
            add_finding(findings, "BLOCKER", "catalog", "projects_guard_client_eligibility() is not a recognized baseline definition.")
            status = "BLOCKED"

    if 0 < final_matches < len(RPC_SIGNATURES) or (baseline_matches and final_matches and baseline_matches != len(RPC_SIGNATURES)):
        add_finding(findings, "BLOCKER", "catalog", "The relationship RPC installation state is mixed.")
        status = "BLOCKED"
    return status


def column_type_ok(actual: str, expected: str | None) -> bool:
    if expected is None:
        if actual in ("text", "integer", "numeric", "date", "uuid"):
            return True
        return actual.startswith("character varying") or actual.startswith("timestamp")
    if expected == "text":
        return actual == "text"
    return actual == expected or (expected == "numeric" and actual.startswith("numeric"))


def evaluate_schema(catalog: dict, findings: list[dict]) -> str:
    status = "PASS"
    relations = catalog.get("required_relations") or {}
    for name, present in relations.items():
        if name.startswith("storage."):
            continue
        if present is not True:
            add_finding(findings, "BLOCKER", "schema", f"Required relation {name} is missing.")
            status = "BLOCKED"

    columns = {row.get("column_name"): row.get("data_type") for row in catalog.get("project_columns") or []}
    for column_name, expected in REQUIRED_PROJECT_COLUMNS.items():
        actual = columns.get(column_name)
        if not actual:
            add_finding(findings, "BLOCKER", "schema", f"public.projects.{column_name} is missing.")
            status = "BLOCKED"
            continue
        if column_name in ("name", "status", "description") and actual != "text" and not str(actual).startswith("character varying"):
            add_finding(findings, "BLOCKER", "schema", f"public.projects.{column_name} is not text or varchar.")
            status = "BLOCKED"
        elif column_name == "created_at" and "timestamp" not in str(actual):
            add_finding(findings, "BLOCKER", "schema", "public.projects.created_at is not a timestamp.")
            status = "BLOCKED"
        elif expected and not column_type_ok(str(actual), expected):
            add_finding(findings, "BLOCKER", "schema", f"public.projects.{column_name} type is {actual}, expected {expected}.")
            status = "BLOCKED"

    lead_columns = {row.get("column_name"): row.get("data_type") for row in catalog.get("lead_columns") or []}
    if lead_columns.get("id") != "integer":
        add_finding(findings, "BLOCKER", "schema", "public.leads.id is not integer.")
        status = "BLOCKED"
    if "client_user_id" not in lead_columns or "converted_at" not in lead_columns:
        add_finding(findings, "BLOCKER", "schema", "Lead client-link columns are missing.")
        status = "BLOCKED"

    constraints = catalog.get("constraints") or []
    definitions = " ".join(row.get("definition") or "" for row in constraints)
    required_constraints = (
        ("projects primary key", "PRIMARY KEY (id)"),
        ("projects_lead_id_fkey", "FOREIGN KEY (lead_id)"),
        ("projects_client_user_id_fkey", "FOREIGN KEY (client_user_id)"),
        ("projects_employer_user_id_fkey", "FOREIGN KEY (employer_user_id)"),
        ("projects_developer_user_id_fkey", "FOREIGN KEY (developer_user_id)"),
        ("projects_progress_range", "CHECK"),
        ("access_grants auth foreign key", "FOREIGN KEY (user_id) REFERENCES auth.users(id)"),
    )
    for label, needle in required_constraints:
        if needle.lower() not in definitions.lower() and needle not in definitions:
            # Fall back to constraint names when definition text is normalized differently.
            names = {row.get("constraint_name") for row in constraints}
            named = {
                "projects_lead_id_fkey",
                "projects_client_user_id_fkey",
                "projects_employer_user_id_fkey",
                "projects_developer_user_id_fkey",
                "projects_progress_range",
            }
            if label in named and label in names:
                continue
            if label == "projects primary key" and any(
                row.get("constraint_type") == "p" and row.get("table_name") == "public.projects" for row in constraints
            ):
                continue
            if label == "access_grants auth foreign key" and any(
                row.get("table_name") == "public.access_grants"
                and "auth.users" in (row.get("definition") or "")
                and "ON DELETE CASCADE" in (row.get("definition") or "")
                for row in constraints
            ):
                continue
            add_finding(findings, "BLOCKER", "schema", f"Required constraint is missing: {label}.")
            status = "BLOCKED"

    profile_fk_rows = [
        row
        for row in constraints
        if row.get("table_name") == "public.access_grants"
        and "REFERENCES profiles(id)" in (row.get("definition") or "").replace("public.", "")
    ]
    if profile_fk_rows:
        add_finding(
            findings,
            "BLOCKER",
            "schema",
            "The profile-grant foreign key is already present. The expected pre-rollout baseline does not include it.",
        )
        status = "BLOCKED"

    indexes = catalog.get("indexes") or []
    if not any(
        row.get("table_name") == "public.access_grants"
        and row.get("is_unique")
        and row.get("leading_column") == "user_id"
        for row in indexes
    ):
        add_finding(findings, "BLOCKER", "schema", "The access_grants unique index beginning with user_id is missing.")
        status = "BLOCKED"
    if not any(row.get("table_name") == "public.project_assignments" and row.get("is_unique") for row in indexes):
        add_finding(findings, "BLOCKER", "schema", "The project_assignments unique index is missing.")
        status = "BLOCKED"
    return status


def evaluate_security(catalog: dict, findings: list[dict]) -> str:
    status = "PASS"
    triggers = {(row.get("table"), row.get("name")): row for row in catalog.get("triggers") or []}
    eligibility = triggers.get(("projects", "projects_guard_client_eligibility"))
    if not eligibility or eligibility.get("enabled") == "D":
        add_finding(findings, "BLOCKER", "security", "projects_guard_client_eligibility is missing or disabled.")
        status = "BLOCKED"
    elif "client_user_id" not in (eligibility.get("definition") or "") or "projects_guard_client_eligibility" not in (
        eligibility.get("definition") or ""
    ):
        add_finding(findings, "BLOCKER", "security", "projects_guard_client_eligibility trigger definition is unexpected.")
        status = "BLOCKED"

    progress = triggers.get(("projects", "projects_guard_progress"))
    if not progress or progress.get("enabled") == "D":
        add_finding(findings, "BLOCKER", "security", "projects_guard_progress is missing or disabled.")
        status = "BLOCKED"

    for table_name, trigger_name in (
        ("access_grants", "access_grants_limit_recipient"),
        ("access_grants", "access_grants_require_project"),
    ):
        trigger = triggers.get((table_name, trigger_name))
        if not trigger or trigger.get("enabled") == "D":
            add_finding(findings, "BLOCKER", "security", f"{trigger_name} is missing or disabled.")
            status = "BLOCKED"

    functions = {normalized_signature(row.get("signature") or ""): row for row in catalog.get("functions") or []}
    for signature in (
        "public.is_admin()",
        "public.can_read_record(text,text)",
        "public.app_role()",
        "public.profile_status()",
    ):
        if signature not in functions:
            add_finding(findings, "BLOCKER", "security", f"Required authorization helper {signature} is missing.")
            status = "BLOCKED"

    rls_rows = {(row.get("table")): row for row in catalog.get("rls") or []}
    for table_name in ("projects", "profiles", "access_grants", "tasks"):
        row = rls_rows.get(table_name)
        if not row or row.get("rls_enabled") is not True:
            add_finding(findings, "BLOCKER", "security", f"RLS is not enabled on public.{table_name}.")
            status = "BLOCKED"

    policies = catalog.get("policies") or []
    policy_names = {(row.get("table"), row.get("name")) for row in policies}
    for table_name, policy_name in (
        ("projects", "crm_admin_write"),
        ("projects", "crm_member_select"),
        ("profiles", "profiles_select"),
        ("access_grants", "grants_admin_write"),
        ("tasks", "tasks_select"),
    ):
        if (table_name, policy_name) not in policy_names:
            add_finding(findings, "BLOCKER", "security", f"Required policy {policy_name} is missing on public.{table_name}.")
            status = "BLOCKED"

    tasks_select = next((row for row in policies if row.get("table") == "tasks" and row.get("name") == "tasks_select"), None)
    qual = (tasks_select or {}).get("qual") or ""
    if tasks_select and (
        "is_admin()" not in qual
        or "developer" not in qual
        or "can_read_record" not in qual
        or "ELSE false" not in qual and "else false" not in qual.lower()
    ):
        add_finding(findings, "BLOCKER", "security", "tasks_select is not the fail-closed task read policy.")
        status = "BLOCKED"

    privileges = catalog.get("project_privileges") or {}
    if privileges.get("authenticated_table_update") is not True:
        add_finding(
            findings,
            "BLOCKER",
            "security",
            "authenticated does not have the expected pre-rollout table-level UPDATE privilege on public.projects.",
        )
        status = "BLOCKED"
    if privileges.get("authenticated_table_insert") is not True or privileges.get("authenticated_table_delete") is not True:
        add_finding(findings, "BLOCKER", "security", "authenticated is missing INSERT or DELETE on public.projects.")
        status = "BLOCKED"
    if privileges.get("authenticated_select_name") is not True or privileges.get("authenticated_select_client_user_id") is not True:
        add_finding(findings, "BLOCKER", "security", "authenticated is missing required project SELECT privileges.")
        status = "BLOCKED"
    if privileges.get("authenticated_select_budget") is True or privileges.get("authenticated_select_lead_id") is True:
        add_finding(findings, "BLOCKER", "security", "authenticated can SELECT budget or lead_id directly.")
        status = "BLOCKED"
    if privileges.get("postgres_table_update") is not True:
        add_finding(findings, "BLOCKER", "security", "postgres cannot UPDATE public.projects.")
        status = "BLOCKED"
    return status


def evaluate_data(catalog: dict, findings: list[dict]) -> str:
    status = "PASS"
    data = catalog.get("data") or {}
    required_counts = (
        "auth_users",
        "profiles",
        "active_administrators",
        "clients",
        "employers",
        "employees",
        "leads",
        "converted_leads",
        "projects",
        "access_grants",
        "project_assignments",
        "tasks",
        "task_assignments",
        "project_milestones",
        "project_updates",
        "project_messages",
    )
    for key in required_counts:
        if not isinstance(data.get(key), int):
            add_finding(findings, "BLOCKER", "data", f"Required aggregate count {key} is missing.")
            status = "BLOCKED"

    if data.get("active_administrators") == 0:
        add_finding(findings, "WARNING", "data", "No active administrator profile is present.")

    blockers = {
        "grants_without_auth_users": "Access grants without matching Auth users block the profile-grant foreign key.",
        "grants_without_profiles": "Access grants without matching profiles block the profile-grant foreign key.",
        "profiles_without_auth_users": "Profiles without matching Auth users are an identity integrity blocker.",
        "projects_invalid_client_reference": "A project client association does not match a profile.",
        "projects_invalid_employer_reference": "A project employer association does not match a profile.",
        "projects_invalid_developer_reference": "A project developer association does not match a profile.",
        "projects_invalid_lead_reference": "A project lead reference does not match a lead.",
        "assignments_invalid_profile_reference": "A project assignment does not match a profile.",
        "assignments_invalid_project_reference": "A project assignment does not match a project.",
        "tasks_invalid_assignee_reference": "A task assignee does not match a profile.",
        "tasks_invalid_project_reference": "A task project reference does not match a project.",
        "leads_invalid_client_link": "A lead client link does not match a client row.",
        "leads_partial_conversion_link": "A lead has only one of client_user_id and converted_at.",
        "projects_progress_out_of_range": "A project progress value is outside 0 through 100.",
    }
    for key, message in blockers.items():
        count = data.get(key)
        if not isinstance(count, int):
            add_finding(findings, "BLOCKER", "data", f"Required integrity count {key} is missing.")
            status = "BLOCKED"
        elif count > 0:
            add_finding(findings, "BLOCKER", "data", f"{message} count={count}.")
            status = "BLOCKED"

    if isinstance(data.get("auth_users_without_profiles"), int) and data.get("auth_users_without_profiles") > 0:
        add_finding(
            findings,
            "WARNING",
            "data",
            f"Auth users without profiles are present. count={data.get('auth_users_without_profiles')}.",
        )
    return status


def evaluate_historical(catalog: dict, findings: list[dict]) -> str:
    historical = catalog.get("historical") or {}
    classifications = (
        (
            "inactive_client_associations",
            "INFO",
            "Historical inactive client associations are allowed to remain and are not rewritten by installation.",
        ),
        (
            "client_associations_role_changed",
            "WARNING",
            "A project client association points at a profile whose role is no longer client.",
        ),
        (
            "employer_associations",
            "INFO",
            "Existing employer associations are historical operating data and are not rewritten by installation.",
        ),
        (
            "legacy_employer_access_grants",
            "WARNING",
            "Legacy employer access grants remain stored. Installation does not delete them.",
        ),
        (
            "non_project_access_grants",
            "WARNING",
            "Non-project access grants remain stored. Installation does not delete them.",
        ),
        (
            "project_lead_client_mismatches",
            "WARNING",
            "A converted lead and project client association need administrator review. This is not classified as confirmed corruption, and installation does not reassign it.",
        ),
        (
            "converted_lead_unassigned_projects",
            "WARNING",
            "A converted lead has an unassigned project. Linking requires explicit administrator confirmation.",
        ),
        (
            "converted_lead_different_client_projects",
            "WARNING",
            "A project is linked to a different client than its converted lead. No persisted intent record exists, so the difference requires review.",
        ),
    )
    status = "PASS"
    for key, classification, reason in classifications:
        count = historical.get(key)
        if not isinstance(count, int):
            add_finding(findings, "BLOCKER", "historical", f"Required historical count {key} is missing.")
            status = "BLOCKED"
            continue
        if count > 0:
            add_finding(findings, classification, "historical", f"{reason} count={count}.")
    return status


def evaluate_storage(catalog: dict, findings: list[dict]) -> str:
    status = "PASS"
    storage = catalog.get("storage") or {}
    if storage.get("buckets_table_exists") is not True or storage.get("objects_table_exists") is not True:
        add_finding(findings, "BLOCKER", "storage", "storage.buckets or storage.objects is missing.")
        status = "BLOCKED"
        return status
    bucket = storage.get("project_files_bucket")
    if not bucket or bucket.get("exists") is not True:
        add_finding(findings, "BLOCKER", "storage", "The project-files bucket is missing.")
        status = "BLOCKED"
    else:
        if bucket.get("public") is not False:
            add_finding(findings, "BLOCKER", "storage", "The project-files bucket is not private.")
            status = "BLOCKED"
        if bucket.get("file_size_limit") != 26214400:
            add_finding(findings, "WARNING", "storage", "The project-files bucket file-size limit differs from the reviewed 25 MiB value.")
        mime_types = bucket.get("allowed_mime_types") or []
        if list(mime_types) != list(APPROVED_MIME_TYPES):
            add_finding(findings, "WARNING", "storage", "The project-files allowed MIME type list differs from the reviewed configuration.")
    if not isinstance(storage.get("object_count"), int) or not isinstance(storage.get("bucket_count"), int):
        add_finding(findings, "BLOCKER", "storage", "Storage object or bucket counts are missing.")
        status = "BLOCKED"
    orphaned = storage.get("orphaned_object_bucket_references")
    if not isinstance(orphaned, int):
        add_finding(findings, "BLOCKER", "storage", "Orphaned storage object-to-bucket count is missing.")
        status = "BLOCKED"
    elif orphaned > 0:
        add_finding(findings, "WARNING", "storage", f"Storage objects reference a missing bucket. count={orphaned}.")
    add_finding(
        findings,
        "INFO",
        "storage",
        "Storage metadata inspection does not prove that storage file bytes have been backed up.",
    )
    return status


def payload_contains_sensitive_data(catalog: dict) -> list[str]:
    serialized = json.dumps(catalog).lower()
    issues = []
    for marker in PERSONAL_MARKERS:
        if f'"{marker}"' in serialized:
            issues.append(marker)
    return issues


def evaluate_inspection(catalog: dict, reviewed: dict[str, dict[str, str]] | None = None) -> dict:
    findings: list[dict] = []
    completed = catalog.get("checks_completed") or []
    missing_checks = [name for name in REQUIRED_CHECKS if name not in completed]
    if missing_checks:
        add_finding(
            findings,
            "BLOCKER",
            "inspection",
            "Required checks were skipped: " + ", ".join(missing_checks),
        )

    identity_status = evaluate_identity(catalog, findings)
    catalog_status = evaluate_catalog(catalog, reviewed or load_reviewed_bodies(), findings)
    schema_status = evaluate_schema(catalog, findings)
    security_status = evaluate_security(catalog, findings)
    data_status = evaluate_data(catalog, findings)
    historical_status = evaluate_historical(catalog, findings)
    storage_status = evaluate_storage(catalog, findings)

    sensitive = payload_contains_sensitive_data(catalog)
    if sensitive:
        add_finding(findings, "BLOCKER", "inspection", "Inspection output included excluded personal fields.")

    blockers = [item for item in findings if item["classification"] == "BLOCKER"]
    warnings = [item for item in findings if item["classification"] == "WARNING"]
    identity_failed = identity_status != "PASS" or missing_checks or sensitive
    if identity_failed:
        overall = FAILED_RESULT
    elif blockers:
        overall = BLOCKED_RESULT
    else:
        overall = READY_RESULT

    return {
        "identity_status": identity_status,
        "catalog_status": catalog_status,
        "schema_status": schema_status,
        "security_status": security_status,
        "data_status": data_status,
        "historical_status": historical_status,
        "storage_status": storage_status,
        "blockers": len(blockers),
        "warnings": len(warnings),
        "overall": overall,
        "findings": findings,
        "identity": catalog.get("identity") or {},
    }


def render_report(result: dict) -> str:
    identity = result.get("identity") or {}
    lines = [
        "Working-local rollout readiness inspection",
        f"Database identity: {identity.get('database')} user={identity.get('current_user')} session={identity.get('session_user')}",
        f"Read-only transaction: {identity.get('transaction_read_only')} isolation={identity.get('transaction_isolation')}",
        f"Unix socket: {identity.get('unix_socket')} writable primary: {identity.get('writable_primary')}",
        f"Baseline catalog status: {result.get('catalog_status')}",
        f"Schema compatibility status: {result.get('schema_status')}",
        f"Security prerequisite status: {result.get('security_status')}",
        f"Data integrity status: {result.get('data_status')}",
        f"Storage metadata status: {result.get('storage_status')}",
        f"Number of blockers: {result.get('blockers')}",
        f"Number of warnings: {result.get('warnings')}",
        f"Overall result: {result.get('overall')}",
        "A successful readiness result is not installation authorization.",
    ]
    for finding in result.get("findings") or []:
        lines.append(f"{finding['classification']}: [{finding['area']}] {finding['message']}")
    return "\n".join(lines)


def exit_status_for(result_name: str) -> int:
    if result_name == READY_RESULT:
        return 0
    if result_name == BLOCKED_RESULT:
        return 2
    return 1


def inspect() -> int:
    reject_command_line_arguments(sys.argv[1:])
    reject_connection_overrides(os.environ)
    verify_local_docker_context()
    if DATABASE == FORBIDDEN_DATABASE:
        raise InspectionError("Inspection refused: disposable database target is forbidden.")
    sql_text = SQL_PATH.read_text(encoding="utf-8")
    payload = run_sql_inspection(sql_text)
    catalog = parse_inspection_payload(payload)
    result = evaluate_inspection(catalog)
    print(render_report(result))
    return exit_status_for(result["overall"])


def main() -> int:
    try:
        return inspect()
    except InspectionError as error:
        print(FAILED_RESULT)
        print(sanitize_text(str(error)))
        return 1


if __name__ == "__main__":
    sys.exit(main())
