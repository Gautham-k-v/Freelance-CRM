#!/usr/bin/env python3
"""Independent-session concurrency tests for confirmed lead-project linking.

The target database is hardcoded. This harness never connects to working-local
postgres or to a hosted project. Fixtures are created on the disposable
comparator database and removed before exit.
"""

from __future__ import annotations

import json
import subprocess
import sys
import threading
import time
import uuid

CONTAINER = "supabase_db_freelance-crm-local"
DB_USER = "postgres"
TARGET_DB = "freelance_crm_concurrency_test"
FORBIDDEN_DB = "postgres"


class HarnessError(Exception):
    pass


def refuse_working_database() -> None:
    if TARGET_DB == FORBIDDEN_DB:
        raise HarnessError("The disposable database name is not configured.")
    if len(sys.argv) > 1:
        raise HarnessError("This harness does not accept command-line arguments.")


def psql(sql: str, timeout: int = 30) -> str:
    completed = subprocess.run(
        [
            "docker", "exec", "-i", CONTAINER, "psql", "-X", "-U", DB_USER,
            "-d", TARGET_DB, "-v", "ON_ERROR_STOP=1", "-qAt",
        ],
        input=sql,
        text=True,
        capture_output=True,
        timeout=timeout,
        check=False,
    )
    if completed.returncode != 0:
        raise HarnessError((completed.stderr or completed.stdout or "psql failed").strip())
    return completed.stdout.strip()


def sql_literal(value: str) -> str:
    return "'" + str(value).replace("'", "''") + "'"


class Session:
    def __init__(self, name: str):
        self.name = name
        self.proc = subprocess.Popen(
            [
                "docker", "exec", "-i", CONTAINER, "psql", "-X", "-U", DB_USER,
                "-d", TARGET_DB, "-v", "ON_ERROR_STOP=0", "-A", "-t",
            ],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            bufsize=1,
        )
        self.execute("select current_database() || ':' || current_user;")
        identity = self.read_until_idle()
        if f"{TARGET_DB}:{DB_USER}" not in identity:
            raise HarnessError(f"{name} identity check failed: {identity}")

    def execute(self, sql: str) -> None:
        if self.proc.stdin is None:
            raise HarnessError(f"{self.name} session is closed.")
        self.proc.stdin.write(sql if sql.endswith("\n") else sql + "\n")
        self.proc.stdin.flush()

    def read_until_idle(self, timeout: float = 8.0) -> str:
        marker = "CRM_IDLE_" + uuid.uuid4().hex
        self.execute(f"select {sql_literal(marker)};")
        deadline = time.time() + timeout
        chunks: list[str] = []
        assert self.proc.stdout is not None
        while time.time() < deadline:
            line = self.proc.stdout.readline()
            if not line:
                break
            chunks.append(line)
            if marker in line:
                return "".join(chunks)
        raise HarnessError(f"{self.name} timed out: {''.join(chunks)}")

    def close(self) -> None:
        try:
            self.execute("rollback;")
        except Exception:
            pass
        if self.proc.stdin:
            self.proc.stdin.close()
        self.proc.terminate()


def authenticate_sql(actor_id: str) -> str:
    return f"""
reset role;
select set_config('request.jwt.claims', '{{"sub":"{actor_id}","role":"authenticated"}}', true);
select set_config('request.jwt.claim.sub', '{actor_id}', true);
select set_config('request.jwt.claim.role', 'authenticated', true);
set local role authenticated;
"""


def setup_fixtures() -> dict:
    admin_a = str(uuid.uuid4())
    admin_b = str(uuid.uuid4())
    client_id = str(uuid.uuid4())
    other_client = str(uuid.uuid4())
    marker = "phase12c-conc-" + uuid.uuid4().hex[:8]
    psql(
        f"""
        insert into auth.users (
          instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
          raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
          confirmation_token, email_change, email_change_token_new, recovery_token
        ) values
          ('00000000-0000-0000-0000-000000000000', '{admin_a}', 'authenticated', 'authenticated',
           '{marker}-admin-a@example.invalid', 'synthetic-phase12c-not-a-credential', now(),
           '{{"provider":"email","providers":["email"]}}'::jsonb, '{{}}'::jsonb, now(), now(), '', '', '', ''),
          ('00000000-0000-0000-0000-000000000000', '{admin_b}', 'authenticated', 'authenticated',
           '{marker}-admin-b@example.invalid', 'synthetic-phase12c-not-a-credential', now(),
           '{{"provider":"email","providers":["email"]}}'::jsonb, '{{}}'::jsonb, now(), now(), '', '', '', ''),
          ('00000000-0000-0000-0000-000000000000', '{client_id}', 'authenticated', 'authenticated',
           '{marker}-client@example.invalid', 'synthetic-phase12c-not-a-credential', now(),
           '{{"provider":"email","providers":["email"]}}'::jsonb, '{{}}'::jsonb, now(), now(), '', '', '', ''),
          ('00000000-0000-0000-0000-000000000000', '{other_client}', 'authenticated', 'authenticated',
           '{marker}-other@example.invalid', 'synthetic-phase12c-not-a-credential', now(),
           '{{"provider":"email","providers":["email"]}}'::jsonb, '{{}}'::jsonb, now(), now(), '', '', '', '');
        insert into public.profiles (id, email, full_name, role, status) values
          ('{admin_a}', '{marker}-admin-a@example.invalid', 'Phase 12C admin A', 'admin', 'active'),
          ('{admin_b}', '{marker}-admin-b@example.invalid', 'Phase 12C admin B', 'admin', 'active'),
          ('{client_id}', '{marker}-client@example.invalid', 'Phase 12C client', 'client', 'active'),
          ('{other_client}', '{marker}-other@example.invalid', 'Phase 12C other', 'client', 'active')
        on conflict (id) do update set role = excluded.role, status = excluded.status;
        insert into public.clients (user_id, company_name) values
          ('{client_id}', 'Phase 12C Client'),
          ('{other_client}', 'Phase 12C Other')
        on conflict (user_id) do nothing;
        """
    )
    lead_id = psql(
        f"""
        insert into public.leads (name, email, status, client_user_id, converted_at)
        values ('{marker}-lead', '{marker}-client@example.invalid', 'won', '{client_id}', now())
        returning id;
        """
    )
    project_a = psql(
        f"insert into public.projects (lead_id, name, budget, status) values ({lead_id}, '{marker}-a', 1000, 'pending') returning id;"
    )
    project_b = psql(
        f"insert into public.projects (lead_id, name, budget, status) values ({lead_id}, '{marker}-b', 1000, 'pending') returning id;"
    )
    return {
        "admin_a": admin_a,
        "admin_b": admin_b,
        "client_id": client_id,
        "other_client": other_client,
        "lead_id": int(lead_id),
        "project_a": int(project_a),
        "project_b": int(project_b),
        "marker": marker,
        "user_ids": [admin_a, admin_b, client_id, other_client],
    }


def cleanup(fixtures: dict) -> None:
    ids = ",".join(sql_literal(user_id) for user_id in fixtures["user_ids"])
    psql(
        f"""
        delete from public.access_grants where user_id in ({ids});
        delete from public.project_assignments where user_id in ({ids});
        delete from public.projects where lead_id = {fixtures['lead_id']};
        delete from public.leads where id = {fixtures['lead_id']};
        delete from public.clients where user_id in ({ids});
        delete from public.account_lifecycle_audit where target_user_id in ({ids}) or actor_user_id in ({ids});
        delete from public.profiles where id in ({ids});
        delete from auth.users where id in ({ids});
        """
    )


def run_overlapping(sql_a: str, sql_b: str) -> tuple[str, str]:
    session_a = Session("worker-a")
    session_b = Session("worker-b")
    results = {"a": "", "b": ""}

    def run(session: Session, sql: str, key: str) -> None:
        session.execute("begin;")
        session.execute(sql)
        session.execute("commit;")
        results[key] = session.read_until_idle(timeout=12)

    try:
        thread_a = threading.Thread(target=run, args=(session_a, sql_a, "a"))
        thread_b = threading.Thread(target=run, args=(session_b, sql_b, "b"))
        thread_a.start()
        thread_b.start()
        thread_a.join()
        thread_b.join()
        return results["a"], results["b"]
    finally:
        session_a.close()
        session_b.close()


def grant_count(project_id: int) -> int:
    return int(psql(f"select count(*) from public.access_grants where resource='projects' and record_id='{project_id}';"))


def project_client(project_id: int) -> str:
    return psql(f"select coalesce(client_user_id::text, '') from public.projects where id={project_id};")


def record(results: list, name: str, ok: bool, detail: str) -> None:
    results.append({"name": name, "ok": ok, "detail": detail})
    print(("PASS" if ok else "FAIL") + f" {name}: {detail}")


def main() -> int:
    refuse_working_database()
    identity = psql("select current_database() || ':' || current_user;")
    if identity != f"{TARGET_DB}:{DB_USER}":
        raise HarnessError("Disposable database identity check failed.")
    fixtures = setup_fixtures()
    results: list[dict] = []
    try:
        link_a = (
            authenticate_sql(fixtures["admin_a"])
            + f"select public.link_lead_unassigned_projects({fixtures['lead_id']}, '{fixtures['client_id']}', array[{fixtures['project_a']}]);"
        )
        link_b = (
            authenticate_sql(fixtures["admin_b"])
            + f"select public.link_lead_unassigned_projects({fixtures['lead_id']}, '{fixtures['client_id']}', array[{fixtures['project_a']}]);"
        )
        out_a, out_b = run_overlapping(link_a, link_b)
        combined = out_a + out_b
        successes = combined.count("\n1\n") + (1 if combined.strip().endswith("1") else 0)
        record(
            results,
            "two_admins_link_same_project",
            project_client(fixtures["project_a"]) == fixtures["client_id"]
            and grant_count(fixtures["project_a"]) == 1
            and "deadlock detected" not in combined.lower()
            and ("already has a client" in combined or successes == 1),
            f"client={project_client(fixtures['project_a'])} grants={grant_count(fixtures['project_a'])}",
        )

        reassign = (
            authenticate_sql(fixtures["admin_a"])
            + f"select public.reassign_project_client_expected('{fixtures['project_b']}', null, '{fixtures['other_client']}');"
        )
        link_b_project = (
            authenticate_sql(fixtures["admin_b"])
            + f"select public.link_lead_unassigned_projects({fixtures['lead_id']}, '{fixtures['client_id']}', array[{fixtures['project_b']}]);"
        )
        out_a, out_b = run_overlapping(reassign, link_b_project)
        combined = out_a + out_b
        winner = project_client(fixtures["project_b"])
        record(
            results,
            "reassignment_races_with_linking",
            winner in {fixtures["client_id"], fixtures["other_client"]}
            and grant_count(fixtures["project_b"]) == 1
            and "deadlock detected" not in combined.lower(),
            f"winner={winner} grants={grant_count(fixtures['project_b'])}",
        )

        project_c = int(
            psql(
                f"insert into public.projects (lead_id, name, budget, status) values ({fixtures['lead_id']}, '{fixtures['marker']}-c', 1000, 'pending') returning id;"
            )
        )
        unlink = (
            authenticate_sql(fixtures["admin_a"])
            + f"update public.leads set client_user_id = null, converted_at = null where id = {fixtures['lead_id']};"
        )
        link_c = (
            authenticate_sql(fixtures["admin_b"])
            + f"select public.link_lead_unassigned_projects({fixtures['lead_id']}, '{fixtures['client_id']}', array[{project_c}]);"
        )
        out_a, out_b = run_overlapping(unlink, link_c)
        combined = out_a + out_b
        client_c = project_client(project_c)
        grants_c = grant_count(project_c)
        record(
            results,
            "lead_unlink_races_with_linking",
            "deadlock detected" not in combined.lower()
            and (
                (client_c == fixtures["client_id"] and grants_c == 1)
                or (client_c == "" and grants_c == 0)
            ),
            f"client={client_c or 'null'} grants={grants_c}",
        )
        psql(
            f"update public.leads set client_user_id='{fixtures['client_id']}', converted_at=now(), status='won' where id={fixtures['lead_id']};"
        )

        project_d = int(
            psql(
                f"insert into public.projects (lead_id, name, budget, status) values ({fixtures['lead_id']}, '{fixtures['marker']}-d', 1000, 'pending') returning id;"
            )
        )
        deactivate = f"update public.profiles set status='inactive' where id='{fixtures['client_id']}';"
        link_d = (
            authenticate_sql(fixtures["admin_b"])
            + f"select public.link_lead_unassigned_projects({fixtures['lead_id']}, '{fixtures['client_id']}', array[{project_d}]);"
        )
        out_a, out_b = run_overlapping(deactivate, link_d)
        combined = out_a + out_b
        client_d = project_client(project_d)
        grants_d = grant_count(project_d)
        record(
            results,
            "client_eligibility_races_with_linking",
            "deadlock detected" not in combined.lower()
            and (
                (client_d == fixtures["client_id"] and grants_d == 1)
                or (client_d == "" and grants_d == 0)
            ),
            "client="
            + (client_d or "null")
            + " grants="
            + str(grants_d)
            + " status="
            + psql("select status from public.profiles where id=" + sql_literal(fixtures["client_id"]) + ";"),
        )
        psql(f"update public.profiles set status='active' where id='{fixtures['client_id']}';")

        project_e = int(
            psql(
                f"insert into public.projects (lead_id, name, budget, status) values ({fixtures['lead_id']}, '{fixtures['marker']}-e', 1000, 'pending') returning id;"
            )
        )
        project_f = int(
            psql(
                f"insert into public.projects (lead_id, name, budget, status) values ({fixtures['lead_id']}, '{fixtures['marker']}-f', 1000, 'pending') returning id;"
            )
        )
        overlap_a = (
            authenticate_sql(fixtures["admin_a"])
            + f"select public.link_lead_unassigned_projects({fixtures['lead_id']}, '{fixtures['client_id']}', array[{project_e},{project_f}]);"
        )
        overlap_b = (
            authenticate_sql(fixtures["admin_b"])
            + f"select public.link_lead_unassigned_projects({fixtures['lead_id']}, '{fixtures['client_id']}', array[{project_f},{project_e}]);"
        )
        out_a, out_b = run_overlapping(overlap_a, overlap_b)
        combined = out_a + out_b
        record(
            results,
            "overlapping_multi_project_selections",
            project_client(project_e) == fixtures["client_id"]
            and project_client(project_f) == fixtures["client_id"]
            and grant_count(project_e) == 1
            and grant_count(project_f) == 1
            and "deadlock detected" not in combined.lower(),
            f"e={project_client(project_e)} f={project_client(project_f)} grants={grant_count(project_e)+grant_count(project_f)}",
        )
    finally:
        cleanup(fixtures)

    remaining = psql(
        "select count(*) from auth.users;"
    )
    failed = [row["name"] for row in results if not row["ok"]]
    print(json.dumps({"passed": len(results) - len(failed), "total": len(results), "failed": failed, "remaining_users": remaining}))
    return 1 if failed or remaining != "0" else 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except HarnessError as error:
        print(f"CONCURRENCY HARNESS FAILED: {error}")
        sys.exit(2)
