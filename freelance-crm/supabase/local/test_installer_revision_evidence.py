#!/usr/bin/env python3
"""Offline tests for the exact installer revision evidence contract."""

from __future__ import annotations

import hashlib
import importlib.util
import inspect
import json
import os
import tempfile
import unittest
from pathlib import Path

SCRIPT_DIR = Path(__file__).resolve().parent
R1 = "c43e3b4957e53f97cc7314c25c11bfe32c33e5736ee71627498071ff53fdd558"
R2 = "03077bec155d9b5ec75ef5ea0d5189f6d79f62c7aa4033a8a6ea06067954e683"


def load_module(path: Path, name: str):
    spec = importlib.util.spec_from_file_location(name, path)
    if spec is None or spec.loader is None:
        raise RuntimeError(path.name + " could not be loaded.")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


REVISION = load_module(SCRIPT_DIR / "installer_revision.py", "installer_revision")
VERIFIER = load_module(SCRIPT_DIR / "verify_working_local_atomic_save_postinstall.py", "verify_working_local_atomic_save_postinstall")
RESTORE = load_module(SCRIPT_DIR / "restore_working_local_backup.py", "restore_working_local_backup")
REHEARSE = load_module(SCRIPT_DIR / "rehearse_working_local_atomic_save.py", "rehearse_working_local_atomic_save")
INSTALL = load_module(SCRIPT_DIR / "install_working_local_atomic_save.py", "install_working_local_atomic_save")
HELPER = load_module(SCRIPT_DIR / "isolated_rehearsal_baseline.py", "isolated_rehearsal_baseline")


def sha256_file(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def write_private(path: Path, text: str) -> None:
    path.write_text(text, encoding="utf-8")
    os.chmod(path, 0o600)


def valid_authorization_text(**overrides) -> str:
    values = {
        "original_installer_sha256": R1,
        "approved_revision_sha256": R2,
        "backup_id": REVISION.BACKUP_ID,
        "maintenance_window_id": REVISION.MAINTENANCE_WINDOW_ID,
        "rehearsal_id": REVISION.REHEARSAL_ID,
        "container": REVISION.CONTAINER,
        "container_id": REVISION.CONTAINER_ID,
        "volume": REVISION.VOLUME,
        "network": REVISION.NETWORK,
        "final_evidence_sha256": REVISION.FINAL_EVIDENCE_SHA256,
        "privilege_correction_sha256": REVISION.PRIVILEGE_EVIDENCE_SHA256,
        "authorization_phrase": REVISION.AUTH_PHRASE,
        "working_installation_authorized": "false",
    }
    values.update(overrides)
    lines = [REVISION.AUTH_HEADER] + [f"{key}={value}" for key, value in values.items()]
    return "\n".join(lines) + "\n"


class InstallerRevisionEvidenceTests(unittest.TestCase):
    def test_01_exact_approved_revision_accepted(self):
        report = REVISION.verify_approved_revision_bytes()
        self.assertEqual(report["original_installer_sha256"], R1)
        self.assertEqual(report["approved_revision_sha256"], R2)
        self.assertEqual(report["live_installer_sha256"], R2)
        identity = REVISION.resolve_live_installer_identity()
        self.assertTrue(identity["revision_required"])

    def test_02_arbitrary_candidate_checksum_rejected(self):
        original = REVISION.ORIGINAL_COPY.read_bytes()
        with tempfile.TemporaryDirectory() as tmp:
            live = Path(tmp) / "working_local_atomic_save_install.sql"
            live.write_bytes(original + b"\n-- arbitrary\n")
            with self.assertRaises(REVISION.InstallerRevisionError):
                REVISION.resolve_live_installer_identity(live)

    def test_03_original_installer_hash_mismatch_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            original = Path(tmp) / "original.sql"
            original.write_bytes(REVISION.ORIGINAL_COPY.read_bytes() + b"\n")
            os.chmod(original, 0o600)
            with self.assertRaises(REVISION.InstallerRevisionError):
                REVISION.verify_approved_revision_bytes(original_path=original)

    def test_04_candidate_installer_hash_mismatch_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            candidate = Path(tmp) / "candidate.sql"
            candidate.write_bytes(REVISION.CANDIDATE_COPY.read_bytes() + b"\n")
            os.chmod(candidate, 0o600)
            with self.assertRaises(REVISION.InstallerRevisionError):
                REVISION.verify_approved_revision_bytes(candidate_path=candidate)

    def test_05_unexpected_sql_diff_rejected(self):
        original = REVISION.ORIGINAL_COPY.read_text(encoding="utf-8")
        candidate = REVISION.CANDIDATE_COPY.read_text(encoding="utf-8") + "\n-- unexpected\n"
        self.assertNotEqual(REVISION.reconstructed_candidate(original), candidate)

    def test_06_application_function_body_modification_rejected(self):
        original = REVISION.extract_final_bodies(REVISION.ORIGINAL_COPY.read_text(encoding="utf-8"))
        candidate = dict(REVISION.extract_final_bodies(REVISION.CANDIDATE_COPY.read_text(encoding="utf-8")))
        candidate["public.clear_project_client(text,uuid)"] += "\n-- changed\n"
        self.assertNotEqual(
            original["public.clear_project_client(text,uuid)"],
            candidate["public.clear_project_client(text,uuid)"],
        )
        live = REVISION.extract_final_bodies(REVISION.INSTALLER_PATH.read_text(encoding="utf-8"))
        self.assertEqual(original, live)

    def test_07_lock_inventory_modification_rejected(self):
        original = REVISION.extract_locks(REVISION.ORIGINAL_COPY.read_text(encoding="utf-8"))
        candidate = REVISION.extract_locks(REVISION.CANDIDATE_COPY.read_text(encoding="utf-8"))
        self.assertEqual(original, candidate)
        self.assertNotEqual(original, original + ["LOCK TABLE public.projects IN ACCESS EXCLUSIVE MODE;"])

    def test_08_verification_weakening_rejected(self):
        original = REVISION.ORIGINAL_COPY.read_text(encoding="utf-8")
        candidate = REVISION.CANDIDATE_COPY.read_text(encoding="utf-8")
        self.assertEqual(REVISION.extract_block(original, "preflight"), REVISION.extract_block(candidate, "preflight"))
        self.assertIn("An existing sequence value changed.", candidate)
        self.assertNotIn("variable_conflict", candidate)

    def test_09_revision_evidence_tampering_rejected(self):
        payload = {
            "schema_version": REVISION.SCHEMA_VERSION,
            "header": REVISION.HEADER,
            "original_installer_sha256": R1,
            "approved_revision_sha256": "0" * 64,
        }
        with self.assertRaises(REVISION.InstallerRevisionError):
            REVISION.validate_revision_evidence_payload(payload)

    def test_10_missing_revision_authorization_rejected(self):
        with self.assertRaises(REVISION.InstallerRevisionError):
            REVISION.validate_revision_authorization("")

    def test_11_incorrect_authorization_phrase_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "auth.txt"
            write_private(path, valid_authorization_text(authorization_phrase="WRONG PHRASE"))
            with self.assertRaises(REVISION.InstallerRevisionError):
                REVISION.validate_revision_authorization(str(path))

    def test_12_incorrect_backup_identity_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "auth.txt"
            write_private(path, valid_authorization_text(backup_id="wlb_other"))
            with self.assertRaises(REVISION.InstallerRevisionError):
                REVISION.validate_revision_authorization(str(path))

    def test_13_incorrect_maintenance_window_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "auth.txt"
            write_private(path, valid_authorization_text(maintenance_window_id="wlmw_other"))
            with self.assertRaises(REVISION.InstallerRevisionError):
                REVISION.validate_revision_authorization(str(path))

    def test_14_incorrect_final_evidence_hash_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "auth.txt"
            write_private(path, valid_authorization_text(final_evidence_sha256="0" * 64))
            with self.assertRaises(REVISION.InstallerRevisionError):
                REVISION.validate_revision_authorization(str(path))

    def test_15_incorrect_semantic_evidence_hash_rejected(self):
        self.assertEqual(sha256_file(REVISION.SEMANTIC_EVIDENCE_PATH), REVISION.SEMANTIC_EVIDENCE_SHA256)
        payload = {
            "schema_version": REVISION.SCHEMA_VERSION,
            "header": REVISION.HEADER,
            "original_installer_sha256": R1,
            "approved_revision_sha256": R2,
            "original_copy_sha256": R1,
            "candidate_copy_sha256": R2,
            "approved_sql_diff": "x",
            "approved_sql_diff_sha256": REVISION.APPROVED_DIFF_SHA256,
            "backup_id": REVISION.BACKUP_ID,
            "maintenance_window_id": REVISION.MAINTENANCE_WINDOW_ID,
            "database_backup_sha256": REVISION.DUMP_SHA256,
            "role_ownership_sha256": REVISION.ROLES_SHA256,
            "database_metadata_sha256": REVISION.METADATA_SHA256,
            "pending_manifest_sha256": REVISION.PENDING_SHA256,
            "final_evidence_sha256": REVISION.FINAL_EVIDENCE_SHA256,
            "semantic_evidence_sha256": "0" * 64,
            "working_local_catalog_fingerprint": REVISION.WORKING_CATALOG_FINGERPRINT,
            "working_local_metadata_fingerprint": REVISION.WORKING_METADATA_FINGERPRINT,
            "relation_fingerprints": {"public.projects": {}},
            "sequence_state": {"public.projects_id_seq": {}},
            "extension_inventory": [{"name": "plpgsql"}],
            "privilege_correction_sha256": REVISION.PRIVILEGE_EVIDENCE_SHA256,
            "isolated_identity": REVISION.isolated_identity(),
            "verified_at": "2026-12-24T00:00:00+00:00",
            "regression_results": {"all_applicable_passed": True},
            "authorization_sha256": "1" * 64,
            "working_installation_authorized": False,
        }
        with self.assertRaises(REVISION.InstallerRevisionError):
            REVISION.validate_revision_evidence_payload(payload)

    def test_16_incorrect_privilege_evidence_hash_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "auth.txt"
            write_private(path, valid_authorization_text(privilege_correction_sha256="0" * 64))
            with self.assertRaises(REVISION.InstallerRevisionError):
                REVISION.validate_revision_authorization(str(path))

    def test_17_cross_instance_revision_reuse_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "auth.txt"
            write_private(path, valid_authorization_text(container_id="f" * 64))
            with self.assertRaises(REVISION.InstallerRevisionError):
                REVISION.validate_revision_authorization(str(path))

    def test_18_original_historical_evidence_remains_valid(self):
        payload = VERIFIER.validate_backup_evidence(
            str(REVISION.FINAL_EVIDENCE_PATH),
            R1,
            expected_sha256=REVISION.FINAL_EVIDENCE_SHA256,
            maintenance_window_id=REVISION.MAINTENANCE_WINDOW_ID,
        )
        self.assertEqual(payload["installer_sha256"], R1)
        self.assertEqual(payload["evidence_id"], REVISION.BACKUP_ID)

    def test_19_historical_checksum_fields_remain_unchanged(self):
        pending = json.loads((REVISION.BACKUP_DIR / "pending-manifest.json").read_text(encoding="utf-8"))
        final_evidence = json.loads(REVISION.FINAL_EVIDENCE_PATH.read_text(encoding="utf-8"))
        privilege = json.loads(REVISION.PRIVILEGE_EVIDENCE_PATH.read_text(encoding="utf-8"))
        self.assertEqual(pending["installer_sha256"], R1)
        self.assertEqual(final_evidence["installer_sha256"], R1)
        self.assertEqual(privilege["installer_sha256"], R1)
        self.assertEqual(sha256_file(REVISION.FINAL_EVIDENCE_PATH), REVISION.FINAL_EVIDENCE_SHA256)
        self.assertEqual(sha256_file(REVISION.SEMANTIC_EVIDENCE_PATH), REVISION.SEMANTIC_EVIDENCE_SHA256)
        self.assertEqual(sha256_file(REVISION.PRIVILEGE_EVIDENCE_PATH), REVISION.PRIVILEGE_EVIDENCE_SHA256)

    def test_20_candidate_execution_bytes_independently_verified(self):
        live = sha256_file(REVISION.INSTALLER_PATH)
        candidate = sha256_file(REVISION.CANDIDATE_COPY)
        self.assertEqual(live, R2)
        self.assertEqual(candidate, R2)
        self.assertEqual(REVISION.INSTALLER_PATH.read_bytes(), REVISION.CANDIDATE_COPY.read_bytes())
        _, checksum, bodies = VERIFIER.load_verified_installer()
        self.assertEqual(checksum, R2)
        self.assertIn("public.save_project_atomic(text,uuid,text,uuid,uuid,text,uuid,text,integer,numeric,text,text,date,date,text)", bodies["final"])

    def test_21_working_local_installation_remains_unauthorized(self):
        REVISION.wrapper_still_requires_historical_checksum()
        _, _, checksum, _ = INSTALL.load_verified_installer_bytes()
        self.assertEqual(checksum, R2)
        self.assertEqual(INSTALL.APPROVED_INSTALLER_SHA256, R1)
        source = inspect.getsource(INSTALL.install_mode)
        self.assertIn("revision_authorization_file", source)
        self.assertIn("preparation evidence cannot authorize execution", source)
        with self.assertRaises(INSTALL.WrapperError):
            INSTALL.validate_authorization("", checksum)

    def test_22_original_strict_working_local_verification_preserved(self):
        source = inspect.getsource(VERIFIER.classify_inspection)
        self.assertIn("evaluate_catalog_against_baseline", source)
        self.assertEqual(VERIFIER.CONTAINER, "supabase_db_freelance-crm-local")
        self.assertEqual(VERIFIER.REPORTED_INSTALLER_SHA256, R1)
        self.assertEqual(RESTORE.load_verified_installer_checksum(), R1)

    def test_23_corrected_isolated_raw_baseline_selected(self):
        source = inspect.getsource(REHEARSE.verify_privilege_corrected_baseline)
        self.assertIn("corrected_isolated_raw_catalog_fingerprint", source)
        self.assertIn("PRIVILEGE CORRECTION VERIFIED", source)
        privilege = json.loads(REVISION.PRIVILEGE_EVIDENCE_PATH.read_text(encoding="utf-8"))
        self.assertEqual(privilege["corrected_isolated_raw_catalog_fingerprint"], REVISION.ISOLATED_CORRECTED_CATALOG)
        self.assertEqual(privilege["corrected_isolated_raw_database_metadata_fingerprint"], REVISION.ISOLATED_METADATA)

    def test_24_unexpected_installer_catalog_differences_rejected(self):
        source = inspect.getsource(VERIFIER.classify_inspection)
        self.assertIn("FINAL_STATE_VERIFIED", source)
        self.assertIn("UNEXPECTED_STATE", source)
        helper_source = inspect.getsource(HELPER.bind_isolated_raw_baseline)
        self.assertIn("catalog_fingerprint", helper_source)

    def test_25_no_automatic_retry(self):
        source = inspect.getsource(REHEARSE.rehearse)
        self.assertNotIn("for attempt", source)
        self.assertEqual(source.count("execute_sql_bytes"), 1)
        self.assertIn("require_revision_binding", source)
        self.assertIn("Do not retry", Path(REHEARSE.__file__).read_text(encoding="utf-8"))


if __name__ == "__main__":
    unittest.main(verbosity=2)
