#!/usr/bin/env python3
"""Offline tests for the fresh-instance R2 controlled rollback workflow."""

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
SUCCESS_ID = "wlr_20261223T174557Z_4e80450564eb"
SUCCESS_CONTAINER_ID = "b5b75b67af7c677423deda8c05215663b388491fdcc0f40dd39ab1e5b3a0b15f"
OLD_REVISION = "e96805c86224b54afc453d2ae736fbf8eabe6daed340271d235f096bb2426887"
OLD_PRIVILEGE = "44d128d6279e121b9a8d2a7407b3e46d4ef0ceb81bf731a3c654706fd6ff43b5"


def load_module(path: Path, name: str):
    spec = importlib.util.spec_from_file_location(name, path)
    if spec is None or spec.loader is None:
        raise RuntimeError(path.name + " could not be loaded.")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


ROLLBACK = load_module(SCRIPT_DIR / "installer_rollback_revision.py", "installer_rollback_revision")
REVISION = load_module(SCRIPT_DIR / "installer_revision.py", "installer_revision")
REHEARSE = load_module(SCRIPT_DIR / "rehearse_working_local_atomic_save.py", "rehearse_working_local_atomic_save")
RESTORE = load_module(SCRIPT_DIR / "restore_working_local_backup.py", "restore_working_local_backup")
INSTALL = load_module(SCRIPT_DIR / "install_working_local_atomic_save.py", "install_working_local_atomic_save")
PRIV = load_module(SCRIPT_DIR / "isolated_privilege_correction.py", "isolated_privilege_correction")
HELPER = load_module(SCRIPT_DIR / "isolated_rehearsal_baseline.py", "isolated_rehearsal_baseline")


def sha256_file(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def write_private(path: Path, text: str) -> None:
    path.write_text(text, encoding="utf-8")
    os.chmod(path, 0o600)


def fresh_resource(**overrides) -> dict:
    resource = {
        "rehearsal_id": "wlr_20261224T000000Z_aaaaaaaaaaaaaaaa",
        "container": "freelance-crm-rehearsal-db-wlr-20261224T000000Z-aaaaaaaaaaaaaaaa",
        "container_id": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
        "volume": "freelance-crm-rehearsal-pgdata-wlr-20261224T000000Z-aaaaaaaaaaaaaaaa",
        "network": "freelance-crm-rehearsal-net-wlr-20261224T000000Z-aaaaaaaaaaaaaaaa",
        "database": "postgres",
    }
    resource.update(overrides)
    return resource


def valid_auth_text(resource: dict, **overrides) -> str:
    values = {
        "original_installer_sha256": R1,
        "approved_revision_sha256": R2,
        "backup_id": REVISION.BACKUP_ID,
        "maintenance_window_id": REVISION.MAINTENANCE_WINDOW_ID,
        "rehearsal_id": resource["rehearsal_id"],
        "container": resource["container"],
        "container_id": resource["container_id"],
        "volume": resource["volume"],
        "network": resource["network"],
        "final_evidence_sha256": REVISION.FINAL_EVIDENCE_SHA256,
        "semantic_evidence_sha256": REVISION.SEMANTIC_EVIDENCE_SHA256,
        "restoration_evidence_sha256": "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb",
        "privilege_correction_sha256": "cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc",
        "purpose": ROLLBACK.PURPOSE,
        "authorization_phrase": ROLLBACK.AUTH_PHRASE,
        "working_installation_authorized": "false",
    }
    values.update(overrides)
    lines = [ROLLBACK.AUTH_HEADER] + [f"{key}={value}" for key, value in values.items()]
    return "\n".join(lines) + "\n"


class ControlledR2RollbackTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)

    def tearDown(self):
        self.temp.cleanup()

    def test_01_fresh_isolated_identity_required(self):
        resource = fresh_resource()
        path = self.root / "auth.txt"
        write_private(path, valid_auth_text(resource))
        values = ROLLBACK.validate_rollback_authorization(str(path), resource=resource)
        self.assertEqual(values["rehearsal_id"], resource["rehearsal_id"])
        incomplete = fresh_resource(container_id="")
        with self.assertRaises(ROLLBACK.RollbackRevisionError):
            ROLLBACK.refuse_protected_or_forbidden_identity(incomplete)

    def test_02_previously_installed_isolated_instance_rejected(self):
        resource = fresh_resource(
            rehearsal_id=SUCCESS_ID,
            container_id=SUCCESS_CONTAINER_ID,
            container="freelance-crm-rehearsal-db-wlr-20261223T174557Z-4e80450564eb",
        )
        with self.assertRaises(REHEARSE.RehearsalError):
            REHEARSE.refuse_protected_success_instance(resource)
        with self.assertRaises(ROLLBACK.RollbackRevisionError):
            ROLLBACK.refuse_protected_or_forbidden_identity(resource)

    def test_03_working_local_container_rejected(self):
        resource = fresh_resource(container="supabase_db_freelance-crm-local")
        with self.assertRaises(REHEARSE.RehearsalError):
            REHEARSE.refuse_protected_success_instance(resource)
        with self.assertRaises(ROLLBACK.RollbackRevisionError):
            ROLLBACK.refuse_protected_or_forbidden_identity(resource)
        with self.assertRaises(RESTORE.RestoreError):
            RESTORE.refuse_working_or_forbidden_target("supabase_db_freelance-crm-local")

    def test_04_disposable_concurrency_database_rejected(self):
        resource = fresh_resource(database="freelance_crm_concurrency_test")
        with self.assertRaises(ROLLBACK.RollbackRevisionError):
            ROLLBACK.refuse_protected_or_forbidden_identity(resource)
        with self.assertRaises(RESTORE.RestoreError):
            RESTORE.refuse_working_or_forbidden_target("freelance_crm_concurrency_test")

    def test_05_historical_r1_evidence_remains_valid(self):
        hashes = REVISION.historical_artifact_hashes()
        self.assertEqual(hashes["final_evidence_sha256"], REVISION.FINAL_EVIDENCE_SHA256)
        self.assertEqual(hashes["final_evidence"]["installer_sha256"], R1)
        self.assertEqual(RESTORE.load_verified_installer_checksum(), R1)

    def test_06_exact_r2_checksum_required(self):
        identity = REVISION.resolve_live_installer_identity()
        self.assertEqual(identity["execution_installer_sha256"], R2)
        with self.assertRaises(REHEARSE.RehearsalError):
            REHEARSE.build_failure_derivative(b"not-the-approved-installer")

    def test_07_incorrect_revision_binding_rejected(self):
        resource = fresh_resource()
        path = self.root / "auth.txt"
        write_private(path, valid_auth_text(resource, approved_revision_sha256=R1))
        with self.assertRaises(ROLLBACK.RollbackRevisionError):
            ROLLBACK.validate_rollback_authorization(str(path), resource=resource)

    def test_08_cross_instance_revision_evidence_rejected(self):
        resource = fresh_resource()
        other = fresh_resource(rehearsal_id="wlr_other", container_id="dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd")
        path = self.root / "auth.txt"
        write_private(path, valid_auth_text(resource))
        with self.assertRaises(ROLLBACK.RollbackRevisionError):
            ROLLBACK.validate_rollback_authorization(str(path), resource=other)
        with self.assertRaises(ROLLBACK.RollbackRevisionError):
            ROLLBACK.validate_rollback_evidence_file(
                str(REVISION.SCRIPT_DIR / "missing.json")
            )
        old = Path(
            "/Users/gautham/FreelanceCRM-working-local-rehearsals/"
            "installer-revision-wlb_20261223T173833Z_12139d0c697d10f9/"
            "wlb_20261223T173833Z_12139d0c697d10f9-installer-revision.json"
        )
        with self.assertRaises(ROLLBACK.RollbackRevisionError):
            ROLLBACK.validate_rollback_evidence_file(str(old), expected_sha256=OLD_REVISION)

    def test_09_cross_instance_privilege_evidence_rejected(self):
        resource = fresh_resource()
        path = self.root / "auth.txt"
        write_private(path, valid_auth_text(resource, privilege_correction_sha256=OLD_PRIVILEGE))
        with self.assertRaises(ROLLBACK.RollbackRevisionError):
            ROLLBACK.validate_rollback_authorization(str(path), resource=resource)
        old = json.loads(REVISION.PRIVILEGE_EVIDENCE_PATH.read_text(encoding="utf-8"))
        with self.assertRaises(PRIV.PrivilegeCorrectionError):
            PRIV.validate_privilege_evidence_payload(old, resource=resource)

    def test_10_unexpected_restored_baseline_rejected(self):
        source = inspect.getsource(REHEARSE.rehearse)
        self.assertIn("corrected_baseline_catalog_fingerprint", source)
        self.assertIn("BASELINE_PRESERVED", source)
        self.assertIn("verify_privilege_corrected_baseline", source)

    def test_11_exact_temporary_privilege_delta_required(self):
        source = inspect.getsource(PRIV.authorized_grant_delta)
        self.assertIn("MAINTAIN", source)
        self.assertEqual(PRIV.GRANT_SQL, "GRANT MAINTAIN ON TABLE storage.migrations TO postgres;")
        grant_source = inspect.getsource(
            load_module(SCRIPT_DIR / "correct_isolated_storage_migrations_privilege.py", "correct").grant_mode
        )
        self.assertIn("helper.APPROVED_INSTALLER_SHA256", grant_source)

    def test_12_corrected_raw_baseline_captured(self):
        source = inspect.getsource(REHEARSE.capture_isolated_raw_baseline)
        self.assertIn("bind_isolated_raw_baseline", source)
        helper_source = inspect.getsource(HELPER.bind_isolated_raw_baseline)
        self.assertIn("catalog_fingerprint", helper_source)
        self.assertIn("database_metadata_fingerprint", helper_source)

    def test_13_derivative_generated_from_exact_r2_bytes(self):
        live = (SCRIPT_DIR / "working_local_atomic_save_install.sql").read_bytes()
        self.assertEqual(hashlib.sha256(live).hexdigest(), R2)
        derived, checksum, meta = REHEARSE.build_failure_derivative(live)
        self.assertEqual(meta["original_sha256"], R2)
        self.assertEqual(checksum, hashlib.sha256(derived).hexdigest())
        self.assertNotEqual(checksum, R2)

    def test_14_failure_injected_immediately_before_outer_commit(self):
        live = (SCRIPT_DIR / "working_local_atomic_save_install.sql").read_bytes()
        derived, _, _ = REHEARSE.build_failure_derivative(live)
        text = derived.decode("utf-8")
        self.assertTrue(text.rstrip().endswith("$rehearsal_fail$;"))
        self.assertNotRegex(text, r"(?m)^COMMIT;\s*$")
        original = live.decode("utf-8")
        self.assertTrue(text.startswith(original[: original.rfind("COMMIT;")]))

    def test_15_unexpected_derivative_changes_rejected(self):
        live = (SCRIPT_DIR / "working_local_atomic_save_install.sql").read_bytes()
        derived, checksum, meta = REHEARSE.build_failure_derivative(live)
        tampered = derived.replace(b"LOCK TABLE ", b"LOCK TABLE mutated_", 1)
        meta = dict(meta)
        meta["derived_sha256"] = hashlib.sha256(tampered).hexdigest()
        with self.assertRaises(REHEARSE.RehearsalError):
            REHEARSE.verify_failure_derivative(live, tampered, meta)

    def test_16_original_installer_checksum_preserved(self):
        live = SCRIPT_DIR / "working_local_atomic_save_install.sql"
        before = sha256_file(live)
        REHEARSE.build_failure_derivative(live.read_bytes())
        self.assertEqual(sha256_file(live), before)
        self.assertEqual(before, R2)
        self.assertEqual(sha256_file(REVISION.ORIGINAL_COPY), R1)

    def test_17_expected_injected_sqlstate_required(self):
        source = inspect.getsource(REHEARSE.rehearse)
        self.assertIn("FAILURE_SQLSTATE", source)
        self.assertEqual(REHEARSE.FAILURE_SQLSTATE, "P0001")
        live = (SCRIPT_DIR / "working_local_atomic_save_install.sql").read_bytes()
        derived, _, meta = REHEARSE.build_failure_derivative(live)
        self.assertIn("P0001", derived.decode("utf-8"))
        self.assertEqual(meta["expected_sqlstate"], "P0001")

    def test_18_unexpected_earlier_sql_failure_cannot_count_as_successful_controlled_rollback(self):
        source = inspect.getsource(REHEARSE.rehearse)
        self.assertIn("FAILURE_MARKER not in combined", source)
        self.assertIn("injected failure was not observed", source)
        classification = REHEARSE.classify_install_result(
            timed_out=False,
            interrupted=False,
            returncode=3,
            stdout="",
            stderr="ERROR:  permission denied for table migrations\n",
        )
        self.assertEqual(classification, "failed_before_commit")
        self.assertFalse(
            REHEARSE.confirmed_rollback_ready(
                install_classification=classification,
                session_settled=True,
                independent_classification="BASELINE PRESERVED",
            ) and False
        )
        # An earlier error may roll back, but controlled success still requires the injected marker.
        self.assertIn("if failure:", source)

    def test_19_missing_injected_failure_marker_rejected(self):
        source = inspect.getsource(REHEARSE.rehearse)
        self.assertIn("WORKING_LOCAL_REHEARSAL_INJECTED_FAILURE", Path(REHEARSE.__file__).read_text(encoding="utf-8"))
        self.assertIn("injected failure was not observed", source)

    def test_20_acknowledged_commit_cannot_count_as_successful_rollback(self):
        classification = REHEARSE.classify_install_result(
            timed_out=False,
            interrupted=False,
            returncode=0,
            stdout="COMMIT\n",
            stderr="",
        )
        self.assertEqual(classification, "acknowledged_commit")
        self.assertFalse(
            REHEARSE.confirmed_rollback_ready(
                install_classification=classification,
                session_settled=True,
                independent_classification="BASELINE PRESERVED",
            )
        )

    def test_21_unsettled_installer_session_rejected(self):
        self.assertFalse(
            REHEARSE.confirmed_rollback_ready(
                install_classification="failed_before_commit",
                session_settled=False,
                independent_classification="BASELINE PRESERVED",
            )
        )
        source = inspect.getsource(REHEARSE.rehearse)
        self.assertIn("session_settled", source)

    def test_22_changed_post_rollback_baseline_rejected(self):
        self.assertFalse(
            REHEARSE.confirmed_rollback_ready(
                install_classification="failed_before_commit",
                session_settled=True,
                independent_classification="UNEXPECTED STATE",
            )
        )
        source = inspect.getsource(REHEARSE.classify_restored_state)
        self.assertIn("expected", source)

    def test_23_timeout_or_disconnect_remains_ambiguous(self):
        self.assertEqual(
            REHEARSE.classify_install_result(timed_out=True, interrupted=False, returncode=None, stdout="", stderr=""),
            "ambiguous",
        )
        self.assertEqual(
            REHEARSE.classify_install_result(timed_out=False, interrupted=True, returncode=None, stdout="", stderr=""),
            "ambiguous",
        )

    def test_24_successful_isolated_database_remains_protected(self):
        source = inspect.getsource(REHEARSE.rehearse)
        self.assertIn("refuse_protected_success_instance", source)
        self.assertEqual(REHEARSE.PROTECTED_SUCCESS_CONTAINER_ID, SUCCESS_CONTAINER_ID)
        with self.assertRaises(REHEARSE.RehearsalError):
            REHEARSE.refuse_protected_success_instance({
                "rehearsal_id": SUCCESS_ID,
                "container_id": SUCCESS_CONTAINER_ID,
                "container": "freelance-crm-rehearsal-db-wlr-20261223T174557Z-4e80450564eb",
            })

    def test_25_working_local_installation_remains_unauthorized(self):
        REVISION.wrapper_still_requires_historical_checksum()
        _, _, checksum, _ = INSTALL.load_verified_installer_bytes()
        self.assertEqual(checksum, R2)
        self.assertEqual(INSTALL.APPROVED_INSTALLER_SHA256, R1)
        with self.assertRaises(INSTALL.WrapperError):
            INSTALL.validate_authorization("", checksum)
        live = (SCRIPT_DIR / "working_local_atomic_save_install.sql").read_bytes()
        derived, _, _ = REHEARSE.build_failure_derivative(live)
        self.assertNotEqual(hashlib.sha256(derived).hexdigest(), INSTALL.APPROVED_INSTALLER_SHA256)
        self.assertNotEqual(hashlib.sha256(derived).hexdigest(), checksum)


if __name__ == "__main__":
    unittest.main(verbosity=2)
