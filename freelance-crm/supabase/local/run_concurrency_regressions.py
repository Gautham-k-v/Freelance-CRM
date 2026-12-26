#!/usr/bin/env python3
"""Run the sequential project-relationship regression suites on the disposable database.

The target database is hardcoded. This runner never selects a database from the
environment or from command-line arguments, and it never connects to the working
postgres database or to a hosted project.
"""

from __future__ import annotations

import csv
import io
import json
import subprocess
import sys
import tempfile
from pathlib import Path

CONTAINER = "supabase_db_freelance-crm-local"
DB_USER = "postgres"
TARGET_DB = "freelance_crm_concurrency_test"
FORBIDDEN_DB = "postgres"
PREFLIGHT_TIMEOUT_SECONDS = 30
SUITE_TIMEOUT_SECONDS = 240
CLEANUP_TIMEOUT_SECONDS = 30

SCRIPT_DIR = Path(__file__).resolve().parent

SUITES = (
    {
        "name": "reassign_project_client_runtime_test",
        "file": "reassign_project_client_runtime_test.sql",
        "expected": 9,
    },
    {
        "name": "revoke_project_access_runtime_test",
        "file": "revoke_project_access_runtime_test.sql",
        "expected": 16,
    },
    {
        "name": "clear_project_client_runtime_test",
        "file": "clear_project_client_runtime_test.sql",
        "expected": 23,
    },
    {
        "name": "reassign_project_client_expected_runtime_test",
        "file": "reassign_project_client_expected_runtime_test.sql",
        "expected": 25,
    },
    {
        "name": "project_client_eligibility_runtime_test",
        "file": "project_client_eligibility_runtime_test.sql",
        "expected": 40,
    },
    {
        "name": "project_client_write_security_runtime_test",
        "file": "project_client_write_security_runtime_test.sql",
        "expected": 67,
        "timeout": 360,
    },
    {
        "name": "profile_grant_referential_integrity_runtime_test",
        "file": "profile_grant_referential_integrity_runtime_test.sql",
        "expected": 49,
        "timeout": 360,
    },
    {
        "name": "project_client_eligibility_concurrency_runtime_test",
        "file": "project_client_eligibility_concurrency_runtime_test.sql",
        "expected": 32,
        "timeout": 360,
    },
    {
        "name": "save_project_atomic_runtime_test",
        "file": "save_project_atomic_runtime_test.sql",
        "expected": 46,
        "timeout": 360,
    },
)

EXISTING_SEQUENTIAL_SUITES = 8
EXISTING_SEQUENTIAL_CASES = 261

HARDENED_SEARCH_PATH = "pg_catalog, public, pg_temp"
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
DENIED_UPDATE_COLUMNS = (
    "client_user_id",
    "progress",
    "id",
    "created_at",
)

REQUIRED_FUNCTIONS = (
    "public.reassign_project_client(text,uuid)",
    "public.revoke_project_access(text,uuid,boolean)",
    "public.clear_project_client(text,uuid)",
    "public.reassign_project_client_expected(text,uuid,uuid)",
    "public.projects_guard_client_eligibility()",
)
ATOMIC_SAVE_SIGNATURE = (
    "public.save_project_atomic(text,uuid,text,uuid,uuid,text,uuid,text,integer,numeric,text,text,date,date,text)"
)
ATOMIC_SAVE_ARGUMENT_NAMES = (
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
)

APPLICATION_TABLES = (
    "auth.users",
    "public.profiles",
    "public.projects",
    "public.clients",
    "public.employees",
    "public.employers",
    "public.leads",
    "public.tasks",
    "public.access_grants",
    "public.project_assignments",
    "public.project_messages",
    "public.project_milestones",
    "public.project_updates",
    "storage.objects",
)

RESULT_HEADER = ("sort", "result", "test_id", "detail")

IDENTITY_GUARD_SQL = """
DO $identity_guard$
BEGIN
  IF current_database() IS DISTINCT FROM 'freelance_crm_concurrency_test' THEN
    RAISE EXCEPTION 'identity guard failed: current_database() is %', current_database();
  END IF;
  IF current_user IS DISTINCT FROM 'postgres' THEN
    RAISE EXCEPTION 'identity guard failed: current_user is %', current_user;
  END IF;
END
$identity_guard$;
"""

FORBIDDEN_STATEMENT_PREFIXES = (
    "COMMIT",
    "END",
    "ABORT",
    "START",
    "SAVEPOINT",
    "RELEASE",
    "PREPARE TRANSACTION",
    "COMMIT PREPARED",
    "ROLLBACK PREPARED",
    "CONNECT",
    "DISCONNECT",
    "CREATE DATABASE",
    "DROP DATABASE",
    "ALTER DATABASE",
    "ALTER SYSTEM",
    "LOAD",
    "COPY",
    "SET ROLE",
    "SET SESSION AUTHORIZATION",
    "RESET ROLE",
    "RESET SESSION AUTHORIZATION",
    "DISCARD",
)


class RunnerError(Exception):
    pass


def refuse_overrides() -> None:
    if len(sys.argv) > 1:
        raise RunnerError("This runner does not accept command-line arguments.")
    if TARGET_DB == FORBIDDEN_DB:
        raise RunnerError("The disposable database name is not configured.")


def psql_command(database: str, csv_output: bool) -> list[str]:
    if database != TARGET_DB:
        raise RunnerError("Refusing to connect to a database other than the disposable database.")
    command = [
        "docker",
        "exec",
        "-i",
        CONTAINER,
        "psql",
        "-X",
        "-U",
        DB_USER,
        "-d",
        TARGET_DB,
        "-v",
        "ON_ERROR_STOP=1",
        "-v",
        "VERBOSITY=verbose",
    ]
    if csv_output:
        command.append("--csv")
    else:
        command.extend(["-A", "-t"])
    return command


def run_psql(sql: str, timeout: int, csv_output: bool) -> subprocess.CompletedProcess:
    try:
        return subprocess.run(
            psql_command(TARGET_DB, csv_output),
            input=sql,
            text=True,
            capture_output=True,
            timeout=timeout,
            check=False,
        )
    except subprocess.TimeoutExpired as error:
        raise RunnerError("A disposable-database query timed out.") from error
    except OSError as error:
        raise RunnerError("Could not start the disposable-database query.") from error


def read_only_query(sql: str, timeout: int) -> dict:
    wrapped = (
        "BEGIN TRANSACTION READ ONLY;\n"
        + sql
        + "\nROLLBACK;\n"
    )
    completed = run_psql(wrapped, timeout, csv_output=False)
    if completed.returncode != 0:
        detail = (completed.stderr or completed.stdout or "read-only query failed").strip()
        raise RunnerError(detail.splitlines()[-1])
    payload = ""
    for line in completed.stdout.splitlines():
        stripped = line.strip()
        if stripped.startswith("{") and stripped.endswith("}"):
            payload = stripped
    if not payload:
        raise RunnerError("The read-only query returned no JSON object.")
    try:
        return json.loads(payload)
    except json.JSONDecodeError as error:
        raise RunnerError("The read-only query did not return JSON.") from error


def fixture_count_sql() -> str:
    parts = []
    for table in APPLICATION_TABLES:
        parts.append(f"'{table}', (SELECT count(*) FROM {table})")
    return (
        "SELECT json_build_object(\n"
        "  'database', current_database(),\n"
        "  'user', current_user,\n"
        "  'read_only', current_setting('transaction_read_only'),\n"
        "  'counts', json_build_object(\n    "
        + ",\n    ".join(parts)
        + "\n  )\n"
        ")::text;\n"
    )


def function_check_sql() -> str:
    checks = []
    for signature in REQUIRED_FUNCTIONS:
        checks.append(
            f"'{signature}', to_regprocedure('{signature}') IS NOT NULL"
        )
    hardened = []
    for signature in REQUIRED_FUNCTIONS[:4]:
        hardened.append(
            "'{signature}', (\n"
            "    SELECT prosecdef\n"
            "      AND pg_get_userbyid(proowner) = 'postgres'\n"
            "      AND (\n"
            "        SELECT btrim(split_part(config_item, '=', 2))\n"
            "        FROM unnest(proconfig) AS config_item\n"
            "        WHERE split_part(config_item, '=', 1) = 'search_path'\n"
            "        LIMIT 1\n"
            "      ) = '{search_path}'\n"
            "      AND has_function_privilege('authenticated', oid, 'EXECUTE')\n"
            "      AND NOT has_function_privilege('anon', oid, 'EXECUTE')\n"
            "      AND NOT has_function_privilege('service_role', oid, 'EXECUTE')\n"
            "      AND NOT has_function_privilege('public', oid, 'EXECUTE')\n"
            "    FROM pg_proc\n"
            "    WHERE oid = to_regprocedure('{signature}')\n"
            "  )".format(signature=signature, search_path=HARDENED_SEARCH_PATH)
        )
    approved = ",\n    ".join(
        f"'{column}', has_column_privilege('authenticated', 'public.projects', '{column}', 'UPDATE')"
        for column in APPROVED_UPDATE_COLUMNS
    )
    denied = ",\n    ".join(
        f"'{column}', has_column_privilege('authenticated', 'public.projects', '{column}', 'UPDATE')"
        for column in DENIED_UPDATE_COLUMNS
    )
    return (
        "SELECT json_build_object(\n"
        "  'database', current_database(),\n"
        "  'user', current_user,\n"
        "  'read_only', current_setting('transaction_read_only'),\n"
        "  'functions', json_build_object(\n    "
        + ",\n    ".join(checks)
        + "\n  ),\n"
        "  'hardened', json_build_object(\n    "
        + ",\n    ".join(hardened)
        + "\n  ),\n"
        "  'privileges', json_build_object(\n"
        "    'authenticated_table_update', has_table_privilege('authenticated', 'public.projects', 'UPDATE'),\n"
        "    'authenticated_insert', has_table_privilege('authenticated', 'public.projects', 'INSERT'),\n"
        "    'authenticated_name_insert', has_column_privilege('authenticated', 'public.projects', 'name', 'INSERT'),\n"
        "    'authenticated_client_insert', has_column_privilege('authenticated', 'public.projects', 'client_user_id', 'INSERT'),\n"
        "    'authenticated_delete', has_table_privilege('authenticated', 'public.projects', 'DELETE'),\n"
        "    'anon_table_update', has_table_privilege('anon', 'public.projects', 'UPDATE'),\n"
        "    'service_role_table_update', has_table_privilege('service_role', 'public.projects', 'UPDATE'),\n"
        "    'approved', json_build_object(\n    "
        + approved
        + "\n    ),\n"
        "    'denied', json_build_object(\n    "
        + denied
        + "\n    )\n"
        "  ),\n"
        "  'counts', json_build_object(\n    "
        + ",\n    ".join(
            f"'{table}', (SELECT count(*) FROM {table})" for table in APPLICATION_TABLES
        )
        + "\n  ),\n"
        "  'profile_fk', exists (\n"
        "    SELECT 1 FROM pg_constraint\n"
        "    WHERE conname = 'access_grants_profile_user_id_fkey'\n"
        "      AND conrelid = 'public.access_grants'::regclass\n"
        "      AND contype = 'f'\n"
        "      AND confrelid = 'public.profiles'::regclass\n"
        "      AND convalidated\n"
        "      AND confdeltype = 'c'\n"
        "  ),\n"
        "  'locking', json_build_object(\n"
        "    'eligibility', position('for share' in lower(pg_get_functiondef(to_regprocedure('public.projects_guard_client_eligibility()')))) > 0,\n"
        "    'reassign', position('for share' in lower(pg_get_functiondef(to_regprocedure('public.reassign_project_client(text,uuid)')))) > 0\n"
        "      AND position('for update' in lower(pg_get_functiondef(to_regprocedure('public.reassign_project_client(text,uuid)')))) > 0\n"
        "      AND position('previous_client < target_client_id' in lower(pg_get_functiondef(to_regprocedure('public.reassign_project_client(text,uuid)')))) > 0,\n"
        "    'clear', position('for share' in lower(pg_get_functiondef(to_regprocedure('public.clear_project_client(text,uuid)')))) > 0\n"
        "      AND position('for update' in lower(pg_get_functiondef(to_regprocedure('public.clear_project_client(text,uuid)')))) > 0,\n"
        "    'wrapper', position('for share' in lower(pg_get_functiondef(to_regprocedure('public.reassign_project_client_expected(text,uuid,uuid)')))) = 0\n"
        "  ),\n"
        "  'atomic_save', (\n"
        "    SELECT json_build_object(\n"
        "      'present', to_regprocedure('" + ATOMIC_SAVE_SIGNATURE + "') IS NOT NULL,\n"
        "      'overload_count', (\n"
        "        SELECT count(*)\n"
        "        FROM pg_proc AS procedure_row\n"
        "        JOIN pg_namespace AS namespace_row ON namespace_row.oid = procedure_row.pronamespace\n"
        "        WHERE namespace_row.nspname = 'public'\n"
        "          AND procedure_row.proname = 'save_project_atomic'\n"
        "      ),\n"
        "      'owner', (\n"
        "        SELECT pg_get_userbyid(proowner) FROM pg_proc\n"
        "        WHERE oid = to_regprocedure('" + ATOMIC_SAVE_SIGNATURE + "')\n"
        "      ),\n"
        "      'security_definer', (\n"
        "        SELECT prosecdef FROM pg_proc\n"
        "        WHERE oid = to_regprocedure('" + ATOMIC_SAVE_SIGNATURE + "')\n"
        "      ),\n"
        "      'return_type', (\n"
        "        SELECT pg_get_function_result(oid) FROM pg_proc\n"
        "        WHERE oid = to_regprocedure('" + ATOMIC_SAVE_SIGNATURE + "')\n"
        "      ),\n"
        "      'argument_names', (\n"
        "        SELECT to_json(proargnames) FROM pg_proc\n"
        "        WHERE oid = to_regprocedure('" + ATOMIC_SAVE_SIGNATURE + "')\n"
        "      ),\n"
        "      'search_path', (\n"
        "        SELECT btrim(split_part(config_item, '=', 2))\n"
        "        FROM pg_proc, unnest(proconfig) AS config_item\n"
        "        WHERE oid = to_regprocedure('" + ATOMIC_SAVE_SIGNATURE + "')\n"
        "          AND split_part(config_item, '=', 1) = 'search_path'\n"
        "        LIMIT 1\n"
        "      ),\n"
        "      'authenticated_execute', (\n"
        "        SELECT has_function_privilege('authenticated', oid, 'EXECUTE') FROM pg_proc\n"
        "        WHERE oid = to_regprocedure('" + ATOMIC_SAVE_SIGNATURE + "')\n"
        "      ),\n"
        "      'anon_execute', (\n"
        "        SELECT has_function_privilege('anon', oid, 'EXECUTE') FROM pg_proc\n"
        "        WHERE oid = to_regprocedure('" + ATOMIC_SAVE_SIGNATURE + "')\n"
        "      ),\n"
        "      'service_role_execute', (\n"
        "        SELECT has_function_privilege('service_role', oid, 'EXECUTE') FROM pg_proc\n"
        "        WHERE oid = to_regprocedure('" + ATOMIC_SAVE_SIGNATURE + "')\n"
        "      ),\n"
        "      'public_execute', (\n"
        "        SELECT has_function_privilege('public', oid, 'EXECUTE') FROM pg_proc\n"
        "        WHERE oid = to_regprocedure('" + ATOMIC_SAVE_SIGNATURE + "')\n"
        "      )\n"
        "    )\n"
        "  )\n"
        ")::text;\n"
    )


def require_empty_fixtures(counts: dict, context: str) -> None:
    remaining = [
        f"{table}={counts.get(table)}"
        for table in APPLICATION_TABLES
        if counts.get(table) != 0
    ]
    if remaining:
        raise RunnerError(f"{context}: application records remain: {', '.join(remaining)}")


def preflight() -> None:
    missing_files = [
        suite["file"]
        for suite in SUITES
        if not (SCRIPT_DIR / suite["file"]).is_file()
    ]
    if missing_files:
        raise RunnerError("Required SQL files are missing: " + ", ".join(missing_files))

    for suite in SUITES:
        validate_sql_file(SCRIPT_DIR / suite["file"])

    catalog = read_only_query(function_check_sql(), PREFLIGHT_TIMEOUT_SECONDS)
    if catalog.get("database") != TARGET_DB:
        raise RunnerError(f"current_database() was {catalog.get('database')!r}.")
    if catalog.get("user") != DB_USER:
        raise RunnerError(f"current_user was {catalog.get('user')!r}.")
    if catalog.get("read_only") != "on":
        raise RunnerError("The preflight transaction was not read-only.")

    functions = catalog.get("functions") or {}
    missing_functions = [
        signature for signature in REQUIRED_FUNCTIONS if functions.get(signature) is not True
    ]
    if missing_functions:
        raise RunnerError("Required functions are missing: " + ", ".join(missing_functions))

    hardened = catalog.get("hardened") or {}
    unhardened = [
        signature for signature in REQUIRED_FUNCTIONS[:4] if hardened.get(signature) is not True
    ]
    if unhardened:
        raise RunnerError(
            "Relationship RPCs are not in the hardened SECURITY DEFINER configuration: "
            + ", ".join(unhardened)
        )

    privileges = catalog.get("privileges") or {}
    if privileges.get("authenticated_table_update") is not False:
        raise RunnerError("authenticated still has table-level UPDATE on public.projects.")
    if privileges.get("authenticated_insert") is not False:
        raise RunnerError("authenticated still has table-level INSERT on public.projects.")
    if privileges.get("authenticated_name_insert") is not True:
        raise RunnerError("authenticated lost ordinary project INSERT.")
    if privileges.get("authenticated_client_insert") is not False:
        raise RunnerError("authenticated can still INSERT public.projects.client_user_id.")
    if privileges.get("authenticated_delete") is not True:
        raise RunnerError("authenticated lost project DELETE.")
    if privileges.get("anon_table_update") is not False or privileges.get("service_role_table_update") is not False:
        raise RunnerError("anon or service_role can UPDATE public.projects.")
    approved = privileges.get("approved") or {}
    denied = privileges.get("denied") or {}
    missing_ordinary = [column for column in APPROVED_UPDATE_COLUMNS if approved.get(column) is not True]
    remaining_denied = [column for column in DENIED_UPDATE_COLUMNS if denied.get(column) is not False]
    if missing_ordinary:
        raise RunnerError("authenticated cannot UPDATE ordinary project columns: " + ", ".join(missing_ordinary))
    if remaining_denied:
        raise RunnerError("authenticated can still UPDATE prohibited project columns: " + ", ".join(remaining_denied))

    if catalog.get("profile_fk") is not True:
        raise RunnerError("access_grants_profile_user_id_fkey is not installed.")

    locking = catalog.get("locking") or {}
    missing_locks = [
        name for name in ("eligibility", "reassign", "clear", "wrapper") if locking.get(name) is not True
    ]
    if missing_locks:
        raise RunnerError(
            "The corrected eligibility locking definitions are not installed: "
            + ", ".join(missing_locks)
        )

    atomic_save = catalog.get("atomic_save") or {}
    if atomic_save.get("present") is not True:
        raise RunnerError("save_project_atomic is not installed.")
    if atomic_save.get("overload_count") != 1:
        raise RunnerError("save_project_atomic has an unexpected overload.")
    if atomic_save.get("owner") != "postgres":
        raise RunnerError("save_project_atomic is not owned by postgres.")
    if atomic_save.get("security_definer") is not True:
        raise RunnerError("save_project_atomic is not SECURITY DEFINER.")
    if atomic_save.get("return_type") != "integer":
        raise RunnerError("save_project_atomic does not return integer.")
    if atomic_save.get("argument_names") != list(ATOMIC_SAVE_ARGUMENT_NAMES):
        raise RunnerError("save_project_atomic argument names differ from the reviewed definition.")
    if atomic_save.get("search_path") != HARDENED_SEARCH_PATH:
        raise RunnerError("save_project_atomic search_path differs from the approved setting.")
    if atomic_save.get("authenticated_execute") is not True:
        raise RunnerError("authenticated cannot execute save_project_atomic.")
    if (
        atomic_save.get("anon_execute") is not False
        or atomic_save.get("service_role_execute") is not False
        or atomic_save.get("public_execute") is not False
    ):
        raise RunnerError("save_project_atomic EXECUTE is not limited to authenticated among API roles.")

    require_empty_fixtures(catalog.get("counts") or {}, "preflight")


def verify_cleanup() -> None:
    catalog = read_only_query(fixture_count_sql(), CLEANUP_TIMEOUT_SECONDS)
    if catalog.get("database") != TARGET_DB:
        raise RunnerError(f"cleanup current_database() was {catalog.get('database')!r}.")
    if catalog.get("user") != DB_USER:
        raise RunnerError(f"cleanup current_user was {catalog.get('user')!r}.")
    if catalog.get("read_only") != "on":
        raise RunnerError("The cleanup transaction was not read-only.")
    require_empty_fixtures(catalog.get("counts") or {}, "cleanup")


class SqlScanError(Exception):
    pass


def scan_sql(sql: str) -> list[str]:
    statements = []
    current = []
    index = 0
    length = len(sql)

    def starts_with(text: str) -> bool:
        return sql.startswith(text, index)

    while index < length:
        char = sql[index]

        if starts_with("--"):
            newline = sql.find("\n", index)
            if newline < 0:
                break
            current.append("\n")
            index = newline + 1
            continue

        if starts_with("/*"):
            index += 2
            depth = 1
            while index < length and depth:
                if sql.startswith("/*", index):
                    depth += 1
                    index += 2
                elif sql.startswith("*/", index):
                    depth -= 1
                    index += 2
                else:
                    index += 1
            if depth:
                raise SqlScanError("Unterminated block comment.")
            current.append(" ")
            continue

        if char in ("'", '"'):
            quote = char
            current.append(char)
            index += 1
            closed = False
            while index < length:
                current.append(sql[index])
                if sql[index] == quote:
                    if index + 1 < length and sql[index + 1] == quote:
                        current.append(sql[index + 1])
                        index += 2
                        continue
                    index += 1
                    closed = True
                    break
                if quote == "'" and sql[index] == "\\" and index + 1 < length:
                    current.append(sql[index + 1])
                    index += 2
                    continue
                index += 1
            if not closed:
                raise SqlScanError("Unterminated quoted string or identifier.")
            continue

        if char == "$":
            tag_end = index + 1
            while tag_end < length and (sql[tag_end].isalnum() or sql[tag_end] == "_"):
                tag_end += 1
            if tag_end < length and sql[tag_end] == "$":
                tag = sql[index : tag_end + 1]
                close_at = sql.find(tag, tag_end + 1)
                if close_at < 0:
                    raise SqlScanError("Unterminated dollar-quoted body.")
                current.append(sql[index : close_at + len(tag)])
                index = close_at + len(tag)
                continue

        if char == "\\":
            line_start = sql.rfind("\n", 0, index) + 1
            if sql[line_start:index].strip() == "":
                raise SqlScanError("A psql meta-command is not allowed.")

        if char == ";":
            statement = "".join(current).strip()
            if statement:
                statements.append(statement)
            current = []
            index += 1
            continue

        current.append(char)
        index += 1

    trailing = "".join(current).strip()
    if trailing:
        raise SqlScanError("The file does not end with a terminated statement.")
    return statements


def statement_keyword(statement: str) -> str:
    collapsed = " ".join(statement.split())
    return collapsed.upper()


def validate_sql_file(path: Path) -> None:
    try:
        sql = path.read_text(encoding="utf-8")
    except OSError as error:
        raise RunnerError(f"{path.name}: could not read the SQL file.") from error

    try:
        statements = scan_sql(sql)
    except SqlScanError as error:
        raise RunnerError(f"{path.name}: {error}") from error

    if len(statements) < 3:
        raise RunnerError(f"{path.name}: transaction safety could not be established.")

    first = statement_keyword(statements[0])
    last = statement_keyword(statements[-1])
    if first not in ("BEGIN", "BEGIN TRANSACTION", "BEGIN WORK"):
        raise RunnerError(f"{path.name}: the first statement is not an explicit transaction start.")
    if last not in ("ROLLBACK", "ROLLBACK TRANSACTION", "ROLLBACK WORK"):
        raise RunnerError(f"{path.name}: the last statement is not ROLLBACK.")

    select_count = 0
    for statement in statements[1:-1]:
        keyword = statement_keyword(statement)
        if keyword.startswith("SELECT "):
            select_count += 1
            if "SORT, RESULT, TEST_ID, DETAIL" not in keyword:
                raise RunnerError(f"{path.name}: an unexpected result query is present.")
            continue
        if keyword in ("BEGIN", "BEGIN TRANSACTION", "BEGIN WORK", "ROLLBACK", "ROLLBACK TRANSACTION", "ROLLBACK WORK"):
            raise RunnerError(f"{path.name}: an extra transaction-control statement is present.")
        for prefix in FORBIDDEN_STATEMENT_PREFIXES:
            if keyword == prefix or keyword.startswith(prefix + " "):
                raise RunnerError(f"{path.name}: forbidden statement {prefix}.")
        if "PROGRAM" in keyword and keyword.startswith("COPY"):
            raise RunnerError(f"{path.name}: external program execution is not allowed.")

    if select_count != 1:
        raise RunnerError(f"{path.name}: expected exactly one result query.")


def parse_result_rows(stdout: str) -> list[dict]:
    lines = stdout.splitlines()
    header_index = None
    for index, line in enumerate(lines):
        parsed = next(csv.reader([line]), [])
        if tuple(parsed) == RESULT_HEADER:
            header_index = index
            break
    if header_index is None:
        raise RunnerError("The suite did not print the expected result header.")

    block = []
    rollback_seen = False
    for line in lines[header_index + 1 :]:
        if line.strip() == "ROLLBACK":
            rollback_seen = True
            break
        if not line.strip():
            continue
        block.append(line)

    if not rollback_seen:
        raise RunnerError("The suite output did not contain a final ROLLBACK.")

    reader = csv.reader(io.StringIO("\n".join(block)))
    rows = []
    for parsed in reader:
        if not parsed:
            continue
        if len(parsed) != 4:
            raise RunnerError("A result row did not contain the expected four columns.")
        sort_text, result, test_id, detail = parsed
        if not sort_text.isdigit():
            raise RunnerError("A result row did not start with a numeric sort value.")
        if result not in ("PASS", "FAIL"):
            raise RunnerError("A result row did not contain PASS or FAIL in the result column.")
        rows.append(
            {
                "sort": int(sort_text),
                "result": result,
                "test_id": test_id,
                "detail": detail,
            }
        )
    return rows


def rollback_verified(stdout: str) -> bool:
    tags = [line.strip() for line in stdout.splitlines() if line.strip() in ("BEGIN", "ROLLBACK", "COMMIT")]
    return bool(tags) and tags[-1] == "ROLLBACK" and "COMMIT" not in tags


def sql_error_present(stderr: str, stdout: str) -> bool:
    combined = f"{stderr}\n{stdout}"
    for line in combined.splitlines():
        stripped = line.lstrip()
        if stripped.startswith("ERROR:") or stripped.startswith("FATAL:") or stripped.startswith("PANIC:"):
            return True
    return False


def write_log(log_dir: Path, suite_name: str, stdout: str, stderr: str) -> Path:
    log_path = log_dir / f"{suite_name}.log"
    log_path.write_text(
        "STDOUT\n"
        + stdout
        + "\nSTDERR\n"
        + stderr,
        encoding="utf-8",
    )
    return log_path


def run_suite(suite: dict, log_dir: Path) -> dict:
    sql_path = SCRIPT_DIR / suite["file"]
    sql = IDENTITY_GUARD_SQL + "\n" + sql_path.read_text(encoding="utf-8")
    try:
        completed = run_psql(sql, suite.get("timeout", SUITE_TIMEOUT_SECONDS), csv_output=True)
    except RunnerError as error:
        log_path = write_log(log_dir, suite["name"], "", str(error))
        return {
            "name": suite["name"],
            "expected": suite["expected"],
            "passed": 0,
            "failed": 0,
            "rollback": "FAIL",
            "cleanup": "FAIL",
            "status": "FAIL",
            "log": log_path,
            "error": str(error),
        }

    log_path = write_log(log_dir, suite["name"], completed.stdout, completed.stderr)
    result = {
        "name": suite["name"],
        "expected": suite["expected"],
        "passed": 0,
        "failed": 0,
        "rollback": "FAIL",
        "cleanup": "FAIL",
        "status": "FAIL",
        "log": log_path,
        "error": "",
    }

    try:
        if completed.returncode != 0:
            raise RunnerError(f"psql exited with status {completed.returncode}.")
        if sql_error_present(completed.stderr, completed.stdout):
            raise RunnerError("The suite output contains a SQL error.")
        rows = parse_result_rows(completed.stdout)
        result["passed"] = sum(1 for row in rows if row["result"] == "PASS")
        result["failed"] = sum(1 for row in rows if row["result"] == "FAIL")
        if len(rows) != suite["expected"]:
            raise RunnerError(
                f"Expected {suite['expected']} result rows, found {len(rows)}."
            )
        if result["failed"] != 0 or result["passed"] != suite["expected"]:
            raise RunnerError(
                f"Expected {suite['expected']} PASS and 0 FAIL, "
                f"found {result['passed']} PASS and {result['failed']} FAIL."
            )
        if not rollback_verified(completed.stdout):
            raise RunnerError("The suite did not end with a successful ROLLBACK.")
        result["rollback"] = "PASS"
        verify_cleanup()
        result["cleanup"] = "PASS"
        result["status"] = "PASS"
    except RunnerError as error:
        result["error"] = str(error)
        if result["rollback"] != "PASS" and rollback_verified(completed.stdout):
            result["rollback"] = "PASS"
        try:
            verify_cleanup()
            result["cleanup"] = "PASS"
        except RunnerError as cleanup_error:
            result["cleanup"] = "FAIL"
            if result["error"]:
                result["error"] += f" Cleanup: {cleanup_error}"
            else:
                result["error"] = str(cleanup_error)
    return result


def print_table(rows: list[dict]) -> None:
    print(
        f"{'suite':<48} {'expected':>8} {'passed':>8} {'failed':>8} "
        f"{'rollback':<10} {'cleanup':<10} status"
    )
    for row in rows:
        print(
            f"{row['name']:<48} {row['expected']:>8} {row['passed']:>8} {row['failed']:>8} "
            f"{row['rollback']:<10} {row['cleanup']:<10} {row['status']}"
        )


def main() -> int:
    log_dir = Path(tempfile.mkdtemp(prefix="freelance-crm-concurrency-regressions-"))
    rows = []
    try:
        refuse_overrides()
        preflight()
    except RunnerError as error:
        print(f"SAFETY CHECK FAILED: {error}")
        print(f"Log directory: {log_dir}")
        return 2

    print(f"Log directory: {log_dir}")
    for suite in SUITES:
        result = run_suite(suite, log_dir)
        rows.append(result)
        if result["status"] != "PASS":
            print_table(rows)
            print(f"SUITE FAILED: {result['name']}: {result['error']}")
            print(f"Failed suite log: {result['log']}")
            passed = sum(row["passed"] for row in rows)
            expected_total = sum(suite["expected"] for suite in SUITES)
            print_totals(rows, passed, expected_total)
            return 1

    print_table(rows)
    passed = sum(row["passed"] for row in rows)
    failed = sum(row["failed"] for row in rows)
    expected_total = sum(suite["expected"] for suite in SUITES)
    if passed != expected_total or failed != 0:
        print_totals(rows, passed, expected_total)
        return 1
    print("DISPOSABLE DATABASE REGRESSIONS PASSED")
    print_totals(rows, passed, expected_total)
    return 0


def print_totals(rows: list[dict], passed: int, expected_total: int) -> None:
    existing_passed = sum(row["passed"] for row in rows[:EXISTING_SEQUENTIAL_SUITES])
    new_passed = sum(row["passed"] for row in rows[EXISTING_SEQUENTIAL_SUITES:])
    new_expected = expected_total - EXISTING_SEQUENTIAL_CASES
    print(f"Existing sequential total: {existing_passed}/{EXISTING_SEQUENTIAL_CASES} PASS")
    print(f"New sequential total: {new_passed}/{new_expected} PASS")
    print(f"Combined sequential total: {passed}/{expected_total} PASS")
    rollback_ok = all(row.get("rollback") == "PASS" for row in rows) and len(rows) == len(SUITES)
    cleanup_ok = all(row.get("cleanup") == "PASS" for row in rows) and len(rows) == len(SUITES)
    print(f"Rollback verification: {'PASS' if rollback_ok else 'FAIL'}")
    print(f"Fixture cleanup verification: {'PASS' if cleanup_ok else 'FAIL'}")


if __name__ == "__main__":
    sys.exit(main())
