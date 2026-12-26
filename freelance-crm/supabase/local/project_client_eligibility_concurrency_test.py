#!/usr/bin/env python3
"""Deterministic concurrency tests for project-client eligibility locking.

The target database is hardcoded. This harness never selects a database from
the environment or from command-line arguments, and it never connects to the
working postgres database or to a hosted project.

Ordinary scenarios verify FOR SHARE eligibility locking. Deliberate profile
deletion deadlock probes run separately and are excluded from the ordinary
PASS total. Those probes use an artificial project FOR UPDATE lock held by
the coordinator so the conflicting lock order is deterministic. Before that
lock is released, the probes verify the complete blocking chain rather than
requiring every waiter to be blocked directly by the coordinator. Production
functions are not modified to create synchronization points.

Pass --diagnostics-only to run preflight and the two deadlock probes without
repeating the 23 ordinary scenarios.

Role conversion runs as postgres with cleared JWT claims because authenticated
has no DELETE privilege or policy on the satellite tables. Status changes run
as authenticated through admin_apply_account_status. Client-bearing project
creation runs as authenticated through create_project_atomic.
"""

from __future__ import annotations

import json
import os
import queue
import subprocess
import sys
import tempfile
import threading
import time
import uuid
from pathlib import Path

CONTAINER = "supabase_db_freelance-crm-local"
DB_USER = "postgres"
TARGET_DB = "freelance_crm_concurrency_test"
FORBIDDEN_DB = "postgres"
APP_PREFIX = "crm_elig_conc_"
ELIGIBILITY_ERROR = "Choose a client account. Only active clients can be newly assigned to projects."
ROLE_ERROR = "Choose a client account."
SYNTHETIC_PASSWORD = "synthetic-eligibility-concurrency-not-a-credential"

COMMAND_TIMEOUT_SECONDS = 20
BLOCK_POLL_SECONDS = 8
BLOCK_POLL_INTERVAL_SECONDS = 0.1
PREFLIGHT_TIMEOUT_SECONDS = 30
DEADLOCK_WAIT_SECONDS = 20
SETTLE_WAIT_SECONDS = 22
DIAGNOSTICS_ONLY_FLAG = "--diagnostics-only"
STATS_SNAPSHOT_CLEAR_SQL = "SELECT pg_stat_clear_snapshot();"
PROJECT_LOCK_MODES = (
    "RowShareLock",
    "ShareLock",
    "ShareRowExclusiveLock",
    "ExclusiveLock",
    "AccessExclusiveLock",
)
PROFILE_LOCK_MODES = (
    "RowShareLock",
    "RowExclusiveLock",
    "ShareLock",
    "ShareRowExclusiveLock",
    "ExclusiveLock",
    "AccessExclusiveLock",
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

REQUIRED_FUNCTIONS = (
    "public.reassign_project_client(text,uuid)",
    "public.revoke_project_access(text,uuid,boolean)",
    "public.clear_project_client(text,uuid)",
    "public.reassign_project_client_expected(text,uuid,uuid)",
    "public.projects_guard_client_eligibility()",
    "public.can_read_record(text,text)",
    "public.is_admin()",
)

HARDENED_SEARCH_PATH = "pg_catalog, public, pg_temp"
RELATIONSHIP_RPCS = REQUIRED_FUNCTIONS[:4]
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

REQUIRED_POLICIES = (
    ("public", "projects", "crm_admin_write"),
    ("public", "access_grants", "grants_admin_write"),
    ("public", "project_assignments", "project_assignments_admin_delete"),
    ("public", "profiles", "profiles_select"),
    ("public", "profiles", "profiles_update_admin"),
)

DEPENDENT_TABLES = (
    "auth.identities",
    "auth.mfa_amr_claims",
    "auth.mfa_challenges",
    "auth.mfa_factors",
    "auth.mfa_recovery_code_sets",
    "auth.mfa_recovery_codes",
    "auth.oauth_authorizations",
    "auth.oauth_consents",
    "auth.one_time_tokens",
    "auth.refresh_tokens",
    "auth.scim_users",
    "auth.sessions",
    "auth.webauthn_challenges",
    "auth.webauthn_credentials",
    "public.email_outbox",
    "public.expenses",
    "public.invoice_items",
    "public.invoice_payments",
    "public.invoices",
    "public.notification_email_status",
    "public.notifications",
    "public.payments",
    "public.project_github_activity",
    "public.project_github_connections",
    "public.project_message_reads",
    "public.salary_records",
    "public.task_updates",
)

INSPECTED_TABLES = APPLICATION_TABLES + DEPENDENT_TABLES
LOCKED_TABLES = INSPECTED_TABLES + ("storage.buckets",)


class HarnessError(Exception):
    def __init__(self, kind: str, message: str):
        super().__init__(message)
        self.kind = kind
        self.message = message


def parse_harness_args(argv: list[str] | None = None) -> dict:
    args = list(sys.argv if argv is None else argv)[1:]
    if not args:
        return {"diagnostics_only": False}
    if args == [DIAGNOSTICS_ONLY_FLAG]:
        return {"diagnostics_only": True}
    raise HarnessError(
        "safety",
        "This harness accepts only --diagnostics-only. Unknown arguments: "
        + " ".join(args),
    )


def refuse_overrides() -> None:
    if TARGET_DB == FORBIDDEN_DB:
        raise HarnessError("safety", "The disposable database name is not configured.")
    for name in ("PGDATABASE", "PGHOST", "PGUSER", "DATABASE_URL", "SUPABASE_DB_URL"):
        if os.environ.get(name):
            raise HarnessError(
                "safety",
                f"Refusing to run while {name} is set. Database selection is hardcoded.",
            )


def sql_literal(value) -> str:
    if value is None:
        return "null"
    if isinstance(value, bool):
        return "true" if value else "false"
    if isinstance(value, int):
        return str(value)
    text = str(value).replace("'", "''")
    return f"'{text}'"


def canonical_uuid(value: str) -> str:
    text = str(value)
    try:
        parsed = uuid.UUID(text)
    except (ValueError, AttributeError, TypeError) as error:
        raise HarnessError("sql", f"Invalid UUID: {value!r}") from error
    canonical = str(parsed)
    if text.lower() != canonical:
        raise HarnessError("sql", f"UUID is not in canonical form: {value!r}")
    return canonical


def sql_uuid(value: str | None) -> str:
    if value is None:
        return "null"
    return f"{sql_literal(canonical_uuid(value))}::uuid"


def sql_uuid_list(values) -> str:
    items = [sql_uuid(value) for value in values]
    if not items:
        raise HarnessError("sql", "Refusing to generate an empty UUID list.")
    return ", ".join(items)


def sql_int(value) -> str:
    if isinstance(value, bool) or not isinstance(value, int) or value <= 0:
        raise HarnessError("sql", f"Invalid numeric identifier: {value!r}")
    return str(value)


def sql_int_list(values) -> str:
    items = [sql_int(value) for value in values]
    if not items:
        raise HarnessError("sql", "Refusing to generate an empty numeric identifier list.")
    return ", ".join(items)


def is_psql_meta_command(command: str) -> bool:
    lines = [line.strip() for line in command.splitlines() if line.strip()]
    return bool(lines) and all(line.startswith("\\") for line in lines)


def frame_psql_command(command: str) -> str:
    stripped = command.strip()
    if not stripped:
        raise HarnessError("sql", "Refusing to send an empty psql command.")
    if is_psql_meta_command(stripped):
        return stripped
    if stripped.endswith(";"):
        return stripped
    return stripped + ";"


def psql_error_flag(value: str) -> bool:
    return value.strip().lower() in {"t", "true", "on", "1", "yes"}


class PsqlSession:
    def __init__(self, role_name: str, application_name: str, log_dir: Path):
        self.role_name = role_name
        self.application_name = application_name
        self.log_path = log_dir / f"{role_name}.log"
        self.stdout_queue: queue.Queue = queue.Queue()
        self.stderr_queue: queue.Queue = queue.Queue()
        self.pid = None
        self.command_index = 0
        self.unread_stdout: list[str] = []
        self.in_flight_marker = None
        self.proc = subprocess.Popen(
            [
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
                "ON_ERROR_STOP=0",
                "-v",
                "VERBOSITY=verbose",
                "-A",
                "-t",
            ],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            bufsize=1,
        )
        self._stdout_thread = threading.Thread(target=self._read_stream, args=(self.proc.stdout, self.stdout_queue), daemon=True)
        self._stderr_thread = threading.Thread(target=self._read_stream, args=(self.proc.stderr, self.stderr_queue), daemon=True)
        self._stdout_thread.start()
        self._stderr_thread.start()
        self._log(f"opened {role_name} as {application_name}")
        self.execute("\\set ON_ERROR_STOP off")
        self.raise_for_error(self.execute(f"SET application_name = {sql_literal(application_name)}"))
        self.raise_for_error(self.execute("SET statement_timeout = '20s'"))
        self.raise_for_error(self.execute("SET lock_timeout = '0'"))
        self.raise_for_error(self.execute("SET idle_in_transaction_session_timeout = '60s'"))
        identity = self.query_json(
            "SELECT json_build_object("
            "'database', current_database(),"
            "'user', current_user,"
            "'pid', pg_backend_pid(),"
            "'application_name', current_setting('application_name')"
            ")::text"
        )
        if identity.get("database") != TARGET_DB or identity.get("user") != DB_USER:
            raise HarnessError("safety", f"{role_name} identity check failed: {identity}")
        self.pid = int(identity["pid"])
        self._log(f"backend pid {self.pid}")

    def _read_stream(self, stream, target_queue: queue.Queue) -> None:
        try:
            for line in stream:
                target_queue.put(line.rstrip("\n"))
        finally:
            target_queue.put(None)

    def _log(self, message: str) -> None:
        with self.log_path.open("a", encoding="utf-8") as handle:
            handle.write(message + "\n")

    def _drain(self, target_queue: queue.Queue) -> list[str]:
        lines = []
        while True:
            try:
                item = target_queue.get_nowait()
            except queue.Empty:
                break
            if item is None:
                break
            lines.append(item)
        return lines

    def send(self, sql: str) -> str:
        if self.proc.poll() is not None:
            raise HarnessError("sql", f"{self.role_name} session is no longer running.")
        self.command_index += 1
        marker = f"__CMD_{self.role_name}_{self.command_index}_{uuid.uuid4().hex}__"
        framed = frame_psql_command(sql)
        payload = (
            framed
            + "\n\\echo __PSQL_ERROR__ :ERROR\n"
            + f"\\echo {marker}\n"
        )
        self._log(f"SEND {marker}\n{framed}")
        assert self.proc.stdin is not None
        self.proc.stdin.write(payload)
        self.proc.stdin.flush()
        self.in_flight_marker = marker
        return marker

    def _next_stdout(self, timeout: float):
        if self.unread_stdout:
            return self.unread_stdout.pop(0)
        return self.stdout_queue.get(timeout=timeout)

    def command_finished(self, marker: str) -> bool:
        drained = []
        while True:
            try:
                item = self._next_stdout(0)
            except queue.Empty:
                break
            if item is None:
                raise HarnessError("sql", f"{self.role_name} stdout closed while checking {marker}.")
            drained.append(item)
            if item == marker:
                self.unread_stdout = drained + self.unread_stdout
                return True
        self.unread_stdout = drained + self.unread_stdout
        return False

    def _synchronize_stderr(self, stderr_lines: list[str]) -> list[str]:
        idle_rounds = 0
        deadline = time.monotonic() + 0.5
        while time.monotonic() < deadline and idle_rounds < 3:
            more = self._drain(self.stderr_queue)
            if more:
                stderr_lines.extend(more)
                idle_rounds = 0
            else:
                idle_rounds += 1
                time.sleep(0.05)
        return stderr_lines

    def wait(self, marker: str, timeout: float) -> dict:
        deadline = time.monotonic() + timeout
        stdout_lines: list[str] = []
        stderr_lines: list[str] = []
        psql_error = False
        saw_error_flag = False
        while time.monotonic() < deadline:
            stderr_lines.extend(self._drain(self.stderr_queue))
            try:
                item = self._next_stdout(0.05)
            except queue.Empty:
                continue
            if item is None:
                raise HarnessError("sql", f"{self.role_name} stdout closed before {marker}.")
            if item.startswith("__PSQL_ERROR__"):
                saw_error_flag = True
                flag = item[len("__PSQL_ERROR__") :].strip()
                psql_error = psql_error_flag(flag)
                continue
            if item == marker:
                if not saw_error_flag:
                    raise HarnessError(
                        "sql",
                        f"{self.role_name} completion marker arrived without a psql error-state line.",
                    )
                stderr_lines = self._synchronize_stderr(stderr_lines)
                stdout_text = "\n".join(stdout_lines).strip()
                stderr_text = "\n".join(stderr_lines).strip()
                if any(
                    line.lstrip().startswith(("ERROR:", "FATAL:", "PANIC:"))
                    for line in f"{stderr_text}\n{stdout_text}".splitlines()
                ):
                    psql_error = True
                result = {
                    "stdout": stdout_text,
                    "stderr": stderr_text,
                    "marker": marker,
                    "psql_error": psql_error,
                }
                self._log(
                    f"DONE {marker}\nPSQL_ERROR: {psql_error}\nSTDOUT:\n{result['stdout']}\nSTDERR:\n{result['stderr']}"
                )
                if self.in_flight_marker == marker:
                    self.in_flight_marker = None
                return result
            stdout_lines.append(item)
        raise HarnessError("timeout", f"{self.role_name} timed out waiting for {marker}.")

    def execute(self, sql: str, timeout: float = COMMAND_TIMEOUT_SECONDS) -> dict:
        if self.in_flight_marker is not None:
            raise HarnessError(
                "sql",
                f"{self.role_name} still has an unfinished command {self.in_flight_marker}.",
            )
        return self.wait(self.send(sql), timeout)

    def query_json(self, sql: str, timeout: float = COMMAND_TIMEOUT_SECONDS) -> dict:
        result = self.execute(sql, timeout)
        self.raise_for_error(result)
        matches = []
        for line in result["stdout"].splitlines():
            stripped = line.strip()
            if stripped.startswith("{") and stripped.endswith("}"):
                matches.append(stripped)
        if not matches:
            raise HarnessError("sql", f"{self.role_name} did not return JSON: {result['stdout']}")
        return json.loads(matches[-1])

    def raise_for_error(self, result: dict) -> None:
        text = f"{result['stderr']}\n{result['stdout']}"
        sqlstate = extract_sqlstate(text)
        if sqlstate == "40P01" or "deadlock detected" in text.lower():
            raise HarnessError("deadlock", text.strip())
        for line in text.splitlines():
            stripped = line.lstrip()
            if stripped.startswith("ERROR:") or stripped.startswith("FATAL:") or stripped.startswith("PANIC:"):
                raise HarnessError("sql", stripped)
        if result.get("psql_error"):
            raise HarnessError("sql", f"{self.role_name} reported a SQL error with no ERROR line.")

    def error_text(self, result: dict) -> str:
        lines = []
        for line in f"{result['stderr']}\n{result['stdout']}".splitlines():
            stripped = line.strip()
            if stripped.startswith("ERROR:"):
                lines.append(stripped[len("ERROR:") :].strip())
        if lines:
            return " ".join(lines)
        if result.get("psql_error"):
            return "psql reported a SQL error"
        return ""

    def close(self) -> None:
        try:
            if self.proc.poll() is None and self.proc.stdin is not None:
                self.proc.stdin.write("\\q\n")
                self.proc.stdin.flush()
                self.proc.wait(timeout=5)
        except Exception:
            self.proc.kill()
        self._log("closed")


def extract_sqlstate(text: str) -> str:
    for line in (text or "").splitlines():
        stripped = line.strip()
        if stripped.upper().startswith("SQLSTATE:"):
            return stripped.split(":", 1)[1].strip()
        if stripped.startswith("ERROR:") and len(stripped) >= 12:
            maybe = stripped[7:12]
            if maybe.isalnum() and maybe[0].isdigit():
                return maybe
    lowered = (text or "").lower()
    if "deadlock detected" in lowered:
        return "40P01"
    if "canceling statement due to statement timeout" in lowered:
        return "57014"
    if "could not serialize" in lowered:
        return "40001"
    if "lock timeout" in lowered or "canceling statement due to lock timeout" in lowered:
        return "55P03"
    return ""


def restore_postgres_sql() -> str:
    return (
        "RESET ROLE;\n"
        "DO $restore$ BEGIN\n"
        "  PERFORM set_config('request.jwt.claims', '{}', false);\n"
        "  PERFORM set_config('request.jwt.claim.sub', '', false);\n"
        "  PERFORM set_config('request.jwt.claim.role', '', false);\n"
        "END $restore$;"
    )


def authenticate_sql(actor_id: str) -> str:
    actor_id = canonical_uuid(actor_id)
    claims = json.dumps({"sub": actor_id, "role": "authenticated"})
    return (
        "RESET ROLE;\n"
        "DO $auth$ BEGIN\n"
        f"  PERFORM set_config('request.jwt.claims', {sql_literal(claims)}, false);\n"
        f"  PERFORM set_config('request.jwt.claim.sub', {sql_literal(actor_id)}, false);\n"
        "  PERFORM set_config('request.jwt.claim.role', 'authenticated', false);\n"
        "END $auth$;\n"
        "SET ROLE authenticated;"
    )


class FixtureSet:
    def __init__(self, scenario: int, run_id: str):
        self.scenario = scenario
        self.run_id = run_id
        self.marker = f"eligc-{run_id}-s{scenario}"
        self.admin_id = str(uuid.uuid4())
        self.client_a = str(uuid.uuid4())
        self.client_b = str(uuid.uuid4())
        self.client_c = str(uuid.uuid4())
        self.developer_id = str(uuid.uuid4())
        self.employer_id = str(uuid.uuid4())
        self.user_ids = [
            self.admin_id,
            self.client_a,
            self.client_b,
            self.client_c,
            self.developer_id,
            self.employer_id,
        ]
        self.lead_id = None
        self.project_id = None
        self.unrelated_project_id = None
        self.inserted_project_id = None
        self.task_id = None
        self.unrelated_task_id = None
        self.deleted_user_ids: list[str] = []

    def tracked(self) -> dict:
        return {
            "users": self.user_ids,
            "lead_id": self.lead_id,
            "project_id": self.project_id,
            "unrelated_project_id": self.unrelated_project_id,
            "inserted_project_id": self.inserted_project_id,
            "task_id": self.task_id,
            "unrelated_task_id": self.unrelated_task_id,
            "deleted_user_ids": self.deleted_user_ids,
        }

    def remaining_user_ids(self) -> list[str]:
        deleted = set(self.deleted_user_ids)
        return [user_id for user_id in self.user_ids if user_id not in deleted]


def fixture_insert_sql(fixtures: FixtureSet, target_status: str) -> str:
    people = (
        (fixtures.admin_id, "admin", "admin", "active"),
        (fixtures.client_a, "client-a", "client", "active"),
        (fixtures.client_b, "client-b", "client", target_status),
        (fixtures.client_c, "client-c", "client", "active"),
        (fixtures.developer_id, "developer", "developer", "active"),
        (fixtures.employer_id, "employer", "employer", "active"),
    )
    user_values = []
    profile_values = []
    for user_id, label, role, status in people:
        email = f"{fixtures.marker}-{label}@example.invalid"
        user_values.append(
            "("
            "'00000000-0000-0000-0000-000000000000'::uuid, "
            f"{sql_uuid(user_id)}, 'authenticated', 'authenticated', {sql_literal(email)}, "
            f"{sql_literal(SYNTHETIC_PASSWORD)}, timezone('utc', now()), "
            "'{\"provider\":\"email\",\"providers\":[\"email\"]}'::jsonb, '{}'::jsonb, "
            "timezone('utc', now()), timezone('utc', now()), '', '', '', ''"
            ")"
        )
        profile_values.append(
            f"({sql_uuid(user_id)}, {sql_literal(email)}, {sql_literal('Eligibility concurrency ' + label)}, "
            f"{sql_literal(role)}, {sql_literal(status)})"
        )
    return f"""
BEGIN;
INSERT INTO auth.users (
  instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
  raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
  confirmation_token, email_change, email_change_token_new, recovery_token
) VALUES
  {", ".join(user_values)};

INSERT INTO public.profiles (id, email, full_name, role, status)
VALUES
  {", ".join(profile_values)}
ON CONFLICT (id) DO UPDATE
SET email = excluded.email, full_name = excluded.full_name, role = excluded.role, status = excluded.status;

INSERT INTO public.clients (user_id, company_name)
VALUES
  ({sql_uuid(fixtures.client_a)}, {sql_literal(fixtures.marker + " A")}),
  ({sql_uuid(fixtures.client_b)}, {sql_literal(fixtures.marker + " B")}),
  ({sql_uuid(fixtures.client_c)}, {sql_literal(fixtures.marker + " C")});

INSERT INTO public.employees (user_id, employee_code)
VALUES ({sql_uuid(fixtures.developer_id)}, {sql_literal("EC-" + fixtures.run_id[:8] + str(fixtures.scenario))});

INSERT INTO public.employers (user_id, company_name)
VALUES ({sql_uuid(fixtures.employer_id)}, {sql_literal(fixtures.marker + " employer")});

WITH lead_row AS (
  INSERT INTO public.leads (name, status)
  VALUES ({sql_literal(fixtures.marker + " lead")}, 'new')
  RETURNING id
),
project_row AS (
  INSERT INTO public.projects (lead_id, name, budget, status, client_user_id, employer_user_id, developer_user_id)
  SELECT id, {sql_literal(fixtures.marker + " target")}, 1, 'pending', {sql_uuid(fixtures.client_a)}, {sql_uuid(fixtures.employer_id)}, {sql_uuid(fixtures.developer_id)}
  FROM lead_row
  RETURNING id, lead_id
),
unrelated_row AS (
  INSERT INTO public.projects (lead_id, name, budget, status, client_user_id, employer_user_id, developer_user_id)
  SELECT lead_id, {sql_literal(fixtures.marker + " unrelated")}, 1, 'pending', {sql_uuid(fixtures.client_c)}, {sql_uuid(fixtures.employer_id)}, {sql_uuid(fixtures.developer_id)}
  FROM project_row
  RETURNING id
),
task_row AS (
  INSERT INTO public.tasks (title, project_id, assignee_user_id)
  SELECT {sql_literal(fixtures.marker + " task")}, id, {sql_uuid(fixtures.developer_id)}
  FROM project_row
  RETURNING id
),
unrelated_task AS (
  INSERT INTO public.tasks (title, project_id, assignee_user_id)
  SELECT {sql_literal(fixtures.marker + " unrelated task")}, id, {sql_uuid(fixtures.client_c)}
  FROM unrelated_row
  RETURNING id
)
SELECT json_build_object(
  'lead_id', (SELECT lead_id FROM project_row),
  'project_id', (SELECT id FROM project_row),
  'unrelated_project_id', (SELECT id FROM unrelated_row),
  'task_id', (SELECT id FROM task_row),
  'unrelated_task_id', (SELECT id FROM unrelated_task)
)::text;
"""


def complete_fixture_sql(fixtures: FixtureSet) -> str:
    return f"""
INSERT INTO public.access_grants (user_id, resource, record_id)
VALUES
  ({sql_uuid(fixtures.client_a)}, 'projects', {sql_literal(sql_int(fixtures.project_id))}),
  ({sql_uuid(fixtures.developer_id)}, 'projects', {sql_literal(sql_int(fixtures.project_id))}),
  ({sql_uuid(fixtures.client_c)}, 'projects', {sql_literal(sql_int(fixtures.unrelated_project_id))}),
  ({sql_uuid(fixtures.developer_id)}, 'projects', {sql_literal(sql_int(fixtures.unrelated_project_id))});
INSERT INTO public.project_assignments (project_id, user_id)
VALUES
  ({sql_int(fixtures.project_id)}, {sql_uuid(fixtures.client_a)}),
  ({sql_int(fixtures.project_id)}, {sql_uuid(fixtures.developer_id)}),
  ({sql_int(fixtures.unrelated_project_id)}, {sql_uuid(fixtures.client_c)}),
  ({sql_int(fixtures.unrelated_project_id)}, {sql_uuid(fixtures.developer_id)});
COMMIT;
"""


def convert_role_sql(user_id: str, from_role: str, to_role: str, marker: str) -> str:
    user_sql = sql_uuid(user_id)
    if from_role == "client":
        delete_sql = f"DELETE FROM public.clients WHERE user_id = {user_sql};"
    elif from_role == "developer":
        delete_sql = f"DELETE FROM public.employees WHERE user_id = {user_sql};"
    elif from_role == "employer":
        delete_sql = f"DELETE FROM public.employers WHERE user_id = {user_sql};"
    else:
        raise HarnessError("sql", f"Unsupported source role {from_role}.")
    if to_role == "client":
        insert_sql = (
            "INSERT INTO public.clients (user_id, company_name) "
            f"VALUES ({user_sql}, {sql_literal(marker + ' converted client')});"
        )
    elif to_role == "developer":
        insert_sql = (
            "INSERT INTO public.employees (user_id, employee_code) "
            f"VALUES ({user_sql}, {sql_literal('EX-' + marker[-10:])});"
        )
    elif to_role == "employer":
        insert_sql = (
            "INSERT INTO public.employers (user_id, company_name) "
            f"VALUES ({user_sql}, {sql_literal(marker + ' converted employer')});"
        )
    else:
        raise HarnessError("sql", f"Unsupported target role {to_role}.")
    return (
        "DO $convert$\n"
        "BEGIN\n"
        f"  {delete_sql}\n"
        f"  UPDATE public.profiles SET role = {sql_literal(to_role)} WHERE id = {user_sql};\n"
        f"  {insert_sql}\n"
        "END\n"
        "$convert$;"
    )


def status_sql(user_id: str, status: str, expected_status: str = "active") -> str:
    return (
        "SELECT public.admin_apply_account_status("
        f"{sql_uuid(user_id)}, {sql_literal(expected_status)}, {sql_literal(status)}, "
        f"{sql_literal('eligibility concurrency fixture')}"
        ");"
    )


def guarded_sql(project_id: int, expected_client: str, target_client: str) -> str:
    return (
        "SELECT public.reassign_project_client_expected("
        f"{sql_literal(sql_int(project_id))}, {sql_uuid(expected_client)}, {sql_uuid(target_client)}"
        ");"
    )


def unguarded_sql(project_id: int, target_client: str) -> str:
    return (
        "SELECT public.reassign_project_client("
        f"{sql_literal(sql_int(project_id))}, {sql_uuid(target_client)}"
        ");"
    )


def clear_sql(project_id: int, expected_client: str) -> str:
    return (
        "SELECT public.clear_project_client("
        f"{sql_literal(sql_int(project_id))}, {sql_uuid(expected_client)}"
        ");"
    )


def insert_project_sql(fixtures: FixtureSet) -> str:
    return (
        "SELECT public.create_project_atomic("
        f"{sql_literal(fixtures.marker + ' inserted')}, {sql_int(fixtures.lead_id)}, 1, "
        "null, 'pending', null, null, null, "
        f"{sql_uuid(fixtures.client_b)}, {sql_uuid(fixtures.employer_id)}"
        ");"
    )


def profile_delete_sql(user_id: str) -> str:
    return (
        "DELETE FROM public.account_lifecycle_audit "
        f"WHERE target_user_id = {sql_uuid(user_id)} OR actor_user_id = {sql_uuid(user_id)}; "
        f"DELETE FROM public.profiles WHERE id = {sql_uuid(user_id)};"
    )


def cleanup_sql(fixtures: FixtureSet, known_pids: tuple[int, ...], worker_pids: tuple[int, ...]) -> str:
    people = (
        (fixtures.admin_id, "admin"),
        (fixtures.client_a, "client-a"),
        (fixtures.client_b, "client-b"),
        (fixtures.client_c, "client-c"),
        (fixtures.developer_id, "developer"),
        (fixtures.employer_id, "employer"),
    )
    remaining_ids = fixtures.remaining_user_ids()
    user_list = sql_uuid_list(fixtures.user_ids)
    remaining_list = sql_uuid_list(remaining_ids) if remaining_ids else "null"
    user_diag = sql_literal(", ".join(canonical_uuid(user_id) for user_id in fixtures.user_ids))
    identity_checks = []
    deleted = set(fixtures.deleted_user_ids)
    for user_id, label in people:
        email = f"{fixtures.marker}-{label}@example.invalid"
        if user_id in deleted:
            identity_checks.append(
                "EXISTS (SELECT 1 FROM auth.users "
                f"WHERE id = {sql_uuid(user_id)} AND email IS DISTINCT FROM {sql_literal(email)})"
            )
            identity_checks.append(
                f"EXISTS (SELECT 1 FROM public.profiles WHERE id = {sql_uuid(user_id)})"
            )
            continue
        identity_checks.append(
            "NOT EXISTS (SELECT 1 FROM auth.users "
            f"WHERE id = {sql_uuid(user_id)} AND email IS NOT DISTINCT FROM {sql_literal(email)})"
        )
        identity_checks.append(
            "NOT EXISTS (SELECT 1 FROM public.profiles "
            f"WHERE id = {sql_uuid(user_id)} "
            f"AND email IS NOT DISTINCT FROM {sql_literal(email)} "
            f"AND full_name IS NOT DISTINCT FROM {sql_literal('Eligibility concurrency ' + label)})"
        )
    project_ids = []
    project_checks = []
    for project_id, name in (
        (fixtures.project_id, fixtures.marker + " target"),
        (fixtures.unrelated_project_id, fixtures.marker + " unrelated"),
        (fixtures.inserted_project_id, fixtures.marker + " inserted"),
    ):
        if project_id is None:
            continue
        project_ids.append(sql_int(project_id))
        lead_sql = sql_int(fixtures.lead_id) if fixtures.lead_id is not None else "null"
        project_checks.append(
            "NOT EXISTS (SELECT 1 FROM public.projects "
            f"WHERE id = {sql_int(project_id)} "
            f"AND lead_id IS NOT DISTINCT FROM {lead_sql} "
            f"AND name IS NOT DISTINCT FROM {sql_literal(name)} "
            f"AND employer_user_id IS NOT DISTINCT FROM {sql_uuid(fixtures.employer_id)} "
            f"AND (developer_user_id IS NULL OR developer_user_id IN ({user_list})) "
            f"AND (client_user_id IS NULL OR client_user_id IN ({user_list})))"
        )
    task_ids = []
    task_checks = []
    for task_id, title, project_id in (
        (fixtures.task_id, fixtures.marker + " task", fixtures.project_id),
        (fixtures.unrelated_task_id, fixtures.marker + " unrelated task", fixtures.unrelated_project_id),
    ):
        if task_id is None or project_id is None:
            continue
        task_ids.append(canonical_uuid(task_id))
        task_checks.append(
            "NOT EXISTS (SELECT 1 FROM public.tasks "
            f"WHERE id = {sql_uuid(task_id)} "
            f"AND title IS NOT DISTINCT FROM {sql_literal(title)} "
            f"AND project_id IS NOT DISTINCT FROM {sql_int(project_id)} "
            f"AND (assignee_user_id IS NULL OR assignee_user_id IN ({user_list})))"
        )
    if fixtures.lead_id is not None:
        lead_sql = sql_int(fixtures.lead_id)
        lead_check = (
            "NOT EXISTS (SELECT 1 FROM public.leads "
            f"WHERE id = {lead_sql} "
            f"AND name IS NOT DISTINCT FROM {sql_literal(fixtures.marker + ' lead')})"
        )
        unrelated_leads = f"EXISTS (SELECT 1 FROM public.leads WHERE id IS DISTINCT FROM {lead_sql})"
        lead_delete = f"DELETE FROM public.leads WHERE id = {lead_sql} AND name = {sql_literal(fixtures.marker + ' lead')};"
    else:
        lead_check = "EXISTS (SELECT 1 FROM public.leads)"
        unrelated_leads = "EXISTS (SELECT 1 FROM public.leads)"
        lead_delete = ""
    project_list = sql_int_list(int(item) for item in project_ids) if project_ids else "null"
    project_text_list = ", ".join(sql_literal(item) for item in project_ids) or "null"
    task_list = sql_uuid_list(task_ids) if task_ids else "null"
    unrelated_projects = (
        f"EXISTS (SELECT 1 FROM public.projects WHERE id NOT IN ({project_list}))"
        if project_ids
        else "EXISTS (SELECT 1 FROM public.projects)"
    )
    unrelated_tasks = (
        f"EXISTS (SELECT 1 FROM public.tasks WHERE id NOT IN ({task_list}))"
        if task_ids
        else "EXISTS (SELECT 1 FROM public.tasks)"
    )
    unrelated_messages = (
        f"EXISTS (SELECT 1 FROM public.project_messages WHERE project_id NOT IN ({project_list}))"
        if project_ids
        else "EXISTS (SELECT 1 FROM public.project_messages)"
    )
    unrelated_milestones = (
        f"EXISTS (SELECT 1 FROM public.project_milestones WHERE project_id NOT IN ({project_list}))"
        if project_ids
        else "EXISTS (SELECT 1 FROM public.project_milestones)"
    )
    unrelated_updates = (
        f"EXISTS (SELECT 1 FROM public.project_updates WHERE project_id NOT IN ({project_list}))"
        if project_ids
        else "EXISTS (SELECT 1 FROM public.project_updates)"
    )
    unrelated_grants = (
        "EXISTS (SELECT 1 FROM public.access_grants "
        f"WHERE user_id NOT IN ({user_list}) OR btrim(record_id) NOT IN ({project_text_list}))"
        if project_ids
        else "EXISTS (SELECT 1 FROM public.access_grants)"
    )
    unrelated_assignments = (
        "EXISTS (SELECT 1 FROM public.project_assignments "
        f"WHERE project_id NOT IN ({project_list}) OR user_id NOT IN ({user_list}))"
        if project_ids
        else "EXISTS (SELECT 1 FROM public.project_assignments)"
    )
    known_pid_sql = (
        "ARRAY[" + ", ".join(str(int(pid)) for pid in known_pids) + "]::integer[]"
        if known_pids
        else "ARRAY[]::integer[]"
    )
    worker_pid_sql = (
        "ARRAY[" + ", ".join(str(int(pid)) for pid in worker_pids) + "]::integer[]"
        if worker_pids
        else "ARRAY[]::integer[]"
    )
    dependent_checks = "\n    OR ".join(
        (
            "EXISTS (SELECT 1 FROM public.notifications "
            f"WHERE recipient_user_id NOT IN ({user_list}) "
            f"OR (actor_user_id IS NOT NULL AND actor_user_id NOT IN ({user_list})))"
            if table == "public.notifications"
            else f"(SELECT count(*) FROM {table}) IS DISTINCT FROM 0"
        )
        for table in DEPENDENT_TABLES
    )
    empty_checks = "\n    OR ".join(
        f"(SELECT count(*) FROM {table}) IS DISTINCT FROM 0" for table in INSPECTED_TABLES
    )
    project_delete = (
        f"DELETE FROM public.project_messages WHERE project_id IN ({project_list});\n"
        f"DELETE FROM public.project_milestones WHERE project_id IN ({project_list});\n"
        f"DELETE FROM public.project_updates WHERE project_id IN ({project_list});\n"
        f"DELETE FROM public.tasks WHERE id IN ({task_list});\n"
        "DELETE FROM public.access_grants "
        f"WHERE user_id IN ({user_list}) AND btrim(record_id) IN ({project_text_list});\n"
        "DELETE FROM public.project_assignments "
        f"WHERE project_id IN ({project_list}) AND user_id IN ({user_list});\n"
        f"DELETE FROM public.projects WHERE id IN ({project_list});\n"
        if project_ids
        else ""
    )
    remaining_count = len(remaining_ids)
    return f"""
BEGIN;
DO $cleanup_identity$
BEGIN
  IF current_database() IS DISTINCT FROM 'freelance_crm_concurrency_test' THEN
    RAISE EXCEPTION 'Cleanup refused: current_database() is %', current_database();
  END IF;
  IF current_user IS DISTINCT FROM 'postgres' THEN
    RAISE EXCEPTION 'Cleanup refused: current_user is %', current_user;
  END IF;
END
$cleanup_identity$;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';
LOCK TABLE {", ".join(LOCKED_TABLES)} IN SHARE ROW EXCLUSIVE MODE;
{restore_postgres_sql()}
DO $cleanup_guard$
DECLARE
  caller uuid;
BEGIN
  caller := auth.uid();
  IF caller IS NOT NULL THEN
    RAISE EXCEPTION 'Cleanup refused: auth.uid() is not null.';
  END IF;
  IF EXISTS (
    SELECT 1 FROM pg_stat_activity
    WHERE pid = ANY ({worker_pid_sql})
      AND pid <> pg_backend_pid()
      AND xact_start IS NOT NULL
  ) THEN
    RAISE EXCEPTION 'Cleanup refused: a harness worker transaction is still open.';
  END IF;
  IF EXISTS (
    SELECT 1 FROM pg_stat_activity
    WHERE datname = current_database()
      AND application_name LIKE {sql_literal(APP_PREFIX + "%")}
      AND pid <> pg_backend_pid()
      AND pid <> ALL ({known_pid_sql})
  ) THEN
    RAISE EXCEPTION 'Cleanup refused: an unexpected eligibility concurrency session is active.';
  END IF;
  IF (SELECT count(*) FROM storage.objects) IS DISTINCT FROM 0 THEN
    RAISE EXCEPTION 'Cleanup refused: unexpected storage.objects rows exist.';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM storage.buckets WHERE id = 'project-files' AND public IS FALSE
  ) THEN
    RAISE EXCEPTION 'Cleanup refused: the private project-files bucket is missing.';
  END IF;
  IF {dependent_checks} THEN
    RAISE EXCEPTION 'Cleanup refused: an additional dependent table is not empty.';
  END IF;
  IF (SELECT count(*) FROM auth.users) = 0 THEN
    IF EXISTS (SELECT 1 FROM public.profiles)
      OR EXISTS (SELECT 1 FROM public.projects)
      OR EXISTS (SELECT 1 FROM public.clients)
      OR EXISTS (SELECT 1 FROM public.employees)
      OR EXISTS (SELECT 1 FROM public.employers)
      OR EXISTS (SELECT 1 FROM public.leads)
      OR EXISTS (SELECT 1 FROM public.tasks)
      OR EXISTS (SELECT 1 FROM public.access_grants)
      OR EXISTS (SELECT 1 FROM public.project_assignments)
      OR EXISTS (SELECT 1 FROM public.project_messages)
      OR EXISTS (SELECT 1 FROM public.project_milestones)
      OR EXISTS (SELECT 1 FROM public.project_updates)
    THEN
      RAISE EXCEPTION 'Cleanup refused: application records exist without the tracked auth users.';
    END IF;
  ELSIF (SELECT count(*) FROM public.profiles) IS DISTINCT FROM {remaining_count}
    OR (SELECT count(*) FROM auth.users) < {remaining_count}
    OR (SELECT count(*) FROM auth.users) > 6
    OR {" OR ".join(identity_checks)}
    OR {lead_check}
    OR {" OR ".join(project_checks) if project_checks else "false"}
    OR {" OR ".join(task_checks) if task_checks else "false"}
  THEN
    RAISE EXCEPTION 'Cleanup refused: tracked fixture identities do not match.';
  END IF;
  IF EXISTS (SELECT 1 FROM auth.users WHERE id NOT IN ({user_list}))
    OR EXISTS (SELECT 1 FROM public.profiles WHERE id NOT IN ({remaining_list}))
    OR EXISTS (SELECT 1 FROM public.clients WHERE user_id NOT IN ({user_list}))
    OR EXISTS (SELECT 1 FROM public.employees WHERE user_id NOT IN ({user_list}))
    OR EXISTS (SELECT 1 FROM public.employers WHERE user_id NOT IN ({user_list}))
    OR {unrelated_leads}
    OR {unrelated_projects}
    OR {unrelated_tasks}
    OR {unrelated_grants}
    OR {unrelated_assignments}
    OR {unrelated_messages}
    OR {unrelated_milestones}
    OR {unrelated_updates}
  THEN
    RAISE EXCEPTION 'Cleanup refused: unrelated application records exist. Remaining fixtures: users=%', {user_diag};
  END IF;
END
$cleanup_guard$;
{project_delete}{lead_delete}
DELETE FROM public.notifications
WHERE recipient_user_id IN ({user_list}) OR actor_user_id IN ({user_list});
DELETE FROM public.clients WHERE user_id IN ({user_list});
DELETE FROM public.employees WHERE user_id IN ({user_list});
DELETE FROM public.employers WHERE user_id IN ({user_list});
DELETE FROM public.account_lifecycle_audit WHERE target_user_id IN ({user_list}) OR actor_user_id IN ({user_list});
DELETE FROM public.profiles WHERE id IN ({user_list});
DELETE FROM auth.users
WHERE (id, email) IN (
  {", ".join(f"({sql_uuid(user_id)}, {sql_literal(fixtures.marker + '-' + label + '@example.invalid')})" for user_id, label in people)}
);
SET CONSTRAINTS ALL IMMEDIATE;
DO $cleanup_verify$
BEGIN
  IF {empty_checks} THEN
    RAISE EXCEPTION 'Cleanup refused: one or more of the 41 inspected tables is not empty.';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM storage.buckets WHERE id = 'project-files' AND public IS FALSE
  ) THEN
    RAISE EXCEPTION 'Cleanup refused: the private project-files bucket is missing.';
  END IF;
END
$cleanup_verify$;
COMMIT;
"""


def counts_sql() -> str:
    parts = [f"'{table}', (SELECT count(*) FROM {table})" for table in INSPECTED_TABLES]
    return "SELECT json_build_object(" + ", ".join(parts) + ")::text"


def inspect_sql(fixtures: FixtureSet) -> str:
    inserted_sql = (
        sql_int(fixtures.inserted_project_id) if fixtures.inserted_project_id is not None else "null"
    )
    return f"""
SELECT json_build_object(
  'client_user_id', projects.client_user_id,
  'developer_user_id', projects.developer_user_id,
  'employer_user_id', projects.employer_user_id,
  'unrelated_client_user_id', unrelated.client_user_id,
  'unrelated_developer_user_id', unrelated.developer_user_id,
  'unrelated_employer_user_id', unrelated.employer_user_id,
  'inserted_client_user_id', inserted.client_user_id,
  'grants', (
    SELECT coalesce(json_agg(access_grants.user_id ORDER BY access_grants.user_id), '[]'::json)
    FROM public.access_grants
    WHERE access_grants.resource = 'projects'
      AND btrim(access_grants.record_id) = {sql_literal(sql_int(fixtures.project_id))}
  ),
  'assignments', (
    SELECT coalesce(json_agg(project_assignments.user_id ORDER BY project_assignments.user_id), '[]'::json)
    FROM public.project_assignments
    WHERE project_assignments.project_id = {sql_int(fixtures.project_id)}
  ),
  'task_assignee', (
    SELECT tasks.assignee_user_id FROM public.tasks WHERE tasks.id = {sql_uuid(fixtures.task_id)}
  ),
  'unrelated_task_assignee', (
    SELECT tasks.assignee_user_id FROM public.tasks WHERE tasks.id = {sql_uuid(fixtures.unrelated_task_id)}
  ),
  'client_a_role', (SELECT role FROM public.profiles WHERE id = {sql_uuid(fixtures.client_a)}),
  'client_a_status', (SELECT status FROM public.profiles WHERE id = {sql_uuid(fixtures.client_a)}),
  'client_b_role', (SELECT role FROM public.profiles WHERE id = {sql_uuid(fixtures.client_b)}),
  'client_b_status', (SELECT status FROM public.profiles WHERE id = {sql_uuid(fixtures.client_b)}),
  'client_a_present', exists (SELECT 1 FROM public.profiles WHERE id = {sql_uuid(fixtures.client_a)}),
  'client_b_present', exists (SELECT 1 FROM public.profiles WHERE id = {sql_uuid(fixtures.client_b)}),
  'orphan_grants', (
    SELECT count(*) FROM public.access_grants AS grants
    WHERE NOT EXISTS (SELECT 1 FROM public.profiles WHERE profiles.id = grants.user_id)
  ),
  'profiles', (
    SELECT count(*) FROM public.profiles WHERE id IN ({", ".join(sql_uuid(user_id) for user_id in fixtures.user_ids)})
  ),
  'accounts', (
    SELECT count(*) FROM auth.users WHERE id IN ({", ".join(sql_uuid(user_id) for user_id in fixtures.user_ids)})
  )
)::text
FROM public.projects
JOIN public.projects AS unrelated ON unrelated.id = {sql_int(fixtures.unrelated_project_id)}
LEFT JOIN public.projects AS inserted ON inserted.id = {inserted_sql}
WHERE projects.id = {sql_int(fixtures.project_id)};
"""


def visibility_sql(actor_id: str, project_id: int) -> str:
    return (
        authenticate_sql(actor_id)
        + "\nSELECT json_build_object("
        + f"'can_read', public.can_read_record('projects', {sql_literal(sql_int(project_id))}),"
        + f"'project_rows', (SELECT count(*) FROM public.projects WHERE id = {sql_int(project_id)})"
        + ")::text;\n"
        + restore_postgres_sql()
    )


def blocking_sql(blocked_pid: int) -> str:
    return f"""
SELECT json_build_object(
  'pid', activity.pid,
  'state', activity.state,
  'wait_event_type', activity.wait_event_type,
  'wait_event', activity.wait_event,
  'application_name', activity.application_name,
  'blocking_pids', to_json(pg_blocking_pids(activity.pid)),
  'query', left(activity.query, 240)
)::text
FROM pg_stat_activity AS activity
WHERE activity.pid = {sql_int(blocked_pid)};
"""


def relation_matches(observed, expected: str) -> bool:
    if not observed:
        return False
    text = str(observed).replace('"', "")
    schema, table = expected.split(".", 1)
    return text in {expected, table, f"{schema}.{table}"}


def normalize_pid_list(values) -> list[int]:
    pids = []
    for value in values or []:
        if value is None:
            continue
        pids.append(int(value))
    return pids


def diagnostic_blocking_sql(coordinator_pid: int, session_a_pid: int, session_b_pid: int) -> str:
    pid_list = ", ".join(sql_int(pid) for pid in (coordinator_pid, session_a_pid, session_b_pid))
    return f"""
SELECT json_build_object(
  'sessions', (
    SELECT coalesce(json_agg(json_build_object(
      'pid', activity.pid,
      'application_name', activity.application_name,
      'xact_open', activity.xact_start IS NOT NULL,
      'backend_xid', activity.backend_xid::text,
      'wait_event_type', activity.wait_event_type,
      'wait_event', activity.wait_event,
      'blocking_pids', to_json(pg_blocking_pids(activity.pid)),
      'state', activity.state,
      'query', left(activity.query, 240)
    ) ORDER BY activity.pid), '[]'::json)
    FROM pg_stat_activity AS activity
    WHERE activity.pid IN ({pid_list})
  ),
  'locks', (
    SELECT coalesce(json_agg(json_build_object(
      'pid', locks.pid,
      'locktype', locks.locktype,
      'relation', CASE
        WHEN locks.relation IS NULL THEN NULL
        ELSE locks.relation::regclass::text
      END,
      'page', locks.page,
      'tuple', locks.tuple,
      'transactionid', locks.transactionid::text,
      'mode', locks.mode,
      'granted', locks.granted
    ) ORDER BY locks.pid, locks.locktype, locks.mode), '[]'::json)
    FROM pg_locks AS locks
    WHERE locks.pid IN ({pid_list})
      AND locks.locktype IN ('relation', 'tuple', 'transactionid', 'virtualxid')
  )
)::text;
"""


def session_map(evidence: dict) -> dict[int, dict]:
    mapped = {}
    for row in evidence.get("sessions") or []:
        if row.get("pid") is None:
            continue
        mapped[int(row["pid"])] = row
    return mapped


def locks_for(evidence: dict, pid: int) -> list[dict]:
    return [lock for lock in (evidence.get("locks") or []) if int(lock.get("pid") or 0) == pid]


def granted_relation_lock(evidence: dict, pid: int, relation: str, modes: tuple[str, ...]) -> bool:
    for lock in locks_for(evidence, pid):
        if lock.get("locktype") != "relation" or lock.get("granted") is not True:
            continue
        if relation_matches(lock.get("relation"), relation) and lock.get("mode") in modes:
            return True
    return False


def granted_tuple_lock(evidence: dict, pid: int, relation: str) -> bool:
    for lock in locks_for(evidence, pid):
        if (
            lock.get("locktype") == "tuple"
            and lock.get("granted") is True
            and relation_matches(lock.get("relation"), relation)
        ):
            return True
    return False


def waiting_tuple_lock(evidence: dict, pid: int, relation: str) -> dict | None:
    for lock in locks_for(evidence, pid):
        if (
            lock.get("locktype") == "tuple"
            and lock.get("granted") is not True
            and relation_matches(lock.get("relation"), relation)
        ):
            return lock
    return None


def granted_backend_xid(evidence: dict, pid: int) -> str | None:
    for lock in locks_for(evidence, pid):
        if (
            lock.get("locktype") == "transactionid"
            and lock.get("granted") is True
            and lock.get("mode") == "ExclusiveLock"
            and lock.get("transactionid")
        ):
            return str(lock.get("transactionid"))
    return None


def granted_virtualxid(evidence: dict, pid: int) -> bool:
    for lock in locks_for(evidence, pid):
        if (
            lock.get("locktype") == "virtualxid"
            and lock.get("granted") is True
            and lock.get("mode") == "ExclusiveLock"
        ):
            return True
    return False


def relevant_locks(evidence: dict, pid: int) -> list[dict]:
    relevant = []
    for lock in locks_for(evidence, pid):
        locktype = lock.get("locktype")
        relation = lock.get("relation")
        if locktype in {"transactionid", "virtualxid"}:
            relevant.append(lock)
            continue
        if locktype in {"relation", "tuple"} and (
            relation_matches(relation, "public.projects")
            or relation_matches(relation, "public.profiles")
        ):
            relevant.append(lock)
    return relevant


def session_b_transaction_evidence(
    evidence: dict,
    session_b: dict,
    session_b_pid: int,
    session_b_finished: bool,
) -> dict:
    activity_open = session_b.get("xact_open") is True
    granted_xid = granted_backend_xid(evidence, session_b_pid)
    profile_lock = granted_relation_lock(
        evidence, session_b_pid, "public.profiles", PROFILE_LOCK_MODES
    ) or granted_tuple_lock(evidence, session_b_pid, "public.profiles")
    project_wait = waiting_tuple_lock(evidence, session_b_pid, "public.projects")
    identity_ok = bool(session_b.get("application_name"))
    strong_lock_evidence = bool(
        granted_xid
        and profile_lock
        and project_wait
        and identity_ok
        and not session_b_finished
    )
    discrepancy = bool((not activity_open) and strong_lock_evidence)
    accepted = bool(activity_open or strong_lock_evidence)
    source = "none"
    if activity_open:
        source = "activity"
    elif strong_lock_evidence:
        source = "lock-evidence"
    return {
        "accepted": accepted,
        "source": source,
        "activity_open": activity_open,
        "activity_backend_xid": session_b.get("backend_xid"),
        "granted_xid": granted_xid,
        "profile_lock": profile_lock,
        "project_tuple_wait": project_wait,
        "virtualxid_only": granted_xid is None and granted_virtualxid(evidence, session_b_pid),
        "unfinished_command": not session_b_finished,
        "discrepancy": discrepancy,
    }


def waiting_lock(evidence: dict, pid: int, relation: str | None = None) -> bool:
    session = session_map(evidence).get(pid) or {}
    if session.get("wait_event_type") == "Lock":
        return True
    for lock in locks_for(evidence, pid):
        if lock.get("granted") is True:
            continue
        if lock.get("locktype") not in {"relation", "tuple", "transactionid"}:
            continue
        if relation is None or lock.get("relation") in (None, "") or relation_matches(lock.get("relation"), relation):
            return True
    return bool(normalize_pid_list(session.get("blocking_pids")))


def blocking_map_from_evidence(evidence: dict) -> dict[int, list[int]]:
    mapped = {}
    for pid, row in session_map(evidence).items():
        mapped[pid] = normalize_pid_list(row.get("blocking_pids"))
    return mapped


def walk_blocking_chain(start_pid: int, blocking_map: dict[int, list[int]]) -> dict:
    chain = []
    reached = set()
    cycle = False

    def visit(pid: int, path: set[int]) -> None:
        nonlocal cycle
        if pid in path:
            cycle = True
            return
        if pid in reached:
            return
        reached.add(pid)
        if pid != start_pid:
            chain.append(pid)
        next_path = set(path)
        next_path.add(pid)
        for blocker in blocking_map.get(pid) or []:
            visit(blocker, next_path)

    visit(start_pid, set())
    return {"chain": chain, "reached": reached, "cycle": cycle}


def evaluate_diagnostic_blocking_graph(
    evidence: dict,
    expected: dict,
    session_a_finished: bool,
    session_b_finished: bool,
) -> dict:
    coordinator_pid = int(expected["coordinator_pid"])
    session_a_pid = int(expected["session_a_pid"])
    session_b_pid = int(expected["session_b_pid"])
    allowed = {coordinator_pid, session_a_pid, session_b_pid}
    sessions = session_map(evidence)
    blocking_map = blocking_map_from_evidence(evidence)
    observed = {
        "coordinator": sessions.get(coordinator_pid),
        "session_a": sessions.get(session_a_pid),
        "session_b": sessions.get(session_b_pid),
        "blocking_map": {str(pid): blockers for pid, blockers in blocking_map.items()},
        "locks": evidence.get("locks") or [],
    }
    failures = []

    if session_a_finished or session_b_finished:
        failures.append("A worker command completed before diagnostic synchronization.")
    if coordinator_pid not in sessions:
        failures.append("Coordinator session is missing from the blocking graph.")
    if session_a_pid not in sessions:
        failures.append("Session A is missing from the blocking graph.")
    if session_b_pid not in sessions:
        failures.append("Session B is missing from the blocking graph.")

    coordinator = sessions.get(coordinator_pid) or {}
    session_a = sessions.get(session_a_pid) or {}
    session_b = sessions.get(session_b_pid) or {}
    if coordinator and coordinator.get("application_name") != expected["coordinator_app"]:
        failures.append("Coordinator application_name does not match the expected identity.")
    if session_a and session_a.get("application_name") != expected["session_a_app"]:
        failures.append("Session A application_name does not match the expected identity.")
    if session_b and session_b.get("application_name") != expected["session_b_app"]:
        failures.append("Session B application_name does not match the expected identity.")
    if coordinator and coordinator.get("xact_open") is not True:
        failures.append("Coordinator transaction is not open.")
    if session_a and session_a.get("xact_open") is not True:
        failures.append("Session A transaction is not open.")
    session_b_txn = session_b_transaction_evidence(
        evidence, session_b, session_b_pid, session_b_finished
    )
    discrepancies = []
    if session_b and not session_b_txn["accepted"]:
        if session_b_txn["virtualxid_only"]:
            failures.append(
                "Session B transaction is not open: virtualxid alone is not sufficient evidence."
            )
        elif not session_b_txn["granted_xid"]:
            failures.append("Session B transaction is not open: missing granted transaction ID.")
        else:
            failures.append("Session B transaction is not open.")
    elif session_b_txn["discrepancy"]:
        discrepancies.append(
            "Session B activity statistics report no open transaction, "
            "but live lock evidence shows granted transaction ID "
            f"{session_b_txn['granted_xid']} with the expected profile lock and project tuple wait."
        )

    coordinator_blockers = blocking_map.get(coordinator_pid) or []
    if coordinator_blockers:
        failures.append("Coordinator is waiting and does not hold an uncontested artificial lock.")

    observed_project_relation = granted_relation_lock(
        evidence, coordinator_pid, "public.projects", PROJECT_LOCK_MODES
    )
    observed_project_tuple = granted_tuple_lock(evidence, coordinator_pid, "public.projects")
    if not observed_project_relation and not observed_project_tuple:
        failures.append("Coordinator does not hold an observed granted lock on public.projects.")

    unexpected = []
    for pid, blockers in blocking_map.items():
        for blocker in blockers:
            if blocker not in allowed:
                unexpected.append({"waiter": pid, "blocker": blocker})
    if unexpected:
        failures.append("An unexpected external blocker participates in the chain.")

    chain_a = walk_blocking_chain(session_a_pid, blocking_map)
    chain_b = walk_blocking_chain(session_b_pid, blocking_map)
    if chain_a["cycle"] or chain_b["cycle"] or walk_blocking_chain(coordinator_pid, blocking_map)["cycle"]:
        failures.append("The pre-release blocking graph contains a cycle.")
    if coordinator_pid not in (blocking_map.get(session_a_pid) or []):
        failures.append("Session A is not immediately blocked by the coordinator.")
    if coordinator_pid not in chain_a["reached"]:
        failures.append("Session A blocking chain does not reach the coordinator.")
    if coordinator_pid not in chain_b["reached"]:
        failures.append("Session B blocking chain does not reach the coordinator.")
    if not waiting_lock(evidence, session_a_pid, "public.projects") and coordinator_pid not in (
        blocking_map.get(session_a_pid) or []
    ):
        failures.append("Session A is not waiting for the coordinator project lock.")
    if not waiting_lock(evidence, session_b_pid, "public.projects") and not (
        blocking_map.get(session_b_pid) or []
    ):
        failures.append("Session B is not waiting through the project-lock queue.")

    session_b_blockers = set(blocking_map.get(session_b_pid) or [])
    accepted_b_blockers = {session_a_pid, coordinator_pid}
    arrangement = "unrecognized"
    if session_b_blockers and session_b_blockers <= accepted_b_blockers:
        if session_a_pid in session_b_blockers and coordinator_pid in (blocking_map.get(session_a_pid) or []):
            arrangement = "B->A->Coordinator"
        elif session_b_blockers == {coordinator_pid}:
            arrangement = "B->Coordinator"
        elif session_b_blockers == {session_a_pid, coordinator_pid}:
            arrangement = "B->A-and-Coordinator"
        elif session_a_pid in session_b_blockers:
            arrangement = "B->A"
    if arrangement == "unrecognized":
        failures.append(
            "Session B immediate blockers are not a recognized project-lock queue arrangement."
        )
    if arrangement == "B->A" and coordinator_pid not in chain_b["reached"]:
        failures.append("Session B is blocked by Session A, but the chain does not reach the coordinator.")

    observed_profile_relation = granted_relation_lock(
        evidence, session_b_pid, "public.profiles", PROFILE_LOCK_MODES
    )
    observed_profile_tuple = granted_tuple_lock(evidence, session_b_pid, "public.profiles")
    inferred_profile_row = bool(
        observed_profile_relation
        and waiting_lock(evidence, session_b_pid, "public.projects")
        and not session_b_finished
    )
    if not observed_profile_relation and not observed_profile_tuple:
        failures.append("Session B does not hold an observed granted lock on public.profiles.")

    return {
        "ok": not failures,
        "failures": failures,
        "arrangement": arrangement,
        "observed": observed,
        "chain_a": chain_a["chain"],
        "chain_b": chain_b["chain"],
        "coordinator_project_lock": {
            "observed_relation": observed_project_relation,
            "observed_tuple": observed_project_tuple,
            "inferred_row_ownership": bool(
                (observed_project_relation or observed_project_tuple)
                and coordinator.get("xact_open") is True
                and coordinator_pid in chain_a["reached"]
            ),
        },
        "session_b_profile_lock": {
            "observed_relation": observed_profile_relation,
            "observed_tuple": observed_profile_tuple,
            "inferred_row_ownership": inferred_profile_row and not observed_profile_tuple,
        },
        "session_b_transaction": session_b_txn,
        "discrepancies": discrepancies,
        "unexpected_blockers": unexpected,
    }


def concise_diagnostic_summary(
    probe: str,
    evaluation: dict,
    expected: dict,
    cleanup: str,
    sqlstate: str = "",
    log_dir: str = "",
) -> str:
    session_b = ((evaluation.get("observed") or {}).get("session_b") or {})
    txn = evaluation.get("session_b_transaction") or {}
    project_wait = txn.get("project_tuple_wait") or {}
    failures = evaluation.get("failures") or []
    lines = [
        f"probe={probe}",
        "reason=" + ("; ".join(failures) if failures else "blocking chain established"),
        (
            "pids="
            f"coordinator:{expected.get('coordinator_pid')} "
            f"A:{expected.get('session_a_pid')} "
            f"B:{expected.get('session_b_pid')}"
        ),
        f"chain_a={evaluation.get('chain_a')} chain_b={evaluation.get('chain_b')}",
        (
            "activity_b="
            f"xact_open:{session_b.get('xact_open')} "
            f"backend_xid:{session_b.get('backend_xid')} "
            f"state:{session_b.get('state')} "
            f"wait:{session_b.get('wait_event_type')}/{session_b.get('wait_event')}"
        ),
        (
            "lock_xid_b="
            f"{txn.get('granted_xid')} source:{txn.get('source')} "
            f"discrepancy:{txn.get('discrepancy')}"
        ),
        (
            "locks_b="
            f"profiles:{txn.get('profile_lock')} "
            f"project_tuple_wait:{bool(project_wait)} "
            f"page:{project_wait.get('page')} tuple:{project_wait.get('tuple')}"
        ),
        f"sqlstate={sqlstate or 'none'}",
        f"cleanup={cleanup}",
    ]
    if evaluation.get("discrepancies"):
        lines.append("discrepancy=" + "; ".join(evaluation.get("discrepancies") or []))
    if log_dir:
        lines.append(f"log_dir={log_dir}")
    return " | ".join(lines)


class Harness:
    def __init__(self, log_dir: Path, diagnostics_only: bool = False):
        self.log_dir = log_dir
        self.run_id = uuid.uuid4().hex[:12]
        self.diagnostics_only = diagnostics_only
        self.coordinator = None
        self.session_a = None
        self.session_b = None
        self.results = []
        self.probe_results = []
        self.ordinary_ran = False

    def log(self, message: str) -> None:
        path = self.log_dir / "coordinator.log"
        with path.open("a", encoding="utf-8") as handle:
            handle.write(message + "\n")

    def open_sessions(self, scenario) -> None:
        self.close_sessions()
        self.coordinator = PsqlSession(
            "coordinator",
            f"{APP_PREFIX}{self.run_id}_coord_s{scenario}",
            self.log_dir,
        )
        self.session_a = PsqlSession(
            "session_a",
            f"{APP_PREFIX}{self.run_id}_a_s{scenario}",
            self.log_dir,
        )
        self.session_b = PsqlSession(
            "session_b",
            f"{APP_PREFIX}{self.run_id}_b_s{scenario}",
            self.log_dir,
        )

    def close_sessions(self) -> None:
        for session in (self.session_a, self.session_b, self.coordinator):
            if session is None:
                continue
            if session.in_flight_marker is None:
                try:
                    session.execute("ROLLBACK")
                except Exception:
                    pass
                try:
                    session.execute(restore_postgres_sql())
                except Exception:
                    pass
            session.close()
        self.session_a = None
        self.session_b = None
        self.coordinator = None

    def preflight(self) -> None:
        self.coordinator = PsqlSession(
            "coordinator",
            f"{APP_PREFIX}{self.run_id}_coord_preflight",
            self.log_dir,
        )
        catalog = self.coordinator.query_json(
            "BEGIN TRANSACTION READ ONLY;\n"
            "SELECT json_build_object("
            "'database', current_database(),"
            "'user', current_user,"
            "'read_only', current_setting('transaction_read_only'),"
            "'functions', json_build_object("
            + ", ".join(
                f"{sql_literal(signature)}, to_regprocedure({sql_literal(signature)}) IS NOT NULL"
                for signature in REQUIRED_FUNCTIONS
            )
            + "),"
            "'locking', json_build_object("
            "'eligibility', position('for share' in lower(pg_get_functiondef(to_regprocedure('public.projects_guard_client_eligibility()')))) > 0,"
            "'reassign', position('for share' in lower(pg_get_functiondef(to_regprocedure('public.reassign_project_client(text,uuid)')))) > 0"
            " AND position('for update' in lower(pg_get_functiondef(to_regprocedure('public.reassign_project_client(text,uuid)')))) > 0,"
            "'clear', position('for share' in lower(pg_get_functiondef(to_regprocedure('public.clear_project_client(text,uuid)')))) > 0"
            " AND position('for update' in lower(pg_get_functiondef(to_regprocedure('public.clear_project_client(text,uuid)')))) > 0,"
            "'wrapper', position('for share' in lower(pg_get_functiondef(to_regprocedure('public.reassign_project_client_expected(text,uuid,uuid)')))) = 0"
            "),"
            "'trigger', exists ("
            "  SELECT 1 FROM pg_trigger"
            "  WHERE tgrelid = 'public.projects'::regclass"
            "    AND tgname = 'projects_guard_client_eligibility'"
            "    AND NOT tgisinternal"
            "),"
            "'profile_fk', exists ("
            "  SELECT 1 FROM pg_constraint"
            "  WHERE conname = 'access_grants_profile_user_id_fkey'"
            "    AND conrelid = 'public.access_grants'::regclass"
            "    AND confrelid = 'public.profiles'::regclass"
            "    AND convalidated"
            "),"
            "'policies', json_build_object("
            + ", ".join(
                f"{sql_literal(schema + '.' + table + '.' + name)}, exists ("
                f"SELECT 1 FROM pg_policies WHERE schemaname = {sql_literal(schema)} "
                f"AND tablename = {sql_literal(table)} AND policyname = {sql_literal(name)})"
                for schema, table, name in REQUIRED_POLICIES
            )
            + "),"
            "'hardened', json_build_object("
            + ", ".join(
                f"{sql_literal(signature)}, ("
                "SELECT prosecdef AND pg_get_userbyid(proowner) = 'postgres' "
                "AND (SELECT btrim(split_part(config_item, '=', 2)) FROM unnest(proconfig) AS config_item "
                "WHERE split_part(config_item, '=', 1) = 'search_path' LIMIT 1) = "
                f"{sql_literal(HARDENED_SEARCH_PATH)} "
                "AND has_function_privilege('authenticated', oid, 'EXECUTE') "
                "AND NOT has_function_privilege('anon', oid, 'EXECUTE') "
                "AND NOT has_function_privilege('service_role', oid, 'EXECUTE') "
                "AND NOT has_function_privilege('public', oid, 'EXECUTE') "
                f"FROM pg_proc WHERE oid = to_regprocedure({sql_literal(signature)}))"
                for signature in RELATIONSHIP_RPCS
            )
            + "),"
            "'privileges', json_build_object("
            "'authenticated_table_update', has_table_privilege('authenticated', 'public.projects', 'UPDATE'),"
            "'authenticated_client_update', has_column_privilege('authenticated', 'public.projects', 'client_user_id', 'UPDATE'),"
            "'authenticated_insert', has_table_privilege('authenticated', 'public.projects', 'INSERT'),"
            "'authenticated_name_insert', has_column_privilege('authenticated', 'public.projects', 'name', 'INSERT'),"
            "'authenticated_client_insert', has_column_privilege('authenticated', 'public.projects', 'client_user_id', 'INSERT'),"
            "'authenticated_profile_select', has_table_privilege('authenticated', 'public.profiles', 'SELECT'),"
            "'authenticated_profile_update', has_table_privilege('authenticated', 'public.profiles', 'UPDATE'),"
            "'approved', json_build_object("
            + ", ".join(
                f"{sql_literal(column)}, has_column_privilege('authenticated', 'public.projects', {sql_literal(column)}, 'UPDATE')"
                for column in APPROVED_UPDATE_COLUMNS
            )
            + "),"
            "'denied', json_build_object("
            + ", ".join(
                f"{sql_literal(column)}, has_column_privilege('authenticated', 'public.projects', {sql_literal(column)}, 'UPDATE')"
                for column in DENIED_UPDATE_COLUMNS
            )
            + ")"
            "),"
            "'bucket', exists (SELECT 1 FROM storage.buckets WHERE id = 'project-files' AND public IS FALSE),"
            "'foreign_sessions', ("
            "  SELECT count(*) FROM pg_stat_activity"
            f"  WHERE datname = current_database()"
            f"    AND application_name LIKE {sql_literal(APP_PREFIX + '%')}"
            "    AND pid <> pg_backend_pid()"
            "),"
            "'counts', json_build_object("
            + ", ".join(f"'{table}', (SELECT count(*) FROM {table})" for table in INSPECTED_TABLES)
            + ")"
            ")::text;\n"
            "ROLLBACK;"
        )
        if catalog.get("database") != TARGET_DB or catalog.get("user") != DB_USER:
            raise HarnessError("safety", f"Preflight identity failed: {catalog}")
        if catalog.get("read_only") != "on":
            raise HarnessError("safety", "Preflight transaction was not read-only.")
        missing_functions = [
            signature for signature, present in (catalog.get("functions") or {}).items() if present is not True
        ]
        if missing_functions:
            raise HarnessError("safety", "Missing functions: " + ", ".join(missing_functions))
        locking = catalog.get("locking") or {}
        if not all(locking.get(name) is True for name in ("eligibility", "reassign", "clear", "wrapper")):
            raise HarnessError("safety", "The corrected eligibility locking definitions are not installed.")
        if catalog.get("trigger") is not True:
            raise HarnessError("safety", "projects_guard_client_eligibility is not installed.")
        if catalog.get("profile_fk") is not True:
            raise HarnessError("safety", "access_grants_profile_user_id_fkey is not installed.")
        missing_policies = [
            name for name, present in (catalog.get("policies") or {}).items() if present is not True
        ]
        if missing_policies:
            raise HarnessError("safety", "Missing policies: " + ", ".join(missing_policies))
        unhardened = [
            signature
            for signature, present in (catalog.get("hardened") or {}).items()
            if present is not True
        ]
        if unhardened:
            raise HarnessError(
                "safety",
                "Relationship RPCs are not in the hardened SECURITY DEFINER configuration: "
                + ", ".join(unhardened),
            )
        privileges = catalog.get("privileges") or {}
        if privileges.get("authenticated_table_update") is not False:
            raise HarnessError("safety", "authenticated still has table-level UPDATE on public.projects.")
        if privileges.get("authenticated_client_update") is not False:
            raise HarnessError("safety", "authenticated can still UPDATE public.projects.client_user_id.")
        if privileges.get("authenticated_insert") is not False:
            raise HarnessError("safety", "authenticated still has table-level INSERT on public.projects.")
        if privileges.get("authenticated_name_insert") is not True:
            raise HarnessError("safety", "authenticated lost ordinary project INSERT.")
        if privileges.get("authenticated_client_insert") is not False:
            raise HarnessError("safety", "authenticated can still INSERT public.projects.client_user_id.")
        if privileges.get("authenticated_profile_select") is not True or privileges.get("authenticated_profile_update") is not True:
            raise HarnessError("safety", "authenticated lost a profile privilege required by INVOKER FOR SHARE.")
        missing_ordinary = [
            column
            for column in APPROVED_UPDATE_COLUMNS
            if (privileges.get("approved") or {}).get(column) is not True
        ]
        remaining_denied = [
            column
            for column in DENIED_UPDATE_COLUMNS
            if (privileges.get("denied") or {}).get(column) is not False
        ]
        if missing_ordinary:
            raise HarnessError(
                "safety",
                "authenticated cannot UPDATE ordinary project columns: " + ", ".join(missing_ordinary),
            )
        if remaining_denied:
            raise HarnessError(
                "safety",
                "authenticated can still UPDATE prohibited project columns: " + ", ".join(remaining_denied),
            )
        if catalog.get("bucket") is not True:
            raise HarnessError("safety", "The private project-files bucket is not installed.")
        if catalog.get("foreign_sessions") != 0:
            raise HarnessError("safety", "Another eligibility concurrency session is already active.")
        remaining = [
            f"{table}={count}"
            for table, count in (catalog.get("counts") or {}).items()
            if count != 0
        ]
        if remaining:
            raise HarnessError("safety", "Application records already exist: " + ", ".join(remaining))
        self.coordinator.close()
        self.coordinator = None

    def create_fixtures(self, fixtures: FixtureSet, spec: dict) -> None:
        created = self.coordinator.query_json(
            fixture_insert_sql(fixtures, spec.get("target_status", "active"))
        )
        fixtures.lead_id = created["lead_id"]
        fixtures.project_id = created["project_id"]
        fixtures.unrelated_project_id = created["unrelated_project_id"]
        fixtures.task_id = created["task_id"]
        fixtures.unrelated_task_id = created["unrelated_task_id"]
        result = self.coordinator.execute(complete_fixture_sql(fixtures))
        self.coordinator.raise_for_error(result)
        setup = spec.get("setup")
        if setup:
            setup_sql = restore_postgres_sql() + "\nBEGIN;\n" + setup(fixtures) + "\nCOMMIT;"
            setup_result = self.coordinator.execute(setup_sql)
            self.coordinator.raise_for_error(setup_result)
        self.log(f"created fixtures {json.dumps(fixtures.tracked())}")

    def session_pids(self) -> tuple[tuple[int, ...], tuple[int, ...]]:
        known = []
        workers = []
        for session in (self.coordinator, self.session_a, self.session_b):
            if session is not None and session.pid is not None:
                known.append(int(session.pid))
        for session in (self.session_a, self.session_b):
            if session is not None and session.pid is not None:
                workers.append(int(session.pid))
        return tuple(known), tuple(workers)

    def release_coordinator_transaction(self) -> None:
        if self.coordinator is None or self.coordinator.in_flight_marker is not None:
            return
        try:
            self.coordinator.execute("ROLLBACK;")
        except Exception:
            pass

    def wait_for_marker(self, session: PsqlSession, marker: str | None, timeout: float) -> dict | None:
        if session is None or marker is None:
            return None
        if session.in_flight_marker is None:
            return None
        if session.in_flight_marker != marker:
            raise HarnessError(
                "sql",
                f"{session.role_name} in-flight marker {session.in_flight_marker} does not match {marker}.",
            )
        try:
            return session.wait(marker, timeout)
        except HarnessError as error:
            if error.kind == "timeout":
                return {"timeout": True, "error": error.message, "sqlstate": "57014"}
            raise

    def settle_session(self, session: PsqlSession | None, marker: str | None = None) -> dict:
        outcome = {"settled": False, "result": None}
        if session is None:
            outcome["settled"] = True
            return outcome
        if marker is not None and session.in_flight_marker == marker:
            outcome["result"] = self.wait_for_marker(session, marker, SETTLE_WAIT_SECONDS)
        if session.in_flight_marker is not None:
            return outcome
        try:
            session.execute("ROLLBACK;\n" + restore_postgres_sql())
            outcome["settled"] = True
        except Exception:
            outcome["settled"] = False
        return outcome

    def settle_worker_transactions(self, marker_a: str | None = None, marker_b: str | None = None) -> None:
        self.release_coordinator_transaction()
        unsettled = []
        for session, marker in ((self.session_a, marker_a), (self.session_b, marker_b)):
            settled = self.settle_session(session, marker)
            if session is not None and not settled["settled"]:
                unsettled.append(session.role_name)
        if unsettled:
            raise HarnessError(
                "settlement",
                "Worker transactions could not be settled: " + ", ".join(unsettled),
            )

    def remaining_fixture_note(self, fixtures: FixtureSet) -> str:
        note = f"tracked={fixtures.tracked()}"
        if self.coordinator is None:
            return note
        try:
            counts = self.coordinator.query_json(
                "BEGIN TRANSACTION READ ONLY;\n" + counts_sql() + ";\nROLLBACK;"
            )
            remaining = [f"{table}={count}" for table, count in counts.items() if count != 0]
            if remaining:
                note += "; remaining=" + ", ".join(remaining)
        except Exception:
            pass
        return note

    def discover_inserted_project(self, fixtures: FixtureSet) -> None:
        if fixtures.lead_id is None:
            return
        found = self.coordinator.query_json(
            "SELECT json_build_object('id', ("
            "SELECT id FROM public.projects "
            f"WHERE name = {sql_literal(fixtures.marker + ' inserted')} "
            f"AND lead_id = {sql_int(fixtures.lead_id)}"
            "))::text"
        )
        if found.get("id") is not None:
            fixtures.inserted_project_id = int(found["id"])

    def cleanup_fixtures(self, fixtures: FixtureSet) -> None:
        if self.coordinator is None:
            raise HarnessError("cleanup", f"Cleanup has no coordinator session. {self.remaining_fixture_note(fixtures)}")
        self.settle_worker_transactions()
        identity = self.coordinator.query_json(
            "BEGIN TRANSACTION READ ONLY;\n"
            "SELECT json_build_object("
            "'database', current_database(),"
            "'user', current_user,"
            "'read_only', current_setting('transaction_read_only')"
            ")::text;\n"
            "ROLLBACK;"
        )
        if identity.get("database") != TARGET_DB or identity.get("user") != DB_USER:
            raise HarnessError(
                "cleanup",
                f"Cleanup identity check failed before locks: {identity}. {self.remaining_fixture_note(fixtures)}",
            )
        if identity.get("read_only") != "on":
            raise HarnessError(
                "cleanup",
                f"Cleanup identity verification was not read-only. {self.remaining_fixture_note(fixtures)}",
            )
        self.discover_inserted_project(fixtures)
        present = self.coordinator.query_json(
            "SELECT json_build_object("
            + ", ".join(
                f"{sql_literal(user_id)}, exists (SELECT 1 FROM public.profiles WHERE id = {sql_uuid(user_id)})"
                for user_id in fixtures.user_ids
            )
            + ")::text"
        )
        fixtures.deleted_user_ids = [
            user_id for user_id in fixtures.user_ids if present.get(user_id) is not True
        ]
        known_pids, worker_pids = self.session_pids()
        result = self.coordinator.execute(cleanup_sql(fixtures, known_pids, worker_pids))
        try:
            self.coordinator.raise_for_error(result)
        except HarnessError as error:
            try:
                self.coordinator.execute("ROLLBACK;")
            except HarnessError:
                pass
            raise HarnessError(
                "cleanup",
                f"Cleanup failed for {self.remaining_fixture_note(fixtures)}: {error.message}",
            ) from error
        counts = self.coordinator.query_json(counts_sql())
        remaining = [f"{table}={count}" for table, count in counts.items() if count != 0]
        if remaining:
            raise HarnessError(
                "cleanup",
                f"Records remain after cleanup of {self.remaining_fixture_note(fixtures)}: {', '.join(remaining)}",
            )

    def start_authenticated(self, session: PsqlSession, actor_id: str, operation_sql: str) -> str:
        result = session.execute(restore_postgres_sql() + "\n" + authenticate_sql(actor_id) + "\nBEGIN;")
        session.raise_for_error(result)
        return session.send(operation_sql)

    def start_postgres(self, session: PsqlSession, operation_sql: str) -> str:
        result = session.execute(restore_postgres_sql() + "\nBEGIN;")
        session.raise_for_error(result)
        return session.send(operation_sql)

    def finish_commit(self, session: PsqlSession, marker: str) -> dict:
        result = session.wait(marker, COMMAND_TIMEOUT_SECONDS)
        error = session.error_text(result)
        sqlstate = extract_sqlstate(f"{result['stderr']}\n{result['stdout']}")
        if sqlstate == "40P01" or "deadlock detected" in (error or "").lower():
            raise HarnessError("deadlock", error or "deadlock detected")
        if error:
            raise HarnessError("sql", f"{session.role_name} unexpected error: {error} SQLSTATE={sqlstate or 'unknown'}")
        commit = session.execute("COMMIT;\n" + restore_postgres_sql())
        session.raise_for_error(commit)
        return {"outcome": "committed", "error": "", "sqlstate": sqlstate}

    def finish_reject(self, session: PsqlSession, marker: str) -> dict:
        result = session.wait(marker, COMMAND_TIMEOUT_SECONDS)
        error = session.error_text(result)
        combined = f"{result['stderr']}\n{result['stdout']}"
        sqlstate = extract_sqlstate(combined)
        if sqlstate == "40P01" or "deadlock detected" in combined.lower():
            raise HarnessError("deadlock", error or combined.strip())
        if ELIGIBILITY_ERROR not in error and ROLE_ERROR not in error:
            raise HarnessError(
                "sql",
                f"{session.role_name} did not raise the eligibility error: {error or result['stdout']} SQLSTATE={sqlstate or 'unknown'}",
            )
        rollback = session.execute("ROLLBACK;\n" + restore_postgres_sql())
        session.raise_for_error(rollback)
        return {"outcome": "eligibility-rejected", "error": error, "sqlstate": sqlstate}

    def finish_rollback(self, session: PsqlSession, marker: str) -> dict:
        result = session.wait(marker, COMMAND_TIMEOUT_SECONDS)
        session.raise_for_error(result)
        rollback = session.execute("ROLLBACK;\n" + restore_postgres_sql())
        session.raise_for_error(rollback)
        return {"outcome": "rolled-back", "error": "", "sqlstate": ""}

    def refresh_activity_snapshot(self) -> None:
        if self.coordinator is None:
            raise HarnessError("sql", "Cannot refresh activity statistics without a coordinator session.")
        result = self.coordinator.execute(STATS_SNAPSHOT_CLEAR_SQL)
        self.coordinator.raise_for_error(result)

    def wait_until_blocked(self, blocker_pid: int, blocked_session: PsqlSession, blocked_marker: str) -> dict:
        deadline = time.monotonic() + BLOCK_POLL_SECONDS
        last_evidence = {}
        while time.monotonic() < deadline:
            if blocked_session.command_finished(blocked_marker):
                raise HarnessError(
                    "blocking",
                    f"{blocked_session.role_name} finished before a blocking relationship was observed.",
                )
            self.refresh_activity_snapshot()
            last_evidence = self.coordinator.query_json(blocking_sql(blocked_session.pid))
            blocking_pids = last_evidence.get("blocking_pids") or []
            if blocker_pid in blocking_pids:
                self.log("blocking evidence " + json.dumps(last_evidence))
                return last_evidence
            time.sleep(BLOCK_POLL_INTERVAL_SECONDS)
        raise HarnessError(
            "blocking",
            f"{blocked_session.role_name} was not blocked by pid {blocker_pid}: {last_evidence}",
        )

    def observe_visibility(self, fixtures: FixtureSet) -> dict:
        observed = {}
        for label, actor in (
            ("client_a", fixtures.client_a),
            ("client_b", fixtures.client_b),
            ("client_c", fixtures.client_c),
            ("developer", fixtures.developer_id),
            ("admin", fixtures.admin_id),
        ):
            present = self.coordinator.query_json(
                "SELECT json_build_object('present', exists ("
                f"SELECT 1 FROM public.profiles WHERE id = {sql_uuid(actor)}"
                "))::text"
            )
            if present.get("present") is not True:
                observed[label] = {"can_read": False, "project_rows": 0, "missing": True}
                continue
            observed[label] = self.coordinator.query_json(visibility_sql(actor, fixtures.project_id))
        return observed

    def assert_common(self, fixtures: FixtureSet, state: dict) -> None:
        if state.get("developer_user_id") != fixtures.developer_id:
            raise HarnessError("state", "developer_user_id changed unexpectedly.")
        if state.get("employer_user_id") != fixtures.employer_id:
            raise HarnessError("state", "employer_user_id changed unexpectedly.")
        if state.get("unrelated_client_user_id") != fixtures.client_c:
            raise HarnessError("state", "The unrelated project client changed.")
        if state.get("unrelated_developer_user_id") != fixtures.developer_id:
            raise HarnessError("state", "The unrelated project developer changed.")
        if state.get("unrelated_employer_user_id") != fixtures.employer_id:
            raise HarnessError("state", "The unrelated project employer changed.")
        if state.get("task_assignee") != fixtures.developer_id:
            raise HarnessError("state", "The target task assignee changed unexpectedly.")
        if state.get("unrelated_task_assignee") != fixtures.client_c:
            raise HarnessError("state", "The unrelated task assignee changed.")
        if state.get("orphan_grants") != 0:
            raise HarnessError("state", "An access grant remains without a profile.")

    def run_ordinary_scenario(self, spec: dict) -> dict:
        fixtures = FixtureSet(spec["number"], self.run_id)
        self.open_sessions(spec["number"])
        row = {
            "number": spec["number"],
            "description": spec["description"],
            "blocking": "FAIL",
            "first": "",
            "second": "",
            "assertions": "FAIL",
            "cleanup": "FAIL",
            "status": "FAIL",
            "notes": "",
        }
        cleanup_attempted = False
        marker_a = None
        marker_b = None
        try:
            self.create_fixtures(fixtures, spec)
            first_session = self.session_a
            second_session = self.session_b
            if spec.get("first_auth") == "postgres":
                marker_a = self.start_postgres(first_session, spec["first_sql"](fixtures))
            else:
                marker_a = self.start_authenticated(first_session, fixtures.admin_id, spec["first_sql"](fixtures))
            first = first_session.wait(marker_a, COMMAND_TIMEOUT_SECONDS)
            first_session.raise_for_error(first)
            if spec.get("second_auth") == "postgres":
                marker_b = self.start_postgres(second_session, spec["second_sql"](fixtures))
            else:
                marker_b = self.start_authenticated(second_session, fixtures.admin_id, spec["second_sql"](fixtures))
            evidence = self.wait_until_blocked(first_session.pid, second_session, marker_b)
            row["blocking"] = "YES"
            if spec["first_end"] == "commit":
                commit = first_session.execute("COMMIT;\n" + restore_postgres_sql())
                first_session.raise_for_error(commit)
                row["first"] = "committed"
            else:
                rollback = first_session.execute("ROLLBACK;\n" + restore_postgres_sql())
                first_session.raise_for_error(rollback)
                row["first"] = "rolled-back"
            if spec["second_end"] == "reject":
                second = self.finish_reject(second_session, marker_b)
            elif spec["second_end"] == "commit":
                second = self.finish_commit(second_session, marker_b)
            else:
                raise HarnessError("sql", "Unknown second-transaction ending.")
            row["second"] = second["outcome"]
            self.discover_inserted_project(fixtures)
            state = self.coordinator.query_json(inspect_sql(fixtures))
            visibility = self.observe_visibility(fixtures)
            spec["assert"](self, fixtures, state, visibility, row)
            row["assertions"] = "PASS"
            cleanup_attempted = True
            self.cleanup_fixtures(fixtures)
            row["cleanup"] = "PASS"
            row["status"] = "PASS"
            self.log(json.dumps({"scenario": spec["number"], "state": state, "visibility": visibility, "blocking": evidence}))
        except HarnessError as error:
            row["notes"] = f"{error.kind}: {error.message}"
            row["status"] = "FAIL"
            try:
                self.settle_worker_transactions(marker_a, marker_b)
            except HarnessError as settle_error:
                row["notes"] += f" Settlement: {settle_error.message}"
            try:
                if not cleanup_attempted:
                    cleanup_attempted = True
                    self.cleanup_fixtures(fixtures)
                    row["cleanup"] = "PASS"
            except HarnessError as cleanup_error:
                row["cleanup"] = "FAIL"
                row["notes"] += f" Cleanup: {cleanup_error.message}"
            self.results.append(row)
            raise
        finally:
            self.close_sessions()
        self.results.append(row)
        return row

    def classify_probe_result(self, session: PsqlSession, marker: str) -> dict:
        try:
            result = session.wait(marker, DEADLOCK_WAIT_SECONDS)
        except HarnessError as error:
            if error.kind == "timeout":
                return {"kind": "timeout", "sqlstate": "57014", "error": error.message}
            raise
        combined = f"{result['stderr']}\n{result['stdout']}"
        sqlstate = extract_sqlstate(combined)
        error = session.error_text(result)
        if sqlstate == "40P01" or "deadlock detected" in combined.lower():
            return {"kind": "deadlock", "sqlstate": "40P01", "error": error}
        if sqlstate == "40001" or "could not serialize" in combined.lower():
            return {"kind": "serialization", "sqlstate": "40001", "error": error}
        if sqlstate == "57014" or "statement timeout" in combined.lower():
            return {"kind": "timeout", "sqlstate": "57014", "error": error}
        if sqlstate == "55P03" or "lock timeout" in combined.lower():
            return {"kind": "lock-unavailable", "sqlstate": "55P03", "error": error}
        if ELIGIBILITY_ERROR in error or ROLE_ERROR in error:
            return {"kind": "eligibility", "sqlstate": sqlstate, "error": error}
        if error:
            return {"kind": "unexpected", "sqlstate": sqlstate, "error": error}
        return {"kind": "completed", "sqlstate": sqlstate, "error": ""}

    def diagnostic_expected_identities(self) -> dict:
        return {
            "coordinator_pid": self.coordinator.pid,
            "session_a_pid": self.session_a.pid,
            "session_b_pid": self.session_b.pid,
            "coordinator_app": self.coordinator.application_name,
            "session_a_app": self.session_a.application_name,
            "session_b_app": self.session_b.application_name,
        }

    def collect_diagnostic_blocking_graph(self) -> dict:
        self.refresh_activity_snapshot()
        evidence = self.coordinator.query_json(
            diagnostic_blocking_sql(self.coordinator.pid, self.session_a.pid, self.session_b.pid)
        )
        evidence["snapshot_cleared"] = True
        return evidence

    def wait_until_diagnostic_blocking_chain(self, marker_a: str, marker_b: str) -> dict:
        deadline = time.monotonic() + BLOCK_POLL_SECONDS
        last_evaluation = {}
        last_evidence = {}
        expected = self.diagnostic_expected_identities()
        while time.monotonic() < deadline:
            session_a_finished = self.session_a.command_finished(marker_a)
            session_b_finished = self.session_b.command_finished(marker_b)
            if session_a_finished or session_b_finished:
                raise HarnessError(
                    "synchronization",
                    "A worker command completed before the diagnostic blocking chain was established.",
                )
            last_evidence = self.collect_diagnostic_blocking_graph()
            last_evaluation = evaluate_diagnostic_blocking_graph(
                last_evidence,
                expected,
                session_a_finished,
                session_b_finished,
            )
            self.log(
                "diagnostic blocking graph "
                + json.dumps({"evaluation": last_evaluation, "evidence": last_evidence})
            )
            if last_evaluation.get("ok") is True:
                return last_evaluation
            time.sleep(BLOCK_POLL_INTERVAL_SECONDS)
        summary = concise_diagnostic_summary(
            "pending",
            last_evaluation,
            expected,
            "pending",
            log_dir=str(self.log_dir),
        )
        raise HarnessError(
            "synchronization",
            "Diagnostic blocking chain was not established. " + summary,
        )

    def classify_probe_pair(self, outcome_a: dict, outcome_b: dict) -> tuple[str, str]:
        kinds = {outcome_a["kind"], outcome_b["kind"]}
        if "deadlock" in kinds:
            return "DEADLOCK", "40P01"
        if "timeout" in kinds:
            return "TIMEOUT", "57014"
        if "lock-unavailable" in kinds:
            return "LOCK_UNAVAILABLE", "55P03"
        if "serialization" in kinds:
            return "SERIALIZATION", "40001"
        if "eligibility" in kinds:
            return "ELIGIBILITY", outcome_a.get("sqlstate") or outcome_b.get("sqlstate") or ""
        if "unexpected" in kinds:
            return "UNEXPECTED", outcome_a.get("sqlstate") or outcome_b.get("sqlstate") or ""
        if kinds == {"completed"}:
            return "NO_DEADLOCK", ""
        return "UNEXPECTED", outcome_a.get("sqlstate") or outcome_b.get("sqlstate") or ""

    def run_deadlock_probe(self, spec: dict) -> dict:
        fixtures = FixtureSet(spec["number"], self.run_id)
        self.open_sessions(spec["number"])
        row = {
            "number": spec["number"],
            "description": spec["description"],
            "classification": "FAIL",
            "sqlstate": "",
            "integrity": "FAIL",
            "cleanup": "FAIL",
            "status": "FAIL",
            "notes": (
                "Artificial coordinator project FOR UPDATE lock establishes the conflicting order. "
                "This probe is excluded from the ordinary PASS total."
            ),
            "summary": "",
        }
        cleanup_attempted = False
        marker_a = None
        marker_b = None
        chain = None
        outcome_a = None
        outcome_b = None
        released = False
        try:
            self.create_fixtures(fixtures, spec)
            hold = self.coordinator.execute(
                "BEGIN;\n"
                f"SELECT id FROM public.projects WHERE id = {sql_int(fixtures.project_id)} FOR UPDATE;"
            )
            self.coordinator.raise_for_error(hold)
            marker_a = self.start_authenticated(
                self.session_a,
                fixtures.admin_id,
                spec["relationship_sql"](fixtures),
            )
            self.wait_until_blocked(self.coordinator.pid, self.session_a, marker_a)
            marker_b = self.start_postgres(self.session_b, profile_delete_sql(fixtures.client_a))
            chain = self.wait_until_diagnostic_blocking_chain(marker_a, marker_b)
            row["notes"] += (
                f" Pre-release arrangement {chain.get('arrangement')}; "
                f"chain A={chain.get('chain_a')} B={chain.get('chain_b')}."
            )
            if chain.get("discrepancies"):
                row["notes"] += " " + "; ".join(chain.get("discrepancies") or [])
            row["summary"] = concise_diagnostic_summary(
                spec["number"],
                chain,
                self.diagnostic_expected_identities(),
                row["cleanup"],
                row["sqlstate"],
                str(self.log_dir),
            )
            self.log("releasing coordinator lock after diagnostic graph " + json.dumps(chain))
            release = self.coordinator.execute("COMMIT;")
            self.coordinator.raise_for_error(release)
            released = True
            outcome_a = self.classify_probe_result(self.session_a, marker_a)
            outcome_b = self.classify_probe_result(self.session_b, marker_b)
            classification, sqlstate = self.classify_probe_pair(outcome_a, outcome_b)
            row["classification"] = classification
            row["sqlstate"] = sqlstate
            for session, outcome, marker in (
                (self.session_a, outcome_a, marker_a),
                (self.session_b, outcome_b, marker_b),
            ):
                if session.in_flight_marker is not None:
                    waited = self.wait_for_marker(session, marker, SETTLE_WAIT_SECONDS)
                    if session.in_flight_marker is not None:
                        raise HarnessError(
                            "settlement",
                            f"{session.role_name} command remained unfinished after outcome collection: {waited}",
                        )
                    if waited and not waited.get("timeout"):
                        combined = f"{waited.get('stderr', '')}\n{waited.get('stdout', '')}"
                        late_state = extract_sqlstate(combined)
                        if late_state:
                            outcome["sqlstate"] = late_state
                        if late_state == "40P01" or "deadlock detected" in combined.lower():
                            outcome["kind"] = "deadlock"
                            outcome["sqlstate"] = "40P01"
                if outcome["kind"] == "completed":
                    settled = session.execute("COMMIT;\n" + restore_postgres_sql())
                else:
                    settled = session.execute("ROLLBACK;\n" + restore_postgres_sql())
                session.raise_for_error(settled)
            classification, sqlstate = self.classify_probe_pair(outcome_a, outcome_b)
            row["classification"] = classification
            row["sqlstate"] = sqlstate
            state = self.coordinator.query_json(inspect_sql(fixtures))
            if state.get("orphan_grants") != 0:
                raise HarnessError("state", "A grant remained without a profile after the probe.")
            if state.get("unrelated_client_user_id") != fixtures.client_c:
                raise HarnessError("state", "The unrelated project changed during the probe.")
            if state.get("client_a_present") is False and state.get("client_user_id") == fixtures.client_a:
                raise HarnessError("state", "A deleted profile remained as the project client.")
            row["integrity"] = "PASS"
            self.log(json.dumps({
                "probe": spec["number"],
                "chain": chain,
                "a": outcome_a,
                "b": outcome_b,
                "state": state,
                "released": released,
            }))
            if row["classification"] != "DEADLOCK":
                row["notes"] += (
                    f" Intended pre-release cycle prerequisites were established, "
                    f"but SQLSTATE 40P01 was not observed. A={outcome_a} B={outcome_b}."
                )
                raise HarnessError(
                    "deadlock-probe",
                    f"Expected SQLSTATE 40P01, observed {row['classification']} "
                    f"A={outcome_a} B={outcome_b}",
                )
            cleanup_attempted = True
            self.cleanup_fixtures(fixtures)
            row["cleanup"] = "PASS"
            row["status"] = "PROBE"
            row["summary"] = concise_diagnostic_summary(
                spec["number"],
                chain,
                self.diagnostic_expected_identities(),
                row["cleanup"],
                row["sqlstate"],
                str(self.log_dir),
            )
        except HarnessError as error:
            if row["classification"] == "FAIL" and error.kind == "synchronization":
                row["classification"] = "SYNC_FAILURE"
            elif row["classification"] == "FAIL" and error.kind == "blocking":
                row["classification"] = "SYNC_FAILURE"
            elif row["classification"] == "FAIL" and error.kind == "timeout":
                row["classification"] = "TIMEOUT"
                row["sqlstate"] = "57014"
            row["notes"] += f" {error.kind}: {error.message}"
            row["status"] = "FAIL"
            if not row.get("summary"):
                row["summary"] = (
                    f"probe={spec['number']} | reason={error.kind}: {error.message} | "
                    f"sqlstate={row['sqlstate'] or 'none'} | cleanup={row['cleanup']} | "
                    f"log_dir={self.log_dir}"
                )
            try:
                self.settle_worker_transactions(marker_a, marker_b)
            except HarnessError as settle_error:
                row["notes"] += f" Settlement: {settle_error.message}"
                self.probe_results.append(row)
                raise HarnessError(
                    "settlement",
                    f"{error.message} Settlement: {settle_error.message}",
                ) from settle_error
            try:
                if not cleanup_attempted:
                    cleanup_attempted = True
                    self.cleanup_fixtures(fixtures)
                    row["cleanup"] = "PASS"
            except HarnessError as cleanup_error:
                row["cleanup"] = "FAIL"
                row["notes"] += f" Cleanup: {cleanup_error.message}"
                row["summary"] = (
                    f"probe={spec['number']} | reason={error.kind}: {error.message} | "
                    f"sqlstate={row['sqlstate'] or 'none'} | cleanup=FAIL | "
                    f"log_dir={self.log_dir}"
                )
                self.probe_results.append(row)
                raise
            row["summary"] = (
                f"probe={spec['number']} | reason={error.kind}: {error.message} | "
                f"sqlstate={row['sqlstate'] or 'none'} | cleanup={row['cleanup']} | "
                f"log_dir={self.log_dir}"
            )
            self.probe_results.append(row)
            if error.kind in {"safety", "cleanup", "settlement"}:
                raise
            return row
        finally:
            self.close_sessions()
        self.probe_results.append(row)
        return row


def grants_of(state: dict) -> set:
    return set(state.get("grants") or [])


def assignments_of(state: dict) -> set:
    return set(state.get("assignments") or [])


def assert_original_preserved(harness, fixtures, state, visibility):
    harness.assert_common(fixtures, state)
    if state.get("client_user_id") != fixtures.client_a:
        raise HarnessError("state", "The original client association changed.")
    grants = grants_of(state)
    if fixtures.client_a not in grants or fixtures.client_b in grants:
        raise HarnessError("state", f"Original grants were not preserved: {sorted(grants)}.")
    assignments = assignments_of(state)
    if fixtures.client_a not in assignments or fixtures.developer_id not in assignments:
        raise HarnessError("state", f"Original assignments were not preserved: {sorted(assignments)}.")
    if visibility["client_a"]["can_read"] is not True:
        raise HarnessError("state", "The original active client lost project visibility.")
    if visibility["admin"]["can_read"] is not True:
        raise HarnessError("state", "The admin lost project visibility.")


def assert_reassigned_to_b(harness, fixtures, state, visibility, previous_assignment_kept: bool):
    harness.assert_common(fixtures, state)
    if state.get("client_user_id") != fixtures.client_b:
        raise HarnessError("state", "The project was not reassigned to the target client.")
    grants = grants_of(state)
    if fixtures.client_b not in grants or fixtures.client_a in grants:
        raise HarnessError("state", f"Reassignment grants are {sorted(grants)}.")
    assignments = assignments_of(state)
    if previous_assignment_kept:
        if fixtures.client_a not in assignments:
            raise HarnessError("state", "A legitimate previous developer assignment was removed.")
    elif fixtures.client_a in assignments:
        raise HarnessError("state", "The previous client assignment remained.")
    if fixtures.developer_id not in assignments:
        raise HarnessError("state", "The developer assignment was removed.")


def scenario_reject_original(harness, fixtures, state, visibility, row):
    assert_original_preserved(harness, fixtures, state, visibility)


def scenario_reassign_success(harness, fixtures, state, visibility, row):
    assert_reassigned_to_b(harness, fixtures, state, visibility, previous_assignment_kept=False)
    if visibility["client_b"]["can_read"] is not True:
        raise HarnessError("state", "The new active client cannot read the project.")
    if visibility["client_a"]["can_read"] is True:
        raise HarnessError("state", "The previous client can still read the project.")


def scenario_reassign_then_deactivate(harness, fixtures, state, visibility, row):
    assert_reassigned_to_b(harness, fixtures, state, visibility, previous_assignment_kept=False)
    if state.get("client_b_status") != "inactive":
        raise HarnessError("state", "The target client was not deactivated.")
    if visibility["client_b"]["can_read"] is True:
        raise HarnessError("state", "The inactive target still reads the project.")


def scenario_reassign_then_convert(role):
    def _assert(harness, fixtures, state, visibility, row):
        assert_reassigned_to_b(harness, fixtures, state, visibility, previous_assignment_kept=False)
        if state.get("client_b_role") != role:
            raise HarnessError("state", f"The target role is not {role}.")
    return _assert


def scenario_insert_rejected(harness, fixtures, state, visibility, row):
    assert_original_preserved(harness, fixtures, state, visibility)
    if fixtures.inserted_project_id is not None:
        raise HarnessError("state", "A rejected authenticated insert created a project.")
    if state.get("client_b_status") != "inactive":
        raise HarnessError("state", "The insert target was not left inactive.")


def scenario_insert_then_deactivate(harness, fixtures, state, visibility, row):
    assert_original_preserved(harness, fixtures, state, visibility)
    if fixtures.inserted_project_id is None:
        raise HarnessError("state", "The authenticated insert did not create a project.")
    if state.get("inserted_client_user_id") != fixtures.client_b:
        raise HarnessError("state", "The inserted project is not associated with the target client.")
    if state.get("client_b_status") != "inactive":
        raise HarnessError("state", "The inserted-project client was not deactivated.")


def scenario_previous_conversion_preserved(harness, fixtures, state, visibility, row):
    assert_reassigned_to_b(harness, fixtures, state, visibility, previous_assignment_kept=True)
    if state.get("client_a_role") != "developer":
        raise HarnessError("state", "The previous client was not converted to developer.")
    if visibility["client_a"]["can_read"] is not True:
        raise HarnessError("state", "The converted developer lost project visibility.")


def scenario_reassign_then_previous_convert(harness, fixtures, state, visibility, row):
    assert_reassigned_to_b(harness, fixtures, state, visibility, previous_assignment_kept=False)
    if state.get("client_a_role") != "developer":
        raise HarnessError("state", "The previous client was not converted after reassignment.")
    if visibility["client_a"]["can_read"] is True:
        raise HarnessError("state", "The later developer conversion restored project visibility without membership.")


def scenario_clear_preserves_developer(harness, fixtures, state, visibility, row):
    harness.assert_common(fixtures, state)
    if state.get("client_user_id") is not None:
        raise HarnessError("state", "Clear-client left a project client.")
    grants = grants_of(state)
    if fixtures.client_a in grants:
        raise HarnessError("state", "Clear-client left the previous grant.")
    if fixtures.client_a not in assignments_of(state):
        raise HarnessError("state", "Clear-client removed a legitimate developer assignment.")
    if visibility["client_a"]["can_read"] is not True:
        raise HarnessError("state", "The converted developer lost visibility after clear-client.")


def scenario_clear_then_convert(harness, fixtures, state, visibility, row):
    harness.assert_common(fixtures, state)
    if state.get("client_user_id") is not None:
        raise HarnessError("state", "Clear-client left a project client.")
    if fixtures.client_a in assignments_of(state):
        raise HarnessError("state", "Clear-client left the previous client assignment.")
    if state.get("client_a_role") != "developer":
        raise HarnessError("state", "The previous client was not converted after clear-client.")


def scenario_return_to_client_then_reassign(harness, fixtures, state, visibility, row):
    assert_reassigned_to_b(harness, fixtures, state, visibility, previous_assignment_kept=False)
    if state.get("client_a_role") != "client":
        raise HarnessError("state", "The historical client was not converted back to client.")


def scenario_reassign_while_developer(harness, fixtures, state, visibility, row):
    assert_reassigned_to_b(harness, fixtures, state, visibility, previous_assignment_kept=True)
    if state.get("client_a_role") != "client":
        raise HarnessError("state", "The later conversion back to client did not occur.")
    if visibility["client_a"]["can_read"] is not True:
        raise HarnessError("state", "The preserved membership no longer grants visibility.")


def scenario_return_to_client_then_clear(harness, fixtures, state, visibility, row):
    harness.assert_common(fixtures, state)
    if state.get("client_user_id") is not None:
        raise HarnessError("state", "Clear-client left a project client.")
    if fixtures.client_a in assignments_of(state):
        raise HarnessError("state", "Clear-client left the restored client assignment.")
    if state.get("client_a_role") != "client":
        raise HarnessError("state", "The historical client was not converted back to client.")


def scenario_clear_while_developer(harness, fixtures, state, visibility, row):
    harness.assert_common(fixtures, state)
    if state.get("client_user_id") is not None:
        raise HarnessError("state", "Clear-client left a project client.")
    if fixtures.client_a not in assignments_of(state):
        raise HarnessError("state", "Clear-client removed developer membership.")
    if state.get("client_a_role") != "client":
        raise HarnessError("state", "The later conversion back to client did not occur.")
    if visibility["client_a"]["can_read"] is not True:
        raise HarnessError("state", "The preserved membership no longer grants visibility.")


def setup_previous_developer(fixtures: FixtureSet) -> str:
    return convert_role_sql(fixtures.client_a, "client", "developer", fixtures.marker)


SCENARIOS = (
    {
        "number": 1,
        "description": "Deactivation first, guarded reassignment waits and rejects",
        "first_sql": lambda fixtures: status_sql(fixtures.client_b, "inactive"),
        "second_sql": lambda fixtures: guarded_sql(fixtures.project_id, fixtures.client_a, fixtures.client_b),
        "first_end": "commit",
        "second_end": "reject",
        "assert": scenario_reject_original,
    },
    {
        "number": 2,
        "description": "Guarded reassignment first, deactivation waits and subsequently succeeds",
        "first_sql": lambda fixtures: guarded_sql(fixtures.project_id, fixtures.client_a, fixtures.client_b),
        "second_sql": lambda fixtures: status_sql(fixtures.client_b, "inactive"),
        "first_end": "commit",
        "second_end": "commit",
        "assert": scenario_reassign_then_deactivate,
    },
    {
        "number": 3,
        "description": "Pending-approval target rejection commits before reassignment eligibility evaluation",
        "target_status": "pending_approval",
        "first_sql": lambda fixtures: status_sql(fixtures.client_b, "rejected", "pending_approval"),
        "second_sql": lambda fixtures: guarded_sql(fixtures.project_id, fixtures.client_a, fixtures.client_b),
        "first_end": "commit",
        "second_end": "reject",
        "assert": scenario_reject_original,
    },
    {
        "number": 4,
        "description": "Target client-to-developer conversion first, reassignment rejects",
        "first_auth": "postgres",
        "first_sql": lambda fixtures: convert_role_sql(fixtures.client_b, "client", "developer", fixtures.marker),
        "second_sql": lambda fixtures: guarded_sql(fixtures.project_id, fixtures.client_a, fixtures.client_b),
        "first_end": "commit",
        "second_end": "reject",
        "assert": scenario_reject_original,
    },
    {
        "number": 5,
        "description": "Reassignment first, later target developer conversion proceeds as a separate lifecycle operation",
        "first_sql": lambda fixtures: guarded_sql(fixtures.project_id, fixtures.client_a, fixtures.client_b),
        "second_auth": "postgres",
        "second_sql": lambda fixtures: convert_role_sql(fixtures.client_b, "client", "developer", fixtures.marker),
        "first_end": "commit",
        "second_end": "commit",
        "assert": scenario_reassign_then_convert("developer"),
    },
    {
        "number": 6,
        "description": "Target client-to-employer conversion first, reassignment rejects",
        "first_auth": "postgres",
        "first_sql": lambda fixtures: convert_role_sql(fixtures.client_b, "client", "employer", fixtures.marker),
        "second_sql": lambda fixtures: guarded_sql(fixtures.project_id, fixtures.client_a, fixtures.client_b),
        "first_end": "commit",
        "second_end": "reject",
        "assert": scenario_reject_original,
    },
    {
        "number": 7,
        "description": "Reassignment first, later target employer conversion proceeds as a separate lifecycle operation",
        "first_sql": lambda fixtures: guarded_sql(fixtures.project_id, fixtures.client_a, fixtures.client_b),
        "second_auth": "postgres",
        "second_sql": lambda fixtures: convert_role_sql(fixtures.client_b, "client", "employer", fixtures.marker),
        "first_end": "commit",
        "second_end": "commit",
        "assert": scenario_reassign_then_convert("employer"),
    },
    {
        "number": 8,
        "description": "Activation commits while reassignment waits; reassignment succeeds",
        "target_status": "inactive",
        "first_sql": lambda fixtures: status_sql(fixtures.client_b, "active", "inactive"),
        "second_sql": lambda fixtures: guarded_sql(fixtures.project_id, fixtures.client_a, fixtures.client_b),
        "first_end": "commit",
        "second_end": "commit",
        "assert": scenario_reassign_success,
    },
    {
        "number": 9,
        "description": "Activation rolls back while reassignment waits; reassignment rejects",
        "target_status": "inactive",
        "first_sql": lambda fixtures: status_sql(fixtures.client_b, "active", "inactive"),
        "second_sql": lambda fixtures: guarded_sql(fixtures.project_id, fixtures.client_a, fixtures.client_b),
        "first_end": "rollback",
        "second_end": "reject",
        "assert": scenario_reject_original,
    },
    {
        "number": 10,
        "description": "Deactivation first, authenticated admin create waits and rejects",
        "first_sql": lambda fixtures: status_sql(fixtures.client_b, "inactive"),
        "second_sql": insert_project_sql,
        "first_end": "commit",
        "second_end": "reject",
        "assert": scenario_insert_rejected,
    },
    {
        "number": 11,
        "description": "Authenticated admin create first, deactivation waits and later succeeds",
        "first_sql": insert_project_sql,
        "second_sql": lambda fixtures: status_sql(fixtures.client_b, "inactive"),
        "first_end": "commit",
        "second_end": "commit",
        "assert": scenario_insert_then_deactivate,
    },
    {
        "number": 12,
        "description": "Previous client-to-developer conversion first, reassignment preserves developer membership",
        "first_auth": "postgres",
        "first_sql": lambda fixtures: convert_role_sql(fixtures.client_a, "client", "developer", fixtures.marker),
        "second_sql": lambda fixtures: guarded_sql(fixtures.project_id, fixtures.client_a, fixtures.client_b),
        "first_end": "commit",
        "second_end": "commit",
        "assert": scenario_previous_conversion_preserved,
    },
    {
        "number": 13,
        "description": "Reassignment first, later previous-client conversion occurs after client membership removal",
        "first_sql": lambda fixtures: guarded_sql(fixtures.project_id, fixtures.client_a, fixtures.client_b),
        "second_auth": "postgres",
        "second_sql": lambda fixtures: convert_role_sql(fixtures.client_a, "client", "developer", fixtures.marker),
        "first_end": "commit",
        "second_end": "commit",
        "assert": scenario_reassign_then_previous_convert,
    },
    {
        "number": 14,
        "description": "Previous client-to-developer conversion first, clear-client preserves developer membership",
        "first_auth": "postgres",
        "first_sql": lambda fixtures: convert_role_sql(fixtures.client_a, "client", "developer", fixtures.marker),
        "second_sql": lambda fixtures: clear_sql(fixtures.project_id, fixtures.client_a),
        "first_end": "commit",
        "second_end": "commit",
        "assert": scenario_clear_preserves_developer,
    },
    {
        "number": 15,
        "description": "Clear-client first, later previous-client conversion occurs after client membership removal",
        "first_sql": lambda fixtures: clear_sql(fixtures.project_id, fixtures.client_a),
        "second_auth": "postgres",
        "second_sql": lambda fixtures: convert_role_sql(fixtures.client_a, "client", "developer", fixtures.marker),
        "first_end": "commit",
        "second_end": "commit",
        "assert": scenario_clear_then_convert,
    },
    {
        "number": 16,
        "description": "Historical developer converts back to client before reassignment cleanup; client membership is removed",
        "setup": setup_previous_developer,
        "first_auth": "postgres",
        "first_sql": lambda fixtures: convert_role_sql(fixtures.client_a, "developer", "client", fixtures.marker),
        "second_sql": lambda fixtures: guarded_sql(fixtures.project_id, fixtures.client_a, fixtures.client_b),
        "first_end": "commit",
        "second_end": "commit",
        "assert": scenario_return_to_client_then_reassign,
    },
    {
        "number": 17,
        "description": "Reassignment first while the historical current client remains developer; developer membership is preserved",
        "setup": setup_previous_developer,
        "first_sql": lambda fixtures: guarded_sql(fixtures.project_id, fixtures.client_a, fixtures.client_b),
        "second_auth": "postgres",
        "second_sql": lambda fixtures: convert_role_sql(fixtures.client_a, "developer", "client", fixtures.marker),
        "first_end": "commit",
        "second_end": "commit",
        "assert": scenario_reassign_while_developer,
    },
    {
        "number": 18,
        "description": "Historical developer converts back to client before clear-client; client membership is removed",
        "setup": setup_previous_developer,
        "first_auth": "postgres",
        "first_sql": lambda fixtures: convert_role_sql(fixtures.client_a, "developer", "client", fixtures.marker),
        "second_sql": lambda fixtures: clear_sql(fixtures.project_id, fixtures.client_a),
        "first_end": "commit",
        "second_end": "commit",
        "assert": scenario_return_to_client_then_clear,
    },
    {
        "number": 19,
        "description": "Clear-client first while the historical current client remains developer; developer membership is preserved",
        "setup": setup_previous_developer,
        "first_sql": lambda fixtures: clear_sql(fixtures.project_id, fixtures.client_a),
        "second_auth": "postgres",
        "second_sql": lambda fixtures: convert_role_sql(fixtures.client_a, "developer", "client", fixtures.marker),
        "first_end": "commit",
        "second_end": "commit",
        "assert": scenario_clear_while_developer,
    },
    {
        "number": 20,
        "description": "Deactivation first versus unguarded reassignment",
        "first_sql": lambda fixtures: status_sql(fixtures.client_b, "inactive"),
        "second_sql": lambda fixtures: unguarded_sql(fixtures.project_id, fixtures.client_b),
        "first_end": "commit",
        "second_end": "reject",
        "assert": scenario_reject_original,
    },
    {
        "number": 21,
        "description": "Unguarded reassignment first versus deactivation",
        "first_sql": lambda fixtures: unguarded_sql(fixtures.project_id, fixtures.client_b),
        "second_sql": lambda fixtures: status_sql(fixtures.client_b, "inactive"),
        "first_end": "commit",
        "second_end": "commit",
        "assert": scenario_reassign_then_deactivate,
    },
    {
        "number": 22,
        "description": "Target conversion first versus unguarded reassignment",
        "first_auth": "postgres",
        "first_sql": lambda fixtures: convert_role_sql(fixtures.client_b, "client", "developer", fixtures.marker),
        "second_sql": lambda fixtures: unguarded_sql(fixtures.project_id, fixtures.client_b),
        "first_end": "commit",
        "second_end": "reject",
        "assert": scenario_reject_original,
    },
    {
        "number": 23,
        "description": "Previous-client conversion first versus unguarded reassignment",
        "first_auth": "postgres",
        "first_sql": lambda fixtures: convert_role_sql(fixtures.client_a, "client", "developer", fixtures.marker),
        "second_sql": lambda fixtures: unguarded_sql(fixtures.project_id, fixtures.client_b),
        "first_end": "commit",
        "second_end": "commit",
        "assert": scenario_previous_conversion_preserved,
    },
)

DEADLOCK_PROBES = (
    {
        "number": "D1",
        "description": "Profile deletion overlapping guarded reassignment",
        "relationship_sql": lambda fixtures: guarded_sql(fixtures.project_id, fixtures.client_a, fixtures.client_b),
    },
    {
        "number": "D2",
        "description": "Profile deletion overlapping clear-client",
        "relationship_sql": lambda fixtures: clear_sql(fixtures.project_id, fixtures.client_a),
    },
)


def print_summary(rows: list[dict], probes: list[dict], diagnostics_only: bool = False) -> None:
    if diagnostics_only:
        print("Ordinary scenarios: not run")
    else:
        print(
            f"{'scenario':<10} {'blocking':<10} {'first':<14} {'second':<22} "
            f"{'assertions':<12} {'cleanup':<10} status"
        )
        for row in rows:
            print(
                f"{row['number']:<10} {row['blocking']:<10} {row['first']:<14} {row['second']:<22} "
                f"{row['assertions']:<12} {row['cleanup']:<10} {row['status']}"
            )
            print(f"  {row['description']}")
            if row.get("notes"):
                print(f"  {row['notes']}")
    if probes:
        print("Separate deletion deadlock probes, excluded from the ordinary PASS total:")
        print(
            f"{'probe':<10} {'classification':<16} {'sqlstate':<10} {'integrity':<12} {'cleanup':<10} status"
        )
        for row in probes:
            print(
                f"{row['number']:<10} {row['classification']:<16} {row['sqlstate']:<10} "
                f"{row['integrity']:<12} {row['cleanup']:<10} {row['status']}"
            )
            print(f"  {row['description']}")
            if row.get("summary"):
                print(f"  {row['summary']}")
            elif row.get("notes"):
                print(f"  {row['notes']}")


def main() -> int:
    log_dir = Path(tempfile.mkdtemp(prefix="freelance-crm-eligibility-concurrency-"))
    diagnostics_only = False
    harness = Harness(log_dir)
    print(f"Log directory: {log_dir}")
    try:
        options = parse_harness_args()
        diagnostics_only = options["diagnostics_only"]
        harness.diagnostics_only = diagnostics_only
        refuse_overrides()
        harness.preflight()
        if not diagnostics_only:
            harness.ordinary_ran = True
            for spec in SCENARIOS:
                harness.run_ordinary_scenario(spec)
        for spec in DEADLOCK_PROBES:
            harness.run_deadlock_probe(spec)
            latest = harness.probe_results[-1]
            if latest.get("cleanup") != "PASS":
                raise HarnessError(
                    "cleanup",
                    f"Probe {spec['number']} cleanup did not pass; remaining probes were not started.",
                )
    except HarnessError as error:
        print_summary(harness.results, harness.probe_results, diagnostics_only)
        print(f"HARNESS FAILED: {error.kind}: {error.message}")
        print(f"Log directory: {log_dir}")
        harness.close_sessions()
        return 1
    finally:
        harness.close_sessions()

    print_summary(harness.results, harness.probe_results, diagnostics_only)
    probe_failed = [row for row in harness.probe_results if row["status"] != "PROBE"]
    if diagnostics_only:
        if probe_failed or len(harness.probe_results) != 2:
            print("ELIGIBILITY CONCURRENCY DIAGNOSTICS FAILED")
            print("A deletion deadlock probe did not report SQLSTATE 40P01.")
            return 1
        print("ELIGIBILITY CONCURRENCY DIAGNOSTICS COMPLETED")
        print("Deadlock probes: 2/2 reported SQLSTATE 40P01 separately")
        return 0
    ordinary_failed = [row for row in harness.results if row["status"] != "PASS"]
    if ordinary_failed or len(harness.results) != 23:
        print("ELIGIBILITY CONCURRENCY HARNESS FAILED")
        print(f"Ordinary scenarios: {sum(1 for row in harness.results if row['status'] == 'PASS')}/23 PASS")
        return 1
    if probe_failed or len(harness.probe_results) != 2:
        print("ELIGIBILITY CONCURRENCY HARNESS FAILED")
        print("Ordinary scenarios: 23/23 PASS")
        print("A deletion deadlock probe did not report SQLSTATE 40P01.")
        return 1
    print("ELIGIBILITY CONCURRENCY HARNESS COMPLETED")
    print("Ordinary scenarios: 23/23 PASS")
    print("Deadlock probes: 2/2 reported SQLSTATE 40P01 separately")
    return 0


if __name__ == "__main__":
    sys.exit(main())
