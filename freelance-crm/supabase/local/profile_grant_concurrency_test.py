#!/usr/bin/env python3
"""Deterministic concurrency tests for profile deletion and access-grant integrity.

The target database is hardcoded. This harness never selects a database from
the environment or from command-line arguments, and it never connects to the
working postgres database or to a hosted project.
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
APP_PREFIX = "crm_profile_grant_"
SYNTHETIC_PASSWORD = "synthetic-profile-grant-concurrency-not-a-credential"
RECIPIENT_ERROR = "Access grants are limited to projects for clients and developers."
PROFILE_FK = "access_grants_profile_user_id_fkey"

COMMAND_TIMEOUT_SECONDS = 20
BLOCK_POLL_SECONDS = 8
BLOCK_POLL_INTERVAL_SECONDS = 0.1
PREFLIGHT_TIMEOUT_SECONDS = 30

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


def refuse_overrides() -> None:
    if len(sys.argv) > 1:
        raise HarnessError("safety", "This harness does not accept command-line arguments.")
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


def classify_sqlstate(text: str) -> str | None:
    for line in text.splitlines():
        stripped = line.strip()
        if stripped.upper().startswith("SQLSTATE:"):
            return stripped.split(":", 1)[1].strip()
    lowered = text.lower()
    if "deadlock detected" in lowered:
        return "40P01"
    if "could not serialize" in lowered:
        return "40001"
    return None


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
        self.consumed_markers: set[str] = set()
        self.pending_marker: str | None = None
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
        self.pending_marker = marker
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
        if marker in self.consumed_markers:
            raise HarnessError(
                "marker",
                f"{self.role_name} waited again for already-consumed marker {marker}.",
            )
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
                self.consumed_markers.add(marker)
                if self.pending_marker == marker:
                    self.pending_marker = None
                self._log(
                    f"DONE {marker}\nPSQL_ERROR: {psql_error}\nSTDOUT:\n{result['stdout']}\nSTDERR:\n{result['stderr']}"
                )
                return result
            stdout_lines.append(item)
        raise HarnessError("timeout", f"{self.role_name} timed out waiting for {marker}.")

    def execute(self, sql: str, timeout: float = COMMAND_TIMEOUT_SECONDS) -> dict:
        result = self.wait(self.send(sql), timeout)
        return result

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
        sqlstate = classify_sqlstate(text)
        if sqlstate == "40P01" or "deadlock detected" in text.lower():
            raise HarnessError("deadlock", text.strip())
        if sqlstate == "40001" or "could not serialize" in text.lower():
            raise HarnessError("serialization", text.strip())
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
        self.marker = f"pgconc-{run_id}-s{scenario}"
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
        self.task_id = None
        self.unrelated_task_id = None

    def tracked(self) -> dict:
        return {
            "users": self.user_ids,
            "lead_id": self.lead_id,
            "project_id": self.project_id,
            "unrelated_project_id": self.unrelated_project_id,
            "task_id": self.task_id,
            "unrelated_task_id": self.unrelated_task_id,
        }


def fixture_insert_sql(fixtures: FixtureSet) -> str:
    people = (
        (fixtures.admin_id, "admin", "admin"),
        (fixtures.client_a, "client-a", "client"),
        (fixtures.client_b, "client-b", "client"),
        (fixtures.client_c, "client-c", "client"),
        (fixtures.developer_id, "developer", "developer"),
        (fixtures.employer_id, "employer", "employer"),
    )
    user_values = []
    profile_values = []
    for user_id, label, role in people:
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
            f"({sql_uuid(user_id)}, {sql_literal(email)}, {sql_literal('Profile grant ' + label)}, "
            f"{sql_literal(role)}, 'active')"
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
VALUES ({sql_uuid(fixtures.developer_id)}, {sql_literal("PG-" + fixtures.run_id[:8] + str(fixtures.scenario))});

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


def cleanup_sql(fixtures: FixtureSet, known_pids: tuple[int, ...], worker_pids: tuple[int, ...]) -> str:
    people = (
        (fixtures.admin_id, "admin", "admin"),
        (fixtures.client_a, "client-a", "client"),
        (fixtures.client_b, "client-b", "client"),
        (fixtures.client_c, "client-c", "client"),
        (fixtures.developer_id, "developer", "developer"),
        (fixtures.employer_id, "employer", "employer"),
    )
    user_list = sql_uuid_list(user_id for user_id, _label, _role in people)
    identity_checks = []
    for user_id, label, role in people:
        email = f"{fixtures.marker}-{label}@example.invalid"
        identity_checks.append(
            "EXISTS (SELECT 1 FROM auth.users "
            f"WHERE id = {sql_uuid(user_id)} AND email IS DISTINCT FROM {sql_literal(email)})"
        )
        identity_checks.append(
            "EXISTS (SELECT 1 FROM public.profiles "
            f"WHERE id = {sql_uuid(user_id)} AND ("
            f"email IS DISTINCT FROM {sql_literal(email)} "
            f"OR full_name IS DISTINCT FROM {sql_literal('Profile grant ' + label)} "
            f"OR role IS DISTINCT FROM {sql_literal(role)} "
            "OR status IS DISTINCT FROM 'active'))"
        )
    identity_checks.extend(
        (
            "EXISTS (SELECT 1 FROM public.clients "
            f"WHERE user_id = {sql_uuid(fixtures.client_a)} "
            f"AND company_name IS DISTINCT FROM {sql_literal(fixtures.marker + ' A')})",
            "EXISTS (SELECT 1 FROM public.clients "
            f"WHERE user_id = {sql_uuid(fixtures.client_b)} "
            f"AND company_name IS DISTINCT FROM {sql_literal(fixtures.marker + ' B')})",
            "EXISTS (SELECT 1 FROM public.clients "
            f"WHERE user_id = {sql_uuid(fixtures.client_c)} "
            f"AND company_name IS DISTINCT FROM {sql_literal(fixtures.marker + ' C')})",
            "EXISTS (SELECT 1 FROM public.employees "
            f"WHERE user_id = {sql_uuid(fixtures.developer_id)} "
            f"AND employee_code IS DISTINCT FROM {sql_literal('PG-' + fixtures.run_id[:8] + str(fixtures.scenario))})",
            "EXISTS (SELECT 1 FROM public.employers "
            f"WHERE user_id = {sql_uuid(fixtures.employer_id)} "
            f"AND company_name IS DISTINCT FROM {sql_literal(fixtures.marker + ' employer')})",
        )
    )
    project_ids = []
    project_checks = []
    for project_id, name in (
        (fixtures.project_id, fixtures.marker + " target"),
        (fixtures.unrelated_project_id, fixtures.marker + " unrelated"),
    ):
        if project_id is None:
            continue
        project_ids.append(sql_int(project_id))
        lead_sql = sql_int(fixtures.lead_id) if fixtures.lead_id is not None else "null"
        project_checks.append(
            "EXISTS (SELECT 1 FROM public.projects "
            f"WHERE id = {sql_int(project_id)} AND ("
            f"lead_id IS DISTINCT FROM {lead_sql} "
            f"OR name IS DISTINCT FROM {sql_literal(name)} "
            f"OR (employer_user_id IS NOT NULL AND employer_user_id IS DISTINCT FROM {sql_uuid(fixtures.employer_id)}) "
            f"OR (developer_user_id IS NOT NULL AND developer_user_id IS DISTINCT FROM {sql_uuid(fixtures.developer_id)}) "
            f"OR (client_user_id IS NOT NULL AND client_user_id NOT IN ({user_list}))))"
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
            "EXISTS (SELECT 1 FROM public.tasks "
            f"WHERE id = {sql_uuid(task_id)} AND ("
            f"title IS DISTINCT FROM {sql_literal(title)} "
            f"OR project_id IS DISTINCT FROM {sql_int(project_id)} "
            f"OR (assignee_user_id IS NOT NULL AND assignee_user_id NOT IN ({user_list}))))"
        )
    if fixtures.lead_id is not None:
        lead_sql = sql_int(fixtures.lead_id)
        lead_mismatch = (
            "EXISTS (SELECT 1 FROM public.leads "
            f"WHERE id = {lead_sql} "
            f"AND name IS DISTINCT FROM {sql_literal(fixtures.marker + ' lead')})"
        )
        unrelated_leads = f"EXISTS (SELECT 1 FROM public.leads WHERE id IS DISTINCT FROM {lead_sql})"
        lead_delete = f"DELETE FROM public.leads WHERE id = {lead_sql} AND name = {sql_literal(fixtures.marker + ' lead')};"
    else:
        lead_mismatch = "EXISTS (SELECT 1 FROM public.leads)"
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
        f"(SELECT count(*) FROM {table}) IS DISTINCT FROM 0" for table in DEPENDENT_TABLES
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
        f"WHERE user_id IN ({user_list}) OR btrim(record_id) IN ({project_text_list});\n"
        "DELETE FROM public.project_assignments "
        f"WHERE project_id IN ({project_list}) OR user_id IN ({user_list});\n"
        f"DELETE FROM public.projects WHERE id IN ({project_list});\n"
        if project_ids
        else ""
    )
    identity_sql = " OR ".join(identity_checks) if identity_checks else "false"
    project_sql = " OR ".join(project_checks) if project_checks else "false"
    task_sql = " OR ".join(task_checks) if task_checks else "false"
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
BEGIN
  IF auth.uid() IS NOT NULL THEN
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
    RAISE EXCEPTION 'Cleanup refused: an unexpected profile-grant harness session is active.';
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
  IF EXISTS (SELECT 1 FROM auth.users WHERE id NOT IN ({user_list}))
    OR EXISTS (SELECT 1 FROM public.profiles WHERE id NOT IN ({user_list}))
    OR EXISTS (SELECT 1 FROM public.clients WHERE user_id NOT IN ({user_list}))
    OR EXISTS (SELECT 1 FROM public.employees WHERE user_id NOT IN ({user_list}))
    OR EXISTS (SELECT 1 FROM public.employers WHERE user_id NOT IN ({user_list}))
    OR {identity_sql}
    OR {lead_mismatch}
    OR {unrelated_leads}
    OR {project_sql}
    OR {unrelated_projects}
    OR {task_sql}
    OR {unrelated_tasks}
    OR {unrelated_grants}
    OR {unrelated_assignments}
  THEN
    RAISE EXCEPTION 'Cleanup refused: remaining records are not the tracked synthetic fixtures.';
  END IF;
END
$cleanup_guard$;
{project_delete}{lead_delete}
DELETE FROM public.clients WHERE user_id IN ({user_list});
DELETE FROM public.employees WHERE user_id IN ({user_list});
DELETE FROM public.employers WHERE user_id IN ({user_list});
DELETE FROM public.account_lifecycle_audit WHERE target_user_id IN ({user_list}) OR actor_user_id IN ({user_list});
DELETE FROM public.profiles WHERE id IN ({user_list});
DELETE FROM auth.users
WHERE id IN ({user_list});
SET CONSTRAINTS ALL IMMEDIATE;
DO $cleanup_verify$
BEGIN
  IF {empty_checks} THEN
    RAISE EXCEPTION 'Cleanup refused: one or more of the inspected tables is not empty.';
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
    user_list = ", ".join(sql_uuid(user_id) for user_id in fixtures.user_ids)
    return f"""
SELECT json_build_object(
  'client_user_id', projects.client_user_id,
  'developer_user_id', projects.developer_user_id,
  'employer_user_id', projects.employer_user_id,
  'unrelated_client_user_id', unrelated.client_user_id,
  'unrelated_developer_user_id', unrelated.developer_user_id,
  'unrelated_employer_user_id', unrelated.employer_user_id,
  'grants', (
    SELECT coalesce(json_agg(access_grants.user_id ORDER BY access_grants.user_id), '[]'::json)
    FROM public.access_grants
    WHERE access_grants.resource = 'projects'
      AND btrim(access_grants.record_id) = {sql_literal(sql_int(fixtures.project_id))}
  ),
  'unrelated_grants', (
    SELECT coalesce(json_agg(access_grants.user_id ORDER BY access_grants.user_id), '[]'::json)
    FROM public.access_grants
    WHERE access_grants.resource = 'projects'
      AND btrim(access_grants.record_id) = {sql_literal(sql_int(fixtures.unrelated_project_id))}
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
  'client_b_profile', exists (SELECT 1 FROM public.profiles WHERE id = {sql_uuid(fixtures.client_b)}),
  'client_a_profile', exists (SELECT 1 FROM public.profiles WHERE id = {sql_uuid(fixtures.client_a)}),
  'developer_profile', exists (SELECT 1 FROM public.profiles WHERE id = {sql_uuid(fixtures.developer_id)}),
  'client_b_auth', exists (SELECT 1 FROM auth.users WHERE id = {sql_uuid(fixtures.client_b)}),
  'client_a_auth', exists (SELECT 1 FROM auth.users WHERE id = {sql_uuid(fixtures.client_a)}),
  'developer_auth', exists (SELECT 1 FROM auth.users WHERE id = {sql_uuid(fixtures.developer_id)}),
  'client_b_grants', (
    SELECT count(*) FROM public.access_grants WHERE user_id = {sql_uuid(fixtures.client_b)}
  ),
  'client_a_grants', (
    SELECT count(*) FROM public.access_grants WHERE user_id = {sql_uuid(fixtures.client_a)}
  ),
  'developer_grants', (
    SELECT count(*) FROM public.access_grants WHERE user_id = {sql_uuid(fixtures.developer_id)}
  ),
  'orphan_profile_grants', (
    SELECT count(*)
    FROM public.access_grants
    LEFT JOIN public.profiles ON profiles.id = access_grants.user_id
    WHERE profiles.id IS NULL
  ),
  'orphan_auth_grants', (
    SELECT count(*)
    FROM public.access_grants
    LEFT JOIN auth.users ON users.id = access_grants.user_id
    WHERE users.id IS NULL
  ),
  'profiles', (
    SELECT count(*) FROM public.profiles WHERE id IN ({user_list})
  ),
  'accounts', (
    SELECT count(*) FROM auth.users WHERE id IN ({user_list})
  )
)::text
FROM public.projects
JOIN public.projects AS unrelated ON unrelated.id = {sql_int(fixtures.unrelated_project_id)}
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


def worker_state_sql(worker_pids: tuple[int, ...]) -> str:
    pid_sql = (
        "ARRAY[" + ", ".join(str(int(pid)) for pid in worker_pids) + "]::integer[]"
        if worker_pids
        else "ARRAY[]::integer[]"
    )
    return f"""
SELECT json_build_object(
  'open_workers', (
    SELECT count(*) FROM pg_stat_activity
    WHERE pid = ANY ({pid_sql})
      AND xact_start IS NOT NULL
  )
)::text;
"""


def grant_insert_sql(user_id: str, project_id: int) -> str:
    return (
        "INSERT INTO public.access_grants (user_id, resource, record_id) "
        f"VALUES ({sql_uuid(user_id)}, 'projects', {sql_literal(sql_int(project_id))});"
    )


def profile_delete_sql(user_id: str) -> str:
    return (
        "DELETE FROM public.account_lifecycle_audit "
        f"WHERE target_user_id = {sql_uuid(user_id)} OR actor_user_id = {sql_uuid(user_id)}; "
        f"DELETE FROM public.profiles WHERE id = {sql_uuid(user_id)};"
    )


def auth_delete_sql(user_id: str) -> str:
    return (
        "DELETE FROM public.account_lifecycle_audit "
        f"WHERE target_user_id = {sql_uuid(user_id)} OR actor_user_id = {sql_uuid(user_id)}; "
        f"DELETE FROM auth.users WHERE id = {sql_uuid(user_id)};"
    )


def guarded_sql(project_id: int, expected_client: str | None, target_client: str) -> str:
    return (
        "SELECT public.reassign_project_client_expected("
        f"{sql_literal(sql_int(project_id))}, {sql_uuid(expected_client)}, {sql_uuid(target_client)}"
        ");"
    )


def clear_sql(project_id: int, expected_client: str | None) -> str:
    return (
        "SELECT public.clear_project_client("
        f"{sql_literal(sql_int(project_id))}, {sql_uuid(expected_client)}"
        ");"
    )


def revoke_sql(project_id: int, target_user: str) -> str:
    return (
        "SELECT public.revoke_project_access("
        f"{sql_literal(sql_int(project_id))}, {sql_uuid(target_user)}, true"
        ");"
    )


class Harness:
    def __init__(self, log_dir: Path):
        self.log_dir = log_dir
        self.run_id = uuid.uuid4().hex[:12]
        self.coordinator = None
        self.session_a = None
        self.session_b = None
        self.results = []

    def log(self, message: str) -> None:
        path = self.log_dir / "coordinator.log"
        with path.open("a", encoding="utf-8") as handle:
            handle.write(message + "\n")

    def open_sessions(self, scenario: int) -> None:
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
            if session is not None:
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
            "    AND contype = 'f'"
            "    AND confrelid = 'public.profiles'::regclass"
            "    AND convalidated"
            "    AND confdeltype = 'c'"
            "),"
            "'policies', json_build_object("
            + ", ".join(
                f"{sql_literal(schema + '.' + table + '.' + name)}, exists ("
                f"SELECT 1 FROM pg_policies WHERE schemaname = {sql_literal(schema)} "
                f"AND tablename = {sql_literal(table)} AND policyname = {sql_literal(name)})"
                for schema, table, name in REQUIRED_POLICIES
            )
            + "),"
            "'execute', json_build_object("
            "'reassign', has_function_privilege('authenticated', 'public.reassign_project_client(text,uuid)', 'EXECUTE'),"
            "'revoke', has_function_privilege('authenticated', 'public.revoke_project_access(text,uuid,boolean)', 'EXECUTE'),"
            "'clear', has_function_privilege('authenticated', 'public.clear_project_client(text,uuid)', 'EXECUTE'),"
            "'expected', has_function_privilege('authenticated', 'public.reassign_project_client_expected(text,uuid,uuid)', 'EXECUTE')"
            "),"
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
            "'authenticated_name_update', has_column_privilege('authenticated', 'public.projects', 'name', 'UPDATE'),"
            "'authenticated_insert', has_table_privilege('authenticated', 'public.projects', 'INSERT'),"
            "'authenticated_name_insert', has_column_privilege('authenticated', 'public.projects', 'name', 'INSERT'),"
            "'authenticated_client_insert', has_column_privilege('authenticated', 'public.projects', 'client_user_id', 'INSERT'),"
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
        if catalog.get("trigger") is not True:
            raise HarnessError("safety", "projects_guard_client_eligibility is not installed.")
        if catalog.get("profile_fk") is not True:
            raise HarnessError("safety", "access_grants_profile_user_id_fkey is not installed.")
        missing_policies = [
            name for name, present in (catalog.get("policies") or {}).items() if present is not True
        ]
        if missing_policies:
            raise HarnessError("safety", "Missing policies: " + ", ".join(missing_policies))
        missing_execute = [
            name for name, present in (catalog.get("execute") or {}).items() if present is not True
        ]
        if missing_execute:
            raise HarnessError("safety", "Missing authenticated EXECUTE privileges: " + ", ".join(missing_execute))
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
        if privileges.get("authenticated_name_update") is not True or privileges.get("authenticated_name_insert") is not True:
            raise HarnessError("safety", "authenticated lost ordinary project UPDATE or INSERT.")
        if privileges.get("authenticated_insert") is not False or privileges.get("authenticated_client_insert") is not False:
            raise HarnessError("safety", "authenticated can still INSERT public.projects.client_user_id.")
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
            raise HarnessError("safety", "Another profile-grant harness session is already active.")
        remaining = [
            f"{table}={count}"
            for table, count in (catalog.get("counts") or {}).items()
            if count != 0
        ]
        if remaining:
            raise HarnessError("safety", "Application records already exist: " + ", ".join(remaining))
        self.coordinator.close()
        self.coordinator = None

    def create_fixtures(self, fixtures: FixtureSet) -> None:
        created = self.coordinator.query_json(fixture_insert_sql(fixtures))
        fixtures.lead_id = created["lead_id"]
        fixtures.project_id = created["project_id"]
        fixtures.unrelated_project_id = created["unrelated_project_id"]
        fixtures.task_id = created["task_id"]
        fixtures.unrelated_task_id = created["unrelated_task_id"]
        result = self.coordinator.execute(complete_fixture_sql(fixtures))
        self.coordinator.raise_for_error(result)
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

    def settle_worker_transactions(self) -> None:
        for session in (self.session_a, self.session_b):
            if session is None:
                continue
            try:
                session.execute("ROLLBACK;\n" + restore_postgres_sql())
            except Exception:
                pass
        if self.coordinator is not None:
            try:
                self.coordinator.execute("ROLLBACK;")
            except Exception:
                pass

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

    def start_postgres(self, session: PsqlSession, operation_sql: str) -> str:
        result = session.execute(restore_postgres_sql() + "\nBEGIN;")
        session.raise_for_error(result)
        return session.send(operation_sql)

    def start_admin(self, session: PsqlSession, actor_id: str, operation_sql: str) -> str:
        result = session.execute(restore_postgres_sql() + "\n" + authenticate_sql(actor_id) + "\nBEGIN;")
        session.raise_for_error(result)
        return session.send(operation_sql)

    def finish_commit(self, session: PsqlSession, marker: str) -> dict:
        result = session.wait(marker, COMMAND_TIMEOUT_SECONDS)
        error = session.error_text(result)
        combined = f"{error}\n{result.get('stderr') or ''}\n{result.get('stdout') or ''}"
        sqlstate = classify_sqlstate(combined)
        if sqlstate == "40P01" or "deadlock detected" in combined.lower():
            try:
                session.execute("ROLLBACK;\n" + restore_postgres_sql())
            except Exception:
                pass
            raise HarnessError("deadlock", error or combined.strip())
        if sqlstate == "40001" or "could not serialize" in combined.lower():
            try:
                session.execute("ROLLBACK;\n" + restore_postgres_sql())
            except Exception:
                pass
            raise HarnessError("serialization", error or combined.strip())
        if error:
            raise HarnessError("sql", f"{session.role_name} unexpected error: {error}")
        commit = session.execute("COMMIT;\n" + restore_postgres_sql())
        session.raise_for_error(commit)
        return {"outcome": "committed", "error": "", "sqlstate": None}

    def finish_rollback(self, session: PsqlSession, marker: str) -> dict:
        result = session.wait(marker, COMMAND_TIMEOUT_SECONDS)
        session.raise_for_error(result)
        rollback = session.execute("ROLLBACK;\n" + restore_postgres_sql())
        session.raise_for_error(rollback)
        return {"outcome": "rolled-back", "error": "", "sqlstate": None}

    def finish_rejected(self, session: PsqlSession, marker: str) -> dict:
        result = session.wait(marker, COMMAND_TIMEOUT_SECONDS)
        error = session.error_text(result)
        combined = f"{error}\n{result.get('stderr') or ''}\n{result.get('stdout') or ''}"
        sqlstate = classify_sqlstate(combined)
        if sqlstate == "40P01" or "deadlock detected" in combined.lower():
            try:
                session.execute("ROLLBACK;\n" + restore_postgres_sql())
            except Exception:
                pass
            raise HarnessError("deadlock", error or combined.strip())
        if sqlstate == "40001" or "could not serialize" in combined.lower():
            try:
                session.execute("ROLLBACK;\n" + restore_postgres_sql())
            except Exception:
                pass
            raise HarnessError("serialization", error or combined.strip())
        rejected = (
            sqlstate == "23503"
            or PROFILE_FK in combined
            or RECIPIENT_ERROR in combined
            or "violates foreign key constraint" in combined.lower()
        )
        if not rejected:
            raise HarnessError(
                "sql",
                f"{session.role_name} did not raise an expected foreign-key or eligibility rejection: "
                f"{error or result['stdout'] or 'no error'}",
            )
        rollback = session.execute("ROLLBACK;\n" + restore_postgres_sql())
        session.raise_for_error(rollback)
        kind = "fk-rejected" if sqlstate == "23503" or PROFILE_FK in combined else "trigger-rejected"
        return {"outcome": kind, "error": error, "sqlstate": sqlstate}

    def release_commit(self, session: PsqlSession) -> dict:
        commit = session.execute("COMMIT;\n" + restore_postgres_sql())
        session.raise_for_error(commit)
        return {"outcome": "committed", "error": "", "sqlstate": None}

    def release_rollback(self, session: PsqlSession) -> dict:
        rollback = session.execute("ROLLBACK;\n" + restore_postgres_sql())
        session.raise_for_error(rollback)
        return {"outcome": "rolled-back", "error": "", "sqlstate": None}

    def wait_until_blocked(self, blocker_pid: int, blocked_session: PsqlSession, blocked_marker: str) -> dict:
        deadline = time.monotonic() + BLOCK_POLL_SECONDS
        last_evidence = {}
        while time.monotonic() < deadline:
            if blocked_session.command_finished(blocked_marker):
                raise HarnessError("blocking", "The blocked session finished before a blocking relationship was observed.")
            last_evidence = self.coordinator.query_json(blocking_sql(blocked_session.pid))
            blocking_pids = last_evidence.get("blocking_pids") or []
            if blocker_pid in blocking_pids:
                self.log("blocking evidence " + json.dumps(last_evidence))
                return last_evidence
            time.sleep(BLOCK_POLL_INTERVAL_SECONDS)
        raise HarnessError("blocking", f"The second session was not blocked by the first: {last_evidence}")

    def observe_visibility(self, fixtures: FixtureSet) -> dict:
        observed = {}
        for label, actor in (
            ("client_a", fixtures.client_a),
            ("client_b", fixtures.client_b),
            ("client_c", fixtures.client_c),
            ("developer", fixtures.developer_id),
        ):
            observed[label] = self.coordinator.query_json(visibility_sql(actor, fixtures.project_id))
        return observed

    def assert_integrity(self, fixtures: FixtureSet, state: dict) -> None:
        if state.get("orphan_profile_grants") != 0:
            raise HarnessError("integrity", "A committed grant has no profile.")
        if state.get("orphan_auth_grants") != 0:
            raise HarnessError("integrity", "A committed grant has no Auth user.")
        if state.get("unrelated_client_user_id") != fixtures.client_c:
            raise HarnessError("integrity", "The unrelated project client changed.")
        if state.get("developer_profile") is True:
            if state.get("unrelated_developer_user_id") != fixtures.developer_id:
                raise HarnessError("integrity", "The unrelated project developer changed.")
        elif state.get("unrelated_developer_user_id") is not None:
            raise HarnessError("integrity", "The unrelated project kept a deleted developer.")
        if state.get("unrelated_employer_user_id") != fixtures.employer_id:
            raise HarnessError("integrity", "The unrelated project employer changed.")
        if state.get("unrelated_task_assignee") != fixtures.client_c:
            raise HarnessError("integrity", "The unrelated task assignee changed.")
        unrelated_grants = state.get("unrelated_grants") or []
        if fixtures.client_c not in unrelated_grants:
            raise HarnessError("integrity", "An unrelated project grant changed.")
        if state.get("developer_profile") is True and fixtures.developer_id not in unrelated_grants:
            raise HarnessError("integrity", "The unrelated developer grant changed.")
        if state.get("developer_profile") is False and fixtures.developer_id in unrelated_grants:
            raise HarnessError("integrity", "A grant remained for the deleted developer.")
        _, worker_pids = self.session_pids()
        worker_state = self.coordinator.query_json(worker_state_sql(worker_pids))
        if worker_state.get("open_workers") != 0:
            raise HarnessError("integrity", "A worker transaction is still open.")

    def run_scenario(self, spec: dict) -> dict:
        fixtures = FixtureSet(spec["number"], self.run_id)
        self.open_sessions(spec["number"])
        row = {
            "number": spec["number"],
            "description": spec["description"],
            "blocking": "FAIL",
            "first": "",
            "second": "",
            "integrity": "FAIL",
            "rollback_integrity": "N/A",
            "assertions": "FAIL",
            "cleanup": "FAIL",
            "status": "FAIL",
            "notes": "",
        }
        cleanup_attempted = False
        deadlock_seen = False
        try:
            self.create_fixtures(fixtures)
            if spec["first_role"] == "admin":
                marker_a = self.start_admin(self.session_a, fixtures.admin_id, spec["first_sql"](fixtures))
            else:
                marker_a = self.start_postgres(self.session_a, spec["first_sql"](fixtures))
            if spec.get("overlap", True):
                first = self.session_a.wait(marker_a, COMMAND_TIMEOUT_SECONDS)
                self.session_a.raise_for_error(first)
                if spec["second_role"] == "admin":
                    marker_b = self.start_admin(self.session_b, fixtures.admin_id, spec["second_sql"](fixtures))
                else:
                    marker_b = self.start_postgres(self.session_b, spec["second_sql"](fixtures))
                if spec.get("expect_blocking", True):
                    self.wait_until_blocked(self.session_a.pid, self.session_b, marker_b)
                    row["blocking"] = "YES"
                else:
                    row["blocking"] = "N/A"
            else:
                first_result = spec["first_end"]
                if first_result == "commit":
                    first = self.finish_commit(self.session_a, marker_a)
                else:
                    first = self.finish_rollback(self.session_a, marker_a)
                row["first"] = first["outcome"]
                row["blocking"] = "SEQUENTIAL"
                if spec["second_role"] == "admin":
                    marker_b = self.start_admin(self.session_b, fixtures.admin_id, spec["second_sql"](fixtures))
                else:
                    marker_b = self.start_postgres(self.session_b, spec["second_sql"](fixtures))
            if spec.get("overlap", True):
                if spec["first_end"] == "commit":
                    first = self.release_commit(self.session_a)
                else:
                    first = self.release_rollback(self.session_a)
                row["first"] = first["outcome"]
            if spec["second_end"] == "commit":
                second = self.finish_commit(self.session_b, marker_b)
            elif spec["second_end"] == "reject":
                second = self.finish_rejected(self.session_b, marker_b)
            elif spec["second_end"] == "rollback":
                second = self.finish_rollback(self.session_b, marker_b)
            else:
                raise HarnessError("sql", "Unknown second-transaction ending.")
            row["second"] = second["outcome"]
            state = self.coordinator.query_json(inspect_sql(fixtures))
            visibility = self.observe_visibility(fixtures)
            self.assert_integrity(fixtures, state)
            row["integrity"] = "PASS"
            spec["assert"](self, fixtures, state, visibility, row)
            row["assertions"] = "PASS"
            cleanup_attempted = True
            self.cleanup_fixtures(fixtures)
            row["cleanup"] = "PASS"
            row["status"] = "PASS"
            self.log(json.dumps({"scenario": spec["number"], "state": state, "visibility": visibility}))
        except HarnessError as error:
            deadlock_seen = error.kind == "deadlock"
            serialization_seen = error.kind == "serialization"
            timeout_seen = error.kind == "timeout"
            row["notes"] = f"{error.kind}: {error.message}"
            try:
                if self.session_a is not None:
                    self.session_a.execute("ROLLBACK")
                if self.session_b is not None:
                    self.session_b.execute("ROLLBACK")
            except Exception:
                pass
            row["integrity"] = "FAIL"
            try:
                if self.coordinator is not None and fixtures.project_id is not None:
                    state = self.coordinator.query_json(inspect_sql(fixtures))
                    self.assert_integrity(fixtures, state)
                    row["rollback_integrity"] = "PASS"
                    if deadlock_seen:
                        row["notes"] = (
                            "Intended scenario did not complete. "
                            "Emergency rollback integrity preserved. "
                            "Concurrency availability issue detected. "
                            f"SQLSTATE 40P01. {error.message}"
                        )
                    elif serialization_seen:
                        row["notes"] = (
                            "Intended scenario did not complete. "
                            "Emergency rollback integrity preserved. "
                            "Serialization failure detected. "
                            f"SQLSTATE 40001. {error.message}"
                        )
                    elif timeout_seen:
                        row["notes"] = (
                            "Unexpected timeout. Intended scenario did not complete. "
                            f"Emergency rollback integrity preserved. {error.message}"
                        )
                    else:
                        row["notes"] = (
                            f"{error.kind}: {error.message} "
                            "Intended scenario did not complete. "
                            "Emergency rollback integrity preserved."
                        )
                elif error.kind == "integrity":
                    row["rollback_integrity"] = "N/A"
            except HarnessError as integrity_error:
                row["rollback_integrity"] = "FAIL"
                row["notes"] += (
                    " Emergency rollback integrity assertion failure: "
                    f"{integrity_error.message}"
                )
            row["status"] = "FAIL"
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


def grants_include(state: dict, user_id: str) -> bool:
    return user_id in (state.get("grants") or [])


def scenario_1_assert(harness, fixtures, state, visibility, row):
    if state.get("client_b_profile") is not False or state.get("client_b_auth") is not True:
        raise HarnessError("state", "Scenario 1 did not delete only the target profile.")
    if state.get("client_b_grants") != 0:
        raise HarnessError("state", "Scenario 1 left a grant for the deleted profile.")
    if visibility["client_b"].get("can_read") is not False:
        raise HarnessError("state", "Scenario 1 restored access for the deleted profile.")


def scenario_2_assert(harness, fixtures, state, visibility, row):
    if state.get("client_b_profile") is not False:
        raise HarnessError("state", "Scenario 2 did not keep the profile deleted.")
    if state.get("client_b_grants") != 0:
        raise HarnessError("state", "Scenario 2 committed a grant without a profile.")
    if row.get("second") not in ("fk-rejected", "trigger-rejected"):
        raise HarnessError("state", "Scenario 2 did not reject the grant insertion.")


def scenario_3_assert(harness, fixtures, state, visibility, row):
    if state.get("client_b_profile") is not False or state.get("client_b_grants") != 0:
        raise HarnessError("state", "Scenario 3 did not cascade the committed grant.")
    if visibility["client_b"].get("can_read") is not False:
        raise HarnessError("state", "Scenario 3 restored access after profile deletion.")


def scenario_4_assert(harness, fixtures, state, visibility, row):
    if state.get("client_b_profile") is not False or state.get("client_b_grants") != 0:
        raise HarnessError("state", "Scenario 4 left a grant after the insert rolled back.")
    if grants_include(state, fixtures.client_a) is not True:
        raise HarnessError("state", "Scenario 4 changed the original client grant.")


def scenario_5_assert(harness, fixtures, state, visibility, row):
    if state.get("client_b_profile") is not True or state.get("client_b_grants") != 1:
        raise HarnessError("state", "Scenario 5 did not keep the committed grant after deletion rolled back.")
    if visibility["client_b"].get("can_read") is not True:
        raise HarnessError("state", "Scenario 5 did not restore legitimate access from the committed grant.")


def scenario_6_assert(harness, fixtures, state, visibility, row):
    if state.get("client_b_profile") is not False:
        raise HarnessError("state", "Scenario 6 did not delete the target profile.")
    if state.get("client_user_id") is not None:
        raise HarnessError("state", "Scenario 6 left a deleted profile as project client.")
    if state.get("client_b_grants") != 0:
        raise HarnessError("state", "Scenario 6 left a grant for the deleted target profile.")
    if visibility["client_b"].get("can_read") is not False:
        raise HarnessError("state", "Scenario 6 restored access for the deleted target profile.")


def scenario_7_assert(harness, fixtures, state, visibility, row):
    if state.get("client_a_profile") is not False:
        raise HarnessError("state", "Scenario 7 did not delete the previous client profile.")
    if state.get("client_user_id") != fixtures.client_b:
        raise HarnessError("state", "Scenario 7 did not keep the reassigned client.")
    if state.get("client_a_grants") != 0:
        raise HarnessError("state", "Scenario 7 left a grant for the deleted previous client.")
    if not grants_include(state, fixtures.client_b):
        raise HarnessError("state", "Scenario 7 lost the new client grant.")


def scenario_8_assert(harness, fixtures, state, visibility, row):
    if state.get("client_a_profile") is not False:
        raise HarnessError("state", "Scenario 8 did not delete the cleared client profile.")
    if state.get("client_user_id") is not None:
        raise HarnessError("state", "Scenario 8 restored a client association.")
    if state.get("client_a_grants") != 0:
        raise HarnessError("state", "Scenario 8 left a grant for the deleted client.")


def scenario_9_assert(harness, fixtures, state, visibility, row):
    if state.get("developer_profile") is not False:
        raise HarnessError("state", "Scenario 9 did not delete the developer profile.")
    if state.get("developer_user_id") is not None:
        raise HarnessError("state", "Scenario 9 left a deleted developer association.")
    if state.get("developer_grants") != 0:
        raise HarnessError("state", "Scenario 9 left a grant for the deleted developer.")
    if state.get("task_assignee") is not None:
        raise HarnessError("state", "Scenario 9 left a deleted developer as task assignee.")


def scenario_10_assert(harness, fixtures, state, visibility, row):
    if state.get("client_b_auth") is not False or state.get("client_b_profile") is not False:
        raise HarnessError("state", "Scenario 10 did not delete the Auth user and profile.")
    if state.get("client_b_grants") != 0:
        raise HarnessError("state", "Scenario 10 left a grant after Auth-user deletion.")
    if visibility["client_b"].get("can_read") is not False:
        raise HarnessError("state", "Scenario 10 restored access after Auth-user deletion.")


def scenario_11_assert(harness, fixtures, state, visibility, row):
    if state.get("client_b_auth") is not False or state.get("client_b_profile") is not False:
        raise HarnessError("state", "Scenario 11 did not delete the reassigned Auth user.")
    if state.get("client_user_id") is not None:
        raise HarnessError("state", "Scenario 11 left a deleted Auth user as project client.")
    if state.get("client_b_grants") != 0:
        raise HarnessError("state", "Scenario 11 left a grant after Auth-user deletion.")


SCENARIOS = (
    {
        "number": 1,
        "description": "Grant insertion begins first, then profile deletion.",
        "first_role": "postgres",
        "second_role": "postgres",
        "first_sql": lambda fixtures: grant_insert_sql(fixtures.client_b, fixtures.project_id),
        "second_sql": lambda fixtures: profile_delete_sql(fixtures.client_b),
        "first_end": "commit",
        "second_end": "commit",
        "overlap": True,
        "expect_blocking": True,
        "assert": scenario_1_assert,
    },
    {
        "number": 2,
        "description": "Profile deletion begins first, then grant insertion.",
        "first_role": "postgres",
        "second_role": "postgres",
        "first_sql": lambda fixtures: profile_delete_sql(fixtures.client_b),
        "second_sql": lambda fixtures: grant_insert_sql(fixtures.client_b, fixtures.project_id),
        "first_end": "commit",
        "second_end": "reject",
        "overlap": True,
        "expect_blocking": True,
        "assert": scenario_2_assert,
    },
    {
        "number": 3,
        "description": "Grant insertion commits before profile deletion completes.",
        "first_role": "postgres",
        "second_role": "postgres",
        "first_sql": lambda fixtures: grant_insert_sql(fixtures.client_b, fixtures.project_id),
        "second_sql": lambda fixtures: profile_delete_sql(fixtures.client_b),
        "first_end": "commit",
        "second_end": "commit",
        "overlap": False,
        "expect_blocking": False,
        "assert": scenario_3_assert,
    },
    {
        "number": 4,
        "description": "Grant insertion rolls back while profile deletion waits.",
        "first_role": "postgres",
        "second_role": "postgres",
        "first_sql": lambda fixtures: grant_insert_sql(fixtures.client_b, fixtures.project_id),
        "second_sql": lambda fixtures: profile_delete_sql(fixtures.client_b),
        "first_end": "rollback",
        "second_end": "commit",
        "overlap": True,
        "expect_blocking": True,
        "assert": scenario_4_assert,
    },
    {
        "number": 5,
        "description": "Profile deletion rolls back while grant insertion waits.",
        "first_role": "postgres",
        "second_role": "postgres",
        "first_sql": lambda fixtures: profile_delete_sql(fixtures.client_b),
        "second_sql": lambda fixtures: grant_insert_sql(fixtures.client_b, fixtures.project_id),
        "first_end": "rollback",
        "second_end": "commit",
        "overlap": True,
        "expect_blocking": True,
        "assert": scenario_5_assert,
    },
    {
        "number": 6,
        "description": "Guarded client reassignment overlaps target-profile deletion.",
        "first_role": "admin",
        "second_role": "postgres",
        "first_sql": lambda fixtures: guarded_sql(fixtures.project_id, fixtures.client_a, fixtures.client_b),
        "second_sql": lambda fixtures: profile_delete_sql(fixtures.client_b),
        "first_end": "commit",
        "second_end": "commit",
        "overlap": True,
        "expect_blocking": True,
        "assert": scenario_6_assert,
    },
    {
        "number": 7,
        "description": "Guarded client reassignment overlaps previous-client profile deletion.",
        "first_role": "admin",
        "second_role": "postgres",
        "first_sql": lambda fixtures: guarded_sql(fixtures.project_id, fixtures.client_a, fixtures.client_b),
        "second_sql": lambda fixtures: profile_delete_sql(fixtures.client_a),
        "first_end": "commit",
        "second_end": "commit",
        "overlap": True,
        "expect_blocking": True,
        "assert": scenario_7_assert,
    },
    {
        "number": 8,
        "description": "Client clearing overlaps profile deletion.",
        "first_role": "admin",
        "second_role": "postgres",
        "first_sql": lambda fixtures: clear_sql(fixtures.project_id, fixtures.client_a),
        "second_sql": lambda fixtures: profile_delete_sql(fixtures.client_a),
        "first_end": "commit",
        "second_end": "commit",
        "overlap": True,
        "expect_blocking": True,
        "assert": scenario_8_assert,
    },
    {
        "number": 9,
        "description": "Project access revocation overlaps profile deletion.",
        "first_role": "admin",
        "second_role": "postgres",
        "first_sql": lambda fixtures: revoke_sql(fixtures.project_id, fixtures.developer_id),
        "second_sql": lambda fixtures: profile_delete_sql(fixtures.developer_id),
        "first_end": "commit",
        "second_end": "commit",
        "overlap": True,
        "expect_blocking": True,
        "assert": scenario_9_assert,
    },
    {
        "number": 10,
        "description": "Auth-user deletion overlaps grant creation.",
        "first_role": "postgres",
        "second_role": "postgres",
        "first_sql": lambda fixtures: grant_insert_sql(fixtures.client_b, fixtures.project_id),
        "second_sql": lambda fixtures: auth_delete_sql(fixtures.client_b),
        "first_end": "commit",
        "second_end": "commit",
        "overlap": True,
        "expect_blocking": True,
        "assert": scenario_10_assert,
    },
    {
        "number": 11,
        "description": "Auth-user deletion overlaps guarded client reassignment.",
        "first_role": "admin",
        "second_role": "postgres",
        "first_sql": lambda fixtures: guarded_sql(fixtures.project_id, fixtures.client_a, fixtures.client_b),
        "second_sql": lambda fixtures: auth_delete_sql(fixtures.client_b),
        "first_end": "commit",
        "second_end": "commit",
        "overlap": True,
        "expect_blocking": True,
        "assert": scenario_11_assert,
    },
)


def print_summary(rows: list[dict]) -> None:
    print(
        f"{'scenario':<10} {'blocking':<12} {'first':<14} {'second':<16} "
        f"{'integrity':<12} {'rollback':<10} {'assertions':<12} {'cleanup':<10} status"
    )
    for row in rows:
        print(
            f"{row['number']:<10} {row['blocking']:<12} {row['first']:<14} {row['second']:<16} "
            f"{row['integrity']:<12} {row.get('rollback_integrity', 'N/A'):<10} "
            f"{row['assertions']:<12} {row['cleanup']:<10} {row['status']}"
        )
        print(f"  {row['description']}")
        if row.get("notes"):
            print(f"  {row['notes']}")


def main() -> int:
    log_dir = Path(tempfile.mkdtemp(prefix="freelance-crm-profile-grant-concurrency-"))
    harness = Harness(log_dir)
    print(f"Log directory: {log_dir}")
    try:
        refuse_overrides()
        harness.preflight()
        for spec in SCENARIOS:
            harness.run_scenario(spec)
    except HarnessError as error:
        print_summary(harness.results)
        print(f"HARNESS FAILED: {error.kind}: {error.message}")
        print(f"Log directory: {log_dir}")
        harness.close_sessions()
        return 1
    finally:
        harness.close_sessions()

    print_summary(harness.results)
    unexpected = [row for row in harness.results if row["status"] != "PASS"]
    if unexpected or len(harness.results) != 11:
        print("PROFILE GRANT CONCURRENCY HARNESS FAILED")
        return 1
    print("PROFILE GRANT CONCURRENCY HARNESS COMPLETED")
    print("All 11 scenarios passed.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
