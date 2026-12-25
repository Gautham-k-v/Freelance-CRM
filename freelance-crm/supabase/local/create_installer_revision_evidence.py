#!/usr/bin/env python3
"""Create private installer-revision authorization and evidence artifacts.

This tool binds only the exact approved R1-to-R2 revision. It does not
execute the installer, authorize working-local installation, or rewrite
historical evidence.
"""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

SCRIPT_DIR = Path(__file__).resolve().parent
sys.path.insert(0, str(SCRIPT_DIR))

import installer_revision as revision


def parse_arguments(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="Create exact installer revision authorization and evidence.")
    parser.add_argument("--workspace-dir", required=True)
    parser.add_argument("--authorization-out", required=True)
    parser.add_argument("--evidence-out", required=True)
    parser.add_argument("--regression-results", required=True)
    return parser.parse_args(argv)


def authorization_text() -> str:
    lines = [
        revision.AUTH_HEADER,
        "original_installer_sha256=" + revision.HISTORICAL_INSTALLER_SHA256,
        "approved_revision_sha256=" + revision.APPROVED_REVISION_SHA256,
        "backup_id=" + revision.BACKUP_ID,
        "maintenance_window_id=" + revision.MAINTENANCE_WINDOW_ID,
        "rehearsal_id=" + revision.REHEARSAL_ID,
        "container=" + revision.CONTAINER,
        "container_id=" + revision.CONTAINER_ID,
        "volume=" + revision.VOLUME,
        "network=" + revision.NETWORK,
        "final_evidence_sha256=" + revision.FINAL_EVIDENCE_SHA256,
        "privilege_correction_sha256=" + revision.PRIVILEGE_EVIDENCE_SHA256,
        "authorization_phrase=" + revision.AUTH_PHRASE,
        "working_installation_authorized=false",
    ]
    return "\n".join(lines) + "\n"


def main(argv: list[str] | None = None) -> int:
    parsed = parse_arguments(sys.argv[1:] if argv is None else argv)
    workspace = Path(parsed.workspace_dir)
    if not workspace.is_absolute():
        raise revision.InstallerRevisionError("Workspace directory must be an absolute path.")
    workspace.mkdir(parents=True, exist_ok=True)
    workspace.chmod(0o700)
    revision.wrapper_still_requires_historical_checksum()
    bytes_report = revision.verify_approved_revision_bytes()
    artifacts = revision.historical_artifact_hashes()
    final_evidence = artifacts["final_evidence"]
    regression = json.loads(Path(parsed.regression_results).read_text(encoding="utf-8"))
    if not isinstance(regression, dict) or regression.get("all_applicable_passed") is not True:
        raise revision.InstallerRevisionError("Revision evidence requires passing regression results.")
    auth_path = Path(parsed.authorization_out)
    evidence_path = Path(parsed.evidence_out)
    auth_artifact = revision.write_private_text(auth_path, authorization_text())
    authorization = revision.validate_revision_authorization(str(auth_path))
    payload = {
        "schema_version": revision.SCHEMA_VERSION,
        "header": revision.HEADER,
        "original_installer_sha256": revision.HISTORICAL_INSTALLER_SHA256,
        "approved_revision_sha256": revision.APPROVED_REVISION_SHA256,
        "original_copy_sha256": bytes_report["original_copy_sha256"],
        "candidate_copy_sha256": bytes_report["candidate_copy_sha256"],
        "approved_sql_diff": bytes_report["approved_sql_diff"],
        "approved_sql_diff_sha256": bytes_report["approved_sql_diff_sha256"],
        "backup_id": revision.BACKUP_ID,
        "maintenance_window_id": revision.MAINTENANCE_WINDOW_ID,
        "database_backup_sha256": revision.DUMP_SHA256,
        "role_ownership_sha256": revision.ROLES_SHA256,
        "database_metadata_sha256": revision.METADATA_SHA256,
        "pending_manifest_sha256": revision.PENDING_SHA256,
        "final_evidence_sha256": revision.FINAL_EVIDENCE_SHA256,
        "semantic_evidence_sha256": revision.SEMANTIC_EVIDENCE_SHA256,
        "working_local_catalog_fingerprint": revision.WORKING_CATALOG_FINGERPRINT,
        "working_local_metadata_fingerprint": revision.WORKING_METADATA_FINGERPRINT,
        "relation_fingerprints": final_evidence["baseline_relation_fingerprints"],
        "sequence_state": final_evidence["baseline_sequence_state"],
        "extension_inventory": final_evidence["baseline_extension_inventory"],
        "privilege_correction_sha256": revision.PRIVILEGE_EVIDENCE_SHA256,
        "isolated_identity": revision.isolated_identity(),
        "verified_at": revision.utc_now(),
        "regression_results": regression,
        "authorization_path": auth_artifact["path"],
        "authorization_sha256": authorization["_authorization_sha256"],
        "working_installation_authorized": False,
        "historical_evidence_rewritten": False,
        "isolated_rehearsal_authorized": True,
    }
    artifact = revision.write_private_json(evidence_path, payload)
    revision.validate_revision_evidence_file(artifact["path"], artifact["sha256"], authorization=authorization)
    print("Installer revision authorization: " + auth_artifact["path"])
    print("Installer revision authorization SHA-256: " + auth_artifact["sha256"])
    print("Installer revision evidence: " + artifact["path"])
    print("Installer revision evidence SHA-256: " + artifact["sha256"])
    print("Working-local installation remains unauthorized.")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except revision.InstallerRevisionError as error:
        print("REVISION EVIDENCE NOT CREATED")
        print(str(error))
        sys.exit(10)
