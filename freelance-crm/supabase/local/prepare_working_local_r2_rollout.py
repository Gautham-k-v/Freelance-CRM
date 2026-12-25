#!/usr/bin/env python3
"""Read-only working-local R2 rollout preparation.

This tool validates backup, rehearsal, rollback, identity, and baseline
evidence. It writes private preparation evidence. It never grants privileges,
never executes the installer, and never creates executable installation or
privilege-mutation authorization.
"""

from __future__ import annotations

import importlib.util
import json
import os
import shutil
import subprocess
import sys
from pathlib import Path

SCRIPT_DIR = Path(__file__).resolve().parent
EXIT_OK = 0
EXIT_FAILED = 10


class PreparationError(Exception):
    def __init__(self, message: str, exit_code: int = EXIT_FAILED):
        super().__init__(message)
        self.exit_code = exit_code


def load_module(name: str, path: Path):
    spec = importlib.util.spec_from_file_location(name, path)
    if spec is None or spec.loader is None:
        raise PreparationError(path.name + " could not be loaded.")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def parse_arguments(argv: list[str]) -> dict[str, str]:
    parsed = {"workspace_dir": "", "maintenance_window_id": ""}
    allowed = {"--workspace-dir", "--maintenance-window-id"}
    index = 0
    saw_prepare = False
    while index < len(argv):
        token = argv[index]
        if token in {"--prepare", "--validate"}:
            saw_prepare = True
            index += 1
            continue
        option = token.split("=", 1)[0]
        if option in allowed:
            if "=" in token:
                value = token.split("=", 1)[1]
            else:
                index += 1
                if index >= len(argv):
                    raise PreparationError(option + " requires a value.")
                value = argv[index]
            parsed[option[2:].replace("-", "_")] = value
            index += 1
            continue
        raise PreparationError("Unrecognized argument. Target overrides are not accepted.")
    if not saw_prepare and argv:
        raise PreparationError("Preparation requires --prepare or --validate.")
    return parsed


def require_tooling() -> None:
    required = (
        "install_working_local_atomic_save.py",
        "verify_working_local_atomic_save_postinstall.py",
        "verify_working_local_r2_lifecycle.py",
        "correct_working_local_storage_migrations_privilege.py",
        "working_local_rollout_revision.py",
        "working_local_privilege_lifecycle.py",
        "working_local_atomic_save_install.sql",
    )
    missing = [name for name in required if not (SCRIPT_DIR / name).is_file()]
    if missing:
        raise PreparationError("Required tooling is missing: " + ", ".join(missing))


def prepare(parsed: dict[str, str]) -> int:
    revision = load_module("working_local_rollout_revision", SCRIPT_DIR / "working_local_rollout_revision.py")
    lifecycle = load_module("working_local_privilege_lifecycle", SCRIPT_DIR / "working_local_privilege_lifecycle.py")
    installer_revision = load_module("installer_revision", SCRIPT_DIR / "installer_revision.py")
    verifier = load_module("verify_working_local_atomic_save_postinstall", SCRIPT_DIR / "verify_working_local_atomic_save_postinstall.py")
    privilege_cli = load_module(
        "correct_working_local_storage_migrations_privilege",
        SCRIPT_DIR / "correct_working_local_storage_migrations_privilege.py",
    )
    require_tooling()
    window = parsed.get("maintenance_window_id") or revision.MAINTENANCE_WINDOW_ID
    if window != revision.MAINTENANCE_WINDOW_ID:
        raise PreparationError("Maintenance window is invalid.")
    freeze = Path("/Users/gautham/FreelanceCRM-working-local-write-freeze-" + window + ".txt")
    if not freeze.is_file():
        raise PreparationError("Maintenance-window freeze evidence is missing.")
    hashes = revision.historical_and_rehearsal_hashes()
    bytes_report = installer_revision.verify_approved_revision_bytes()
    live = (SCRIPT_DIR / "working_local_atomic_save_install.sql").read_bytes()
    revision.require_r2_execution_bytes(live)
    identity = privilege_cli.docker_identity(lifecycle)
    catalog = verifier.run_read_only_inspection(install_application_name="wl_r2_prepare")
    snapshot = verifier.catalog_snapshot_from_inspection(catalog)
    catalog_fp = verifier.catalog_fingerprint_from_snapshot(snapshot)
    metadata_fp = verifier.database_metadata_fingerprint(catalog.get("database_metadata") or {})
    if catalog_fp != revision.STATE_A_CATALOG or metadata_fp != revision.STATE_A_METADATA:
        raise PreparationError("Working-local baseline changed.")
    evidence = verifier.validate_backup_evidence(
        str(revision.FINAL_EVIDENCE_PATH),
        revision.HISTORICAL_INSTALLER_SHA256,
        expected_sha256=revision.FINAL_EVIDENCE_SHA256,
        maintenance_window_id=window,
    )
    _, _, bodies = verifier.load_verified_installer()
    classified = verifier.classify_inspection(catalog, bodies, evidence, {"application_name": "wl_r2_prepare"})
    if classified.get("classification") != verifier.BASELINE_PRESERVED:
        raise PreparationError("Working-local State A is not preserved.")
    privilege_state = privilege_cli.inspect_privilege_state(lifecycle)
    lifecycle.require_state_a_privilege(
        privilege_state,
        str(((evidence.get("baseline_relation_fingerprints") or {}).get("storage.migrations") or {}).get("fingerprint") or ""),
    )
    restore = load_module("restore_working_local_backup", SCRIPT_DIR / "restore_working_local_backup.py")
    success_catalog = restore.run_rehearsal_inspection("freelance-crm-rehearsal-db-wlr-20261223T174557Z-4e80450564eb")
    success_fp = verifier.catalog_fingerprint_from_snapshot(verifier.catalog_snapshot_from_inspection(success_catalog))
    if success_fp != revision.SUCCESS_CATALOG:
        raise PreparationError("Successful isolated database catalog changed.")
    rollback_catalog = restore.run_rehearsal_inspection("freelance-crm-rehearsal-db-wlr-20261224T061950Z-2e157303e820")
    rollback_fp = verifier.catalog_fingerprint_from_snapshot(verifier.catalog_snapshot_from_inspection(rollback_catalog))
    if rollback_fp != revision.ROLLBACK_CATALOG:
        raise PreparationError("Controlled rollback isolated database catalog changed.")
    activity = subprocess.run(
        [
            "docker", "exec", "-i", "-e", "PGHOST=/var/run/postgresql",
            lifecycle.WORKING_CONTAINER, "psql", "-X", "-U", "postgres", "-d", "postgres",
            "-h", "/var/run/postgresql", "-A", "-t", "-q", "-v", "ON_ERROR_STOP=1",
        ],
        input="""
BEGIN TRANSACTION ISOLATION LEVEL READ COMMITTED READ ONLY;
SELECT json_build_object(
  'install_sessions', (
    SELECT count(*) FROM pg_catalog.pg_stat_activity
    WHERE datname = current_database()
      AND pid <> pg_catalog.pg_backend_pid()
      AND (application_name LIKE 'wlasi_%' OR application_name = 'working_local_atomic_save_install')
  ),
  'open_xacts', (
    SELECT count(*) FROM pg_catalog.pg_stat_activity
    WHERE datname = current_database()
      AND pid <> pg_catalog.pg_backend_pid()
      AND backend_type = 'client backend'
      AND state IS DISTINCT FROM 'idle'
  )
);
ROLLBACK;
""",
        capture_output=True,
        text=True,
        timeout=30,
    )
    if activity.returncode != 0:
        raise PreparationError("Working-local session inspection failed.")
    session_state = json.loads((activity.stdout or "").strip() or "{}")
    if int(session_state.get("install_sessions") or 0) != 0:
        raise PreparationError("Unsettled installer sessions are present.")
    if int(session_state.get("open_xacts") or 0) != 0:
        raise PreparationError("Open application transactions are present.")
    postgres_health = subprocess.check_output(
        ["docker", "inspect", "-f", "{{.State.Health.Status}}", lifecycle.WORKING_CONTAINER],
        text=True,
    ).strip()
    storage_health = subprocess.check_output(
        ["docker", "inspect", "-f", "{{.State.Health.Status}}", "supabase_storage_freelance-crm-local"],
        text=True,
    ).strip()
    if postgres_health != "healthy" or storage_health != "healthy":
        raise PreparationError("PostgreSQL or Storage is not healthy.")
    vite = subprocess.run(["lsof", "-nP", "-iTCP:5173", "-sTCP:LISTEN"], capture_output=True, text=True)
    if vite.returncode == 0 and vite.stdout.strip():
        raise PreparationError("Vite is still listening.")
    usage = shutil.disk_usage("/Users/gautham")
    if usage.free < 2 * 1024 * 1024 * 1024:
        raise PreparationError("Insufficient disk space for rollout preparation.")
    writers = (
        "supabase_auth_freelance-crm-local",
        "supabase_rest_freelance-crm-local",
        "supabase_realtime_freelance-crm-local",
        "supabase_kong_freelance-crm-local",
        "supabase_studio_freelance-crm-local",
        "supabase_edge_runtime_freelance-crm-local",
        "supabase_pg_meta_freelance-crm-local",
    )
    for name in writers:
        status = subprocess.check_output(["docker", "inspect", "-f", "{{.State.Status}}", name], text=True).strip()
        if status == "running":
            raise PreparationError("Writing service is running: " + name)
    workspace = Path(parsed.get("workspace_dir") or "")
    if not workspace.is_absolute():
        raise PreparationError("Workspace directory must be an absolute path.")
    if str(workspace).startswith(str(SCRIPT_DIR.parent.parent)):
        raise PreparationError("Preparation evidence must be written outside the repository.")
    workspace.mkdir(parents=True, exist_ok=True)
    os.chmod(workspace, 0o700)
    payload = {
        "header": revision.PREPARATION_HEADER,
        "schema_version": revision.PREPARATION_SCHEMA,
        "historical_installer_sha256": revision.HISTORICAL_INSTALLER_SHA256,
        "execution_installer_sha256": revision.APPROVED_REVISION_SHA256,
        "approved_sql_diff_sha256": bytes_report["approved_sql_diff_sha256"],
        "backup_id": revision.BACKUP_ID,
        "maintenance_window_id": window,
        "working_local_identity": identity,
        "database": revision.DATABASE,
        "db_user": revision.DB_USER,
        "state_a_catalog_fingerprint": catalog_fp,
        "state_a_metadata_fingerprint": metadata_fp,
        "state_a_raw_acl": privilege_state.get("raw_acl"),
        "relation_fingerprint_count": len(evidence.get("baseline_relation_fingerprints") or {}),
        "success_rehearsal_id": revision.SUCCESS_REHEARSAL_ID,
        "rollback_rehearsal_id": revision.ROLLBACK_REHEARSAL_ID,
        "evidence_hashes": {key: value for key, value in hashes.items() if key.endswith("sha256")},
        "failure_handling": lifecycle.failure_matrix(),
        "disk_free_bytes": usage.free,
        "verified_at": revision.utc_now(),
        "working_installation_authorized": False,
        "privilege_mutation_authorized": False,
        "installer_executed": False,
        "services_resumed": False,
        "preparation_only": True,
    }
    artifact = revision.write_private_json(workspace / (revision.BACKUP_ID + "-r2-rollout-preparation.json"), payload)
    revision.validate_preparation_evidence_file(artifact["path"], artifact["sha256"])
    revision_payload = {
        "header": revision.REVISION_EVIDENCE_HEADER,
        "schema_version": revision.SCHEMA_VERSION,
        "historical_installer_sha256": revision.HISTORICAL_INSTALLER_SHA256,
        "execution_installer_sha256": revision.APPROVED_REVISION_SHA256,
        "approved_sql_diff_sha256": bytes_report["approved_sql_diff_sha256"],
        "backup_id": revision.BACKUP_ID,
        "maintenance_window_id": window,
        "working_local_identity": identity,
        "database": revision.DATABASE,
        "db_user": revision.DB_USER,
        "final_evidence_sha256": revision.FINAL_EVIDENCE_SHA256,
        "semantic_evidence_sha256": revision.SEMANTIC_EVIDENCE_SHA256,
        "success_rehearsal_id": revision.SUCCESS_REHEARSAL_ID,
        "success_result_sha256": revision.SUCCESS_RESULT_SHA256,
        "success_log_sha256": revision.SUCCESS_LOG_SHA256,
        "success_verify_sha256": revision.SUCCESS_VERIFY_SHA256,
        "success_cleanup_sha256": revision.SUCCESS_CLEANUP_SHA256,
        "rollback_rehearsal_id": revision.ROLLBACK_REHEARSAL_ID,
        "rollback_restore_sha256": revision.ROLLBACK_RESTORE_SHA256,
        "rollback_privilege_sha256": revision.ROLLBACK_PRIVILEGE_SHA256,
        "rollback_revision_sha256": revision.ROLLBACK_REVISION_SHA256,
        "rollback_baseline_sha256": revision.ROLLBACK_BASELINE_SHA256,
        "rollback_result_sha256": revision.ROLLBACK_RESULT_SHA256,
        "rollback_cleanup_sha256": revision.ROLLBACK_CLEANUP_SHA256,
        "state_a_catalog_fingerprint": catalog_fp,
        "state_a_metadata_fingerprint": metadata_fp,
        "preparation_evidence_sha256": artifact["sha256"],
        "verified_at": payload["verified_at"],
        "working_installation_authorized": False,
        "privilege_mutation_authorized": False,
    }
    revision_artifact = revision.write_private_json(
        workspace / (revision.BACKUP_ID + "-r2-rollout-revision.json"),
        revision_payload,
    )
    revision.validate_revision_evidence_file(revision_artifact["path"], revision_artifact["sha256"])
    print("WORKING-LOCAL R2 INSTALLATION READY FOR EXPLICIT AUTHORIZATION")
    print("Preparation evidence: " + artifact["path"])
    print("Preparation evidence SHA-256: " + artifact["sha256"])
    print("Revision evidence: " + revision_artifact["path"])
    print("Revision evidence SHA-256: " + revision_artifact["sha256"])
    print("Preparation evidence is not installation authorization.")
    print("Revision evidence is not installation authorization.")
    print("Privilege mutation was not started.")
    print("Installer execution was not started.")
    return EXIT_OK


def main(argv=None) -> int:
    try:
        parsed = parse_arguments(sys.argv[1:] if argv is None else argv)
        if not parsed.get("workspace_dir"):
            print("Working-local R2 rollout preparation validation-only")
            print("Preparation evidence was not written.")
            return EXIT_OK
        return prepare(parsed)
    except PreparationError as error:
        print("PREPARATION FAILED")
        print(str(error))
        return error.exit_code
    except Exception as error:
        print("PREPARATION FAILED")
        print(str(error))
        return EXIT_FAILED


if __name__ == "__main__":
    sys.exit(main())
