#!/usr/bin/env python3
"""Fail-closed isolated privilege correction for storage.migrations MAINTAIN.

Default execution is validation-only. Grant and revoke require separate
authorization and never target the working-local database.
"""

from __future__ import annotations

import importlib.util
import json
import os
import sys
from pathlib import Path

SCRIPT_DIR = Path(__file__).resolve().parent
INSTALLER_PATH = SCRIPT_DIR / "working_local_atomic_save_install.sql"
HELPER_PATH = SCRIPT_DIR / "isolated_privilege_correction.py"
RESTORE_PATH = SCRIPT_DIR / "restore_working_local_backup.py"

EXIT_VALIDATION_OK = 0
EXIT_PREREQUISITE = 10
EXIT_EXECUTION_FAILED = 20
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
        "--authorization-file", "--final-evidence", "--resource-manifest",
        "--maintenance-window-id", "--workspace-dir", "--privilege-evidence",
    }
    parsed = {
        "mode": "validate",
        "authorization_file": "",
        "final_evidence": "",
        "resource_manifest": "",
        "maintenance_window_id": "",
        "workspace_dir": "",
        "privilege_evidence": "",
    }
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


def load_installer_checksum(restore) -> str:
    payload = INSTALLER_PATH.read_bytes()
    checksum = restore.sha256_bytes(payload)
    helper = load_module("isolated_privilege_correction", HELPER_PATH)
    if checksum == helper.APPROVED_INSTALLER_SHA256:
        return checksum
    revision = load_module("installer_revision", SCRIPT_DIR / "installer_revision.py")
    try:
        identity = revision.resolve_live_installer_identity(INSTALLER_PATH)
    except revision.InstallerRevisionError as error:
        raise CorrectionError(str(error)) from error
    if identity["historical_installer_sha256"] != helper.APPROVED_INSTALLER_SHA256:
        raise CorrectionError("Historical installer checksum does not match the approved checksum.")
    return identity["execution_installer_sha256"]


def inspect_privilege_state(restore, container: str) -> dict:
    helper = load_module("isolated_privilege_correction", HELPER_PATH)
    raw = restore.run_rehearsal_sql(container, helper.inspect_sql())
    return json.loads(raw.strip() or "{}")


def pending_fingerprint(evidence: dict) -> str:
    fingerprints = evidence.get("baseline_relation_fingerprints") or {}
    entry = fingerprints.get("storage.migrations") or {}
    fingerprint = entry.get("fingerprint")
    if not fingerprint:
        raise CorrectionError("Backup evidence is missing the storage.migrations fingerprint.")
    return str(fingerprint)


def grant_mode(parsed, run=None, environ=None) -> int:
    restore = load_module("restore_working_local_backup", RESTORE_PATH)
    helper = load_module("isolated_privilege_correction", HELPER_PATH)
    restore.reject_connection_overrides(os.environ if environ is None else environ)
    checksum = load_installer_checksum(restore)
    restore.verify_local_docker_endpoint(run=run or __import__("subprocess").run, environ=environ)
    window = parsed.get("maintenance_window_id") or ""
    if not window:
        raise CorrectionError("Maintenance-window identifier is required.")
    verifier = restore.get_verifier()
    helper = load_module("isolated_privilege_correction", HELPER_PATH)
    evidence = verifier.validate_backup_evidence(
        parsed.get("final_evidence") or "",
        helper.APPROVED_INSTALLER_SHA256,
        maintenance_window_id=window,
    )
    resource = restore.load_resource_manifest(parsed.get("resource_manifest") or "")
    restore.refuse_working_or_forbidden_target(resource["container"])
    restore.verify_isolated_admin_executor(resource)
    auth_path = Path(parsed.get("authorization_file") or "")
    if auth_path.is_symlink() or not auth_path.is_file():
        raise CorrectionError("Privilege correction refused: grant authorization is missing.")
    if (auth_path.stat().st_mode & 0o777) != 0o600:
        raise CorrectionError("Privilege correction refused: grant authorization permissions are not private.")
    values = restore.parse_key_value_file(auth_path, helper.GRANT_AUTH_HEADER)
    helper.validate_grant_authorization(values, resource, evidence, checksum, window)
    helper.refuse_unauthorized_sql(helper.GRANT_SQL, revoke=False)

    rehearse = load_module("rehearse_working_local_atomic_save", SCRIPT_DIR / "rehearse_working_local_atomic_save.py")
    semantic = rehearse.verify_semantic_restored_baseline(resource["container"], evidence)
    if semantic.get("classification") != "RESTORE SEMANTICS VERIFIED":
        raise CorrectionError("Privilege correction refused: original isolated semantic baseline is not verified.", EXIT_VERIFY_FAILED)
    isolated_baseline = rehearse.capture_isolated_raw_baseline(resource["container"], resource)
    isolated_helper = rehearse.load_isolated_baseline()
    isolated_evidence = isolated_helper.evidence_for_isolated_instance(evidence, isolated_baseline, resource)
    catalog = restore.run_rehearsal_inspection(resource["container"])
    _, _, bodies = verifier.load_verified_installer()
    classified = verifier.classify_inspection(catalog, bodies, isolated_evidence, {"application_name": ""})
    if classified.get("classification") != verifier.BASELINE_PRESERVED:
        raise CorrectionError("Privilege correction refused: isolated raw baseline is not preserved.", EXIT_VERIFY_FAILED)

    before_state = inspect_privilege_state(restore, resource["container"])
    helper.require_pre_grant_state(before_state, pending_fingerprint(evidence))
    before_snapshot = verifier.catalog_snapshot_from_inspection(catalog)
    before_catalog_fp = isolated_baseline["catalog_fingerprint"]
    before_metadata_fp = isolated_baseline["database_metadata_fingerprint"]
    before_relations = isolated_baseline["relation_fingerprints"]
    before_sequences = isolated_baseline["sequence_state"]
    before_extensions = isolated_baseline["extension_inventory"]

    restore.run_isolated_admin_sql(resource, "BEGIN;\n" + helper.GRANT_SQL + "\nCOMMIT;\n", tuples_only=False)

    after_state = inspect_privilege_state(restore, resource["container"])
    helper.require_post_grant_state(after_state, before_state)
    after_catalog = restore.run_rehearsal_inspection(resource["container"])
    after_snapshot = verifier.catalog_snapshot_from_inspection(after_catalog)
    delta = helper.snapshots_differ_only_by_authorized_acl(after_snapshot, before_snapshot)
    after_baseline = rehearse.capture_isolated_raw_baseline(resource["container"], resource)
    if after_baseline["relation_fingerprints"] != before_relations:
        raise CorrectionError("Privilege correction verification failed: relation fingerprints changed.", EXIT_VERIFY_FAILED)
    if after_baseline["sequence_state"] != before_sequences:
        raise CorrectionError("Privilege correction verification failed: sequence state changed.", EXIT_VERIFY_FAILED)
    if after_baseline["database_metadata_fingerprint"] != before_metadata_fp:
        raise CorrectionError("Privilege correction verification failed: database metadata changed.", EXIT_VERIFY_FAILED)
    if after_baseline["extension_inventory"] != before_extensions:
        raise CorrectionError("Privilege correction verification failed: extension inventory changed.", EXIT_VERIFY_FAILED)
    if after_baseline["catalog_fingerprint"] == before_catalog_fp:
        raise CorrectionError("Privilege correction verification failed: corrected catalog was reported as an exact pre-grant match.", EXIT_VERIFY_FAILED)

    workspace = restore.validate_workspace(parsed.get("workspace_dir") or "")
    restore.ensure_private_directory(workspace)
    payload = {
        "header": helper.HEADER,
        "schema_version": helper.SCHEMA_VERSION,
        "evidence_id": evidence["evidence_id"],
        "maintenance_window_id": window,
        "backup_evidence_sha256": evidence.get("_evidence_sha256"),
        "installer_sha256": helper.APPROVED_INSTALLER_SHA256,
        "execution_installer_sha256": checksum,
        "isolated_identity": isolated_baseline["identity"],
        "original_isolated_raw_catalog_fingerprint": before_catalog_fp,
        "original_isolated_raw_database_metadata_fingerprint": before_metadata_fp,
        "corrected_isolated_raw_catalog_fingerprint": after_baseline["catalog_fingerprint"],
        "corrected_isolated_raw_database_metadata_fingerprint": after_baseline["database_metadata_fingerprint"],
        "original_raw_acl": before_state.get("raw_acl"),
        "corrected_raw_acl": after_state.get("raw_acl"),
        "authorized_acl_delta": delta,
        "original_isolated_catalog_snapshot": before_snapshot,
        "corrected_isolated_catalog_snapshot": after_snapshot,
        "pre_grant_semantic_verification": semantic.get("classification"),
        "pre_grant_baseline_classification": classified.get("classification"),
        "executed_at": helper.utc_now(),
        "verification_result": "PRIVILEGE CORRECTION VERIFIED",
        "raw_catalog_match_to_pre_grant": False,
        "working_local_privilege_changed": False,
    }
    artifact = helper.write_private_json(
        workspace / (evidence["evidence_id"] + "-isolated-privilege-correction.json"),
        payload,
    )
    helper.validate_privilege_evidence_file(artifact["path"], artifact["sha256"], resource=resource, backup_evidence=evidence)
    print("Isolated privilege correction independently verified.")
    print("Privilege-correction evidence: " + artifact["path"])
    print("Privilege-correction evidence SHA-256: " + artifact["sha256"])
    print("Corrected isolated catalog fingerprint: " + after_baseline["catalog_fingerprint"])
    print("The corrected catalog is not an exact match to the pre-grant catalog.")
    print("Working-local privileges were not modified.")
    return EXIT_GRANT_VERIFIED


def revoke_mode(parsed) -> int:
    restore = load_module("restore_working_local_backup", RESTORE_PATH)
    helper = load_module("isolated_privilege_correction", HELPER_PATH)
    restore.reject_connection_overrides(os.environ)
    checksum = load_installer_checksum(restore)
    restore.verify_local_docker_endpoint()
    window = parsed.get("maintenance_window_id") or ""
    verifier = restore.get_verifier()
    helper = load_module("isolated_privilege_correction", HELPER_PATH)
    evidence = verifier.validate_backup_evidence(
        parsed.get("final_evidence") or "",
        helper.APPROVED_INSTALLER_SHA256,
        maintenance_window_id=window,
    )
    resource = restore.load_resource_manifest(parsed.get("resource_manifest") or "")
    restore.refuse_working_or_forbidden_target(resource["container"])
    restore.verify_isolated_admin_executor(resource)
    auth_path = Path(parsed.get("authorization_file") or "")
    if auth_path.is_symlink() or not auth_path.is_file():
        raise CorrectionError("Privilege cleanup refused: revoke authorization is missing.")
    if (auth_path.stat().st_mode & 0o777) != 0o600:
        raise CorrectionError("Privilege cleanup refused: revoke authorization permissions are not private.")
    values = restore.parse_key_value_file(auth_path, helper.REVOKE_AUTH_HEADER)
    helper.validate_revoke_authorization(values, resource, evidence, checksum, window)
    helper.refuse_unauthorized_sql(helper.REVOKE_SQL, revoke=True)
    privilege_evidence = helper.validate_privilege_evidence_file(
        parsed.get("privilege_evidence") or "",
        resource=resource,
        backup_evidence=evidence,
    )
    before_state = inspect_privilege_state(restore, resource["container"])
    if before_state.get("maintain") is not True:
        raise CorrectionError("Privilege cleanup refused: postgres does not currently have MAINTAIN.", EXIT_VERIFY_FAILED)
    restore.run_isolated_admin_sql(resource, "BEGIN;\n" + helper.REVOKE_SQL + "\nCOMMIT;\n", tuples_only=False)
    after_state = inspect_privilege_state(restore, resource["container"])
    if after_state.get("maintain") is not False:
        raise CorrectionError("Privilege cleanup verification failed: postgres still has MAINTAIN.", EXIT_VERIFY_FAILED)
    for privilege in ("insert", "update", "delete", "truncate"):
        if after_state.get(privilege) is not False:
            raise CorrectionError("Privilege cleanup verification failed: unexpected " + privilege.upper() + " privilege remains.", EXIT_VERIFY_FAILED)
    if after_state.get("memberships") != before_state.get("memberships"):
        raise CorrectionError("Privilege cleanup verification failed: role memberships changed.", EXIT_VERIFY_FAILED)
    if after_state.get("owner") != helper.AUTHORIZED_OWNER:
        raise CorrectionError("Privilege cleanup verification failed: table ownership changed.", EXIT_VERIFY_FAILED)
    if after_state.get("fingerprint") != before_state.get("fingerprint"):
        raise CorrectionError("Privilege cleanup verification failed: storage.migrations data changed.", EXIT_VERIFY_FAILED)
    assessment = helper.cleanup_acl_assessment(privilege_evidence.get("original_raw_acl"), after_state.get("raw_acl"))
    workspace = restore.validate_workspace(parsed.get("workspace_dir") or "")
    restore.ensure_private_directory(workspace)
    payload = {
        "header": "WORKING-LOCAL-ISOLATED-PRIVILEGE-CLEANUP",
        "schema_version": "working-local-isolated-privilege-cleanup/v1",
        "evidence_id": evidence["evidence_id"],
        "maintenance_window_id": window,
        "installer_sha256": checksum,
        "privilege_correction_sha256": privilege_evidence.get("_evidence_sha256"),
        "before_raw_acl": before_state.get("raw_acl"),
        "after_raw_acl": after_state.get("raw_acl"),
        "assessment": assessment,
        "executed_at": helper.utc_now(),
        "verification_result": "PRIVILEGE CLEANUP VERIFIED",
        "working_local_privilege_changed": False,
    }
    artifact = helper.write_private_json(
        workspace / (evidence["evidence_id"] + "-isolated-privilege-cleanup.json"),
        payload,
    )
    print("Isolated privilege cleanup independently verified.")
    print("Privilege-cleanup evidence: " + artifact["path"])
    print("Privilege-cleanup evidence SHA-256: " + artifact["sha256"])
    print("Raw ACL restored exactly: " + str(assessment["raw_acl_restored_exactly"]))
    print("Semantic ACL match: " + str(assessment["semantic_acl_match"]))
    if assessment["null_versus_explicit"]:
        print("Residual raw ACL difference: original NULL ACL versus explicit owner-default ACL.")
    return EXIT_REVOKE_VERIFIED


def validate_only() -> int:
    restore = load_module("restore_working_local_backup", RESTORE_PATH)
    checksum = load_installer_checksum(restore)
    restore.verify_local_docker_endpoint()
    print("Working-local isolated privilege-correction validation-only")
    print("Installer checksum: " + checksum)
    print("Privilege correction was not started.")
    return EXIT_VALIDATION_OK


def main(argv=None) -> int:
    restore = load_module("restore_working_local_backup", RESTORE_PATH)
    helper = load_module("isolated_privilege_correction", HELPER_PATH)
    try:
        parsed = parse_arguments(sys.argv[1:] if argv is None else argv)
        if parsed["mode"] == "grant":
            return grant_mode(parsed)
        if parsed["mode"] == "revoke":
            return revoke_mode(parsed)
        return validate_only()
    except CorrectionError as error:
        print("PRIVILEGE CORRECTION NOT STARTED" if error.exit_code == EXIT_PREREQUISITE else "PRIVILEGE CORRECTION FAILED")
        print(restore.sanitize_text(str(error)))
        return error.exit_code
    except helper.PrivilegeCorrectionError as error:
        print("PRIVILEGE CORRECTION FAILED")
        print(restore.sanitize_text(str(error)))
        return EXIT_VERIFY_FAILED
    except restore.RestoreError as error:
        print("PRIVILEGE CORRECTION NOT STARTED" if error.exit_code == restore.EXIT_PREREQUISITE else "PRIVILEGE CORRECTION FAILED")
        print(restore.sanitize_text(str(error)))
        return error.exit_code


if __name__ == "__main__":
    sys.exit(main())
