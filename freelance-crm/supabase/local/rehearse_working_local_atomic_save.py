#!/usr/bin/env python3
"""Fail-closed isolated installer rehearsal for the working-local rollout.

Default execution is validation-only. It does not execute the installer,
inject a failure, or clean up resources.

Successful rehearsal and failure rollback rehearsal require separate explicit
authorization and a verified restored isolated baseline. This tool never
targets the working container and never uses the working-local execution
wrapper.

The approved installer remains unchanged. Failure rehearsal uses a separately
checksummed derivative that injects one deterministic failure before COMMIT.

Exit codes
----------
0  validation-only success
10 authorization or prerequisite failure
20 rehearsal execution failure with independently confirmed rollback
30 rehearsal verification failure, including COMMIT followed by failed verification
40 ambiguous rehearsal outcome
50 successful rehearsal independently verified
60 controlled failure rollback independently verified
"""

from __future__ import annotations

import hashlib
import importlib.util
import json
import os
import re
import secrets
import subprocess
import sys
from pathlib import Path

SCRIPT_DIR = Path(__file__).resolve().parent
RESTORE_PATH = SCRIPT_DIR / "restore_working_local_backup.py"
INSTALLER_PATH = SCRIPT_DIR / "working_local_atomic_save_install.sql"
APPROVED_INSTALLER_SHA256 = "c43e3b4957e53f97cc7314c25c11bfe32c33e5736ee71627498071ff53fdd558"
APPROVED_REVISION_SHA256 = "03077bec155d9b5ec75ef5ea0d5189f6d79f62c7aa4033a8a6ea06067954e683"
SUCCESS_AUTH_HEADER = "WORKING-LOCAL-REHEARSAL-SUCCESS-AUTHORIZATION"
SUCCESS_AUTH_PHRASE = "AUTHORIZE WORKING LOCAL SUCCESSFUL INSTALL REHEARSAL"
FAILURE_AUTH_HEADER = "WORKING-LOCAL-REHEARSAL-FAILURE-AUTHORIZATION"
FAILURE_AUTH_PHRASE = "AUTHORIZE WORKING LOCAL FAILURE ROLLBACK REHEARSAL"
CLEANUP_AUTH_HEADER = "WORKING-LOCAL-REHEARSAL-CLEANUP-AUTHORIZATION"
CLEANUP_AUTH_PHRASE = "AUTHORIZE WORKING LOCAL REHEARSAL CLEANUP"
FAILURE_MARKER = "WORKING_LOCAL_REHEARSAL_INJECTED_FAILURE"
FAILURE_SQLSTATE = "P0001"
INSTALL_TIMEOUT_SECONDS = 300
SUCCESS_APP_PREFIX = "wlrs_"
FAILURE_APP_PREFIX = "wlrf_"
FILE_MODE = 0o600

EXIT_VALIDATION_OK = 0
EXIT_PREREQUISITE = 10
EXIT_EXECUTION_FAILED = 20
EXIT_VERIFY_FAILED = 30
EXIT_AMBIGUOUS = 40
EXIT_SUCCESS_VERIFIED = 50
EXIT_ROLLBACK_VERIFIED = 60

_RESTORE_MODULE = None


class RehearsalError(Exception):
    def __init__(self, message: str, exit_code: int = EXIT_PREREQUISITE):
        super().__init__(message)
        self.exit_code = exit_code


def load_restore():
    global _RESTORE_MODULE
    if _RESTORE_MODULE is None:
        spec = importlib.util.spec_from_file_location("restore_working_local_backup", RESTORE_PATH)
        if spec is None or spec.loader is None:
            raise RehearsalError("The isolated restore module could not be loaded.")
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        _RESTORE_MODULE = module
    return _RESTORE_MODULE


def parse_arguments(argv: list[str]) -> dict[str, str | bool]:
    allowed_flags = {"--validate", "--rehearse-success", "--rehearse-failure", "--cleanup"}
    allowed_options = {
        "--authorization-file", "--final-evidence", "--resource-manifest",
        "--maintenance-window-id", "--privilege-correction-evidence",
        "--revision-evidence", "--revision-authorization",
    }
    forbidden = {
        "--container", "--host", "--database", "--user", "--db", "--target",
        "--rehearsal", "--socket", "-h", "-d", "-U", "-p",
    }
    parsed: dict[str, str | bool] = {
        "mode": "validate",
        "authorization_file": "",
        "final_evidence": "",
        "resource_manifest": "",
        "maintenance_window_id": "",
        "privilege_correction_evidence": "",
        "revision_evidence": "",
        "revision_authorization": "",
    }
    saw = []
    index = 0
    while index < len(argv):
        token = argv[index]
        option = token.split("=", 1)[0]
        if token in forbidden or option in forbidden:
            raise RehearsalError("Rehearsal refused: container, host, database, and user overrides are not accepted.")
        if token in allowed_flags:
            saw.append(token)
            index += 1
            continue
        if option in allowed_options:
            if "=" in token:
                value = token.split("=", 1)[1]
            else:
                index += 1
                if index >= len(argv):
                    raise RehearsalError(f"Rehearsal refused: {option} requires a value.")
                value = argv[index]
            if not value or value.startswith("-"):
                raise RehearsalError(f"Rehearsal refused: {option} requires a value.")
            parsed[option[2:].replace("-", "_")] = value
            index += 1
            continue
        raise RehearsalError("Rehearsal refused: unrecognized argument. Target overrides are not accepted.")
    if len(saw) > 1:
        raise RehearsalError("Rehearsal refused: modes cannot be combined.")
    if saw == ["--rehearse-success"]:
        parsed["mode"] = "success"
    elif saw == ["--rehearse-failure"]:
        parsed["mode"] = "failure"
    elif saw == ["--cleanup"]:
        parsed["mode"] = "cleanup"
    return parsed


def load_revision_module():
    path = Path(__file__).resolve().parent / "installer_revision.py"
    spec = importlib.util.spec_from_file_location("installer_revision", path)
    if spec is None or spec.loader is None:
        raise RehearsalError("The installer revision validator could not be loaded.")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def load_verified_installer_bytes() -> tuple[bytes, str]:
    restore = load_restore()
    if not INSTALLER_PATH.is_file():
        raise RehearsalError("Rehearsal refused: installer file is missing.")
    payload = INSTALLER_PATH.read_bytes()
    checksum = restore.sha256_bytes(payload)
    if checksum == APPROVED_INSTALLER_SHA256:
        return payload, checksum
    revision = load_revision_module()
    try:
        identity = revision.resolve_live_installer_identity(INSTALLER_PATH)
    except revision.InstallerRevisionError as error:
        raise RehearsalError("Rehearsal refused: " + str(error)) from error
    if identity["execution_installer_sha256"] != checksum:
        raise RehearsalError("Rehearsal refused: installer checksum does not match the approved checksum.")
    return payload, checksum


def installation_application_name(prefix: str) -> str:
    name = prefix + secrets.token_hex(16)
    if len(name) > 63:
        raise RehearsalError("Rehearsal refused: installation application_name exceeds the PostgreSQL limit.")
    if not re.fullmatch(r"[A-Za-z0-9_]+", name):
        raise RehearsalError("Rehearsal refused: installation application_name is malformed.")
    return name


def classify_install_result(*, timed_out: bool, interrupted: bool, returncode, stdout: str, stderr: str) -> str:
    combined = f"{stdout}\n{stderr}"
    if timed_out or interrupted or returncode is None:
        return "ambiguous"
    acknowledged_commit = bool(re.search(r"(?m)^COMMIT\s*$", combined))
    saw_error = "ERROR:" in combined
    saw_rollback = bool(re.search(r"(?m)^ROLLBACK\s*$", combined))
    if acknowledged_commit and returncode == 0 and not saw_error and not saw_rollback:
        return "acknowledged_commit"
    if returncode != 0 and saw_error and not acknowledged_commit:
        return "failed_before_commit"
    return "ambiguous"


def installer_process_record(result: dict) -> dict:
    return {
        "installer_returncode": result.get("returncode"),
        "timed_out": bool(result.get("timed_out")),
        "interrupted": bool(result.get("interrupted")),
        "installer_classification": result.get("classification"),
    }


def confirmed_rollback_ready(*, install_classification: str, session_settled: bool, independent_classification: str | None) -> bool:
    restore = load_restore()
    return (
        install_classification == "failed_before_commit"
        and session_settled is True
        and independent_classification == restore.get_verifier().BASELINE_PRESERVED
    )


PROTECTED_SUCCESS_CONTAINER_ID = "b5b75b67af7c677423deda8c05215663b388491fdcc0f40dd39ab1e5b3a0b15f"
PROTECTED_SUCCESS_REHEARSAL_ID = "wlr_20261223T174557Z_4e80450564eb"


def load_rollback_revision_module():
    path = Path(__file__).resolve().parent / "installer_rollback_revision.py"
    spec = importlib.util.spec_from_file_location("installer_rollback_revision", path)
    if spec is None or spec.loader is None:
        raise RehearsalError("The rollback revision validator could not be loaded.")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def build_failure_derivative(installer_bytes: bytes) -> tuple[bytes, str, dict]:
    original_checksum = hashlib.sha256(installer_bytes).hexdigest()
    if original_checksum not in {APPROVED_INSTALLER_SHA256, APPROVED_REVISION_SHA256}:
        raise RehearsalError("Rehearsal refused: original installer checksum changed.")
    if original_checksum == APPROVED_REVISION_SHA256:
        revision = load_revision_module()
        try:
            revision.verify_approved_revision_bytes()
        except revision.InstallerRevisionError as error:
            raise RehearsalError("Rehearsal refused: " + str(error)) from error
    text = installer_bytes.decode("utf-8")
    matches = list(re.finditer(r"(?m)^COMMIT;\s*$", text))
    if len(matches) != 1:
        raise RehearsalError("Rehearsal refused: approved installer COMMIT location is not unique.")
    match = matches[0]
    if text[match.end():].strip():
        raise RehearsalError("Rehearsal refused: approved installer has content after COMMIT.")
    if text.strip().splitlines()[-1].strip() != "COMMIT;":
        raise RehearsalError("Rehearsal refused: approved installer does not end with COMMIT.")
    injection = (
        "DO $rehearsal_fail$\n"
        "BEGIN\n"
        f"  RAISE EXCEPTION '{FAILURE_MARKER}' USING ERRCODE = '{FAILURE_SQLSTATE}';\n"
        "END\n"
        "$rehearsal_fail$;\n"
    )
    derived = text[:match.start()] + injection
    if re.search(r"(?m)^COMMIT;\s*$", derived):
        raise RehearsalError("Rehearsal refused: derived rehearsal SQL still contains COMMIT after injection.")
    if derived.count(FAILURE_MARKER) != 1:
        raise RehearsalError("Rehearsal refused: derived rehearsal SQL does not contain exactly one injected failure.")
    if derived.count("RAISE EXCEPTION") != text.count("RAISE EXCEPTION") + 1:
        raise RehearsalError("Rehearsal refused: derived rehearsal SQL added unexpected application mutations.")
    derived_bytes = derived.encode("utf-8")
    metadata = {
        "original_sha256": original_checksum,
        "derived_sha256": hashlib.sha256(derived_bytes).hexdigest(),
        "injection_marker": FAILURE_MARKER,
        "expected_sqlstate": FAILURE_SQLSTATE,
        "commit_removed": True,
        "injection_count": 1,
        "injection_before_original_commit": True,
    }
    verify_failure_derivative(installer_bytes, derived_bytes, metadata)
    return derived_bytes, metadata["derived_sha256"], metadata


def verify_failure_derivative(original_bytes: bytes, derived_bytes: bytes, metadata: dict) -> None:
    original = original_bytes.decode("utf-8")
    derived = derived_bytes.decode("utf-8")
    if hashlib.sha256(original_bytes).hexdigest() != metadata.get("original_sha256"):
        raise RehearsalError("Rehearsal refused: derivative original checksum does not match.")
    if hashlib.sha256(derived_bytes).hexdigest() != metadata.get("derived_sha256"):
        raise RehearsalError("Rehearsal refused: derivative checksum does not match.")
    if original == derived:
        raise RehearsalError("Rehearsal refused: derivative is identical to the approved installer.")
    if not derived.startswith(original[: original.rfind("COMMIT;")]):
        raise RehearsalError("Rehearsal refused: derivative changed installer bytes before the outer COMMIT.")
    if "COMMIT;" in derived.splitlines()[-8:]:
        raise RehearsalError("Rehearsal refused: derivative still contains COMMIT.")
    if derived.count("BEGIN TRANSACTION ISOLATION LEVEL READ COMMITTED;") != original.count("BEGIN TRANSACTION ISOLATION LEVEL READ COMMITTED;"):
        raise RehearsalError("Rehearsal refused: derivative changed the outer transaction boundary.")
    if derived.count(FAILURE_MARKER) != 1:
        raise RehearsalError("Rehearsal refused: derivative failure marker count is unexpected.")
    original_locks = [line.strip() for line in original.splitlines() if line.startswith("LOCK TABLE ")]
    derived_locks = [line.strip() for line in derived.splitlines() if line.startswith("LOCK TABLE ")]
    if original_locks != derived_locks:
        raise RehearsalError("Rehearsal refused: derivative changed the original lock inventory.")
    if "EXCEPTION WHEN" in derived[derived.find("DO $rehearsal_fail$"):]:
        raise RehearsalError("Rehearsal refused: injected failure is suppressed by an exception handler.")


def rehearsal_execution_command(container: str, application_name: str) -> list[str]:
    restore = load_restore()
    command = restore.rehearsal_psql_command(container, tuples_only=False, application_name=application_name)
    if "--single-transaction" in command:
        raise RehearsalError("Rehearsal refused: execution layer must not wrap the installer in another transaction.")
    command.extend(["-v", "VERBOSITY=verbose"])
    return command


def execute_sql_bytes(container: str, payload: bytes, application_name: str, run=subprocess.run, environ=None) -> dict:
    restore = load_restore()
    restore.refuse_working_or_forbidden_target(container)
    command = rehearsal_execution_command(container, application_name)
    try:
        completed = restore.run_command(
            command,
            run=run,
            timeout=INSTALL_TIMEOUT_SECONDS,
            input_bytes=payload,
            environ=environ,
        )
    except subprocess.TimeoutExpired as error:
        return {
            "timed_out": True,
            "interrupted": False,
            "returncode": None,
            "stdout": restore.sanitize_text(restore.decode_output(error.stdout)),
            "stderr": restore.sanitize_text(restore.decode_output(error.stderr)),
            "classification": "ambiguous",
        }
    except OSError:
        return {
            "timed_out": False,
            "interrupted": True,
            "returncode": None,
            "stdout": "",
            "stderr": "Rehearsal process could not start or was interrupted.",
            "classification": "ambiguous",
        }
    stdout = restore.decode_output(completed.stdout)
    stderr = restore.decode_output(completed.stderr)
    classification = classify_install_result(
        timed_out=False,
        interrupted=False,
        returncode=completed.returncode,
        stdout=stdout,
        stderr=stderr,
    )
    return {
        "timed_out": False,
        "interrupted": False,
        "returncode": completed.returncode,
        "stdout": restore.sanitize_text(stdout),
        "stderr": restore.sanitize_text(stderr),
        "classification": classification,
        "raw_stdout": stdout,
        "raw_stderr": stderr,
    }


def inspect_session(container: str, application_name: str, run=subprocess.run, environ=None) -> dict:
    restore = load_restore()
    if not re.fullmatch(r"[A-Za-z0-9_]+", application_name):
        raise RehearsalError("Rehearsal refused: installation application_name is malformed.")
    sql = f"""
BEGIN TRANSACTION ISOLATION LEVEL READ COMMITTED READ ONLY;
SELECT coalesce(json_agg(json_build_object(
  'pid', pid,
  'application_name', application_name,
  'backend_start', backend_start,
  'state', state
)), '[]'::json)
FROM pg_catalog.pg_stat_activity
WHERE datname = current_database()
  AND application_name = '{application_name}';
ROLLBACK;
"""
    raw = restore.run_rehearsal_sql(container, sql, run=run, environ=environ)
    sessions = json.loads(raw.strip() or "[]")
    return {"settled": len(sessions) == 0, "sessions": sessions}


def load_isolated_baseline():
    restore = load_restore()
    path = Path(__file__).resolve().parent / "isolated_rehearsal_baseline.py"
    spec = importlib.util.spec_from_file_location("isolated_rehearsal_baseline", path)
    if spec is None or spec.loader is None:
        raise RehearsalError("The isolated rehearsal baseline helper could not be loaded.")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def verify_semantic_restored_baseline(container: str, evidence: dict, run=subprocess.run, environ=None) -> dict:
    restore = load_restore()
    pending_like = {
        "baseline_table_manifest": evidence["baseline_table_manifest"],
        "baseline_relation_fingerprints": evidence["baseline_relation_fingerprints"],
        "baseline_application_fingerprint": evidence["baseline_application_fingerprint"],
        "baseline_auth_fingerprint": evidence["baseline_auth_fingerprint"],
        "baseline_storage_fingerprint": evidence["baseline_storage_fingerprint"],
        "baseline_sequence_state": evidence["baseline_sequence_state"],
        "baseline_catalog_snapshot": evidence["baseline_catalog_snapshot"],
        "baseline_catalog_fingerprint": evidence["baseline_catalog_fingerprint"],
        "baseline_data_fingerprint": evidence["baseline_data_fingerprint"],
        "baseline_database_metadata_fingerprint": evidence["baseline_database_metadata_fingerprint"],
        "baseline_extension_inventory": evidence["baseline_extension_inventory"],
        "baseline_extension_fingerprint": evidence["baseline_extension_fingerprint"],
        "evidence_id": evidence["evidence_id"],
        "database_metadata_artifact_path": evidence["database_metadata_artifact_path"],
        "database_metadata_sha256": evidence["database_metadata_sha256"],
        "database_metadata_size_bytes": evidence["database_metadata_size_bytes"],
        "maintenance_window_id": evidence["maintenance_window_id"],
    }
    verifier = restore.get_verifier()
    pending_like["_database_metadata"] = verifier.load_database_metadata_artifact(
        str(evidence["database_metadata_artifact_path"]),
        evidence_id=str(evidence.get("evidence_id") or ""),
        maintenance_window_id=str(evidence.get("maintenance_window_id") or ""),
    )
    try:
        return restore.verify_restored_baseline(container, pending_like, run=run, environ=environ)
    except restore.RestoreError as error:
        raise RehearsalError(str(error), EXIT_VERIFY_FAILED) from error


def capture_isolated_raw_baseline(container: str, resource: dict, run=subprocess.run, environ=None) -> dict:
    restore = load_restore()
    verifier = restore.get_verifier()
    helper = load_isolated_baseline()
    catalog = restore.run_rehearsal_inspection(container, run=run, environ=environ)
    snapshot = verifier.catalog_snapshot_from_inspection(catalog)
    fingerprints = verifier.current_relation_fingerprints(catalog)
    try:
        return helper.bind_isolated_raw_baseline(catalog, snapshot, fingerprints, resource, verifier)
    except helper.IsolatedBaselineError as error:
        raise RehearsalError(str(error), EXIT_VERIFY_FAILED) from error


def classify_restored_state(container: str, evidence: dict, expected: str, session_identity: dict, run=subprocess.run, environ=None) -> dict:
    restore = load_restore()
    verifier = restore.get_verifier()
    catalog = restore.run_rehearsal_inspection(
        container,
        run=run,
        environ=environ,
        application_name=session_identity.get("application_name") or "",
    )
    _, _, bodies = verifier.load_verified_installer()
    result = verifier.classify_inspection(catalog, bodies, evidence, session_identity)
    if result.get("classification") != expected:
        raise RehearsalError(
            f"Rehearsal verification failed: expected {expected}, observed {result.get('classification')}.",
            EXIT_VERIFY_FAILED,
        )
    current_metadata = catalog.get("database_metadata")
    if not isinstance(current_metadata, dict):
        raise RehearsalError("Rehearsal verification failed: database metadata is missing.", EXIT_VERIFY_FAILED)
    if verifier.database_metadata_fingerprint(current_metadata) != evidence.get("baseline_database_metadata_fingerprint"):
        raise RehearsalError(
            "Rehearsal verification failed: database metadata does not match the captured baseline.",
            EXIT_VERIFY_FAILED,
        )
    if (catalog.get("extensions") or []) != evidence.get("baseline_extension_inventory"):
        raise RehearsalError(
            "Rehearsal verification failed: extension inventory does not match the captured baseline.",
            EXIT_VERIFY_FAILED,
        )
    return result


def validate_final_evidence(path_text: str, maintenance_window_id: str) -> dict:
    restore = load_restore()
    if not path_text:
        raise RehearsalError("Rehearsal refused: final backup evidence is required.")
    verifier = restore.get_verifier()
    try:
        payload = verifier.validate_backup_evidence(
            path_text,
            APPROVED_INSTALLER_SHA256,
            maintenance_window_id=maintenance_window_id,
        )
        payload["_evidence_sha256"] = restore.sha256_file(Path(path_text))
        return payload
    except verifier.VerificationError as error:
        raise RehearsalError("Rehearsal refused: " + str(error)) from error


def require_revision_binding(parsed, execution_checksum: str, *, failure: bool = False, resource: dict | None = None) -> dict | None:
    if execution_checksum == APPROVED_INSTALLER_SHA256:
        if parsed.get("revision_evidence") or parsed.get("revision_authorization"):
            raise RehearsalError("Rehearsal refused: revision binding is not accepted for the original installer.")
        return None
    if execution_checksum != APPROVED_REVISION_SHA256:
        raise RehearsalError("Rehearsal refused: installer checksum is not an approved execution identity.")
    if failure:
        rollback = load_rollback_revision_module()
        try:
            return rollback.require_rollback_revision_for_execution(
                str(parsed.get("revision_evidence") or ""),
                str(parsed.get("revision_authorization") or ""),
                resource=resource,
            )
        except rollback.RollbackRevisionError as error:
            raise RehearsalError("Rehearsal refused: " + str(error)) from error
    revision = load_revision_module()
    try:
        return revision.require_revision_for_execution(
            str(parsed.get("revision_evidence") or ""),
            str(parsed.get("revision_authorization") or ""),
        )
    except revision.InstallerRevisionError as error:
        raise RehearsalError("Rehearsal refused: " + str(error)) from error


def refuse_protected_success_instance(resource: dict) -> None:
    if resource.get("container_id") == PROTECTED_SUCCESS_CONTAINER_ID:
        raise RehearsalError("Rehearsal refused: the successfully installed isolated database is protected.")
    if resource.get("rehearsal_id") == PROTECTED_SUCCESS_REHEARSAL_ID:
        raise RehearsalError("Rehearsal refused: the successfully installed isolated database is protected.")
    if resource.get("container") == "supabase_db_freelance-crm-local":
        raise RehearsalError("Rehearsal refused: working-local container is forbidden.")


def write_private_result(manifest_path: str, payload: dict) -> Path | None:
    if not manifest_path:
        return None
    restore = load_restore()
    destination = Path(manifest_path).resolve().with_name(Path(manifest_path).stem + "-rehearsal-result.json")
    if destination.exists() or destination.is_symlink():
        destination = Path(manifest_path).resolve().with_name(
            Path(manifest_path).stem + "-rehearsal-result-" + secrets.token_hex(8) + ".json"
        )
        if destination.exists() or destination.is_symlink():
            raise RehearsalError("Rehearsal refused: rehearsal result overwrite is not allowed.")
    destination.write_text(json.dumps(payload, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    restore.publish_private_file(destination)
    print("Rehearsal result: " + str(destination))
    return destination


def load_privilege_correction():
    path = Path(__file__).resolve().parent / "isolated_privilege_correction.py"
    spec = importlib.util.spec_from_file_location("isolated_privilege_correction", path)
    if spec is None or spec.loader is None:
        raise RehearsalError("The isolated privilege-correction helper could not be loaded.")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def verify_privilege_corrected_baseline(container: str, evidence: dict, privilege_evidence: dict, resource: dict, run=subprocess.run, environ=None) -> dict:
    restore = load_restore()
    verifier = restore.get_verifier()
    helper = load_privilege_correction()
    helper.validate_privilege_evidence_payload(privilege_evidence, resource=resource, backup_evidence=evidence)
    if privilege_evidence.get("pre_grant_semantic_verification") != "RESTORE SEMANTICS VERIFIED":
        raise RehearsalError("Rehearsal refused: original isolated semantic baseline was not verified before the grant.")
    if privilege_evidence.get("pre_grant_baseline_classification") != verifier.BASELINE_PRESERVED:
        raise RehearsalError("Rehearsal refused: original isolated raw baseline was not preserved before the grant.")
    catalog = restore.run_rehearsal_inspection(container, run=run, environ=environ)
    snapshot = verifier.catalog_snapshot_from_inspection(catalog)
    original_snapshot = privilege_evidence.get("original_isolated_catalog_snapshot")
    try:
        helper.snapshots_differ_only_by_authorized_acl(snapshot, original_snapshot)
    except helper.PrivilegeCorrectionError as error:
        raise RehearsalError("Rehearsal refused: " + str(error), EXIT_VERIFY_FAILED) from error
    current_fp = verifier.catalog_fingerprint_from_snapshot(snapshot)
    if current_fp != privilege_evidence.get("corrected_isolated_raw_catalog_fingerprint"):
        raise RehearsalError("Rehearsal refused: corrected isolated catalog fingerprint does not match privilege-correction evidence.", EXIT_VERIFY_FAILED)
    metadata_fp = verifier.database_metadata_fingerprint(catalog.get("database_metadata") or {})
    if metadata_fp != privilege_evidence.get("corrected_isolated_raw_database_metadata_fingerprint"):
        raise RehearsalError("Rehearsal refused: isolated database metadata changed after privilege correction.", EXIT_VERIFY_FAILED)
    return {
        "classification": "PRIVILEGE CORRECTION VERIFIED",
        "corrected_catalog_fingerprint": current_fp,
        "raw_catalog_match_to_pre_grant": False,
    }


def validate_only(run=subprocess.run, environ=None) -> int:
    restore = load_restore()
    restore.reject_connection_overrides(os.environ if environ is None else environ)
    _, checksum = load_verified_installer_bytes()
    restore.verify_local_docker_endpoint(run=run, environ=environ)
    print("Working-local isolated rehearsal validation-only")
    print(f"Installer checksum: {checksum}")
    print(f"Historical installer checksum: {APPROVED_INSTALLER_SHA256}")
    print("Installer rehearsal was not started.")
    print("Validation-only success is not installation authorization.")
    return EXIT_VALIDATION_OK


def rehearse(parsed, *, failure: bool, run=subprocess.run, environ=None) -> int:
    restore = load_restore()
    restore.reject_connection_overrides(os.environ if environ is None else environ)
    installer_bytes, checksum = load_verified_installer_bytes()
    restore.verify_local_docker_endpoint(run=run, environ=environ)
    window = str(parsed.get("maintenance_window_id") or "")
    if not window:
        raise RehearsalError("Rehearsal refused: maintenance-window identifier is required.")
    header = FAILURE_AUTH_HEADER if failure else SUCCESS_AUTH_HEADER
    phrase = FAILURE_AUTH_PHRASE if failure else SUCCESS_AUTH_PHRASE
    restore.validate_authorization(
        str(parsed.get("authorization_file") or ""),
        header,
        phrase,
        window,
        checksum,
    )
    evidence = validate_final_evidence(str(parsed.get("final_evidence") or ""), window)
    manifest = restore.load_resource_manifest(str(parsed.get("resource_manifest") or ""))
    refuse_protected_success_instance(manifest)
    revision_binding = require_revision_binding(parsed, checksum, failure=failure, resource=manifest)
    restore.inspect_rehearsal_container(
        manifest["container"],
        manifest["image_id"],
        manifest["volume"],
        run=run,
        environ=environ,
        expected_rehearsal_id=manifest["rehearsal_id"],
        expected_container_id=manifest["container_id"],
    )
    privilege_path = str(parsed.get("privilege_correction_evidence") or "")
    if privilege_path:
        privilege_helper = load_privilege_correction()
        try:
            privilege_evidence = privilege_helper.validate_privilege_evidence_file(
                privilege_path,
                resource=manifest,
                backup_evidence=evidence,
            )
        except privilege_helper.PrivilegeCorrectionError as error:
            raise RehearsalError("Rehearsal refused: " + str(error)) from error
        verify_privilege_corrected_baseline(
            manifest["container"],
            evidence,
            privilege_evidence,
            manifest,
            run=run,
            environ=environ,
        )
    else:
        verify_semantic_restored_baseline(
            manifest["container"],
            evidence,
            run=run,
            environ=environ,
        )
    isolated_baseline = capture_isolated_raw_baseline(
        manifest["container"],
        manifest,
        run=run,
        environ=environ,
    )
    if failure:
        auth_values = restore.parse_key_value_file(Path(str(parsed.get("authorization_file") or "")), FAILURE_AUTH_HEADER)
        expected_baseline = str(auth_values.get("corrected_baseline_catalog_fingerprint") or "")
        if not expected_baseline or isolated_baseline.get("catalog_fingerprint") != expected_baseline:
            raise RehearsalError("Rehearsal refused: corrected pre-rehearsal baseline binding failed.")
    helper = load_isolated_baseline()
    try:
        isolated_evidence = helper.evidence_for_isolated_instance(evidence, isolated_baseline, manifest)
    except helper.IsolatedBaselineError as error:
        raise RehearsalError(str(error), EXIT_PREREQUISITE) from error
    classify_restored_state(
        manifest["container"],
        isolated_evidence,
        restore.get_verifier().BASELINE_PRESERVED,
        {"application_name": ""},
        run=run,
        environ=environ,
    )
    installer_bytes, checksum = load_verified_installer_bytes()
    if restore.sha256_bytes(installer_bytes) != checksum:
        raise RehearsalError("Rehearsal refused: verified installer bytes no longer match the approved checksum.")
    derived_meta = None
    if failure:
        if checksum != APPROVED_REVISION_SHA256:
            raise RehearsalError("Rehearsal refused: this controlled rollback rehearsal requires the approved revision bytes.")
        if revision_binding is None:
            raise RehearsalError("Rehearsal refused: approved rollback revision binding is required.")
        payload, derived_checksum, derived_meta = build_failure_derivative(installer_bytes)
        application_name = installation_application_name(FAILURE_APP_PREFIX)
        print(f"Failure rehearsal derivative checksum: {derived_checksum}")
        print(f"Injected failure marker: {derived_meta['injection_marker']}")
        auth_values = restore.parse_key_value_file(Path(str(parsed.get("authorization_file") or "")), FAILURE_AUTH_HEADER)
        required_failure = {
            "rehearsal_id": manifest.get("rehearsal_id"),
            "container": manifest.get("container"),
            "container_id": manifest.get("container_id"),
            "volume": manifest.get("volume"),
            "network": manifest.get("network"),
            "derivative_sha256": derived_checksum,
            "revision_evidence_sha256": revision_binding["evidence"].get("_evidence_sha256"),
            "privilege_correction_evidence_sha256": None,
            "working_installation_authorized": "false",
        }
        privilege_path = str(parsed.get("privilege_correction_evidence") or "")
        if privilege_path:
            required_failure["privilege_correction_evidence_sha256"] = restore.sha256_file(Path(privilege_path))
        for key, expected in required_failure.items():
            if str(auth_values.get(key) or "") != str(expected or ""):
                raise RehearsalError("Rehearsal refused: failure authorization binding failed for " + key + ".")
    else:
        payload = installer_bytes
        if restore.sha256_bytes(payload) != checksum:
            raise RehearsalError("Rehearsal refused: installer checksum does not match the approved checksum.")
        if checksum == APPROVED_INSTALLER_SHA256:
            raise RehearsalError("Rehearsal refused: this isolated rehearsal requires the approved revision bytes.")
        if revision_binding is None:
            raise RehearsalError("Rehearsal refused: approved revision binding is required.")
        application_name = installation_application_name(SUCCESS_APP_PREFIX)
    result = execute_sql_bytes(manifest["container"], payload, application_name, run=run, environ=environ)
    session = inspect_session(manifest["container"], application_name, run=run, environ=environ)
    session_identity = {"application_name": application_name}
    diagnostic = {
        "mode": "failure" if failure else "success",
        "application_name": application_name,
        "classification": result.get("classification"),
        "session_settled": session.get("settled"),
        "installer_sha256": checksum,
        "historical_installer_sha256": APPROVED_INSTALLER_SHA256,
        "revision_evidence_sha256": None if revision_binding is None else revision_binding["evidence"].get("_evidence_sha256"),
        "derived": derived_meta,
        "working_installation_authorized": False,
        **installer_process_record(result),
    }
    if result["classification"] == "ambiguous" or session.get("settled") is not True:
        write_private_result(str(parsed.get("resource_manifest") or ""), diagnostic)
        print("Rehearsal outcome is ambiguous.")
        print("Do not retry. Do not recreate or delete the environment automatically.")
        if session.get("settled") is not True:
            print("The original rehearsal session is not confirmed settled.")
        return EXIT_AMBIGUOUS
    if result["classification"] == "failed_before_commit":
        try:
            verification = classify_restored_state(
                manifest["container"],
                isolated_evidence,
                restore.get_verifier().BASELINE_PRESERVED,
                session_identity,
                run=run,
                environ=environ,
            )
        except RehearsalError:
            diagnostic["independent_verification"] = "failed"
            write_private_result(str(parsed.get("resource_manifest") or ""), diagnostic)
            print("Rehearsal outcome is ambiguous.")
            print("Pre-commit failure was not independently verified as a preserved baseline.")
            print("Do not retry. Do not recreate or delete the environment automatically.")
            return EXIT_AMBIGUOUS
        diagnostic["independent_verification"] = verification.get("classification")
        if not confirmed_rollback_ready(
            install_classification=result["classification"],
            session_settled=session.get("settled") is True,
            independent_classification=verification.get("classification"),
        ):
            write_private_result(str(parsed.get("resource_manifest") or ""), diagnostic)
            print("Rehearsal outcome is ambiguous.")
            print("Do not retry.")
            return EXIT_AMBIGUOUS
        if failure:
            combined = f"{result.get('raw_stdout')}\n{result.get('raw_stderr')}"
            if FAILURE_MARKER not in combined:
                raise RehearsalError("Rehearsal verification failed: injected failure was not observed.", EXIT_VERIFY_FAILED)
            if FAILURE_SQLSTATE not in combined and f"SQLSTATE: {FAILURE_SQLSTATE}" not in combined:
                raise RehearsalError("Rehearsal verification failed: expected SQLSTATE was not observed.", EXIT_VERIFY_FAILED)
            write_private_result(str(parsed.get("resource_manifest") or ""), diagnostic)
            print("Controlled failure rollback rehearsal independently verified the original baseline.")
            print("An expected error alone was not treated as rollback proof.")
            return EXIT_ROLLBACK_VERIFIED
        write_private_result(str(parsed.get("resource_manifest") or ""), diagnostic)
        print("Installation rehearsal failed before COMMIT. Rollback was independently verified.")
        print("An ERROR line alone was not treated as rollback proof.")
        print("Working-local installation remains unauthorized.")
        return EXIT_EXECUTION_FAILED
    if result["classification"] != "acknowledged_commit":
        write_private_result(str(parsed.get("resource_manifest") or ""), diagnostic)
        print("Rehearsal outcome is ambiguous.")
        print("Do not retry.")
        return EXIT_AMBIGUOUS
    try:
        verification = classify_restored_state(
            manifest["container"],
            isolated_evidence,
            restore.get_verifier().FINAL_STATE_VERIFIED,
            session_identity,
            run=run,
            environ=environ,
        )
    except RehearsalError:
        diagnostic["classification"] = "commit_verification_failed"
        diagnostic["independent_verification"] = "failed"
        write_private_result(str(parsed.get("resource_manifest") or ""), diagnostic)
        print("COMMIT was acknowledged, but independent post-install verification failed.")
        print("Do not retry. Working-local installation remains unauthorized.")
        return EXIT_VERIFY_FAILED
    diagnostic["independent_verification"] = verification.get("classification")
    write_private_result(str(parsed.get("resource_manifest") or ""), diagnostic)
    print("Successful installation rehearsal independently verified the approved final state.")
    print("A successful SQL process alone was not treated as rehearsal success.")
    print("Working-local installation remains unauthorized.")
    return EXIT_SUCCESS_VERIFIED


def cleanup_mode(parsed, run=subprocess.run, environ=None) -> int:
    restore = load_restore()
    restore.reject_connection_overrides(os.environ if environ is None else environ)
    _, checksum = load_verified_installer_bytes()
    restore.verify_local_docker_endpoint(run=run, environ=environ)
    window = str(parsed.get("maintenance_window_id") or "")
    if not window:
        raise RehearsalError("Rehearsal refused: maintenance-window identifier is required.")
    restore.validate_authorization(
        str(parsed.get("authorization_file") or ""),
        CLEANUP_AUTH_HEADER,
        CLEANUP_AUTH_PHRASE,
        window,
        checksum,
    )
    manifest = restore.load_resource_manifest(str(parsed.get("resource_manifest") or ""))
    restore.cleanup_resources(manifest, run=run, environ=environ)
    print("Authorized rehearsal resource cleanup completed.")
    print("Original backup artifacts and evidence were not deleted.")
    return EXIT_VALIDATION_OK


def main(argv=None, run=subprocess.run, environ=None) -> int:
    restore = load_restore()
    try:
        parsed = parse_arguments(sys.argv[1:] if argv is None else argv)
        if parsed["mode"] == "success":
            return rehearse(parsed, failure=False, run=run, environ=environ)
        if parsed["mode"] == "failure":
            return rehearse(parsed, failure=True, run=run, environ=environ)
        if parsed["mode"] == "cleanup":
            return cleanup_mode(parsed, run=run, environ=environ)
        return validate_only(run=run, environ=environ)
    except RehearsalError as error:
        print("REHEARSAL NOT STARTED" if error.exit_code == EXIT_PREREQUISITE else "REHEARSAL FAILED")
        print(restore.sanitize_text(str(error)))
        return error.exit_code
    except restore.RestoreError as error:
        print("REHEARSAL NOT STARTED" if error.exit_code == restore.EXIT_PREREQUISITE else "REHEARSAL FAILED")
        print(restore.sanitize_text(str(error)))
        return error.exit_code
    except Exception as error:
        verifier = restore.get_verifier()
        if isinstance(error, verifier.VerificationError):
            print("REHEARSAL FAILED")
            print(restore.sanitize_text(str(error)))
            return EXIT_VERIFY_FAILED
        raise


if __name__ == "__main__":
    sys.exit(main())
