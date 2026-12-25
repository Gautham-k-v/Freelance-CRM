#!/usr/bin/env python3
"""Offline and read-only tests for working-local R2 rollout preparation."""

from __future__ import annotations

import copy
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
DERIVATIVE = "3dd5f15d0ba0bdce714d1ea9ef7493821a11c438897a325c141b8d07d907d13f"
STATE_A = "4cdb2e516b0978795f9a2387e3a18fbc90f498f53ab722e6627a0edf051b57a5"
TEMP_ACL = "{supabase_storage_admin=arwdDxtm/supabase_storage_admin,postgres=m/supabase_storage_admin}"
OWNER_ACL = "{supabase_storage_admin=arwdDxtm/supabase_storage_admin}"


def load_module(path: Path, name: str):
    spec = importlib.util.spec_from_file_location(name, path)
    if spec is None or spec.loader is None:
        raise RuntimeError(path.name + " could not be loaded.")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


REVISION = load_module(SCRIPT_DIR / "working_local_rollout_revision.py", "working_local_rollout_revision")
LIFECYCLE = load_module(SCRIPT_DIR / "working_local_privilege_lifecycle.py", "working_local_privilege_lifecycle")
INSTALL = load_module(SCRIPT_DIR / "install_working_local_atomic_save.py", "install_working_local_atomic_save")
VERIFY = load_module(SCRIPT_DIR / "verify_working_local_r2_lifecycle.py", "verify_working_local_r2_lifecycle")
PRIV_CLI = load_module(SCRIPT_DIR / "correct_working_local_storage_migrations_privilege.py", "correct_working_local_storage_migrations_privilege")
PREPARE = load_module(SCRIPT_DIR / "prepare_working_local_r2_rollout.py", "prepare_working_local_r2_rollout")
VERIFIER = load_module(SCRIPT_DIR / "verify_working_local_atomic_save_postinstall.py", "verify_working_local_atomic_save_postinstall")
HISTORICAL = load_module(SCRIPT_DIR / "installer_revision.py", "installer_revision")


def sha256_file(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def write_private(path: Path, text: str) -> None:
    path.write_text(text, encoding="utf-8")
    os.chmod(path, 0o600)


def identity(**overrides) -> dict:
    payload = {
        "container": REVISION.WORKING_CONTAINER,
        "container_id": REVISION.WORKING_CONTAINER_ID,
        "database": "postgres",
        "volume": REVISION.WORKING_VOLUME,
    }
    payload.update(overrides)
    return payload


def revision_auth_text(**overrides) -> str:
    values = {
        "original_installer_sha256": R1,
        "approved_revision_sha256": R2,
        "backup_id": REVISION.BACKUP_ID,
        "maintenance_window_id": REVISION.MAINTENANCE_WINDOW_ID,
        "container": REVISION.WORKING_CONTAINER,
        "container_id": REVISION.WORKING_CONTAINER_ID,
        "database": "postgres",
        "db_user": "postgres",
        "final_evidence_sha256": REVISION.FINAL_EVIDENCE_SHA256,
        "semantic_evidence_sha256": REVISION.SEMANTIC_EVIDENCE_SHA256,
        "success_result_sha256": REVISION.SUCCESS_RESULT_SHA256,
        "rollback_result_sha256": REVISION.ROLLBACK_RESULT_SHA256,
        "authorization_phrase": REVISION.AUTH_PHRASE,
        "working_installation_authorized": "false",
    }
    values.update(overrides)
    return REVISION.AUTH_HEADER + "\n" + "\n".join(f"{k}={v}" for k, v in values.items()) + "\n"


def grant_auth(**overrides) -> dict:
    values = {
        "installer_sha256": R2,
        "historical_installer_sha256": R1,
        "maintenance_window_id": LIFECYCLE.MAINTENANCE_WINDOW_ID,
        "authorization_phrase": LIFECYCLE.GRANT_AUTH_PHRASE,
        "evidence_id": LIFECYCLE.BACKUP_ID,
        "container": LIFECYCLE.WORKING_CONTAINER,
        "container_id": LIFECYCLE.WORKING_CONTAINER_ID,
        "volume": LIFECYCLE.WORKING_VOLUME,
        "database": "postgres",
        "table": "storage.migrations",
        "grantee": "postgres",
        "privilege": "MAINTAIN",
        "grant_option": "false",
        "working_installation_authorized": "false",
    }
    values.update(overrides)
    return values


def snapshot(acl=None, extra_acl=None) -> dict:
    rows = [
        {"schema": "public", "table": "projects", "acl": "{postgres=arwdDxtm/postgres}"},
        {"schema": "storage", "table": "migrations", "acl": acl},
    ]
    if extra_acl:
        rows.append(extra_acl)
    return {
        "functions": [],
        "triggers": [],
        "policies": [],
        "rls": [],
        "columns": [],
        "constraints": [],
        "indexes": [],
        "table_acls": rows,
        "column_acls": [],
        "sequences": [],
    }


def privilege_state(**overrides) -> dict:
    state = {
        "exists": True,
        "owner": "supabase_storage_admin",
        "raw_acl": None,
        "rolsuper": False,
        "maintain": False,
        "maintain_grantable": False,
        "insert": False,
        "update": False,
        "delete": False,
        "truncate": False,
        "select": True,
        "row_count": 82,
        "fingerprint": "abc",
        "current_user": "postgres",
        "unix_socket": True,
        "memberships": [],
    }
    state.update(overrides)
    return state


class WorkingLocalR2RolloutTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)

    def tearDown(self):
        self.temp.cleanup()

    def test_01_exact_r2_working_local_revision_binding(self):
        path = self.root / "auth.txt"
        write_private(path, revision_auth_text())
        values = REVISION.validate_revision_authorization(str(path))
        self.assertEqual(values["approved_revision_sha256"], R2)
        self.assertEqual(values["container_id"], REVISION.WORKING_CONTAINER_ID)
        live = (SCRIPT_DIR / "working_local_atomic_save_install.sql").read_bytes()
        self.assertEqual(REVISION.require_r2_execution_bytes(live), R2)

    def test_02_historical_r1_evidence_preservation(self):
        hashes = REVISION.historical_and_rehearsal_hashes()
        self.assertEqual(hashes["final_evidence"]["installer_sha256"], R1)
        self.assertEqual(INSTALL.APPROVED_INSTALLER_SHA256, R1)
        self.assertEqual(VERIFIER.REPORTED_INSTALLER_SHA256, R1)
        HISTORICAL.wrapper_still_requires_historical_checksum()

    def test_03_missing_successful_rehearsal_evidence_rejected(self):
        original = REVISION.SUCCESS_RESULT_PATH
        try:
            REVISION.SUCCESS_RESULT_PATH = self.root / "missing-success.json"
            with self.assertRaises(REVISION.RolloutRevisionError):
                REVISION.historical_and_rehearsal_hashes()
        finally:
            REVISION.SUCCESS_RESULT_PATH = original

    def test_04_missing_controlled_rollback_evidence_rejected(self):
        original = REVISION.ROLLBACK_RESULT_PATH
        try:
            REVISION.ROLLBACK_RESULT_PATH = self.root / "missing-rollback.json"
            with self.assertRaises(REVISION.RolloutRevisionError):
                REVISION.historical_and_rehearsal_hashes()
        finally:
            REVISION.ROLLBACK_RESULT_PATH = original

    def test_05_incorrect_rehearsal_evidence_rejected(self):
        path = self.root / "auth.txt"
        write_private(path, revision_auth_text(success_result_sha256="0" * 64))
        with self.assertRaises(REVISION.RolloutRevisionError):
            REVISION.validate_revision_authorization(str(path))

    def test_06_incorrect_working_local_identity_rejected(self):
        path = self.root / "auth.txt"
        write_private(path, revision_auth_text(container_id="0" * 64))
        with self.assertRaises(REVISION.RolloutRevisionError):
            REVISION.validate_revision_authorization(str(path))

    def test_07_isolated_target_rejected_by_working_local_executor(self):
        with self.assertRaises(REVISION.RolloutRevisionError):
            REVISION.refuse_forbidden_target({
                "container": "freelance-crm-rehearsal-db-wlr-20261223T174557Z-4e80450564eb",
                "container_id": "b5b75b67af7c677423deda8c05215663b388491fdcc0f40dd39ab1e5b3a0b15f",
                "database": "postgres",
            })
        with self.assertRaises(INSTALL.WrapperError):
            INSTALL.parse_arguments(["--install", "--container", "freelance-crm-rehearsal-db"])

    def test_08_hosted_and_disposable_targets_rejected(self):
        with self.assertRaises(REVISION.RolloutRevisionError):
            REVISION.refuse_forbidden_target({"container": "db.supabase.co", "database": "postgres"})
        with self.assertRaises(REVISION.RolloutRevisionError):
            REVISION.refuse_forbidden_target({"container": REVISION.WORKING_CONTAINER, "database": "freelance_crm_concurrency_test"})
        with self.assertRaises(LIFECYCLE.PrivilegeLifecycleError):
            LIFECYCLE.validate_grant_authorization(grant_auth(database="freelance_crm_concurrency_test"), identity())

    def test_09_failure_derivative_rejected(self):
        with self.assertRaises(REVISION.RolloutRevisionError):
            REVISION.require_r2_execution_bytes(b"WORKING_LOCAL_REHEARSAL_INJECTED_FAILURE")
        source = inspect.getsource(INSTALL.load_verified_installer_bytes)
        self.assertIn("FAILURE_DERIVATIVE_SHA256", source)
        self.assertEqual(REVISION.FAILURE_DERIVATIVE_SHA256, DERIVATIVE)

    def test_10_arbitrary_installer_checksum_rejected(self):
        with self.assertRaises(REVISION.RolloutRevisionError):
            REVISION.require_r2_execution_bytes(b"not-the-approved-installer")
        source = inspect.getsource(INSTALL.load_verified_installer_bytes)
        self.assertNotIn("checksum override", source.lower())
        self.assertIn("APPROVED_REVISION_SHA256", source)

    def test_11_preparation_evidence_cannot_authorize_execution(self):
        path = self.root / "prep.json"
        path.write_text(json.dumps({"header": REVISION.PREPARATION_HEADER}), encoding="utf-8")
        os.chmod(path, 0o600)
        with self.assertRaises(REVISION.RolloutRevisionError):
            REVISION.refuse_preparation_as_installation_authorization(str(path))
        source = inspect.getsource(INSTALL.install_mode)
        self.assertIn("preparation evidence cannot authorize execution", source)

    def test_12_missing_installation_authorization_rejected(self):
        with self.assertRaises(INSTALL.WrapperError):
            INSTALL.validate_authorization("", R2)

    def test_13_missing_privilege_authorization_rejected(self):
        with self.assertRaises(PRIV_CLI.CorrectionError):
            PRIV_CLI.grant_mode({"authorization_file": "", "backup_evidence": "", "workspace_dir": str(self.root)})

    def test_14_incorrect_privilege_grant_rejected(self):
        with self.assertRaises(LIFECYCLE.PrivilegeLifecycleError):
            LIFECYCLE.refuse_unauthorized_sql("GRANT SELECT ON TABLE storage.migrations TO postgres;")
        with self.assertRaises(LIFECYCLE.PrivilegeLifecycleError):
            LIFECYCLE.authorized_grant_delta(None, "{supabase_storage_admin=arwdDxtm/supabase_storage_admin,postgres=r/supabase_storage_admin}")

    def test_15_incorrect_privilege_revoke_rejected(self):
        with self.assertRaises(LIFECYCLE.PrivilegeLifecycleError):
            LIFECYCLE.refuse_unauthorized_sql("REVOKE SELECT ON TABLE storage.migrations FROM postgres;", revoke=True)

    def test_16_additional_privilege_rejected(self):
        with self.assertRaises(LIFECYCLE.PrivilegeLifecycleError):
            LIFECYCLE.refuse_unauthorized_sql("GRANT MAINTAIN, SELECT ON TABLE storage.migrations TO postgres;")
        with self.assertRaises(LIFECYCLE.PrivilegeLifecycleError):
            LIFECYCLE.require_state_b_privilege(privilege_state(raw_acl=TEMP_ACL, maintain=True, insert=True), privilege_state())

    def test_17_grant_option_rejected(self):
        with self.assertRaises(LIFECYCLE.PrivilegeLifecycleError):
            LIFECYCLE.refuse_unauthorized_sql("GRANT MAINTAIN ON TABLE storage.migrations TO postgres WITH GRANT OPTION;")
        with self.assertRaises(LIFECYCLE.PrivilegeLifecycleError):
            LIFECYCLE.require_state_b_privilege(
                privilege_state(raw_acl=TEMP_ACL, maintain=True, maintain_grantable=True),
                privilege_state(),
            )

    def test_18_unexpected_role_membership_rejected(self):
        with self.assertRaises(LIFECYCLE.PrivilegeLifecycleError):
            LIFECYCLE.require_state_b_privilege(
                privilege_state(raw_acl=TEMP_ACL, maintain=True, memberships=["supabase_admin"]),
                privilege_state(memberships=[]),
            )

    def test_19_original_state_a_verification(self):
        LIFECYCLE.require_state_a_privilege(privilege_state(), "abc")
        with self.assertRaises(LIFECYCLE.PrivilegeLifecycleError):
            LIFECYCLE.require_state_a_privilege(privilege_state(raw_acl=TEMP_ACL, maintain=True), "abc")
        self.assertEqual(LIFECYCLE.STATE_A_CATALOG, STATE_A)

    def test_20_exact_state_b_privilege_delta_verification(self):
        delta = LIFECYCLE.snapshots_differ_only_by_authorized_acl(snapshot(TEMP_ACL), snapshot(None))
        self.assertEqual(delta["added"][0]["privilege"], "MAINTAIN")
        LIFECYCLE.require_state_b_privilege(privilege_state(raw_acl=TEMP_ACL, maintain=True), privilege_state())

    def test_21_unexpected_state_b_catalog_difference_rejected(self):
        current = snapshot(TEMP_ACL)
        current["functions"] = [{"signature": "public.unexpected()"}]
        with self.assertRaises(LIFECYCLE.PrivilegeLifecycleError):
            LIFECYCLE.snapshots_differ_only_by_authorized_acl(current, snapshot(None))

    def test_22_correct_state_c_verification(self):
        assessment = LIFECYCLE.require_state_c_privilege(privilege_state(raw_acl=OWNER_ACL, maintain=False), [])
        self.assertTrue(assessment["semantic_acl_match"])
        rewritten = LIFECYCLE.catalog_for_state_c_comparison(snapshot(OWNER_ACL), None)
        self.assertIsNone(LIFECYCLE.table_acl_row(rewritten).get("acl"))

    def test_23_explicit_owner_default_acl_difference_handled_narrowly(self):
        assessment = LIFECYCLE.cleanup_acl_assessment(None, OWNER_ACL)
        self.assertFalse(assessment["raw_acl_restored_exactly"])
        self.assertTrue(assessment["null_versus_explicit"])
        source = inspect.getsource(LIFECYCLE.catalog_for_state_c_comparison)
        self.assertIn("AUTHORIZED_SCHEMA", source)
        self.assertIn("AUTHORIZED_RELATION", source)
        self.assertNotIn("normalize", source.lower())

    def test_24_unexpected_acl_difference_rejected(self):
        with self.assertRaises(LIFECYCLE.PrivilegeLifecycleError):
            LIFECYCLE.cleanup_acl_assessment(None, "{postgres=arwdDxtm/postgres}")
        other = snapshot(OWNER_ACL, extra_acl={"schema": "public", "table": "projects", "acl": None})
        with self.assertRaises(LIFECYCLE.PrivilegeLifecycleError):
            LIFECYCLE.snapshots_differ_only_by_authorized_acl(snapshot(TEMP_ACL), other)

    def test_25_historical_fingerprint_serialization_preserved(self):
        source = inspect.getsource(VERIFIER.catalog_fingerprint_from_snapshot)
        self.assertIn("canonical_sha256", source)
        self.assertNotIn("restore_semantic_compare", inspect.getsource(VERIFIER.classify_inspection))
        self.assertEqual(VERIFIER.catalog_fingerprint_from_snapshot({"a": 1}), VERIFIER.canonical_sha256({"a": 1}))

    def test_26_installer_execution_identity_remains_postgres(self):
        self.assertEqual(INSTALL.DB_USER, "postgres")
        self.assertIn("-U", inspect.getsource(INSTALL.psql_command))
        self.assertIn("DB_USER", inspect.getsource(INSTALL.psql_command))
        self.assertNotIn("supabase_admin", inspect.getsource(INSTALL.execute_verified_installer))
        self.assertEqual(LIFECYCLE.ADMIN_DB_USER, "supabase_admin")

    def test_27_confirmed_rollback_compared_against_state_b(self):
        source = inspect.getsource(INSTALL.install_mode)
        failed_at = source.index("failed_before_commit")
        rollback_verify = source.index("run_lifecycle_verifier(", failed_at)
        self.assertIn('"b"', source[rollback_verify:rollback_verify + 80])
        self.assertIn("Rollback was independently verified against State B.", source)

    def test_28_ambiguous_outcome_cannot_trigger_automatic_cleanup(self):
        source = inspect.getsource(INSTALL.install_mode)
        self.assertIn("EXIT_INSTALL_AMBIGUOUS", source)
        self.assertNotIn("revoke_mode", source)
        self.assertNotIn("REVOKE MAINTAIN", source)
        matrix = LIFECYCLE.failure_matrix()["F"]
        self.assertFalse(matrix["cleanup_safe"])
        self.assertTrue(matrix["further_approval_required"])

    def test_29_post_commit_verification_failure_classified_separately(self):
        source = inspect.getsource(INSTALL.install_mode)
        self.assertIn("EXIT_VERIFY_AFTER_COMMIT", source)
        self.assertIn("COMMIT was acknowledged, but independent verification failed", source)
        self.assertEqual(INSTALL.EXIT_VERIFY_AFTER_COMMIT, 50)
        self.assertNotEqual(INSTALL.EXIT_VERIFY_AFTER_COMMIT, INSTALL.EXIT_INSTALL_FAILED)

    def test_30_privilege_cleanup_failure_classified_separately(self):
        matrix = LIFECYCLE.failure_matrix()
        self.assertEqual(matrix["H"]["name"], "Installation verified but privilege cleanup fails")
        self.assertTrue(matrix["H"]["temporary_privilege_remains"])
        self.assertEqual(PRIV_CLI.EXIT_VERIFY_FAILED, 30)
        self.assertEqual(PRIV_CLI.EXIT_REVOKE_VERIFIED, 60)

    def test_31_no_automatic_retry(self):
        source = inspect.getsource(INSTALL.install_mode) + inspect.getsource(PRIV_CLI.grant_mode) + inspect.getsource(PRIV_CLI.revoke_mode)
        self.assertNotIn("for attempt", source)
        self.assertNotIn("retry(", source)
        for case in LIFECYCLE.failure_matrix().values():
            self.assertFalse(case["automatic_retry"])

    def test_32_no_automatic_restore(self):
        source = Path(INSTALL.__file__).read_text(encoding="utf-8") + Path(PREPARE.__file__).read_text(encoding="utf-8")
        self.assertNotIn("restore_working_local_backup.py --restore", source)
        for case in LIFECYCLE.failure_matrix().values():
            self.assertFalse(case["automatic_restore"])

    def test_33_no_automatic_service_resumption(self):
        source = inspect.getsource(INSTALL.install_mode)
        self.assertIn("Do not resume services.", source)
        for case in LIFECYCLE.failure_matrix().values():
            self.assertTrue(case["services_remain_stopped"])

    def test_34_r1_and_r2_checksums_unchanged(self):
        live = sha256_file(SCRIPT_DIR / "working_local_atomic_save_install.sql")
        self.assertEqual(live, R2)
        self.assertEqual(sha256_file(HISTORICAL.ORIGINAL_COPY), R1)
        self.assertEqual(sha256_file(HISTORICAL.CANDIDATE_COPY), R2)
        self.assertEqual(REVISION.HISTORICAL_INSTALLER_SHA256, R1)
        self.assertEqual(REVISION.APPROVED_REVISION_SHA256, R2)

    def test_35_preparation_mode_performs_no_database_mutation(self):
        source = Path(PREPARE.__file__).read_text(encoding="utf-8")
        self.assertNotIn("GRANT MAINTAIN", source)
        self.assertNotIn("REVOKE MAINTAIN", source)
        self.assertNotIn("--install", source)
        self.assertIn("working_installation_authorized", source)
        self.assertIn("privilege_mutation_authorized", source)
        parsed = PREPARE.parse_arguments(["--validate"])
        self.assertEqual(parsed["workspace_dir"], "")
        self.assertEqual(PREPARE.main(["--validate"]), 0)


if __name__ == "__main__":
    unittest.main(verbosity=2)
