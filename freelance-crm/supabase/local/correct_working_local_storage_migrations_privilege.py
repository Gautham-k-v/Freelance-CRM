#!/usr/bin/env python3
"""Fail-closed working-local GRANT/REVOKE of storage.migrations MAINTAIN.

Default execution is validation-only. Grant and revoke require separate
explicit authorization. This tool never executes the installer and never
targets an isolated rehearsal database.
"""

from __future__ import annotations

import importlib.util
import json
import subprocess
import sys
from pathlib import Path

SCRIPT_DIR = Path(__file__).resolve().parent
EXIT_VALIDATION_OK = 0
EXIT_PREREQUISITE = 10
EXIT_VERIFY_FAILED = 30
EXIT_GRANT_VERIFIED = 50
EXIT_REVOKE_VERIFIED = 60


class CorrectionError(Exception):
    def __init__(self, message: str, exit_code: int = EXIT_PREREQUISITE):
        super().__init__(message)
        self.exit_code = exit_code


def load_module(name: str, path: Path):
    spec = importlib.util.spec_from_file_location(name, path)
    if spec is None or spec.loader is None:
        raise CorrectionError(path.name + " could not be loaded.")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def parse_arguments(argv: list[str]) -> dict[str, str]:
    allowed_flags = {"--validate", "--grant", "--revoke"}
    allowed_options = {
        "--authorization-file", "--backup-evidence", "--maintenance-window-id",
        "--workspace-dir", "--privilege-evidence", "--state-b-evidence",
    }
    parsed = {key[2:].replace("-", "_"): "" for key in allowed_options}
    parsed["mode"] = "validate"
    saw = []
    index = 0
    while index < len(argv):
        token = argv[index]
        if token in allowed_flags:
            saw.append(token)
            index += 1
            continue
        option = token.split("=", 1)[0]
        if option in allowed_options:
            if "=" in token:
                value = token.split("=", 1)[1]
            else:
                index += 1
                if index >= len(argv):
                    raise CorrectionError(option + " requires a value.")
                value = argv[index]
            parsed[option[2:].replace("-", "_")] = value
            index += 1
            continue
        raise CorrectionError("Unrecognized argument. Target overrides are not accepted.")
    if len(saw) > 1:
        raise CorrectionError("Modes cannot be combined.")
    if saw == ["--grant"]:
        parsed["mode"] = "grant"
    elif saw == ["--revoke"]:
        parsed["mode"] = "revoke"
    return parsed


def docker_identity(lifecycle) -> dict:
    context = subprocess.run(
        ["docker", "context", "inspect", "--format", "{{.Endpoints.docker.Host}}"],
        capture_output=True,
        text=True,
        timeout=15,
    )
    if context.returncode != 0:
        raise CorrectionError("Docker context inspection failed.")
    endpoint = (context.stdout or "").strip().lower()
    if endpoint and not (endpoint.startswith("unix://") or endpoint.startswith("npipe://")):
        raise CorrectionError("Privilege lifecycle refused: the active Docker context is not local.")
    completed = subprocess.run(
        ["docker", "inspect", "--format", "{{.Id}}|{{.Config.Image}}|{{.Image}}|{{range .Mounts}}{{.Name}}{{end}}", lifecycle.WORKING_CONTAINER],
        capture_output=True,
        text=True,
        timeout=15,
    )
    if completed.returncode != 0:
        raise CorrectionError("Working-local container identity could not be inspected.")
    container_id, image, image_id, volume = completed.stdout.strip().split("|", 3)
    if container_id != lifecycle.WORKING_CONTAINER_ID:
        raise CorrectionError("Working-local container identity is unexpected.")
    if image != lifecycle.WORKING_IMAGE or image_id != lifecycle.WORKING_IMAGE_ID:
        raise CorrectionError("Working-local image identity is unexpected.")
    if volume != lifecycle.WORKING_VOLUME:
        raise CorrectionError("Working-local volume identity is unexpected.")
    return {
        "container": lifecycle.WORKING_CONTAINER,
        "container_id": container_id,
        "image": image,
        "image_id": image_id,
        "volume": volume,
        "database": lifecycle.DATABASE,
    }


def psql(user: str, sql: str, tuples_only: bool = True) -> str:
    command = [
        "docker", "exec", "-i", "-e", "PGHOST=/var/run/postgresql",
        "supabase_db_freelance-crm-local",
        "psql", "-X", "-U", user, "-d", "postgres", "-h", "/var/run/postgresql",
        "-v", "ON_ERROR_STOP=1",
    ]
    if tuples_only:
        command.extend(["-A", "-t", "-q"])
    completed = subprocess.run(command, input=sql, capture_output=True, text=True, timeout=90)
    if completed.returncode != 0:
        raise CorrectionError("Working-local SQL failed.")
    return completed.stdout


def inspect_privilege_state(lifecycle) -> dict:
    raw = psql("postgres", lifecycle.inspect_sql())
    return json.loads(raw.strip() or "{}")


def verify_admin_executor(lifecycle) -> None:
    raw = psql(
        lifecycle.ADMIN_DB_USER,
        """
BEGIN TRANSACTION ISOLATION LEVEL READ COMMITTED READ ONLY;
SELECT json_build_object(
  'current_user', current_user,
  'session_user', session_user,
  'database', current_database(),
  'unix_socket', pg_catalog.inet_server_addr() IS NULL AND pg_catalog.inet_client_addr() IS NULL,
  'rolsuper', (SELECT rolsuper FROM pg_roles WHERE rolname = current_user)
);
ROLLBACK;
""",
    )
    payload = json.loads(raw.strip() or "{}")
    if payload.get("current_user") != lifecycle.ADMIN_DB_USER or payload.get("session_user") != lifecycle.ADMIN_DB_USER:
        raise CorrectionError("Administrative executor identity is unexpected.")
    if payload.get("database") != "postgres" or payload.get("unix_socket") is not True:
        raise CorrectionError("Administrative executor is not the expected local socket.")
    if payload.get("rolsuper") is not True:
        raise CorrectionError("Administrative executor lacks required privileges.")


def pending_fingerprint(evidence: dict) -> str:
    fingerprints = evidence.get("baseline_relation_fingerprints") or {}
    entry = fingerprints.get("storage.migrations") or {}
    fingerprint = entry.get("fingerprint") if isinstance(entry, dict) else entry
    if not fingerprint:
        raise CorrectionError("Backup evidence is missing the storage.migrations fingerprint.")
    return str(fingerprint)


def validate_only() -> int:
    lifecycle = load_module("working_local_privilege_lifecycle", SCRIPT_DIR / "working_local_privilege_lifecycle.py")
    identity = docker_identity(lifecycle)
    state = inspect_privilege_state(lifecycle)
    print("Working-local privilege lifecycle validation-only")
    print("Container: " + identity["container"])
    print("Raw ACL: " + str(state.get("raw_acl")))
    print("MAINTAIN: " + str(state.get("maintain")))
    print("Privilege mutation was not started.")
    return EXIT_VALIDATION_OK


def grant_mode(parsed) -> int:
    lifecycle = load_module("working_local_privilege_lifecycle", SCRIPT_DIR / "working_local_privilege_lifecycle.py")
    verifier = load_module("verify_working_local_atomic_save_postinstall", SCRIPT_DIR / "verify_working_local_atomic_save_postinstall.py")
    if not parsed.get("authorization_file"):
        raise CorrectionError("Privilege grant refused: grant authorization is missing.")
    identity = docker_identity(lifecycle)
    values = lifecycle.parse_key_value_file(Path(parsed["authorization_file"]), lifecycle.GRANT_AUTH_HEADER)
    lifecycle.validate_grant_authorization(values, identity)
    lifecycle.refuse_unauthorized_sql(lifecycle.GRANT_SQL, revoke=False)
    evidence = verifier.validate_backup_evidence(
        parsed.get("backup_evidence") or "",
        lifecycle.HISTORICAL_INSTALLER_SHA256,
        maintenance_window_id=parsed.get("maintenance_window_id") or lifecycle.MAINTENANCE_WINDOW_ID,
    )
    catalog = verifier.run_read_only_inspection(install_application_name="wl_priv_grant_pre")
    _, _, bodies = verifier.load_verified_installer()
    classified = verifier.classify_inspection(catalog, bodies, evidence, {"application_name": ""})
    if classified.get("classification") != verifier.BASELINE_PRESERVED:
        raise CorrectionError("Privilege grant refused: State A is not preserved.", EXIT_VERIFY_FAILED)
    before_state = inspect_privilege_state(lifecycle)
    lifecycle.require_state_a_privilege(before_state, pending_fingerprint(evidence))
    before_snapshot = verifier.catalog_snapshot_from_inspection(catalog)
    before_fp = verifier.catalog_fingerprint_from_snapshot(before_snapshot)
    verify_admin_executor(lifecycle)
    psql(lifecycle.ADMIN_DB_USER, "BEGIN;\n" + lifecycle.GRANT_SQL + "\nCOMMIT;\n", tuples_only=False)
    after_state = inspect_privilege_state(lifecycle)
    lifecycle.require_state_b_privilege(after_state, before_state)
    after_catalog = verifier.run_read_only_inspection(install_application_name="wl_priv_grant_post")
    after_snapshot = verifier.catalog_snapshot_from_inspection(after_catalog)
    delta = lifecycle.snapshots_differ_only_by_authorized_acl(after_snapshot, before_snapshot)
    after_fp = verifier.catalog_fingerprint_from_snapshot(after_snapshot)
    if after_fp == before_fp:
        raise CorrectionError("Privilege grant verification failed: State B catalog was reported as State A.", EXIT_VERIFY_FAILED)
    workspace = Path(parsed.get("workspace_dir") or "")
    if not workspace.is_absolute():
        raise CorrectionError("Privilege grant refused: workspace directory must be absolute.")
    workspace.mkdir(parents=True, exist_ok=True)
    workspace.chmod(0o700)
    payload = {
        "header": lifecycle.STATE_B_HEADER,
        "schema_version": lifecycle.SCHEMA_VERSION,
        "evidence_id": evidence["evidence_id"],
        "maintenance_window_id": lifecycle.MAINTENANCE_WINDOW_ID,
        "historical_installer_sha256": lifecycle.HISTORICAL_INSTALLER_SHA256,
        "execution_installer_sha256": lifecycle.APPROVED_REVISION_SHA256,
        "working_local_identity": identity,
        "original_catalog_fingerprint": before_fp,
        "catalog_fingerprint": after_fp,
        "catalog_snapshot": after_snapshot,
        "original_raw_acl": before_state.get("raw_acl"),
        "corrected_raw_acl": after_state.get("raw_acl"),
        "authorized_acl_delta": delta,
        "memberships": after_state.get("memberships"),
        "executed_at": lifecycle.utc_now(),
        "verification_result": "STATE B VERIFIED",
        "working_installation_authorized": False,
    }
    artifact = lifecycle.write_private_json(workspace / (evidence["evidence_id"] + "-working-local-state-b.json"), payload)
    print("Working-local State B independently verified.")
    print("State B evidence: " + artifact["path"])
    print("State B evidence SHA-256: " + artifact["sha256"])
    print("Installer execution remains unauthorized.")
    return EXIT_GRANT_VERIFIED


def revoke_mode(parsed) -> int:
    lifecycle = load_module("working_local_privilege_lifecycle", SCRIPT_DIR / "working_local_privilege_lifecycle.py")
    if not parsed.get("authorization_file"):
        raise CorrectionError("Privilege cleanup refused: revoke authorization is missing.")
    identity = docker_identity(lifecycle)
    values = lifecycle.parse_key_value_file(Path(parsed["authorization_file"]), lifecycle.REVOKE_AUTH_HEADER)
    lifecycle.validate_revoke_authorization(values, identity)
    lifecycle.refuse_unauthorized_sql(lifecycle.REVOKE_SQL, revoke=True)
    before_state = inspect_privilege_state(lifecycle)
    if before_state.get("maintain") is not True:
        raise CorrectionError("Privilege cleanup refused: postgres does not currently have MAINTAIN.", EXIT_VERIFY_FAILED)
    verify_admin_executor(lifecycle)
    psql(lifecycle.ADMIN_DB_USER, "BEGIN;\n" + lifecycle.REVOKE_SQL + "\nCOMMIT;\n", tuples_only=False)
    after_state = inspect_privilege_state(lifecycle)
    assessment = lifecycle.require_state_c_privilege(after_state, before_state.get("memberships"))
    workspace = Path(parsed.get("workspace_dir") or "")
    if not workspace.is_absolute():
        raise CorrectionError("Privilege cleanup refused: workspace directory must be absolute.")
    workspace.mkdir(parents=True, exist_ok=True)
    workspace.chmod(0o700)
    payload = {
        "header": lifecycle.REVOKE_HEADER,
        "schema_version": "working-local-privilege-cleanup/v1",
        "working_local_identity": identity,
        "before_raw_acl": before_state.get("raw_acl"),
        "after_raw_acl": after_state.get("raw_acl"),
        "assessment": assessment,
        "executed_at": lifecycle.utc_now(),
        "verification_result": "PRIVILEGE CLEANUP VERIFIED",
        "working_installation_authorized": False,
    }
    artifact = lifecycle.write_private_json(workspace / "working-local-privilege-cleanup.json", payload)
    print("Working-local privilege cleanup independently verified.")
    print("Privilege-cleanup evidence: " + artifact["path"])
    print("Privilege-cleanup evidence SHA-256: " + artifact["sha256"])
    print("Raw ACL restored exactly: " + str(assessment["raw_acl_restored_exactly"]))
    print("Semantic ACL match: " + str(assessment["semantic_acl_match"]))
    if assessment["null_versus_explicit"]:
        print("Residual raw ACL difference: original NULL ACL versus explicit owner-default ACL.")
    return EXIT_REVOKE_VERIFIED


def main(argv=None) -> int:
    try:
        parsed = parse_arguments(sys.argv[1:] if argv is None else argv)
        if parsed["mode"] == "grant":
            return grant_mode(parsed)
        if parsed["mode"] == "revoke":
            return revoke_mode(parsed)
        return validate_only()
    except CorrectionError as error:
        print("PRIVILEGE LIFECYCLE NOT STARTED" if error.exit_code == EXIT_PREREQUISITE else "PRIVILEGE LIFECYCLE FAILED")
        print(str(error))
        return error.exit_code
    except Exception as error:
        lifecycle = load_module("working_local_privilege_lifecycle", SCRIPT_DIR / "working_local_privilege_lifecycle.py")
        if isinstance(error, lifecycle.PrivilegeLifecycleError):
            print("PRIVILEGE LIFECYCLE NOT STARTED")
            print(str(error))
            return EXIT_PREREQUISITE
        raise


if __name__ == "__main__":
    sys.exit(main())
