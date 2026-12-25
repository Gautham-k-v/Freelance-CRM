#!/usr/bin/env python3
"""Offline regression tests for rehearsal outcome classification."""

from __future__ import annotations

import hashlib
import importlib.util
import inspect
import unittest
from pathlib import Path

SCRIPT_DIR = Path(__file__).resolve().parent
INSTALLER_SHA256 = "c43e3b4957e53f97cc7314c25c11bfe32c33e5736ee71627498071ff53fdd558"
PREVIOUS_RESULT = Path(
    "/Users/gautham/FreelanceCRM-working-local-rehearsals/"
    "restore-retry-wlb_20261223T173833Z_12139d0c697d10f9/"
    "wlr_20261223T174557Z_4e80450564eb-resources-rehearsal-result.json"
)
PREVIOUS_LOG = Path(
    "/Users/gautham/FreelanceCRM-working-local-rehearsals/"
    "restore-retry-wlb_20261223T173833Z_12139d0c697d10f9/"
    "wlr_20261223T174557Z_4e80450564eb-success-rehearsal.log"
)
PREVIOUS_RESULT_SHA256 = "0bc04b8df8b9da3e7c210901de2f10cac6f067140b1292f08200bc271623ffb4"
PREVIOUS_LOG_SHA256 = "f2553ea6632a3507df4e67ba1d4644dd31e44456ddb38c48fc475fba5d4c0aa4"


def load_module(path: Path, name: str):
    spec = importlib.util.spec_from_file_location(name, path)
    if spec is None or spec.loader is None:
        raise RuntimeError(path.name + " could not be loaded.")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


REHEARSE = load_module(SCRIPT_DIR / "rehearse_working_local_atomic_save.py", "rehearse_working_local_atomic_save")
RESTORE = load_module(SCRIPT_DIR / "restore_working_local_backup.py", "restore_working_local_backup")
VERIFIER = load_module(SCRIPT_DIR / "verify_working_local_atomic_save_postinstall.py", "verify_working_local_atomic_save_postinstall")


def sha256_file(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


class RehearsalOutcomeClassificationTests(unittest.TestCase):
    def test_01_actual_psql_return_code_is_persisted(self):
        record = REHEARSE.installer_process_record({
            "returncode": 3,
            "timed_out": False,
            "interrupted": False,
            "classification": "failed_before_commit",
        })
        self.assertEqual(record["installer_returncode"], 3)
        source = inspect.getsource(REHEARSE.rehearse)
        self.assertIn("installer_process_record", source)
        self.assertIn("installer_returncode", inspect.getsource(REHEARSE.installer_process_record))

    def test_02_precommit_failure_with_verified_rollback_is_classified_correctly(self):
        self.assertTrue(REHEARSE.confirmed_rollback_ready(
            install_classification="failed_before_commit",
            session_settled=True,
            independent_classification=VERIFIER.BASELINE_PRESERVED,
        ))
        source = inspect.getsource(REHEARSE.rehearse)
        self.assertIn("failed_before_commit", source)
        self.assertIn("Rollback was independently verified.", source)
        self.assertIn("EXIT_EXECUTION_FAILED", source)
        self.assertEqual(REHEARSE.EXIT_EXECUTION_FAILED, 20)

    def test_03_precommit_failure_without_independent_verification_remains_ambiguous(self):
        self.assertFalse(REHEARSE.confirmed_rollback_ready(
            install_classification="failed_before_commit",
            session_settled=True,
            independent_classification=None,
        ))
        self.assertFalse(REHEARSE.confirmed_rollback_ready(
            install_classification="failed_before_commit",
            session_settled=True,
            independent_classification="failed",
        ))
        source = inspect.getsource(REHEARSE.rehearse)
        self.assertIn("Pre-commit failure was not independently verified as a preserved baseline.", source)
        self.assertIn("EXIT_AMBIGUOUS", source)

    def test_04_timeout_remains_ambiguous(self):
        self.assertEqual(
            REHEARSE.classify_install_result(
                timed_out=True,
                interrupted=False,
                returncode=None,
                stdout="",
                stderr="",
            ),
            "ambiguous",
        )

    def test_05_disconnect_remains_ambiguous(self):
        self.assertEqual(
            REHEARSE.classify_install_result(
                timed_out=False,
                interrupted=True,
                returncode=None,
                stdout="",
                stderr="Rehearsal process could not start or was interrupted.",
            ),
            "ambiguous",
        )

    def test_06_missing_commit_acknowledgement_remains_conservatively_classified(self):
        self.assertEqual(
            REHEARSE.classify_install_result(
                timed_out=False,
                interrupted=False,
                returncode=0,
                stdout="BEGIN\n",
                stderr="",
            ),
            "ambiguous",
        )
        self.assertEqual(
            REHEARSE.classify_install_result(
                timed_out=False,
                interrupted=False,
                returncode=3,
                stdout="",
                stderr="ERROR: permission denied for table migrations\n",
            ),
            "failed_before_commit",
        )

    def test_07_successful_acknowledged_commit_and_final_verification_pass(self):
        self.assertEqual(
            REHEARSE.classify_install_result(
                timed_out=False,
                interrupted=False,
                returncode=0,
                stdout="BEGIN\nCOMMIT\n",
                stderr="",
            ),
            "acknowledged_commit",
        )
        source = inspect.getsource(REHEARSE.rehearse)
        self.assertIn("FINAL_STATE_VERIFIED", source)
        self.assertIn("EXIT_SUCCESS_VERIFIED", source)
        self.assertEqual(REHEARSE.EXIT_SUCCESS_VERIFIED, 50)

    def test_08_commit_followed_by_failed_verification_is_classified_separately(self):
        source = inspect.getsource(REHEARSE.rehearse)
        self.assertIn("commit_verification_failed", source)
        self.assertIn("COMMIT was acknowledged, but independent post-install verification failed.", source)
        self.assertIn("EXIT_VERIFY_FAILED", source)
        self.assertEqual(REHEARSE.EXIT_VERIFY_FAILED, 30)
        self.assertNotEqual(REHEARSE.EXIT_VERIFY_FAILED, REHEARSE.EXIT_AMBIGUOUS)

    def test_09_unsettled_installer_session_cannot_produce_confirmed_rollback(self):
        self.assertFalse(REHEARSE.confirmed_rollback_ready(
            install_classification="failed_before_commit",
            session_settled=False,
            independent_classification=VERIFIER.BASELINE_PRESERVED,
        ))
        source = inspect.getsource(REHEARSE.rehearse)
        self.assertIn("session.get(\"settled\") is not True", source)

    def test_10_unexpected_baseline_difference_cannot_produce_confirmed_rollback(self):
        self.assertFalse(REHEARSE.confirmed_rollback_ready(
            install_classification="failed_before_commit",
            session_settled=True,
            independent_classification=VERIFIER.FINAL_STATE_VERIFIED,
        ))
        self.assertFalse(REHEARSE.confirmed_rollback_ready(
            install_classification="failed_before_commit",
            session_settled=True,
            independent_classification="UNEXPECTED STATE",
        ))

    def test_11_existing_isolated_identity_guards_remain_unchanged(self):
        source = inspect.getsource(REHEARSE.rehearse)
        self.assertIn("inspect_rehearsal_container", source)
        self.assertIn("expected_container_id", source)
        self.assertIn("refuse_working_or_forbidden_target", inspect.getsource(RESTORE.rehearsal_psql_command))

    def test_12_working_local_installer_execution_remains_prohibited(self):
        with self.assertRaises(RESTORE.RestoreError):
            RESTORE.refuse_working_or_forbidden_target("supabase_db_freelance-crm-local")
        source = inspect.getsource(REHEARSE.execute_sql_bytes)
        self.assertIn("refuse_working_or_forbidden_target", source)

    def test_13_approved_installer_checksum_remains_unchanged(self):
        digest = hashlib.sha256((SCRIPT_DIR / "working_local_atomic_save_install.sql").read_bytes()).hexdigest()
        revision = load_module(SCRIPT_DIR / "installer_revision.py", "installer_revision")
        self.assertEqual(REHEARSE.APPROVED_INSTALLER_SHA256, INSTALLER_SHA256)
        self.assertEqual(revision.HISTORICAL_INSTALLER_SHA256, INSTALLER_SHA256)
        self.assertEqual(digest, revision.APPROVED_REVISION_SHA256)
        self.assertEqual(REHEARSE.APPROVED_REVISION_SHA256, digest)
        identity = revision.resolve_live_installer_identity()
        self.assertTrue(identity["revision_required"])
        self.assertEqual(identity["historical_installer_sha256"], INSTALLER_SHA256)

    def test_14_previous_result_artifacts_remain_unchanged(self):
        self.assertEqual(sha256_file(PREVIOUS_RESULT), PREVIOUS_RESULT_SHA256)
        self.assertEqual(sha256_file(PREVIOUS_LOG), PREVIOUS_LOG_SHA256)

    def test_15_no_automatic_retry_occurs(self):
        source = inspect.getsource(REHEARSE.rehearse)
        self.assertNotIn("retry", source.lower().replace("do not retry", ""))
        self.assertEqual(source.count("execute_sql_bytes"), 1)
        self.assertNotIn("for attempt", source)
        self.assertNotIn("while ", source)


if __name__ == "__main__":
    unittest.main(verbosity=2)
