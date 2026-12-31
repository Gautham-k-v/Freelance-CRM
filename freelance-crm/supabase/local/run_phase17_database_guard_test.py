#!/usr/bin/env python3
"""Verify disposable-only SQL guards reject working-local before destructive writes."""

from __future__ import annotations

import subprocess
import sys
from pathlib import Path

DOCKER = "/Applications/Docker.app/Contents/Resources/bin/docker"
CONTAINER = "supabase_db_freelance-crm-local"
SCRIPT_DIR = Path(__file__).resolve().parent
WORKING = "postgres"
DISPOSABLE = "freelance_crm_concurrency_test"

DISPOSABLE_ONLY = (
    "messaging_platform_runtime_test.sql",
    "meeting_platform_runtime_test.sql",
    "save_project_atomic_runtime_test.sql",
    "phase15a_project_notification_runtime_test.sql",
    "phase15a_receipt_runtime_test.sql",
    "phase17_github_sync_rollback.sql",
    "phase17_github_client_privacy_rollback.sql",
)

WORKING_ONLY = (
    "phase17_github_sync_runtime_test.sql",
    "phase17_github_sync_security_test.sql",
    "phase17_github_notification_test.sql",
    "phase17_github_lifecycle_test.sql",
)


def psql(database: str, sql: str | None = None, file_path: Path | None = None) -> subprocess.CompletedProcess[str]:
    command = [
        DOCKER,
        "exec",
        "-i",
        CONTAINER,
        "psql",
        "-U",
        "postgres",
        "-d",
        database,
        "-v",
        "ON_ERROR_STOP=1",
        "-tA",
    ]
    if file_path is not None:
        return subprocess.run(command, input=file_path.read_text(), text=True, capture_output=True)
    return subprocess.run(command + ["-c", sql or "select 1"], text=True, capture_output=True)


def scalar(database: str, sql: str) -> str:
    result = psql(database, sql)
    if result.returncode != 0:
        raise SystemExit(result.stderr or result.stdout)
    return (result.stdout or "").strip()


def main() -> int:
    working_identity = scalar(WORKING, "select current_database();")
    disposable_identity = scalar(DISPOSABLE, "select current_database();")
    if working_identity != WORKING or disposable_identity != DISPOSABLE:
        print("GUARD_IDENTITY_MISMATCH")
        return 1

    before_projects = scalar(WORKING, "select count(*) from public.projects;")
    before_users = scalar(WORKING, "select count(*) from public.profiles;")
    before_github = scalar(
        WORKING,
        "select count(*) from information_schema.tables where table_schema='public' and table_name='project_github_sync_jobs';",
    )

    failed = 0
    for name in DISPOSABLE_ONLY:
        path = SCRIPT_DIR / name
        result = psql(WORKING, file_path=path)
        combined = f"{result.stdout}\n{result.stderr}"
        rejected = result.returncode != 0 and (
            "freelance_crm_concurrency_test" in combined or "working-local" in combined or "only on" in combined.lower()
        )
        print(f"{name}: {'REJECTED' if rejected else 'UNGUARDED'} rc={result.returncode}")
        if not rejected:
            failed += 1
            print(combined.strip()[:400])

    before_disposable_projects = scalar(DISPOSABLE, "select count(*) from public.projects;")
    for name in WORKING_ONLY:
        path = SCRIPT_DIR / name
        result = psql(DISPOSABLE, file_path=path)
        combined = f"{result.stdout}\n{result.stderr}"
        rejected = result.returncode != 0 and (
            "working-local postgres" in combined or "postgres" in combined
        )
        print(f"{name} on disposable: {'REJECTED' if rejected else 'UNGUARDED'} rc={result.returncode}")
        if not rejected:
            failed += 1
            print(combined.strip()[:400])
    after_disposable_projects = scalar(DISPOSABLE, "select count(*) from public.projects;")
    if before_disposable_projects != after_disposable_projects:
        failed += 1
        print("DISPOSABLE_PROJECT_COUNT_CHANGED")

    after_projects = scalar(WORKING, "select count(*) from public.projects;")
    after_users = scalar(WORKING, "select count(*) from public.profiles;")
    after_github = scalar(
        WORKING,
        "select count(*) from information_schema.tables where table_schema='public' and table_name='project_github_sync_jobs';",
    )
    preserved = before_projects == after_projects and before_users == after_users and before_github == after_github
    print(f"working_local_preserved={preserved} projects={after_projects} users={after_users} github_jobs_table={after_github}")
    if failed or not preserved:
        print("PHASE17 DATABASE GUARD TEST FAILED")
        return 1
    print("PHASE17 DATABASE GUARD TEST PASSED")
    return 0


if __name__ == "__main__":
    sys.exit(main())
