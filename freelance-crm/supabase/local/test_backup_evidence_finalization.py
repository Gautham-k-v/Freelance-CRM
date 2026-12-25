#!/usr/bin/env python3
"""Offline regression tests for backup evidence finalization and rehearsal baselines."""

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
PENDING_PATH = Path("/Users/gautham/FreelanceCRM-working-local-backups/wlb_20261223T173833Z_12139d0c697d10f9/pending-manifest.json")
INSTALLER_SHA256 = "c43e3b4957e53f97cc7314c25c11bfe32c33e5736ee71627498071ff53fdd558"
ORIGINAL_CATALOG = "4cdb2e516b0978795f9a2387e3a18fbc90f498f53ab722e6627a0edf051b57a5"
ORIGINAL_METADATA = "2d445e125ae7dde5ca2b809c5c7521325ca8ac6754aabb62f1057c25b0d3a1c2"
RESTORED_CATALOG = "2b6f713e75221c0ce9e7f652b0debf19b64bcc0f90f8865bfa736998f49889aa"
RESTORED_METADATA = "c972a67efd439531bed5a1f973f038938633b84b41357439031609918ed33ca2"


def load_module(path: Path, name: str):
    spec = importlib.util.spec_from_file_location(name, path)
    if spec is None or spec.loader is None:
        raise RuntimeError(path.name + " could not be loaded.")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


RESTORE = load_module(SCRIPT_DIR / "restore_working_local_backup.py", "restore_working_local_backup")
VERIFIER = load_module(SCRIPT_DIR / "verify_working_local_atomic_save_postinstall.py", "verify_working_local_atomic_save_postinstall")
INSTALL = load_module(SCRIPT_DIR / "install_working_local_atomic_save.py", "install_working_local_atomic_save")
REHEARSE = load_module(SCRIPT_DIR / "rehearse_working_local_atomic_save.py", "rehearse_working_local_atomic_save")
SEMANTIC = load_module(SCRIPT_DIR / "restore_semantic_compare.py", "restore_semantic_compare")
SEMANTIC_EVIDENCE = load_module(SCRIPT_DIR / "restore_semantic_evidence.py", "restore_semantic_evidence")
ISOLATED = load_module(SCRIPT_DIR / "isolated_rehearsal_baseline.py", "isolated_rehearsal_baseline")
PENDING = json.loads(PENDING_PATH.read_text(encoding="utf-8"))
PENDING["_pending_sha256"] = hashlib.sha256(PENDING_PATH.read_bytes()).hexdigest()
RESOURCE = {
    "rehearsal_id": "wlr_20261223T174557Z_4e80450564eb",
    "container": "freelance-crm-rehearsal-db-wlr-20261223T174557Z-4e80450564eb",
    "container_id": "b5b75b67af7c677423deda8c05215663b388491fdcc0f40dd39ab1e5b3a0b15f",
    "volume": "freelance-crm-rehearsal-pgdata-wlr-20261223T174557Z-4e80450564eb",
    "network": "freelance-crm-rehearsal-net-wlr-20261223T174557Z-4e80450564eb",
    "network_id": "8bd323a67227b009ad61791a1c4e0af143cfa62927c0debed09e4932b0d9a731",
    "image_id": "sha256:0b64586fb84124b9070525a6528616594a1aa84a75d84cd4c3d43acc8de3ba92",
    "created_at": "2026-12-23T17:46:00+00:00",
}


def write_private(path: Path, payload: dict) -> dict:
    path.write_text(json.dumps(payload, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    os.chmod(path, 0o600)
    return {
        "path": str(path),
        "sha256": hashlib.sha256(path.read_bytes()).hexdigest(),
        "size_bytes": path.stat().st_size,
    }


def sample_proof() -> dict:
    return {
        "database_acl": {
            "original_datacl_is_null": False,
            "restored_datacl_is_null": False,
            "owner": "postgres",
            "exploded": [
                {"grantor": "postgres", "grantee": "PUBLIC", "privilege": "CONNECT", "grantable": False},
            ],
            "equivalent": True,
        },
        "table_acl_ordering": [{"schema": "auth", "table": "users", "owner": "supabase_auth_admin"}],
        "owner_default_acl": [
            {"schema": "public", "table": name, "owner": "postgres", "restored_acl_is_null": True}
            for name in (
                "email_outbox",
                "notification_email_status",
                "rate_limit_counters",
                "users",
                "workspace_settings",
            )
        ],
        "dropped_column_gaps": [
            {"schema": "auth", "table": "oauth_clients", "original_dropped_columns": [{"attnum": 2}], "restored_dropped_columns": []},
            {"schema": "auth", "table": "saml_relay_states", "original_dropped_columns": [{"attnum": 6}], "restored_dropped_columns": []},
        ],
        "visible_columns": {
            "original_count": 643,
            "restored_count": 643,
            "visible_order_and_attributes_match": True,
        },
        "internal_ri_triggers": {
            "original_count": 1,
            "restored_count": 1,
            "multiplicity_match": True,
            "keys": [{"schema": "auth", "table": "users", "constraint_name": "identities_user_id_fkey"}],
        },
        "application_triggers": {
            "count": 1,
            "exact_match": True,
            "triggers": [{"schema": "public", "table": "projects", "name": "projects_guard_progress"}],
        },
    }


def sample_semantic_payload(**overrides) -> dict:
    payload = {
        "schema_version": SEMANTIC_EVIDENCE.SCHEMA_VERSION,
        "header": SEMANTIC_EVIDENCE.HEADER,
        "evidence_id": PENDING["evidence_id"],
        "maintenance_window_id": PENDING["maintenance_window_id"],
        "pending_manifest_sha256": PENDING["_pending_sha256"],
        "database_backup_sha256": PENDING["database_backup_sha256"],
        "role_ownership_sha256": PENDING["role_ownership_sha256"],
        "database_metadata_sha256": PENDING["database_metadata_sha256"],
        "installer_sha256": PENDING["installer_sha256"],
        "original_catalog_fingerprint": ORIGINAL_CATALOG,
        "original_database_metadata_fingerprint": ORIGINAL_METADATA,
        "restored_raw_catalog_fingerprint": RESTORED_CATALOG,
        "restored_raw_database_metadata_fingerprint": RESTORED_METADATA,
        "raw_catalog_fingerprint_match": False,
        "raw_database_metadata_fingerprint_match": False,
        "semantic_compare_version": SEMANTIC_EVIDENCE.COMPARE_VERSION,
        "semantic_compare_sha256": SEMANTIC_EVIDENCE.compare_implementation_sha256(),
        "verified_at": "2026-12-23T18:10:00+00:00",
        "original_restore_completed_at": RESOURCE["created_at"],
        "isolated_identity": {
            "rehearsal_id": RESOURCE["rehearsal_id"],
            "container": RESOURCE["container"],
            "container_id": RESOURCE["container_id"],
            "volume": RESOURCE["volume"],
            "network": RESOURCE["network"],
            "network_id": RESOURCE["network_id"],
            "image_id": RESOURCE["image_id"],
        },
        "results": {
            "catalog_semantics_match": True,
            "database_metadata_semantics_match": True,
            "role_semantics_match": True,
            "relation_fingerprints_match": True,
            "sequence_state_match": True,
            "extension_inventory_match": True,
            "classification": "RESTORE SEMANTICS VERIFIED",
        },
        "proof": sample_proof(),
    }
    payload.update(overrides)
    return payload


def sample_final_evidence(semantic_artifact: dict, **overrides) -> dict:
    verification = {
        "raw_catalog_fingerprint": RESTORED_CATALOG,
        "raw_database_metadata_fingerprint": RESTORED_METADATA,
        "raw_catalog_fingerprint_match": False,
        "raw_database_metadata_fingerprint_match": False,
        "classification": "RESTORE SEMANTICS VERIFIED",
    }
    payload = RESTORE.build_final_evidence(
        PENDING,
        RESOURCE,
        RESOURCE["created_at"],
        semantic_artifact,
        verification,
        "2026-12-23T18:10:00+00:00",
    )
    payload.update(overrides)
    return payload


class EvidenceFinalizationTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        os.chmod(self.root, 0o700)

    def tearDown(self):
        self.temp.cleanup()

    def write_valid_pair(self):
        semantic_path = self.root / "semantic.json"
        semantic_artifact = write_private(semantic_path, sample_semantic_payload())
        evidence_path = self.root / "evidence.json"
        evidence_artifact = write_private(evidence_path, sample_final_evidence(semantic_artifact))
        return evidence_path, semantic_path, evidence_artifact, semantic_artifact

    def test_01_valid_semantic_evidence_finalization(self):
        evidence_path, _, _, _ = self.write_valid_pair()
        payload = VERIFIER.validate_backup_evidence(str(evidence_path), INSTALLER_SHA256, maintenance_window_id=PENDING["maintenance_window_id"])
        self.assertEqual(payload["baseline_catalog_fingerprint"], ORIGINAL_CATALOG)
        self.assertEqual(payload["restore_verification"]["raw_catalog_fingerprint_match"], False)

    def test_02_missing_supplemental_proof(self):
        semantic_path = self.root / "semantic.json"
        payload = sample_semantic_payload()
        del payload["proof"]["dropped_column_gaps"]
        artifact = write_private(semantic_path, payload)
        evidence_path = self.root / "evidence.json"
        write_private(evidence_path, sample_final_evidence(artifact))
        with self.assertRaises(VERIFIER.VerificationError):
            VERIFIER.validate_backup_evidence(str(evidence_path), INSTALLER_SHA256)

    def test_03_tampered_semantic_proof(self):
        evidence_path, semantic_path, _, _ = self.write_valid_pair()
        payload = json.loads(semantic_path.read_text(encoding="utf-8"))
        payload["results"]["catalog_semantics_match"] = False
        write_private(semantic_path, payload)
        with self.assertRaises(VERIFIER.VerificationError):
            VERIFIER.validate_backup_evidence(str(evidence_path), INSTALLER_SHA256)

    def test_04_incorrect_backup_identity(self):
        evidence_path, semantic_path, _, artifact = self.write_valid_pair()
        payload = sample_semantic_payload(evidence_id="wlb_wrong")
        artifact = write_private(semantic_path, payload)
        write_private(evidence_path, sample_final_evidence(artifact))
        with self.assertRaises(VERIFIER.VerificationError):
            VERIFIER.validate_backup_evidence(str(evidence_path), INSTALLER_SHA256)

    def test_05_incorrect_isolated_resource_identity(self):
        evidence_path, semantic_path, _, _ = self.write_valid_pair()
        payload = sample_semantic_payload()
        payload["isolated_identity"]["container_id"] = "0" * 64
        artifact = write_private(semantic_path, payload)
        write_private(evidence_path, sample_final_evidence(artifact))
        with self.assertRaises(VERIFIER.VerificationError):
            VERIFIER.validate_backup_evidence(str(evidence_path), INSTALLER_SHA256)

    def test_06_incorrect_maintenance_window(self):
        evidence_path, _, _, _ = self.write_valid_pair()
        with self.assertRaises(VERIFIER.VerificationError):
            VERIFIER.validate_backup_evidence(str(evidence_path), INSTALLER_SHA256, maintenance_window_id="wlmw_wrong")

    def test_07_incorrect_original_raw_fingerprint(self):
        evidence_path, _, _, artifact = self.write_valid_pair()
        evidence = sample_final_evidence(artifact, baseline_catalog_fingerprint="0" * 64)
        write_private(evidence_path, evidence)
        with self.assertRaises(VERIFIER.VerificationError):
            VERIFIER.validate_backup_evidence(str(evidence_path), INSTALLER_SHA256)

    def test_08_incorrect_restored_raw_fingerprint(self):
        evidence_path, semantic_path, _, _ = self.write_valid_pair()
        payload = sample_semantic_payload(restored_raw_catalog_fingerprint="1" * 64)
        artifact = write_private(semantic_path, payload)
        write_private(evidence_path, sample_final_evidence(artifact))
        with self.assertRaises(VERIFIER.VerificationError):
            VERIFIER.validate_backup_evidence(str(evidence_path), INSTALLER_SHA256)

    def test_09_changed_artifact_checksum(self):
        evidence_path, _, _, artifact = self.write_valid_pair()
        evidence = sample_final_evidence(artifact, database_backup_sha256="2" * 64)
        write_private(evidence_path, evidence)
        with self.assertRaises(VERIFIER.VerificationError):
            VERIFIER.validate_backup_evidence(str(evidence_path), INSTALLER_SHA256)

    def test_10_unexplained_semantic_difference(self):
        with self.assertRaises(SEMANTIC.SemanticCompareError):
            SEMANTIC.compare_catalog_semantics(
                {
                    "functions": [],
                    "triggers": [],
                    "policies": [],
                    "rls": [{"schema": "public", "table": "items", "owner": "postgres"}],
                    "columns": [],
                    "constraints": [],
                    "indexes": [{"schema": "public", "table": "items", "name": "changed"}],
                    "table_acls": [],
                    "column_acls": [],
                    "sequences": [],
                },
                {
                    "functions": [],
                    "triggers": [],
                    "policies": [],
                    "rls": [{"schema": "public", "table": "items", "owner": "postgres"}],
                    "columns": [],
                    "constraints": [],
                    "indexes": [],
                    "table_acls": [],
                    "column_acls": [],
                    "sequences": [],
                },
            )

    def test_11_incorrect_role_or_acl_semantics(self):
        with self.assertRaises(SEMANTIC.SemanticCompareError):
            SEMANTIC.compare_database_metadata_semantics(
                {
                    "database": "postgres",
                    "owner": "postgres",
                    "encoding": "UTF8",
                    "collate": "en_US.UTF-8",
                    "ctype": "en_US.UTF-8",
                    "locale_provider": "i",
                    "locale": "en-US",
                    "icu_locale": "en-US",
                    "icu_rules": None,
                    "collversion": "153.121",
                    "tablespace": "pg_default",
                    "connection_limit": -1,
                    "privileges": "{postgres=CTc/postgres}",
                    "database_settings": [],
                    "role_database_settings": [],
                },
                {
                    "database": "postgres",
                    "owner": "postgres",
                    "encoding": "UTF8",
                    "collate": "en_US.UTF-8",
                    "ctype": "en_US.UTF-8",
                    "locale_provider": "i",
                    "locale": "en-US",
                    "icu_locale": "en-US",
                    "icu_rules": None,
                    "collversion": "153.121",
                    "tablespace": "pg_default",
                    "connection_limit": -1,
                    "privileges": "{=Tc/postgres,postgres=CTc/postgres}",
                    "database_settings": [],
                    "role_database_settings": [],
                },
            )

    def test_12_missing_internal_trigger(self):
        baseline = {
            "functions": [],
            "triggers": [{
                "schema": "auth",
                "table": "users",
                "name": "RI_ConstraintTrigger_a_1",
                "enabled": "O",
                "internal": True,
                "constraint_name": "identities_user_id_fkey",
                "definition": 'CREATE CONSTRAINT TRIGGER "RI_ConstraintTrigger_a_1" AFTER DELETE ON auth.users FROM auth.identities NOT DEFERRABLE INITIALLY IMMEDIATE FOR EACH ROW EXECUTE FUNCTION "RI_FKey_cascade_del"()',
            }],
            "policies": [],
            "rls": [],
            "columns": [],
            "constraints": [],
            "indexes": [],
            "table_acls": [],
            "column_acls": [],
            "sequences": [],
        }
        current = dict(baseline)
        current["triggers"] = []
        with self.assertRaises(SEMANTIC.SemanticCompareError):
            SEMANTIC.compare_catalog_semantics(current, baseline)

    def test_13_changed_visible_column_ordering(self):
        with self.assertRaises(SEMANTIC.SemanticCompareError):
            SEMANTIC.compare_columns(
                [{"schema": "auth", "table": "oauth_clients", "column": "id", "number": 2, "type": "uuid", "not_null": True},
                 {"schema": "auth", "table": "oauth_clients", "column": "client_secret_hash", "number": 1, "type": "text", "not_null": False}],
                [{"schema": "auth", "table": "oauth_clients", "column": "id", "number": 1, "type": "uuid", "not_null": True},
                 {"schema": "auth", "table": "oauth_clients", "column": "client_secret_hash", "number": 3, "type": "text", "not_null": False}],
            )

    def test_14_rejection_of_evidence_overwrites(self):
        path = self.root / "evidence.json"
        write_private(path, {"header": "x"})
        with self.assertRaises(RESTORE.RestoreError):
            RESTORE.write_private_json(path, {"header": "y"})

    def test_15_rejection_of_symbolic_links(self):
        evidence_path, _, _, _ = self.write_valid_pair()
        link = self.root / "evidence-link.json"
        link.symlink_to(evidence_path)
        with self.assertRaises(VERIFIER.VerificationError):
            VERIFIER.validate_backup_evidence(str(link), INSTALLER_SHA256)

    def test_16_no_evidence_creation_after_verification_failure(self):
        source = inspect.getsource(RESTORE.finalize_mode)
        self.assertLess(source.index("verify_restored_baseline"), source.index("write_final_evidence"))
        self.assertIn("EXIT_VERIFY_FAILED", source)

    def test_17_successful_isolated_rehearsal_baseline_selection(self):
        source = inspect.getsource(REHEARSE.rehearse)
        self.assertIn("verify_semantic_restored_baseline", source)
        self.assertIn("capture_isolated_raw_baseline", source)
        self.assertIn("isolated_evidence", source)
        self.assertIn("FINAL_STATE_VERIFIED", source)

    def test_18_controlled_rollback_baseline_selection(self):
        source = inspect.getsource(REHEARSE.rehearse)
        self.assertIn("BASELINE_PRESERVED", source)
        self.assertIn("isolated_evidence", source)

    def test_19_rejection_of_cross_instance_raw_baseline_reuse(self):
        baseline = {
            "identity": {
                "rehearsal_id": RESOURCE["rehearsal_id"],
                "container": RESOURCE["container"],
                "container_id": RESOURCE["container_id"],
                "volume": RESOURCE["volume"],
                "network": RESOURCE["network"],
                "image_id": RESOURCE["image_id"],
            }
        }
        other = dict(RESOURCE)
        other["container_id"] = "f" * 64
        with self.assertRaises(ISOLATED.IsolatedBaselineError):
            ISOLATED.require_same_instance(baseline, other)

    def test_20_unexpected_installer_catalog_change_remains_rejected(self):
        source = inspect.getsource(VERIFIER.evaluate_catalog_against_baseline)
        self.assertIn("after != before", source)
        self.assertNotIn("compare_catalog_semantics", source)

    def test_21_unexpected_application_data_change_remains_rejected(self):
        source = inspect.getsource(VERIFIER.evaluate_preservation)
        self.assertIn("Fingerprint mismatch", source)
        rehearsal = inspect.getsource(REHEARSE.classify_restored_state)
        self.assertIn("classify_inspection", rehearsal)

    def test_22_working_local_strict_verification_remains_unchanged(self):
        source = inspect.getsource(VERIFIER.classify_inspection)
        self.assertIn("evaluate_catalog_against_baseline", source)
        self.assertNotIn("restore_semantic_compare", source)
        self.assertEqual(VERIFIER.CONTAINER, "supabase_db_freelance-crm-local")

    def test_23_installer_identity_remains_postgres(self):
        self.assertEqual(INSTALL.DB_USER, "postgres")
        self.assertEqual(VERIFIER.DB_USER, "postgres")
        self.assertEqual(RESTORE.DB_USER, "postgres")

    def test_24_installer_checksum_remains_unchanged(self):
        digest = hashlib.sha256((SCRIPT_DIR / "working_local_atomic_save_install.sql").read_bytes()).hexdigest()
        revision = load_module(SCRIPT_DIR / "installer_revision.py", "installer_revision")
        pending = json.loads(PENDING_PATH.read_text(encoding="utf-8"))
        self.assertEqual(pending["installer_sha256"], INSTALLER_SHA256)
        self.assertEqual(revision.HISTORICAL_INSTALLER_SHA256, INSTALLER_SHA256)
        self.assertEqual(digest, revision.APPROVED_REVISION_SHA256)
        self.assertEqual(VERIFIER.REPORTED_INSTALLER_SHA256, INSTALLER_SHA256)
        identity = revision.resolve_live_installer_identity()
        self.assertEqual(identity["historical_installer_sha256"], INSTALLER_SHA256)

    def test_25_no_rehearsal_or_installation_during_evidence_finalization(self):
        source = inspect.getsource(RESTORE.finalize_mode)
        self.assertNotIn("rehearse", source)
        self.assertNotIn("--install", source)
        self.assertIn("A new restoration was not executed.", source)
        self.assertNotIn("provision_environment", source)


if __name__ == "__main__":
    unittest.main(verbosity=2)
