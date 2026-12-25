#!/usr/bin/env python3
"""Read-only State A/B/C verification for the working-local R2 rollout.

Default State A uses the existing strict working-local verifier. State B and
State C comparisons preserve historical fingerprint serialization and allow
only the explicitly approved privilege-lifecycle ACL differences.
"""

from __future__ import annotations

import importlib.util
import json
import sys
from pathlib import Path

SCRIPT_DIR = Path(__file__).resolve().parent
EXIT_VERIFIED = 0
EXIT_FAILED = 10
EXIT_UNEXPECTED = 30


class LifecycleVerifyError(Exception):
    def __init__(self, message: str, exit_code: int = EXIT_FAILED):
        super().__init__(message)
        self.exit_code = exit_code


def load_module(name: str, path: Path):
    spec = importlib.util.spec_from_file_location(name, path)
    if spec is None or spec.loader is None:
        raise LifecycleVerifyError(path.name + " could not be loaded.")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def parse_arguments(argv: list[str]) -> dict[str, str]:
    parsed = {
        "state": "",
        "backup_evidence": "",
        "evidence_sha256": "",
        "state_b_evidence": "",
        "install_application_name": "wl_r2_lifecycle_verify",
    }
    allowed = {
        "--state", "--backup-evidence", "--evidence-sha256",
        "--state-b-evidence", "--install-application-name",
    }
    forbidden = {"--container", "--host", "--database", "--user", "--db", "--target", "--rehearsal", "--socket"}
    index = 0
    while index < len(argv):
        token = argv[index]
        option = token.split("=", 1)[0]
        if token in forbidden or option in forbidden:
            raise LifecycleVerifyError("Lifecycle verification refused: target overrides are not accepted.")
        if option in allowed:
            if "=" in token:
                value = token.split("=", 1)[1]
            else:
                index += 1
                if index >= len(argv):
                    raise LifecycleVerifyError(option + " requires a value.")
                value = argv[index]
            parsed[option[2:].replace("-", "_")] = value
            index += 1
            continue
        raise LifecycleVerifyError("Unrecognized argument.")
    if parsed["state"] not in {"a", "b", "installed-b", "c", "inspect-b"}:
        raise LifecycleVerifyError("--state must be a, b, installed-b, c, or inspect-b.")
    if not parsed["backup_evidence"]:
        raise LifecycleVerifyError("--backup-evidence is required.")
    return parsed


def classify_state_b(catalog: dict, evidence: dict, state_b: dict, verifier, lifecycle) -> dict:
    current = verifier.catalog_snapshot_from_inspection(catalog)
    original = evidence.get("baseline_catalog_snapshot") or {}
    lifecycle.snapshots_differ_only_by_authorized_acl(current, original)
    if verifier.catalog_fingerprint_from_snapshot(current) != state_b.get("catalog_fingerprint"):
        raise LifecycleVerifyError("State B catalog fingerprint does not match the captured State B evidence.", EXIT_UNEXPECTED)
    preservation_ok = True
    fingerprints = verifier.current_relation_fingerprints(catalog)
    for name, expected in (evidence.get("baseline_relation_fingerprints") or {}).items():
        if fingerprints.get(name) != expected:
            preservation_ok = False
    if not preservation_ok:
        raise LifecycleVerifyError("State B relation fingerprints changed.", EXIT_UNEXPECTED)
    if verifier.database_metadata_fingerprint(catalog.get("database_metadata") or {}) != evidence.get("baseline_database_metadata_fingerprint"):
        raise LifecycleVerifyError("State B database metadata changed.", EXIT_UNEXPECTED)
    if (catalog.get("extensions") or []) != evidence.get("baseline_extension_inventory"):
        raise LifecycleVerifyError("State B extension inventory changed.", EXIT_UNEXPECTED)
    current_sequences = {
        f"{row.get('schema')}.{row.get('name')}": {
            "last_value": int(row.get("last_value")) if row.get("last_value") is not None else None,
            "is_called": row.get("is_called"),
        }
        for row in catalog.get("sequences") or []
    }
    if current_sequences != evidence.get("baseline_sequence_state"):
        raise LifecycleVerifyError("State B sequence state changed.", EXIT_UNEXPECTED)
    _, _, bodies = verifier.load_verified_installer()
    baseline_findings = []
    if not verifier.evaluate_baseline_functions(catalog, bodies, baseline_findings):
        raise LifecycleVerifyError("State B baseline functions changed.", EXIT_UNEXPECTED)
    if int(catalog.get("save_project_atomic_overloads") or 0) != 0:
        raise LifecycleVerifyError("State B atomic save RPC is already present.", EXIT_UNEXPECTED)
    return {"classification": "STATE B VERIFIED", "catalog_fingerprint": state_b.get("catalog_fingerprint")}


def classify_installed_against_state_b(catalog: dict, evidence: dict, state_b: dict, verifier) -> dict:
    current = verifier.catalog_snapshot_from_inspection(catalog)
    baseline = state_b.get("catalog_snapshot") or {}
    findings = []
    if not verifier.evaluate_catalog_against_baseline(current, baseline, final_state=True, findings=findings):
        raise LifecycleVerifyError("Installed catalog differs from State B beyond approved installer changes.", EXIT_UNEXPECTED)
    _, _, bodies = verifier.load_verified_installer()
    if not verifier.evaluate_final_functions(catalog, bodies, findings):
        raise LifecycleVerifyError("Installed functions are not the approved final definitions.", EXIT_UNEXPECTED)
    if not verifier.evaluate_final_privileges(catalog, findings):
        raise LifecycleVerifyError("Installed project privileges are unexpected.", EXIT_UNEXPECTED)
    if not verifier.evaluate_profile_fk_present(catalog, findings):
        raise LifecycleVerifyError("Profile-grant foreign key is not the approved final constraint.", EXIT_UNEXPECTED)
    fingerprints = verifier.current_relation_fingerprints(catalog)
    for name, expected in (evidence.get("baseline_relation_fingerprints") or {}).items():
        if fingerprints.get(name) != expected:
            raise LifecycleVerifyError("Installed relation fingerprints changed.", EXIT_UNEXPECTED)
    if verifier.database_metadata_fingerprint(catalog.get("database_metadata") or {}) != evidence.get("baseline_database_metadata_fingerprint"):
        raise LifecycleVerifyError("Installed database metadata changed.", EXIT_UNEXPECTED)
    if (catalog.get("extensions") or []) != evidence.get("baseline_extension_inventory"):
        raise LifecycleVerifyError("Installed extension inventory changed.", EXIT_UNEXPECTED)
    current_sequences = {
        f"{row.get('schema')}.{row.get('name')}": {
            "last_value": int(row.get("last_value")) if row.get("last_value") is not None else None,
            "is_called": row.get("is_called"),
        }
        for row in catalog.get("sequences") or []
    }
    if current_sequences != evidence.get("baseline_sequence_state"):
        raise LifecycleVerifyError("Installed sequence state changed.", EXIT_UNEXPECTED)
    return {"classification": "FINAL STATE VERIFIED", "findings": findings}


def classify_state_c(catalog: dict, evidence: dict, verifier, lifecycle) -> dict:
    current = verifier.catalog_snapshot_from_inspection(catalog)
    original = evidence.get("baseline_catalog_snapshot") or {}
    original_acl = lifecycle.table_acl_row(original).get("acl")
    comparable = lifecycle.catalog_for_state_c_comparison(current, original_acl)
    findings = []
    if not verifier.evaluate_catalog_against_baseline(comparable, original, final_state=True, findings=findings):
        raise LifecycleVerifyError("State C catalog differs from State A beyond approved installer and cleanup changes.", EXIT_UNEXPECTED)
    _, _, bodies = verifier.load_verified_installer()
    if not verifier.evaluate_final_functions(catalog, bodies, findings):
        raise LifecycleVerifyError("State C functions are not the approved final definitions.", EXIT_UNEXPECTED)
    if not verifier.evaluate_final_privileges(catalog, findings):
        raise LifecycleVerifyError("State C project privileges are unexpected.", EXIT_UNEXPECTED)
    if not verifier.evaluate_profile_fk_present(catalog, findings):
        raise LifecycleVerifyError("State C profile-grant foreign key is unexpected.", EXIT_UNEXPECTED)
    fingerprints = verifier.current_relation_fingerprints(catalog)
    for name, expected in (evidence.get("baseline_relation_fingerprints") or {}).items():
        if fingerprints.get(name) != expected:
            raise LifecycleVerifyError("State C relation fingerprints changed.", EXIT_UNEXPECTED)
    if verifier.database_metadata_fingerprint(catalog.get("database_metadata") or {}) != evidence.get("baseline_database_metadata_fingerprint"):
        raise LifecycleVerifyError("State C database metadata changed.", EXIT_UNEXPECTED)
    if (catalog.get("extensions") or []) != evidence.get("baseline_extension_inventory"):
        raise LifecycleVerifyError("State C extension inventory changed.", EXIT_UNEXPECTED)
    current_sequences = {
        f"{row.get('schema')}.{row.get('name')}": {
            "last_value": int(row.get("last_value")) if row.get("last_value") is not None else None,
            "is_called": row.get("is_called"),
        }
        for row in catalog.get("sequences") or []
    }
    if current_sequences != evidence.get("baseline_sequence_state"):
        raise LifecycleVerifyError("State C sequence state changed.", EXIT_UNEXPECTED)
    assessment = lifecycle.cleanup_acl_assessment(original_acl, lifecycle.table_acl_row(current).get("acl"))
    return {
        "classification": "STATE C VERIFIED",
        "acl_assessment": assessment,
        "raw_catalog_fingerprint": verifier.catalog_fingerprint_from_snapshot(current),
        "findings": findings,
    }


def verify(parsed: dict[str, str]) -> tuple[int, dict]:
    verifier = load_module("verify_working_local_atomic_save_postinstall", SCRIPT_DIR / "verify_working_local_atomic_save_postinstall.py")
    lifecycle = load_module("working_local_privilege_lifecycle", SCRIPT_DIR / "working_local_privilege_lifecycle.py")
    evidence = verifier.validate_backup_evidence(
        parsed["backup_evidence"],
        verifier.REPORTED_INSTALLER_SHA256,
        expected_sha256=parsed.get("evidence_sha256") or "",
    )
    catalog = verifier.run_read_only_inspection(install_application_name=parsed["install_application_name"])
    if parsed["state"] == "a":
        _, _, bodies = verifier.load_verified_installer()
        result = verifier.classify_inspection(catalog, bodies, evidence, {"application_name": parsed["install_application_name"]})
        if result.get("classification") != verifier.BASELINE_PRESERVED:
            raise LifecycleVerifyError("State A is not preserved.", EXIT_UNEXPECTED)
        return EXIT_VERIFIED, {"classification": "STATE A VERIFIED", "baseline": result.get("classification")}
    if parsed["state"] in {"b", "installed-b", "inspect-b"}:
        if not parsed.get("state_b_evidence"):
            raise LifecycleVerifyError("State B evidence is required.")
        state_b = json.loads(Path(parsed["state_b_evidence"]).read_text(encoding="utf-8"))
        if parsed["state"] == "b":
            return EXIT_VERIFIED, classify_state_b(catalog, evidence, state_b, verifier, lifecycle)
        if parsed["state"] == "inspect-b":
            try:
                return EXIT_VERIFIED, classify_state_b(catalog, evidence, state_b, verifier, lifecycle)
            except LifecycleVerifyError:
                try:
                    result = classify_installed_against_state_b(catalog, evidence, state_b, verifier)
                    result["classification"] = "FINAL STATE VERIFIED"
                    return EXIT_VERIFIED, result
                except LifecycleVerifyError as error:
                    raise LifecycleVerifyError("Installed or preserved State B could not be classified.", EXIT_UNEXPECTED) from error
        return EXIT_VERIFIED, classify_installed_against_state_b(catalog, evidence, state_b, verifier)
    return EXIT_VERIFIED, classify_state_c(catalog, evidence, verifier, lifecycle)


def main(argv=None) -> int:
    try:
        parsed = parse_arguments(sys.argv[1:] if argv is None else argv)
        code, result = verify(parsed)
        print(result.get("classification"))
        print(json.dumps({k: v for k, v in result.items() if k != "findings"}, sort_keys=True))
        return code
    except LifecycleVerifyError as error:
        print("LIFECYCLE VERIFICATION FAILED")
        print(str(error))
        return error.exit_code


if __name__ == "__main__":
    sys.exit(main())
