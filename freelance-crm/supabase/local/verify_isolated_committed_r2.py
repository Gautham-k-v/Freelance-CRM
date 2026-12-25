#!/usr/bin/env python3
"""Read-only independent verification of the already committed isolated R2 installation.

This tool never executes installer SQL, never restores a database, and never
targets the working-local container. It classifies the isolated rehearsal
database against the saved corrected pre-install baseline.
"""

from __future__ import annotations

import hashlib
import importlib.util
import json
import os
import sys
from datetime import datetime, timezone
from pathlib import Path

SCRIPT_DIR = Path(__file__).resolve().parent
RESTORE_PATH = SCRIPT_DIR / "restore_working_local_backup.py"
REVISION_PATH = SCRIPT_DIR / "installer_revision.py"
BASELINE_HELPER_PATH = SCRIPT_DIR / "isolated_rehearsal_baseline.py"

BACKUP_ID = "wlb_20261223T173833Z_12139d0c697d10f9"
REHEARSAL_ID = "wlr_20261223T174557Z_4e80450564eb"
MAINTENANCE_WINDOW_ID = "wlmw_20261223T173608Z_86e8890d454d316c"
APPLICATION_NAME = "wlrs_a47f8e371452103a90e948a70eb04915"
BACKEND_PID = "13496"
R1 = "c43e3b4957e53f97cc7314c25c11bfe32c33e5736ee71627498071ff53fdd558"
R2 = "03077bec155d9b5ec75ef5ea0d5189f6d79f62c7aa4033a8a6ea06067954e683"
PREINSTALL_CATALOG = "9bd1376475298e5fc5d1caa4bec645914a47fab015c626e3c791a1c64fcfbf3e"
PREINSTALL_METADATA = "c972a67efd439531bed5a1f973f038938633b84b41357439031609918ed33ca2"
FINAL_EVIDENCE_SHA256 = "06304516cf321b2d4c5d58994578060ec0bd99ec42152bccb87b49e3c34e362d"
REVISION_EVIDENCE_SHA256 = "e96805c86224b54afc453d2ae736fbf8eabe6daed340271d235f096bb2426887"
RESULT_SHA256 = "47167deeafc07c29ada1ecf7417b72881b7d9cc57565e3046df6bfc4ae2222ba"
LOG_SHA256 = "23d336a5d4b245247e58222f7f895f908c8f52eb500f7835f8231912e5e39885"
BASELINE_SHA256 = "a62ba30b0b605f385b17edd2bf570cdc402dcebf9add806f9dce5049412dc498"
FILE_MODE = 0o600

PREINSTALL_BASELINE_PATH = Path(
    "/Users/gautham/FreelanceCRM-working-local-rehearsals/"
    "installer-revision-" + BACKUP_ID + "/"
    + REHEARSAL_ID + "-r2-pre-rehearsal-baseline.json"
)
RESULT_PATH = Path(
    "/Users/gautham/FreelanceCRM-working-local-rehearsals/"
    "restore-retry-" + BACKUP_ID + "/"
    + REHEARSAL_ID + "-resources-rehearsal-result-1e1f72f9387cd896.json"
)
LOG_PATH = Path(
    "/Users/gautham/FreelanceCRM-working-local-rehearsals/"
    "installer-revision-" + BACKUP_ID + "/"
    "success-rehearsal-" + REHEARSAL_ID + "-r2.log"
)
FINAL_EVIDENCE_PATH = Path(
    "/Users/gautham/FreelanceCRM-working-local-rehearsals/"
    "finalize-" + BACKUP_ID + "/" + BACKUP_ID + "-backup-evidence.json"
)
REVISION_EVIDENCE_PATH = Path(
    "/Users/gautham/FreelanceCRM-working-local-rehearsals/"
    "installer-revision-" + BACKUP_ID + "/"
    + BACKUP_ID + "-installer-revision.json"
)
RESOURCE_MANIFEST_PATH = Path(
    "/Users/gautham/FreelanceCRM-working-local-rehearsals/"
    "restore-retry-" + BACKUP_ID + "/" + REHEARSAL_ID + "-resources.json"
)

EXIT_VERIFIED = 0
EXIT_PREREQUISITE = 10
EXIT_UNEXPECTED = 30


class IsolatedVerifyError(Exception):
    def __init__(self, message: str, exit_code: int = EXIT_PREREQUISITE):
        super().__init__(message)
        self.exit_code = exit_code


def load_module(name: str, path: Path):
    spec = importlib.util.spec_from_file_location(name, path)
    if spec is None or spec.loader is None:
        raise IsolatedVerifyError(path.name + " could not be loaded.")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def utc_now() -> str:
    return datetime.now(timezone.utc).replace(microsecond=0).isoformat()


def parse_arguments(argv: list[str]) -> dict[str, str]:
    allowed = {
        "--final-evidence",
        "--resource-manifest",
        "--preinstall-baseline",
        "--revision-evidence",
        "--revision-authorization",
        "--maintenance-window-id",
        "--regression-results",
        "--evidence-out",
    }
    forbidden = {
        "--container", "--host", "--database", "--user", "--db", "--target",
        "--rehearse-success", "--rehearse-failure", "--cleanup", "--install",
    }
    parsed = {key[2:].replace("-", "_"): "" for key in allowed}
    index = 0
    while index < len(argv):
        token = argv[index]
        option = token.split("=", 1)[0]
        if token in forbidden or option in forbidden:
            raise IsolatedVerifyError("Verification refused: installer execution and target overrides are not accepted.")
        if option not in allowed:
            raise IsolatedVerifyError("Verification refused: unrecognized argument.")
        if "=" in token:
            value = token.split("=", 1)[1]
        else:
            index += 1
            if index >= len(argv):
                raise IsolatedVerifyError(option + " requires a value.")
            value = argv[index]
        if not value or value.startswith("-"):
            raise IsolatedVerifyError(option + " requires a value.")
        parsed[option[2:].replace("-", "_")] = value
        index += 1
    required = (
        "final_evidence",
        "resource_manifest",
        "preinstall_baseline",
        "revision_evidence",
        "revision_authorization",
        "maintenance_window_id",
    )
    missing = [name for name in required if not parsed.get(name)]
    if missing:
        raise IsolatedVerifyError("Verification refused: missing " + ", ".join(missing) + ".")
    return parsed


def require_hash(path: Path, expected: str, label: str) -> None:
    if path.is_symlink() or not path.is_file():
        raise IsolatedVerifyError(label + " is missing.")
    actual = sha256_file(path)
    if actual != expected:
        raise IsolatedVerifyError(label + " hash mismatch.")


def write_private_json(path: Path, payload: dict) -> dict:
    if path.exists() or path.is_symlink():
        raise IsolatedVerifyError("Verification evidence overwrite is not allowed.")
    path.parent.mkdir(parents=True, exist_ok=True)
    os.chmod(path.parent, 0o700)
    encoded = json.dumps(payload, indent=2, sort_keys=True) + "\n"
    path.write_text(encoded, encoding="utf-8")
    os.chmod(path, FILE_MODE)
    return {"path": str(path), "sha256": sha256_file(path)}


def verify(parsed: dict[str, str]) -> tuple[int, dict]:
    restore = load_module("restore_working_local_backup", RESTORE_PATH)
    revision = load_module("installer_revision", REVISION_PATH)
    helper = load_module("isolated_rehearsal_baseline", BASELINE_HELPER_PATH)
    verifier = restore.get_verifier()

    restore.reject_connection_overrides(os.environ)
    restore.verify_local_docker_endpoint()
    if parsed["maintenance_window_id"] != MAINTENANCE_WINDOW_ID:
        raise IsolatedVerifyError("Verification refused: maintenance window is unexpected.")
    if Path(parsed["final_evidence"]).resolve() != FINAL_EVIDENCE_PATH.resolve():
        raise IsolatedVerifyError("Verification refused: final evidence path is unexpected.")
    if Path(parsed["resource_manifest"]).resolve() != RESOURCE_MANIFEST_PATH.resolve():
        raise IsolatedVerifyError("Verification refused: resource manifest path is unexpected.")
    if Path(parsed["preinstall_baseline"]).resolve() != PREINSTALL_BASELINE_PATH.resolve():
        raise IsolatedVerifyError("Verification refused: pre-install baseline path is unexpected.")
    if Path(parsed["revision_evidence"]).resolve() != REVISION_EVIDENCE_PATH.resolve():
        raise IsolatedVerifyError("Verification refused: revision evidence path is unexpected.")

    require_hash(FINAL_EVIDENCE_PATH, FINAL_EVIDENCE_SHA256, "Original final evidence")
    require_hash(REVISION_EVIDENCE_PATH, REVISION_EVIDENCE_SHA256, "Installer revision evidence")
    require_hash(RESULT_PATH, RESULT_SHA256, "Original rehearsal result")
    require_hash(LOG_PATH, LOG_SHA256, "Original rehearsal log")
    require_hash(PREINSTALL_BASELINE_PATH, BASELINE_SHA256, "Corrected pre-install baseline")

    live_checksum = sha256_file(SCRIPT_DIR / "working_local_atomic_save_install.sql")
    if live_checksum != R2:
        raise IsolatedVerifyError("Live installer bytes do not match the approved R2 checksum.")
    identity = revision.resolve_live_installer_identity(SCRIPT_DIR / "working_local_atomic_save_install.sql")
    if identity["historical_installer_sha256"] != R1 or identity["execution_installer_sha256"] != R2:
        raise IsolatedVerifyError("Installer revision identity is unexpected.")
    revision.require_revision_for_execution(
        parsed["revision_evidence"],
        parsed["revision_authorization"],
    )

    evidence = verifier.validate_backup_evidence(
        parsed["final_evidence"],
        R1,
        expected_sha256=FINAL_EVIDENCE_SHA256,
        maintenance_window_id=MAINTENANCE_WINDOW_ID,
    )
    resource = restore.load_resource_manifest(parsed["resource_manifest"])
    restore.refuse_working_or_forbidden_target(resource["container"])
    identity = restore.inspect_rehearsal_container(
        resource["container"],
        str(resource.get("image_id") or ""),
        str(resource.get("volume") or ""),
        expected_rehearsal_id=str(resource.get("rehearsal_id") or ""),
        expected_container_id=str(resource.get("container_id") or ""),
    )
    if identity.get("container_id") != revision.CONTAINER_ID:
        raise IsolatedVerifyError("Isolated container identity is unexpected.")
    network_info = restore.docker_json(["docker", "network", "inspect", resource["network"]])
    if not network_info:
        raise IsolatedVerifyError("Isolated network identity could not be verified.")
    network = network_info[0]
    if str(network.get("Id") or "") != revision.NETWORK_ID or network.get("Internal") is not True:
        raise IsolatedVerifyError("Isolated network identity is unexpected.")
    network_labels = network.get("Labels") or {}
    if network_labels.get("freelance.crm.rehearsal") != "owned":
        raise IsolatedVerifyError("Isolated network ownership label is missing.")
    if network_labels.get("freelance.crm.rehearsal.id") != REHEARSAL_ID:
        raise IsolatedVerifyError("Isolated network rehearsal identifier is unexpected.")
    if resource.get("network_id") != revision.NETWORK_ID:
        raise IsolatedVerifyError("Isolated network identity is unexpected.")

    baseline = json.loads(PREINSTALL_BASELINE_PATH.read_text(encoding="utf-8"))
    helper.require_same_instance(baseline, resource)
    if baseline.get("catalog_fingerprint") != PREINSTALL_CATALOG:
        raise IsolatedVerifyError("Saved pre-install catalog fingerprint is unexpected.")
    if baseline.get("database_metadata_fingerprint") != PREINSTALL_METADATA:
        raise IsolatedVerifyError("Saved pre-install metadata fingerprint is unexpected.")
    snapshot_fp = verifier.catalog_fingerprint_from_snapshot(baseline.get("catalog_snapshot") or {})
    if snapshot_fp != PREINSTALL_CATALOG:
        raise IsolatedVerifyError("Saved pre-install catalog snapshot does not match the required fingerprint.")

    isolated_evidence = helper.evidence_for_isolated_instance(evidence, baseline, resource)
    catalog = restore.run_rehearsal_inspection(
        resource["container"],
        application_name=APPLICATION_NAME,
    )
    _, _, bodies = verifier.load_verified_installer()
    session_identity = {
        "application_name": APPLICATION_NAME,
        "backend_pid": BACKEND_PID,
    }
    result = verifier.classify_inspection(catalog, bodies, isolated_evidence, session_identity)
    current_snapshot = verifier.catalog_snapshot_from_inspection(catalog)
    current_catalog_fp = verifier.catalog_fingerprint_from_snapshot(current_snapshot)
    current_metadata = catalog.get("database_metadata")
    current_metadata_fp = (
        verifier.database_metadata_fingerprint(current_metadata)
        if isinstance(current_metadata, dict)
        else ""
    )
    payload = {
        "classification": result.get("classification"),
        "checks": result.get("checks"),
        "findings": result.get("findings"),
        "current_catalog_fingerprint": current_catalog_fp,
        "current_metadata_fingerprint": current_metadata_fp,
        "preinstall_catalog_fingerprint": PREINSTALL_CATALOG,
        "preinstall_metadata_fingerprint": PREINSTALL_METADATA,
        "profile_fk": catalog.get("profile_fk"),
        "profile_fk_count": catalog.get("profile_fk_count"),
        "profile_fk_named_count": catalog.get("profile_fk_named_count"),
        "auth_fk": catalog.get("auth_fk"),
        "install_sessions": catalog.get("install_sessions") or [],
        "relation_fingerprints": verifier.current_relation_fingerprints(catalog),
        "sequence_state": isolated_evidence.get("baseline_sequence_state"),
        "current_sequence_state": {
            f"{row.get('schema')}.{row.get('name')}": {
                "last_value": int(row.get("last_value")) if row.get("last_value") is not None else None,
                "is_called": row.get("is_called"),
            }
            for row in catalog.get("sequences") or []
        },
        "extension_inventory": catalog.get("extensions") or [],
        "historical_rehearsal_exit_code": 30,
        "installer_reexecuted": False,
        "working_installation_authorized": False,
        "verified_at": utc_now(),
        "verifier_sha256": sha256_file(SCRIPT_DIR / "verify_working_local_atomic_save_postinstall.py"),
        "isolated_verify_sha256": sha256_file(Path(__file__)),
    }
    print(verifier.render_report(result))
    print("Saved pre-install catalog fingerprint: " + PREINSTALL_CATALOG)
    print("Current isolated catalog fingerprint: " + current_catalog_fp)
    print("Current isolated metadata fingerprint: " + current_metadata_fp)
    print("Historical rehearsal exit code remains 30.")
    print("The installer was not re-executed.")

    if parsed.get("evidence_out"):
        regression = {}
        if parsed.get("regression_results"):
            regression_path = Path(parsed["regression_results"])
            if not regression_path.is_file():
                raise IsolatedVerifyError("Regression results artifact is missing.")
            regression = json.loads(regression_path.read_text(encoding="utf-8"))
        evidence_payload = {
            "schema_version": "working-local-isolated-post-rehearsal-verification/v1",
            "header": "WORKING-LOCAL-ISOLATED-POST-REHEARSAL-VERIFICATION",
            "backup_id": BACKUP_ID,
            "maintenance_window_id": MAINTENANCE_WINDOW_ID,
            "rehearsal_id": REHEARSAL_ID,
            "original_rehearsal_result_sha256": RESULT_SHA256,
            "original_rehearsal_log_sha256": LOG_SHA256,
            "historical_rehearsal_exit_code": 30,
            "r2_installer_sha256": R2,
            "historical_installer_sha256": R1,
            "revision_evidence_sha256": REVISION_EVIDENCE_SHA256,
            "backup_evidence_sha256": FINAL_EVIDENCE_SHA256,
            "isolated_identity": baseline.get("identity"),
            "preinstall_baseline_sha256": BASELINE_SHA256,
            "preinstall_catalog_fingerprint": PREINSTALL_CATALOG,
            "preinstall_metadata_fingerprint": PREINSTALL_METADATA,
            "final_catalog_fingerprint": current_catalog_fp,
            "final_metadata_fingerprint": current_metadata_fp,
            "verifier_sha256": payload["verifier_sha256"],
            "isolated_verify_sha256": payload["isolated_verify_sha256"],
            "regression_results": regression,
            "verified_at": payload["verified_at"],
            "independent_verification_result": result.get("classification"),
            "checks": result.get("checks"),
            "findings": result.get("findings"),
            "profile_fk": catalog.get("profile_fk"),
            "installer_reexecuted": False,
            "working_installation_authorized": False,
            "original_rehearsal_command_reinterpreted_as_success": False,
        }
        artifact = write_private_json(Path(parsed["evidence_out"]), evidence_payload)
        print("Subsequent verification evidence: " + artifact["path"])
        print("Subsequent verification evidence SHA-256: " + artifact["sha256"])
        payload["evidence_path"] = artifact["path"]
        payload["evidence_sha256"] = artifact["sha256"]

    if result.get("classification") == verifier.FINAL_STATE_VERIFIED:
        return EXIT_VERIFIED, payload
    return EXIT_UNEXPECTED, payload


def main(argv=None) -> int:
    try:
        parsed = parse_arguments(sys.argv[1:] if argv is None else argv)
        code, _ = verify(parsed)
        return code
    except IsolatedVerifyError as error:
        print("INDEPENDENT VERIFICATION NOT STARTED" if error.exit_code == EXIT_PREREQUISITE else "INDEPENDENT VERIFICATION FAILED")
        print(str(error))
        return error.exit_code
    except Exception as error:
        restore = load_module("restore_working_local_backup", RESTORE_PATH)
        verifier = restore.get_verifier()
        if isinstance(error, (restore.RestoreError, verifier.VerificationError)):
            print("INDEPENDENT VERIFICATION FAILED")
            print(restore.sanitize_text(str(error)))
            return EXIT_UNEXPECTED
        revision = load_module("installer_revision", REVISION_PATH)
        if isinstance(error, revision.InstallerRevisionError):
            print("INDEPENDENT VERIFICATION FAILED")
            print(str(error))
            return EXIT_PREREQUISITE
        helper = load_module("isolated_rehearsal_baseline", BASELINE_HELPER_PATH)
        if isinstance(error, helper.IsolatedBaselineError):
            print("INDEPENDENT VERIFICATION FAILED")
            print(str(error))
            return EXIT_UNEXPECTED
        raise


if __name__ == "__main__":
    sys.exit(main())
