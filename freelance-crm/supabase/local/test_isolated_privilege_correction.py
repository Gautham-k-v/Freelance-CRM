#!/usr/bin/env python3
"""Offline regression tests for isolated storage.migrations privilege correction."""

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
RESOURCE = {
    "rehearsal_id": "wlr_20261223T174557Z_4e80450564eb",
    "container": "freelance-crm-rehearsal-db-wlr-20261223T174557Z-4e80450564eb",
    "container_id": "b5b75b67af7c677423deda8c05215663b388491fdcc0f40dd39ab1e5b3a0b15f",
    "volume": "freelance-crm-rehearsal-pgdata-wlr-20261223T174557Z-4e80450564eb",
    "network": "freelance-crm-rehearsal-net-wlr-20261223T174557Z-4e80450564eb",
    "image_id": "sha256:0b64586fb84124b9070525a6528616594a1aa84a75d84cd4c3d43acc8de3ba92",
    "database": "postgres",
}
EVIDENCE = {
    "evidence_id": "wlb_20261223T173833Z_12139d0c697d10f9",
    "maintenance_window_id": "wlmw_20261223T173608Z_86e8890d454d316c",
    "_evidence_sha256": "06304516cf321b2d4c5d58994578060ec0bd99ec42152bccb87b49e3c34e362d",
}
GRANT_ACL = "{supabase_storage_admin=arwdDxtm/supabase_storage_admin,postgres=m/supabase_storage_admin}"
EXPLICIT_OWNER_ACL = "{supabase_storage_admin=arwdDxtm/supabase_storage_admin}"


def load_module(path: Path, name: str):
    spec = importlib.util.spec_from_file_location(name, path)
    if spec is None or spec.loader is None:
        raise RuntimeError(path.name + " could not be loaded.")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


HELPER = load_module(SCRIPT_DIR / "isolated_privilege_correction.py", "isolated_privilege_correction")
CLI = load_module(SCRIPT_DIR / "correct_isolated_storage_migrations_privilege.py", "correct_isolated_storage_migrations_privilege")
REHEARSE = load_module(SCRIPT_DIR / "rehearse_working_local_atomic_save.py", "rehearse_working_local_atomic_save")
RESTORE = load_module(SCRIPT_DIR / "restore_working_local_backup.py", "restore_working_local_backup")
VERIFIER = load_module(SCRIPT_DIR / "verify_working_local_atomic_save_postinstall.py", "verify_working_local_atomic_save_postinstall")
INSTALL = load_module(SCRIPT_DIR / "install_working_local_atomic_save.py", "install_working_local_atomic_save")


def sha256_file(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def valid_auth(**overrides):
    values = {
        "installer_sha256": INSTALLER_SHA256,
        "maintenance_window_id": EVIDENCE["maintenance_window_id"],
        "authorization_phrase": HELPER.GRANT_AUTH_PHRASE,
        "evidence_id": EVIDENCE["evidence_id"],
        "backup_evidence_sha256": EVIDENCE["_evidence_sha256"],
        "rehearsal_id": RESOURCE["rehearsal_id"],
        "container": RESOURCE["container"],
        "container_id": RESOURCE["container_id"],
        "volume": RESOURCE["volume"],
        "network": RESOURCE["network"],
        "table": "storage.migrations",
        "grantee": "postgres",
        "privilege": "MAINTAIN",
        "grant_option": "false",
    }
    values.update(overrides)
    return values


def valid_payload(**overrides):
    payload = {
        "header": HELPER.HEADER,
        "schema_version": HELPER.SCHEMA_VERSION,
        "evidence_id": EVIDENCE["evidence_id"],
        "maintenance_window_id": EVIDENCE["maintenance_window_id"],
        "backup_evidence_sha256": EVIDENCE["_evidence_sha256"],
        "installer_sha256": INSTALLER_SHA256,
        "isolated_identity": {
            "rehearsal_id": RESOURCE["rehearsal_id"],
            "container": RESOURCE["container"],
            "container_id": RESOURCE["container_id"],
            "volume": RESOURCE["volume"],
            "network": RESOURCE["network"],
            "image_id": RESOURCE["image_id"],
        },
        "original_isolated_raw_catalog_fingerprint": "2b6f713e75221c0ce9e7f652b0debf19b64bcc0f90f8865bfa736998f49889aa",
        "original_isolated_raw_database_metadata_fingerprint": "c972a67efd439531bed5a1f973f038938633b84b41357439031609918ed33ca2",
        "corrected_isolated_raw_catalog_fingerprint": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
        "corrected_isolated_raw_database_metadata_fingerprint": "c972a67efd439531bed5a1f973f038938633b84b41357439031609918ed33ca2",
        "original_raw_acl": None,
        "corrected_raw_acl": GRANT_ACL,
        "authorized_acl_delta": {
            "added": [{
                "grantor": "supabase_storage_admin",
                "grantee": "postgres",
                "privilege": "MAINTAIN",
                "grantable": False,
            }]
        },
        "executed_at": "2026-12-24T06:00:00+00:00",
        "verification_result": "PRIVILEGE CORRECTION VERIFIED",
        "raw_catalog_match_to_pre_grant": False,
        "pre_grant_semantic_verification": "RESTORE SEMANTICS VERIFIED",
        "pre_grant_baseline_classification": "BASELINE PRESERVED",
        "original_isolated_catalog_snapshot": {"table_acls": []},
    }
    payload.update(overrides)
    return payload


class IsolatedPrivilegeCorrectionTests(unittest.TestCase):
    def test_01_exact_authorized_maintain_grant(self):
        self.assertEqual(HELPER.refuse_unauthorized_sql(HELPER.GRANT_SQL), HELPER.GRANT_SQL)
        delta = HELPER.authorized_grant_delta(None, GRANT_ACL)
        self.assertEqual(delta["added"][0]["privilege"], "MAINTAIN")
        HELPER.validate_grant_authorization(valid_auth(), RESOURCE, EVIDENCE, INSTALLER_SHA256, EVIDENCE["maintenance_window_id"])

    def test_02_incorrect_table_rejected(self):
        with self.assertRaises(HELPER.PrivilegeCorrectionError):
            HELPER.refuse_unauthorized_sql("GRANT MAINTAIN ON TABLE storage.objects TO postgres;")
        with self.assertRaises(HELPER.PrivilegeCorrectionError):
            HELPER.validate_grant_authorization(valid_auth(table="storage.objects"), RESOURCE, EVIDENCE, INSTALLER_SHA256, EVIDENCE["maintenance_window_id"])

    def test_03_incorrect_grantee_rejected(self):
        with self.assertRaises(HELPER.PrivilegeCorrectionError):
            HELPER.refuse_unauthorized_sql("GRANT MAINTAIN ON TABLE storage.migrations TO authenticated;")
        with self.assertRaises(HELPER.PrivilegeCorrectionError):
            HELPER.validate_grant_authorization(valid_auth(grantee="authenticated"), RESOURCE, EVIDENCE, INSTALLER_SHA256, EVIDENCE["maintenance_window_id"])

    def test_04_additional_privileges_rejected(self):
        with self.assertRaises(HELPER.PrivilegeCorrectionError):
            HELPER.refuse_unauthorized_sql("GRANT MAINTAIN, UPDATE ON TABLE storage.migrations TO postgres;")
        with self.assertRaises(HELPER.PrivilegeCorrectionError):
            HELPER.authorized_grant_delta(None, "{supabase_storage_admin=arwdDxtm/supabase_storage_admin,postgres=mw/supabase_storage_admin}")

    def test_05_grant_option_rejected(self):
        with self.assertRaises(HELPER.PrivilegeCorrectionError):
            HELPER.refuse_unauthorized_sql("GRANT MAINTAIN ON TABLE storage.migrations TO postgres WITH GRANT OPTION;")
        with self.assertRaises(HELPER.PrivilegeCorrectionError):
            HELPER.validate_grant_authorization(valid_auth(grant_option="true"), RESOURCE, EVIDENCE, INSTALLER_SHA256, EVIDENCE["maintenance_window_id"])

    def test_06_working_local_target_rejected(self):
        with self.assertRaises(RESTORE.RestoreError):
            RESTORE.refuse_working_or_forbidden_target("supabase_db_freelance-crm-local")
        with self.assertRaises(HELPER.PrivilegeCorrectionError):
            HELPER.validate_grant_authorization(
                valid_auth(container="supabase_db_freelance-crm-local"),
                {**RESOURCE, "container": "supabase_db_freelance-crm-local"},
                EVIDENCE,
                INSTALLER_SHA256,
                EVIDENCE["maintenance_window_id"],
            )

    def test_07_disposable_concurrency_target_rejected(self):
        with self.assertRaises(HELPER.PrivilegeCorrectionError):
            HELPER.validate_grant_authorization(
                valid_auth(database="freelance_crm_concurrency_test"),
                {**RESOURCE, "database": "freelance_crm_concurrency_test"},
                EVIDENCE,
                INSTALLER_SHA256,
                EVIDENCE["maintenance_window_id"],
            )
        with self.assertRaises(RESTORE.RestoreError):
            RESTORE.isolated_admin_psql_command("freelance-crm-rehearsal-db", tuples_only=True, database="freelance_crm_concurrency_test")

    def test_08_incorrect_isolated_resource_identity_rejected(self):
        with self.assertRaises(HELPER.PrivilegeCorrectionError):
            HELPER.validate_grant_authorization(valid_auth(container_id="f" * 64), RESOURCE, EVIDENCE, INSTALLER_SHA256, EVIDENCE["maintenance_window_id"])

    def test_09_incorrect_backup_evidence_binding_rejected(self):
        with self.assertRaises(HELPER.PrivilegeCorrectionError):
            HELPER.validate_grant_authorization(valid_auth(backup_evidence_sha256="0" * 64), RESOURCE, EVIDENCE, INSTALLER_SHA256, EVIDENCE["maintenance_window_id"])
        with self.assertRaises(HELPER.PrivilegeCorrectionError):
            HELPER.validate_privilege_evidence_payload(valid_payload(backup_evidence_sha256="0" * 64), resource=RESOURCE, backup_evidence=EVIDENCE)

    def test_10_incorrect_maintenance_window_rejected(self):
        with self.assertRaises(HELPER.PrivilegeCorrectionError):
            HELPER.validate_grant_authorization(valid_auth(maintenance_window_id="wlmw_other"), RESOURCE, EVIDENCE, INSTALLER_SHA256, EVIDENCE["maintenance_window_id"])

    def test_11_unexpected_pre_grant_baseline_rejected(self):
        state = {
            "exists": True,
            "owner": "supabase_storage_admin",
            "raw_acl": None,
            "rolsuper": False,
            "maintain": False,
            "insert": False,
            "update": False,
            "delete": False,
            "truncate": False,
            "row_count": 82,
            "fingerprint": "deadbeef",
            "current_user": "postgres",
            "unix_socket": True,
        }
        with self.assertRaises(HELPER.PrivilegeCorrectionError):
            HELPER.require_pre_grant_state(state, "ce7fc57720c9b67b881eac6e6ea5f7be")

    def test_12_unexpected_acl_delta_rejected(self):
        with self.assertRaises(HELPER.PrivilegeCorrectionError):
            HELPER.authorized_grant_delta(None, "{supabase_storage_admin=arwdDxtm/supabase_storage_admin,postgres=r/supabase_storage_admin}")

    def test_13_unexpected_role_membership_change_rejected(self):
        before = {
            "memberships": ["anon"],
            "row_count": 82,
            "fingerprint": "abc",
            "raw_acl": None,
        }
        after = {
            "owner": "supabase_storage_admin",
            "rolsuper": False,
            "maintain": True,
            "maintain_grantable": False,
            "insert": False,
            "update": False,
            "delete": False,
            "truncate": False,
            "memberships": ["anon", "supabase_storage_admin"],
            "row_count": 82,
            "fingerprint": "abc",
            "raw_acl": GRANT_ACL,
        }
        with self.assertRaises(HELPER.PrivilegeCorrectionError):
            HELPER.require_post_grant_state(after, before)

    def test_14_unexpected_data_change_rejected(self):
        before = {
            "memberships": ["anon"],
            "row_count": 82,
            "fingerprint": "abc",
            "raw_acl": None,
        }
        after = {
            "owner": "supabase_storage_admin",
            "rolsuper": False,
            "maintain": True,
            "maintain_grantable": False,
            "insert": False,
            "update": False,
            "delete": False,
            "truncate": False,
            "memberships": ["anon"],
            "row_count": 83,
            "fingerprint": "changed",
            "raw_acl": GRANT_ACL,
        }
        with self.assertRaises(HELPER.PrivilegeCorrectionError):
            HELPER.require_post_grant_state(after, before)

    def test_15_privilege_correction_evidence_tampering_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "evidence.json"
            payload = valid_payload()
            path.write_text(json.dumps(payload) + "\n", encoding="utf-8")
            os.chmod(path, 0o600)
            digest = sha256_file(path)
            HELPER.validate_privilege_evidence_file(str(path), digest, resource=RESOURCE, backup_evidence=EVIDENCE)
            path.write_text(json.dumps(valid_payload(verification_result="PASS")) + "\n", encoding="utf-8")
            os.chmod(path, 0o600)
            with self.assertRaises(HELPER.PrivilegeCorrectionError):
                HELPER.validate_privilege_evidence_file(str(path), digest, resource=RESOURCE, backup_evidence=EVIDENCE)

    def test_16_cross_instance_privilege_evidence_reuse_rejected(self):
        other = dict(RESOURCE)
        other["container_id"] = "f" * 64
        with self.assertRaises(HELPER.PrivilegeCorrectionError):
            HELPER.validate_privilege_evidence_payload(valid_payload(), resource=other, backup_evidence=EVIDENCE)

    def test_17_corrected_isolated_raw_baseline_selection(self):
        source = inspect.getsource(REHEARSE.rehearse)
        self.assertIn("privilege_correction_evidence", source)
        self.assertIn("verify_privilege_corrected_baseline", source)
        self.assertIn("capture_isolated_raw_baseline", source)
        self.assertIn("evidence_for_isolated_instance", source)

    def test_18_unexpected_installer_catalog_change_rejected(self):
        source = inspect.getsource(VERIFIER.evaluate_catalog_against_baseline)
        self.assertIn("Unrelated table privilege changed", source)
        self.assertNotIn("compare_catalog_semantics", source)

    def test_19_original_working_local_strict_verification_preserved(self):
        source = inspect.getsource(VERIFIER.classify_inspection)
        self.assertIn("evaluate_catalog_against_baseline", source)
        self.assertNotIn("isolated_privilege_correction", source)
        self.assertEqual(VERIFIER.CONTAINER, "supabase_db_freelance-crm-local")

    def test_20_installer_execution_identity_remains_postgres(self):
        self.assertEqual(RESTORE.DB_USER, "postgres")
        self.assertEqual(VERIFIER.DB_USER, "postgres")
        command = RESTORE.rehearsal_psql_command(RESOURCE["container"], tuples_only=False)
        self.assertIn("postgres", command)
        self.assertNotIn("supabase_admin", command)

    def test_21_installer_checksum_unchanged(self):
        digest = hashlib.sha256((SCRIPT_DIR / "working_local_atomic_save_install.sql").read_bytes()).hexdigest()
        revision = load_module(SCRIPT_DIR / "installer_revision.py", "installer_revision")
        self.assertEqual(HELPER.APPROVED_INSTALLER_SHA256, INSTALLER_SHA256)
        self.assertEqual(revision.HISTORICAL_INSTALLER_SHA256, INSTALLER_SHA256)
        self.assertEqual(digest, revision.APPROVED_REVISION_SHA256)
        identity = revision.resolve_live_installer_identity()
        self.assertEqual(identity["historical_installer_sha256"], INSTALLER_SHA256)
        self.assertEqual(identity["execution_installer_sha256"], digest)
        self.assertNotEqual(digest, INSTALLER_SHA256)

    def test_22_previous_failed_rehearsal_evidence_preserved(self):
        self.assertEqual(sha256_file(PREVIOUS_RESULT), PREVIOUS_RESULT_SHA256)
        self.assertEqual(sha256_file(PREVIOUS_LOG), PREVIOUS_LOG_SHA256)
        source = inspect.getsource(REHEARSE.write_private_result)
        self.assertIn("token_hex", source)

    def test_23_privilege_cleanup_verification_handles_null_versus_explicit_acl(self):
        assessment = HELPER.cleanup_acl_assessment(None, EXPLICIT_OWNER_ACL)
        self.assertFalse(assessment["raw_acl_restored_exactly"])
        self.assertTrue(assessment["semantic_acl_match"])
        self.assertTrue(assessment["null_versus_explicit"])
        exact = HELPER.cleanup_acl_assessment(None, None)
        self.assertTrue(exact["raw_acl_restored_exactly"])
        self.assertTrue(exact["semantic_acl_match"])

    def test_24_no_automatic_retry(self):
        source = inspect.getsource(CLI.grant_mode)
        self.assertEqual(source.count("run_isolated_admin_sql"), 1)
        self.assertNotIn("for attempt", source)
        self.assertNotIn("retry", source.lower())
        rehearsal = inspect.getsource(REHEARSE.rehearse)
        self.assertEqual(rehearsal.count("execute_sql_bytes"), 1)

    def test_25_no_working_local_privilege_mutation(self):
        source = inspect.getsource(CLI.grant_mode) + inspect.getsource(CLI.revoke_mode)
        self.assertIn("refuse_working_or_forbidden_target", source)
        self.assertIn("verify_isolated_admin_executor", source)
        self.assertNotIn("supabase_db_freelance-crm-local", source)
        self.assertNotIn("WORKING_CONTAINER", inspect.getsource(HELPER.refuse_unauthorized_sql))


if __name__ == "__main__":
    unittest.main(verbosity=2)
