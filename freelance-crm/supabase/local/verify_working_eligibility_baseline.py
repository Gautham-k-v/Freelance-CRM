#!/usr/bin/env python3
"""Read-only historical eligibility baseline verifier.

This wrapper inspects only the local Docker database postgres as postgres.
It never reads environment files or hosted credentials, and it never installs
the rollout.
"""

from __future__ import annotations

import difflib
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
INSTALLER_PATH = SCRIPT_DIR / "working_local_atomic_save_install.sql"
ELIGIBILITY_SIGNATURE = "public.projects_guard_client_eligibility()"
TRIGGER_NAME = "projects_guard_client_eligibility"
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
REQUIRED_CHECKS = (
    "identity",
    "function",
    "body",
    "metadata",
    "trigger",
    "extractor",
)
MATCH_RESULT = "HISTORICAL BASELINE MATCH"
MISMATCH_RESULT = "HISTORICAL BASELINE MISMATCH"
FAILED_RESULT = "INSPECTION FAILED"

# Original-case historical body recovered for exact string-literal comparison.
# Runtime extraction still requires this body to installer-normalize to the
# complete historical body embedded in working_local_atomic_save_install.sql.
EXPECTED_EXACT_HISTORICAL_BODY = """declare
  client_role text;
  client_status text;
begin
  if tg_op = 'UPDATE'
    and new.client_user_id is not distinct from old.client_user_id
  then
    return new;
  end if;

  if new.client_user_id is null then
    return new;
  end if;

  -- Ordinary read. No profile lock. The status can change before commit.
  select profiles.role, profiles.status
    into client_role, client_status
  from public.profiles
  where profiles.id = new.client_user_id;

  if client_role is distinct from 'client'
    or client_status is distinct from 'active'
  then
    raise exception 'Choose a client account. Only active clients can be newly assigned to projects.';
  end if;

  return new;
end;"""

EXPECTED_TRIGGER_DEFINITIONS = (
    "CREATE TRIGGER projects_guard_client_eligibility BEFORE INSERT OR UPDATE OF client_user_id ON public.projects FOR EACH ROW EXECUTE FUNCTION public.projects_guard_client_eligibility()",
    "CREATE TRIGGER projects_guard_client_eligibility BEFORE INSERT OR UPDATE OF client_user_id ON public.projects FOR EACH ROW EXECUTE PROCEDURE public.projects_guard_client_eligibility()",
    "CREATE TRIGGER projects_guard_client_eligibility BEFORE INSERT OR UPDATE OF client_user_id ON projects FOR EACH ROW EXECUTE FUNCTION projects_guard_client_eligibility()",
    "CREATE TRIGGER projects_guard_client_eligibility BEFORE INSERT OR UPDATE OF client_user_id ON projects FOR EACH ROW EXECUTE PROCEDURE projects_guard_client_eligibility()",
)

INSPECTION_SQL = """
BEGIN TRANSACTION ISOLATION LEVEL REPEATABLE READ READ ONLY;

SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

DO $guard$
BEGIN
  IF current_database() IS DISTINCT FROM 'postgres' THEN
    RAISE EXCEPTION
      'Inspection refused: expected database postgres. current_database=%',
      current_database();
  END IF;

  IF current_database() IS NOT DISTINCT FROM 'freelance_crm_concurrency_test' THEN
    RAISE EXCEPTION
      'Inspection refused: freelance_crm_concurrency_test is not the working database.';
  END IF;

  IF current_user IS DISTINCT FROM 'postgres'
    OR session_user IS DISTINCT FROM 'postgres'
  THEN
    RAISE EXCEPTION
      'Inspection refused: expected current_user and session_user postgres. current_user=%, session_user=%',
      current_user,
      session_user;
  END IF;

  IF current_setting('transaction_read_only') IS DISTINCT FROM 'on' THEN
    RAISE EXCEPTION
      'Inspection refused: expected transaction_read_only=on. transaction_read_only=%',
      current_setting('transaction_read_only');
  END IF;

  IF current_setting('transaction_isolation') IS DISTINCT FROM 'repeatable read' THEN
    RAISE EXCEPTION
      'Inspection refused: expected repeatable read isolation. transaction_isolation=%',
      current_setting('transaction_isolation');
  END IF;

  IF pg_catalog.inet_server_addr() IS NOT NULL
    OR pg_catalog.inet_client_addr() IS NOT NULL
  THEN
    RAISE EXCEPTION
      'Inspection refused: expected a local Unix-domain socket connection.';
  END IF;

  IF pg_catalog.pg_is_in_recovery() THEN
    RAISE EXCEPTION
      'Inspection refused: expected a writable primary database.';
  END IF;
END
$guard$;

SELECT pg_catalog.json_build_object(
  'checks_completed', pg_catalog.json_build_array(
    'identity',
    'function',
    'body',
    'metadata',
    'trigger',
    'extractor'
  ),
  'identity', pg_catalog.json_build_object(
    'database', current_database(),
    'current_user', current_user,
    'session_user', session_user,
    'transaction_read_only', current_setting('transaction_read_only'),
    'transaction_isolation', current_setting('transaction_isolation'),
    'unix_socket', pg_catalog.inet_server_addr() IS NULL AND pg_catalog.inet_client_addr() IS NULL,
    'in_recovery', pg_catalog.pg_is_in_recovery(),
    'writable_primary', NOT pg_catalog.pg_is_in_recovery()
  ),
  'function', (
    SELECT pg_catalog.json_build_object(
      'exists', function_oid IS NOT NULL,
      'overload_count', (
        SELECT count(*)
        FROM pg_catalog.pg_proc AS proc
        JOIN pg_catalog.pg_namespace AS nsp
          ON nsp.oid = proc.pronamespace
        WHERE nsp.nspname = 'public'
          AND proc.proname = 'projects_guard_client_eligibility'
      ),
      'signature', CASE
        WHEN function_oid IS NULL THEN NULL
        ELSE 'public.projects_guard_client_eligibility()'
      END,
      'identity_arguments', CASE
        WHEN function_oid IS NULL THEN NULL
        ELSE pg_catalog.pg_get_function_identity_arguments(function_oid)
      END,
      'return_type', CASE
        WHEN function_oid IS NULL THEN NULL
        ELSE pg_catalog.pg_get_function_result(function_oid)
      END,
      'owner', CASE
        WHEN function_oid IS NULL THEN NULL
        ELSE pg_catalog.pg_get_userbyid(proc.proowner)
      END,
      'security_definer', proc.prosecdef,
      'volatility', proc.provolatile,
      'search_path', (
        SELECT pg_catalog.btrim(pg_catalog.split_part(config_item, '=', 2))
        FROM pg_catalog.unnest(proc.proconfig) AS config_item
        WHERE pg_catalog.split_part(config_item, '=', 1) = 'search_path'
        LIMIT 1
      ),
      'definition', CASE
        WHEN function_oid IS NULL THEN NULL
        ELSE pg_catalog.pg_get_functiondef(function_oid)
      END,
      'prosrc', proc.prosrc,
      'execute', pg_catalog.json_build_object(
        'postgres', CASE WHEN function_oid IS NULL THEN NULL ELSE pg_catalog.has_function_privilege('postgres', function_oid, 'EXECUTE') END,
        'authenticated', CASE WHEN function_oid IS NULL THEN NULL ELSE pg_catalog.has_function_privilege('authenticated', function_oid, 'EXECUTE') END,
        'anon', CASE WHEN function_oid IS NULL THEN NULL ELSE pg_catalog.has_function_privilege('anon', function_oid, 'EXECUTE') END,
        'service_role', CASE WHEN function_oid IS NULL THEN NULL ELSE pg_catalog.has_function_privilege('service_role', function_oid, 'EXECUTE') END,
        'public', CASE
          WHEN function_oid IS NULL THEN NULL
          ELSE EXISTS (
            SELECT 1
            FROM pg_catalog.aclexplode(
              COALESCE(proc.proacl, pg_catalog.acldefault('f', proc.proowner))
            ) AS acl
            WHERE acl.grantee = 0
              AND acl.privilege_type = 'EXECUTE'
          )
        END
      )
    )
    FROM (
      SELECT pg_catalog.to_regprocedure('public.projects_guard_client_eligibility()') AS function_oid
    ) AS target
    LEFT JOIN pg_catalog.pg_proc AS proc
      ON proc.oid = target.function_oid
  ),
  'trigger', (
    SELECT pg_catalog.json_build_object(
      'exists', trg.oid IS NOT NULL,
      'name', trg.tgname,
      'enabled', trg.tgenabled,
      'tgtype', trg.tgtype,
      'definition', CASE
        WHEN trg.oid IS NULL THEN NULL
        ELSE pg_catalog.pg_get_triggerdef(trg.oid, true)
      END,
      'function', CASE
        WHEN fn.oid IS NULL THEN NULL
        ELSE fn_nsp.nspname || '.' || fn.proname
      END,
      'client_user_id_attnum', client_col.attnum,
      'tgattr_first', trg.tgattr[0],
      'tgattr_second', trg.tgattr[1]
    )
    FROM pg_catalog.pg_class AS rel
    JOIN pg_catalog.pg_namespace AS nsp
      ON nsp.oid = rel.relnamespace
    LEFT JOIN pg_catalog.pg_trigger AS trg
      ON trg.tgrelid = rel.oid
     AND trg.tgname = 'projects_guard_client_eligibility'
     AND NOT trg.tgisinternal
    LEFT JOIN pg_catalog.pg_proc AS fn
      ON fn.oid = trg.tgfoid
    LEFT JOIN pg_catalog.pg_namespace AS fn_nsp
      ON fn_nsp.oid = fn.pronamespace
    LEFT JOIN pg_catalog.pg_attribute AS client_col
      ON client_col.attrelid = rel.oid
     AND client_col.attname = 'client_user_id'
     AND NOT client_col.attisdropped
    WHERE nsp.nspname = 'public'
      AND rel.relname = 'projects'
  )
)::text;

ROLLBACK;
"""


class InspectionError(Exception):
    pass


def installer_normalize(text: str) -> str:
    return " ".join((text or "").split()).lower().strip()


def collapse_whitespace(text: str) -> str:
    return " ".join((text or "").split()).strip()


def extract_function_body(definition: str) -> str:
    match = re.search(
        r"AS\s+(\$[A-Za-z0-9_]*\$)(.*?)\1",
        definition or "",
        flags=re.IGNORECASE | re.DOTALL,
    )
    if not match:
        return ""
    return match.group(2)


def installer_extract_normalized_body(definition: str) -> str:
    body = extract_function_body(definition)
    if not body:
        return ""
    return installer_normalize(body)


def extract_string_literals(sql: str) -> list[str]:
    literals: list[str] = []
    index = 0
    text = sql or ""
    while index < len(text):
        char = text[index]
        if char == "'":
            index += 1
            literal = []
            while index < len(text):
                if text[index] == "'" and index + 1 < len(text) and text[index + 1] == "'":
                    literal.append("'")
                    index += 2
                    continue
                if text[index] == "'":
                    index += 1
                    break
                literal.append(text[index])
                index += 1
            literals.append("".join(literal))
            continue
        if char == "$":
            tag_match = re.match(r"\$[A-Za-z0-9_]*\$", text[index:])
            if tag_match:
                tag = tag_match.group(0)
                end = text.find(tag, index + len(tag))
                if end == -1:
                    literals.append(text[index:])
                    break
                literals.append(text[index : end + len(tag)])
                index = end + len(tag)
                continue
        index += 1
    return literals


def exact_body_form(sql: str) -> str:
    """Collapse whitespace outside string literals and quoted identifiers."""
    text = sql or ""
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
        if char == "'":
            start = index
            index += 1
            while index < len(text):
                if text[index] == "'" and index + 1 < len(text) and text[index + 1] == "'":
                    index += 2
                    continue
                if text[index] == "'":
                    index += 1
                    break
                index += 1
            pieces.append(text[start:index])
            continue
        if char == '"':
            start = index
            index += 1
            while index < len(text):
                if text[index] == '"' and index + 1 < len(text) and text[index + 1] == '"':
                    index += 2
                    continue
                if text[index] == '"':
                    index += 1
                    break
                index += 1
            pieces.append(text[start:index])
            continue
        pieces.append(char)
        index += 1
    return "".join(pieces).strip()


def extract_installer_historical_body(installer_sql: str) -> str:
    match = re.search(
        r"VALUES \('baseline', 'public\.projects_guard_client_eligibility\(\)', \$expected_body\$(.*?)\$expected_body\$\);",
        installer_sql or "",
        flags=re.DOTALL,
    )
    if not match:
        raise InspectionError(
            "The working-local installer does not embed the historical eligibility body."
        )
    body = match.group(1)
    if not body.strip():
        raise InspectionError("The embedded historical eligibility body is empty.")
    return body


def load_expected_bodies(installer_path: Path | None = None) -> dict[str, str]:
    path = INSTALLER_PATH if installer_path is None else installer_path
    try:
        installer_sql = path.read_text(encoding="utf-8")
    except OSError as error:
        raise InspectionError("The working-local installer could not be read.") from error
    embedded = extract_installer_historical_body(installer_sql)
    if installer_normalize(EXPECTED_EXACT_HISTORICAL_BODY) != installer_normalize(embedded):
        raise InspectionError(
            "The exact historical body does not installer-normalize to the embedded installer body."
        )
    if extract_string_literals(EXPECTED_EXACT_HISTORICAL_BODY) != [
        "UPDATE",
        "client",
        "active",
        "Choose a client account. Only active clients can be newly assigned to projects.",
    ]:
        raise InspectionError("The exact historical body string literals are not the reviewed literals.")
    return {
        "installer_normalized": installer_normalize(embedded),
        "exact": EXPECTED_EXACT_HISTORICAL_BODY,
    }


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


def sanitize_text(text: str) -> str:
    redacted = text or ""
    for marker in SENSITIVE_MARKERS:
        redacted = re.sub(rf"(?i){re.escape(marker)}\S*", "[redacted]", redacted)
    return redacted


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
        raise InspectionError("Historical eligibility inspection timed out.") from error
    except OSError as error:
        raise InspectionError("Historical eligibility inspection could not start.") from error

    if completed.returncode != 0:
        detail = sanitize_text((completed.stderr or completed.stdout or "inspection query failed").strip())
        last_line = detail.splitlines()[-1] if detail else "inspection query failed"
        raise InspectionError(last_line)
    payload = (completed.stdout or "").strip()
    if not payload:
        raise InspectionError("Historical eligibility inspection returned no rows.")
    return payload


def parse_inspection_payload(payload: str) -> dict:
    try:
        catalog = json.loads(payload)
    except json.JSONDecodeError as error:
        raise InspectionError("Historical eligibility inspection did not return JSON.") from error
    if not isinstance(catalog, dict):
        raise InspectionError("Historical eligibility inspection returned an unexpected payload.")
    return catalog


def add_finding(findings: list[dict], classification: str, area: str, message: str) -> None:
    findings.append(
        {
            "classification": classification,
            "area": area,
            "message": message,
        }
    )


def focused_body_diff(expected: str, live: str) -> str:
    expected_lines = exact_body_form(expected).splitlines() or [exact_body_form(expected)]
    live_lines = exact_body_form(live).splitlines() or [exact_body_form(live)]
    diff = difflib.unified_diff(
        expected_lines,
        live_lines,
        fromfile="expected_historical_body",
        tofile="live_function_body",
        lineterm="",
    )
    return "\n".join(diff)


def payload_contains_sensitive_data(catalog: dict) -> list[str]:
    serialized = json.dumps(catalog).lower()
    issues = []
    for marker in PERSONAL_MARKERS:
        if f'"{marker}"' in serialized:
            issues.append(marker)
    return issues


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


def evaluate_function_presence(catalog: dict, findings: list[dict]) -> str:
    function = catalog.get("function") or {}
    if function.get("exists") is not True or function.get("overload_count") != 1:
        add_finding(
            findings,
            "BLOCKER",
            "function",
            "public.projects_guard_client_eligibility() is missing or overloaded.",
        )
        return "FAIL"
    if function.get("signature") != ELIGIBILITY_SIGNATURE:
        add_finding(findings, "BLOCKER", "function", "The live eligibility signature is unexpected.")
        return "FAIL"
    if function.get("identity_arguments") not in ("", None):
        add_finding(findings, "BLOCKER", "function", "The live eligibility function is not argumentless.")
        return "FAIL"
    return "PASS"


def evaluate_metadata(catalog: dict, findings: list[dict]) -> str:
    function = catalog.get("function") or {}
    status = "PASS"
    if function.get("return_type") != "trigger":
        add_finding(findings, "BLOCKER", "metadata", "Return type is not trigger.")
        status = "MISMATCH"
    if function.get("owner") != "postgres":
        add_finding(findings, "BLOCKER", "metadata", "Owner is not postgres.")
        status = "MISMATCH"
    if function.get("security_definer") is not False:
        add_finding(findings, "BLOCKER", "metadata", "The function is not SECURITY INVOKER.")
        status = "MISMATCH"
    if function.get("search_path") != "public":
        add_finding(findings, "BLOCKER", "metadata", "search_path is not public.")
        status = "MISMATCH"
    if function.get("volatility") != "v":
        add_finding(findings, "BLOCKER", "metadata", "Volatility is not VOLATILE.")
        status = "MISMATCH"
    execute = function.get("execute") or {}
    if (
        execute.get("postgres") is not True
        or execute.get("authenticated") is not True
        or execute.get("anon") is not False
        or execute.get("service_role") is not False
        or execute.get("public") is not False
    ):
        add_finding(
            findings,
            "BLOCKER",
            "metadata",
            "Execution privileges are not limited to postgres and authenticated.",
        )
        status = "MISMATCH"
    return status


def evaluate_trigger(catalog: dict, findings: list[dict]) -> str:
    trigger = catalog.get("trigger") or {}
    status = "PASS"
    if trigger.get("exists") is not True:
        add_finding(findings, "BLOCKER", "trigger", "projects_guard_client_eligibility trigger is missing.")
        return "FAIL"
    if trigger.get("enabled") != "O":
        add_finding(findings, "BLOCKER", "trigger", "projects_guard_client_eligibility trigger is not enabled.")
        status = "MISMATCH"
    definition = collapse_whitespace(trigger.get("definition") or "")
    if definition not in EXPECTED_TRIGGER_DEFINITIONS:
        add_finding(
            findings,
            "BLOCKER",
            "trigger",
            "The complete trigger definition is not the expected BEFORE INSERT OR UPDATE OF client_user_id trigger.",
        )
        status = "MISMATCH"
    tgtype = trigger.get("tgtype")
    if not isinstance(tgtype, int):
        add_finding(findings, "BLOCKER", "trigger", "Trigger tgtype is missing.")
        status = "FAIL"
    else:
        if (
            (tgtype & 1) != 1
            or (tgtype & 2) != 2
            or (tgtype & 4) != 4
            or (tgtype & 16) != 16
            or (tgtype & 8) != 0
            or (tgtype & 32) != 0
            or (tgtype & 64) != 0
        ):
            add_finding(
                findings,
                "BLOCKER",
                "trigger",
                "Trigger tgtype is not BEFORE INSERT OR UPDATE FOR EACH ROW.",
            )
            status = "MISMATCH"
    if trigger.get("function") not in (
        "public.projects_guard_client_eligibility",
        "projects_guard_client_eligibility",
    ):
        add_finding(findings, "BLOCKER", "trigger", "The trigger does not call projects_guard_client_eligibility.")
        status = "MISMATCH"
    if trigger.get("tgattr_first") != trigger.get("client_user_id_attnum") or trigger.get("tgattr_second") is not None:
        add_finding(findings, "BLOCKER", "trigger", "The trigger is not limited to client_user_id.")
        status = "MISMATCH"
    return status


def evaluate_bodies(catalog: dict, expected: dict[str, str], findings: list[dict]) -> dict:
    function = catalog.get("function") or {}
    definition = function.get("definition") or ""
    prosrc = function.get("prosrc") or ""
    extracted = extract_function_body(definition)
    installer_live = installer_extract_normalized_body(definition)
    installer_prosrc = installer_normalize(prosrc)
    installer_expected = expected["installer_normalized"]
    exact_live = exact_body_form(extracted)
    exact_prosrc = exact_body_form(prosrc)
    exact_expected = exact_body_form(expected["exact"])
    live_literals = extract_string_literals(extracted)
    expected_literals = extract_string_literals(expected["exact"])

    extractor_ok = bool(extracted) and exact_live == exact_prosrc
    installer_match = bool(installer_live) and installer_live == installer_expected
    installer_prosrc_match = bool(installer_prosrc) and installer_prosrc == installer_expected
    exact_match = bool(exact_live) and exact_live == exact_expected
    literal_match = live_literals == expected_literals
    locking_final = "for share" in installer_live

    result = {
        "extracted_body": extracted,
        "prosrc": prosrc,
        "installer_live": installer_live,
        "installer_match": installer_match,
        "installer_prosrc_match": installer_prosrc_match,
        "exact_match": exact_match,
        "literal_match": literal_match,
        "extractor_ok": extractor_ok,
        "diff": "",
    }

    if not extracted:
        add_finding(findings, "BLOCKER", "extractor", "The live pg_get_functiondef body could not be extracted.")
    elif not extractor_ok:
        add_finding(
            findings,
            "BLOCKER",
            "extractor",
            "Extracted pg_get_functiondef body differs from pg_proc.prosrc after exact whitespace-preserving comparison.",
        )
        result["diff"] = focused_body_diff(prosrc, extracted)

    if not installer_match or not exact_match or not literal_match:
        add_finding(
            findings,
            "BLOCKER",
            "body",
            "The live eligibility body does not match the complete recovered historical definition.",
        )
        if not result["diff"]:
            result["diff"] = focused_body_diff(expected["exact"], extracted or prosrc)
        if locking_final:
            add_finding(
                findings,
                "BLOCKER",
                "body",
                "The live eligibility body is not the historical unlocked definition.",
            )
    elif not installer_prosrc_match:
        add_finding(
            findings,
            "BLOCKER",
            "body",
            "pg_proc.prosrc does not installer-normalize to the embedded historical body.",
        )
        result["diff"] = focused_body_diff(expected["exact"], prosrc)

    return result


def evaluate_inspection(catalog: dict, expected: dict[str, str] | None = None) -> dict:
    findings: list[dict] = []
    expected_bodies = expected or load_expected_bodies()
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
    function_status = evaluate_function_presence(catalog, findings)
    metadata_status = evaluate_metadata(catalog, findings)
    trigger_status = evaluate_trigger(catalog, findings)
    body_result = evaluate_bodies(catalog, expected_bodies, findings)

    sensitive = payload_contains_sensitive_data(catalog)
    if sensitive:
        add_finding(findings, "BLOCKER", "inspection", "Inspection output included excluded personal fields.")

    body_status = (
        "PASS"
        if body_result["installer_match"]
        and body_result["exact_match"]
        and body_result["literal_match"]
        and body_result["installer_prosrc_match"]
        else "MISMATCH"
    )
    extractor_status = "PASS" if body_result["extractor_ok"] else "FAIL"

    identity_failed = identity_status != "PASS" or missing_checks or sensitive or function_status != "PASS"
    inspection_failed = identity_failed or extractor_status != "PASS" or trigger_status == "FAIL" or metadata_status == "FAIL"
    mismatch = (
        body_status != "PASS"
        or metadata_status == "MISMATCH"
        or trigger_status == "MISMATCH"
    )

    if inspection_failed:
        overall = FAILED_RESULT
    elif mismatch:
        overall = MISMATCH_RESULT
    else:
        overall = MATCH_RESULT

    return {
        "identity_status": identity_status,
        "function_status": function_status,
        "body_status": body_status,
        "metadata_status": metadata_status,
        "trigger_status": trigger_status,
        "extractor_status": extractor_status,
        "overall": overall,
        "findings": findings,
        "identity": catalog.get("identity") or {},
        "function": catalog.get("function") or {},
        "trigger": catalog.get("trigger") or {},
        "body": body_result,
        "checks_completed": completed,
    }


def render_report(result: dict) -> str:
    identity = result.get("identity") or {}
    function = result.get("function") or {}
    trigger = result.get("trigger") or {}
    body = result.get("body") or {}
    lines = [
        "Working-local historical eligibility baseline inspection",
        f"Database identity: {identity.get('database')} user={identity.get('current_user')} session={identity.get('session_user')}",
        f"Read-only transaction: {identity.get('transaction_read_only')} isolation={identity.get('transaction_isolation')}",
        f"Unix socket: {identity.get('unix_socket')} writable primary: {identity.get('writable_primary')}",
        f"Function existence: {function.get('exists')} signature={function.get('signature')}",
        f"Historical body comparison: {result.get('body_status')}",
        f"Installer-normalized match: {body.get('installer_match')}",
        f"Exact body match: {body.get('exact_match')}",
        f"String-literal match: {body.get('literal_match')}",
        f"Function metadata comparison: {result.get('metadata_status')}",
        f"Trigger comparison: {result.get('trigger_status')} enabled={trigger.get('enabled')}",
        f"Body extractor verification: {result.get('extractor_status')}",
        f"Overall verdict: {result.get('overall')}",
        "A live match does not independently prove historical repository provenance.",
        "A successful match is not installation authorization.",
    ]
    if result.get("overall") == MISMATCH_RESULT and body.get("diff"):
        lines.append("Function-body diff:")
        lines.append(body["diff"])
        lines.append("The live definition was not accepted as trusted. Separate review of the difference is required.")
    for finding in result.get("findings") or []:
        lines.append(f"{finding['classification']}: [{finding['area']}] {finding['message']}")
    return "\n".join(lines)


def exit_status_for(result_name: str) -> int:
    if result_name == MATCH_RESULT:
        return 0
    if result_name == MISMATCH_RESULT:
        return 2
    return 1


def inspect() -> int:
    reject_command_line_arguments(sys.argv[1:])
    reject_connection_overrides(os.environ)
    verify_local_docker_context()
    if DATABASE == FORBIDDEN_DATABASE:
        raise InspectionError("Inspection refused: disposable database target is forbidden.")
    expected = load_expected_bodies()
    payload = run_sql_inspection(INSPECTION_SQL)
    catalog = parse_inspection_payload(payload)
    result = evaluate_inspection(catalog, expected)
    report = render_report(result)
    print(sanitize_text(report) if result["overall"] == FAILED_RESULT else report)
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
