#!/usr/bin/env python3
"""Offline regression tests for restore-semantic comparison."""

from __future__ import annotations

import hashlib
import importlib.util
import inspect
import unittest
from pathlib import Path

SCRIPT_DIR = Path(__file__).resolve().parent
INSTALLER_SHA256 = "c43e3b4957e53f97cc7314c25c11bfe32c33e5736ee71627498071ff53fdd558"


def load_module(path: Path, name: str):
    spec = importlib.util.spec_from_file_location(name, path)
    if spec is None or spec.loader is None:
        raise RuntimeError(path.name + " could not be loaded.")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


SEMANTIC = load_module(SCRIPT_DIR / "restore_semantic_compare.py", "restore_semantic_compare")
RESTORE = load_module(SCRIPT_DIR / "restore_working_local_backup.py", "restore_working_local_backup")
VERIFIER = load_module(SCRIPT_DIR / "verify_working_local_atomic_save_postinstall.py", "verify_working_local_atomic_save_postinstall")
INSTALL = load_module(SCRIPT_DIR / "install_working_local_atomic_save.py", "install_working_local_atomic_save")
REHEARSE = load_module(SCRIPT_DIR / "rehearse_working_local_atomic_save.py", "rehearse_working_local_atomic_save")


def table_acl_row(acl, schema="public", table="items"):
    return {"schema": schema, "table": table, "acl": acl}


def column_row(name, number, col_type="text", not_null=False, schema="auth", table="oauth_clients"):
    return {
        "schema": schema,
        "table": table,
        "column": name,
        "number": number,
        "type": col_type,
        "not_null": not_null,
    }


def trigger_row(**overrides):
    row = {
        "schema": "auth",
        "table": "users",
        "name": "RI_ConstraintTrigger_a_17512",
        "enabled": "O",
        "internal": True,
        "constraint_name": "identities_user_id_fkey",
        "definition": 'CREATE CONSTRAINT TRIGGER "RI_ConstraintTrigger_a_17512" AFTER DELETE ON auth.users FROM auth.identities NOT DEFERRABLE INITIALLY IMMEDIATE FOR EACH ROW EXECUTE FUNCTION "RI_FKey_cascade_del"()',
    }
    row.update(overrides)
    return row


def user_trigger(**overrides):
    row = {
        "schema": "public",
        "table": "projects",
        "name": "projects_guard_progress",
        "enabled": "O",
        "internal": False,
        "constraint_name": None,
        "definition": "CREATE TRIGGER projects_guard_progress BEFORE UPDATE ON projects FOR EACH ROW EXECUTE FUNCTION projects_guard_progress()",
    }
    row.update(overrides)
    return row


def catalog_snapshot(**overrides):
    snapshot = {
        "functions": [{"signature": "public.example()", "name": "example"}],
        "triggers": [trigger_row(), user_trigger()],
        "policies": [{"schema": "public", "table": "items", "name": "items_select"}],
        "rls": [{"schema": "public", "table": "items", "rls_enabled": True, "rls_forced": False, "owner": "postgres"}],
        "columns": [column_row("id", 1, "uuid", True, "public", "items"), column_row("name", 2, "text", False, "public", "items")],
        "constraints": [{"schema": "public", "table": "items", "name": "items_pkey"}],
        "indexes": [{"schema": "public", "table": "items", "name": "items_pkey"}],
        "table_acls": [table_acl_row("{postgres=arwdDxtm/postgres}")],
        "column_acls": [{"schema": "public", "table": "items", "column": "id", "acl": None}],
        "sequences": [{"schema": "public", "name": "items_id_seq", "start_value": 1, "increment_by": 1, "max_value": 10, "min_value": 1, "cache_size": 1, "cycle": False}],
    }
    snapshot.update(overrides)
    return snapshot


def metadata(**overrides):
    payload = {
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
        "privileges": "{=Tc/postgres,postgres=CTc/postgres,dashboard_user=CTc/postgres}",
        "database_privileges": [
            {"grantee": "PUBLIC", "privilege": "CONNECT", "grantable": False},
            {"grantee": "PUBLIC", "privilege": "TEMPORARY", "grantable": False},
            {"grantee": "dashboard_user", "privilege": "CONNECT", "grantable": False},
            {"grantee": "dashboard_user", "privilege": "CREATE", "grantable": False},
            {"grantee": "dashboard_user", "privilege": "TEMPORARY", "grantable": False},
            {"grantee": "postgres", "privilege": "CONNECT", "grantable": False},
            {"grantee": "postgres", "privilege": "CREATE", "grantable": False},
            {"grantee": "postgres", "privilege": "TEMPORARY", "grantable": False},
        ],
        "database_settings": ["app.settings.jwt_exp=3600"],
        "role_database_settings": [],
    }
    payload.update(overrides)
    return payload


class RestoreSemanticCompareTests(unittest.TestCase):
    def test_01_equivalent_database_acl_ordering(self):
        baseline = metadata()
        current = metadata(privileges="{postgres=CTc/postgres,=Tc/postgres,dashboard_user=CTc/postgres}")
        SEMANTIC.compare_database_metadata_semantics(current, baseline)

    def test_02_changed_database_privilege(self):
        current = metadata(
            privileges="{=Tc/postgres,postgres=CTc/postgres,dashboard_user=Cc/postgres}",
            database_privileges=[
                {"grantee": "PUBLIC", "privilege": "CONNECT", "grantable": False},
                {"grantee": "PUBLIC", "privilege": "TEMPORARY", "grantable": False},
                {"grantee": "dashboard_user", "privilege": "CONNECT", "grantable": False},
                {"grantee": "dashboard_user", "privilege": "CREATE", "grantable": False},
                {"grantee": "postgres", "privilege": "CONNECT", "grantable": False},
                {"grantee": "postgres", "privilege": "CREATE", "grantable": False},
                {"grantee": "postgres", "privilege": "TEMPORARY", "grantable": False},
            ],
        )
        with self.assertRaises(SEMANTIC.SemanticCompareError):
            SEMANTIC.compare_database_metadata_semantics(current, metadata())

    def test_03_changed_acl_grantor(self):
        current = metadata(privileges="{=Tc/postgres,postgres=CTc/postgres,dashboard_user=CTc/supabase_admin}")
        with self.assertRaises(SEMANTIC.SemanticCompareError):
            SEMANTIC.compare_database_metadata_semantics(current, metadata())

    def test_04_changed_grant_option(self):
        current = catalog_snapshot(table_acls=[table_acl_row("{postgres=arwdDxtm/postgres,authenticated=r*/postgres}")])
        baseline = catalog_snapshot(table_acls=[table_acl_row("{postgres=arwdDxtm/postgres,authenticated=r/postgres}")])
        with self.assertRaises(SEMANTIC.SemanticCompareError):
            SEMANTIC.compare_catalog_semantics(current, baseline)

    def test_05_changed_public_privilege(self):
        current = metadata(
            privileges="{=c/postgres,postgres=CTc/postgres,dashboard_user=CTc/postgres}",
            database_privileges=[
                {"grantee": "PUBLIC", "privilege": "CONNECT", "grantable": False},
                {"grantee": "dashboard_user", "privilege": "CONNECT", "grantable": False},
                {"grantee": "dashboard_user", "privilege": "CREATE", "grantable": False},
                {"grantee": "dashboard_user", "privilege": "TEMPORARY", "grantable": False},
                {"grantee": "postgres", "privilege": "CONNECT", "grantable": False},
                {"grantee": "postgres", "privilege": "CREATE", "grantable": False},
                {"grantee": "postgres", "privilege": "TEMPORARY", "grantable": False},
            ],
        )
        with self.assertRaises(SEMANTIC.SemanticCompareError):
            SEMANTIC.compare_database_metadata_semantics(current, metadata())

    def test_06_null_versus_empty_acl(self):
        owners = {("public", "items"): "postgres"}
        with self.assertRaises(SEMANTIC.SemanticCompareError):
            SEMANTIC.compare_table_acls(
                [table_acl_row("{}")],
                [table_acl_row(None)],
                owners,
            )
        SEMANTIC.compare_table_acls(
            [table_acl_row(None)],
            [table_acl_row("{postgres=arwdDxtm/postgres}")],
            owners,
        )

    def test_07_equivalent_table_acl_ordering(self):
        baseline = catalog_snapshot(table_acls=[table_acl_row("{postgres=arwdDxtm/supabase_auth_admin,supabase_auth_admin=arwdDxtm/supabase_auth_admin}")])
        current = catalog_snapshot(table_acls=[table_acl_row("{supabase_auth_admin=arwdDxtm/supabase_auth_admin,postgres=arwdDxtm/supabase_auth_admin}")])
        SEMANTIC.compare_catalog_semantics(current, baseline)

    def test_08_changed_table_privilege(self):
        current = catalog_snapshot(table_acls=[table_acl_row("{postgres=arwdDxt/postgres}")])
        with self.assertRaises(SEMANTIC.SemanticCompareError):
            SEMANTIC.compare_catalog_semantics(current, catalog_snapshot())

    def test_09_changed_column_privilege(self):
        current = catalog_snapshot(column_acls=[{"schema": "public", "table": "items", "column": "id", "acl": "{authenticated=r/postgres}"}])
        with self.assertRaises(SEMANTIC.SemanticCompareError):
            SEMANTIC.compare_catalog_semantics(current, catalog_snapshot())

    def test_10_harmless_dropped_column_ordinal_gaps(self):
        baseline = catalog_snapshot(columns=[
            column_row("id", 1, "uuid", True),
            column_row("client_secret_hash", 3),
            column_row("created_at", 7, "timestamp with time zone"),
        ])
        current = catalog_snapshot(columns=[
            column_row("id", 1, "uuid", True),
            column_row("client_secret_hash", 2),
            column_row("created_at", 3, "timestamp with time zone"),
        ])
        SEMANTIC.compare_columns(current["columns"], baseline["columns"])

    def test_11_changed_visible_column_ordering(self):
        baseline = catalog_snapshot(columns=[column_row("id", 1, "uuid", True), column_row("name", 2)])
        current = catalog_snapshot(columns=[column_row("name", 1), column_row("id", 2, "uuid", True)])
        with self.assertRaises(SEMANTIC.SemanticCompareError):
            SEMANTIC.compare_columns(current["columns"], baseline["columns"])

    def test_12_changed_column_type(self):
        current = catalog_snapshot(columns=[column_row("id", 1, "uuid", True, "public", "items"), column_row("name", 2, "integer", False, "public", "items")])
        with self.assertRaises(SEMANTIC.SemanticCompareError):
            SEMANTIC.compare_catalog_semantics(current, catalog_snapshot())

    def test_13_changed_default_or_nullability(self):
        current = catalog_snapshot(columns=[column_row("id", 1, "uuid", True, "public", "items"), column_row("name", 2, "text", True, "public", "items")])
        with self.assertRaises(SEMANTIC.SemanticCompareError):
            SEMANTIC.compare_catalog_semantics(current, catalog_snapshot())

    def test_14_equivalent_generated_internal_trigger_identifiers(self):
        baseline = catalog_snapshot()
        current = catalog_snapshot(triggers=[
            trigger_row(
                name="RI_ConstraintTrigger_a_18380",
                definition='CREATE CONSTRAINT TRIGGER "RI_ConstraintTrigger_a_18380" AFTER DELETE ON auth.users FROM auth.identities NOT DEFERRABLE INITIALLY IMMEDIATE FOR EACH ROW EXECUTE FUNCTION "RI_FKey_cascade_del"()',
            ),
            user_trigger(),
        ])
        SEMANTIC.compare_catalog_semantics(current, baseline)

    def test_15_missing_internal_trigger(self):
        current = catalog_snapshot(triggers=[user_trigger()])
        with self.assertRaises(SEMANTIC.SemanticCompareError):
            SEMANTIC.compare_catalog_semantics(current, catalog_snapshot())

    def test_16_additional_internal_trigger(self):
        current = catalog_snapshot(triggers=[
            trigger_row(),
            trigger_row(
                name="RI_ConstraintTrigger_c_18381",
                constraint_name="identities_user_id_fkey",
                definition='CREATE CONSTRAINT TRIGGER "RI_ConstraintTrigger_c_18381" AFTER INSERT ON auth.identities FROM auth.users NOT DEFERRABLE INITIALLY IMMEDIATE FOR EACH ROW EXECUTE FUNCTION "RI_FKey_check_ins"()',
            ),
            user_trigger(),
        ])
        with self.assertRaises(SEMANTIC.SemanticCompareError):
            SEMANTIC.compare_catalog_semantics(current, catalog_snapshot())

    def test_17_changed_trigger_enabled_state(self):
        current = catalog_snapshot(triggers=[trigger_row(enabled="D"), user_trigger()])
        with self.assertRaises(SEMANTIC.SemanticCompareError):
            SEMANTIC.compare_catalog_semantics(current, catalog_snapshot())

    def test_18_changed_trigger_function(self):
        current = catalog_snapshot(triggers=[
            trigger_row(definition='CREATE CONSTRAINT TRIGGER "RI_ConstraintTrigger_a_17512" AFTER DELETE ON auth.users FROM auth.identities NOT DEFERRABLE INITIALLY IMMEDIATE FOR EACH ROW EXECUTE FUNCTION "RI_FKey_restrict_del"()'),
            user_trigger(),
        ])
        with self.assertRaises(SEMANTIC.SemanticCompareError):
            SEMANTIC.compare_catalog_semantics(current, catalog_snapshot())

    def test_19_changed_trigger_timing_or_event(self):
        current = catalog_snapshot(triggers=[
            trigger_row(definition='CREATE CONSTRAINT TRIGGER "RI_ConstraintTrigger_a_17512" AFTER UPDATE ON auth.users FROM auth.identities NOT DEFERRABLE INITIALLY IMMEDIATE FOR EACH ROW EXECUTE FUNCTION "RI_FKey_cascade_del"()'),
            user_trigger(),
        ])
        with self.assertRaises(SEMANTIC.SemanticCompareError):
            SEMANTIC.compare_catalog_semantics(current, catalog_snapshot())

    def test_20_changed_constraint_association(self):
        current = catalog_snapshot(triggers=[trigger_row(constraint_name="other_fkey"), user_trigger()])
        with self.assertRaises(SEMANTIC.SemanticCompareError):
            SEMANTIC.compare_catalog_semantics(current, catalog_snapshot())

    def test_21_changed_deferrability(self):
        current = catalog_snapshot(triggers=[
            trigger_row(definition='CREATE CONSTRAINT TRIGGER "RI_ConstraintTrigger_a_17512" AFTER DELETE ON auth.users FROM auth.identities DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION "RI_FKey_cascade_del"()'),
            user_trigger(),
        ])
        with self.assertRaises(SEMANTIC.SemanticCompareError):
            SEMANTIC.compare_catalog_semantics(current, catalog_snapshot())

    def test_22_changed_trigger_arguments(self):
        current = catalog_snapshot(triggers=[
            trigger_row(definition='CREATE CONSTRAINT TRIGGER "RI_ConstraintTrigger_a_17512" AFTER DELETE ON auth.users FROM auth.identities NOT DEFERRABLE INITIALLY IMMEDIATE FOR EACH ROW EXECUTE FUNCTION "RI_FKey_cascade_del"("extra")'),
            user_trigger(),
        ])
        with self.assertRaises(SEMANTIC.SemanticCompareError):
            SEMANTIC.compare_catalog_semantics(current, catalog_snapshot())

    def test_23_changed_user_defined_trigger(self):
        current = catalog_snapshot(triggers=[trigger_row(), user_trigger(enabled="D")])
        with self.assertRaises(SEMANTIC.SemanticCompareError):
            SEMANTIC.compare_catalog_semantics(current, catalog_snapshot())

    def test_24_duplicate_trigger_multiplicity(self):
        baseline = catalog_snapshot(triggers=[trigger_row(), trigger_row(), user_trigger()])
        current = catalog_snapshot(triggers=[
            trigger_row(
                name="RI_ConstraintTrigger_a_18380",
                definition='CREATE CONSTRAINT TRIGGER "RI_ConstraintTrigger_a_18380" AFTER DELETE ON auth.users FROM auth.identities NOT DEFERRABLE INITIALLY IMMEDIATE FOR EACH ROW EXECUTE FUNCTION "RI_FKey_cascade_del"()',
            ),
            user_trigger(),
        ])
        with self.assertRaises(SEMANTIC.SemanticCompareError):
            SEMANTIC.compare_catalog_semantics(current, baseline)

    def test_25_unexplained_catalog_difference(self):
        current = catalog_snapshot(indexes=[{"schema": "public", "table": "items", "name": "items_name_idx"}])
        with self.assertRaises(SEMANTIC.SemanticCompareError):
            SEMANTIC.compare_catalog_semantics(current, catalog_snapshot())

    def test_26_missing_semantic_comparison_evidence(self):
        incomplete = catalog_snapshot()
        del incomplete["triggers"]
        with self.assertRaises(SEMANTIC.SemanticCompareError):
            SEMANTIC.compare_catalog_semantics(incomplete, catalog_snapshot())

    def test_27_original_raw_fingerprint_preservation(self):
        source = inspect.getsource(RESTORE.verify_restored_baseline)
        self.assertIn('pending["baseline_catalog_fingerprint"]', source)
        self.assertIn("raw_catalog_fingerprint_match", source)
        self.assertNotIn("pending[\"baseline_catalog_fingerprint\"] =", source)
        snapshot = catalog_snapshot()
        fingerprint = VERIFIER.catalog_fingerprint_from_snapshot(snapshot)
        self.assertEqual(fingerprint, VERIFIER.catalog_fingerprint_from_snapshot(dict(snapshot)))

    def test_28_strict_working_local_comparison_remains_unchanged(self):
        source = inspect.getsource(VERIFIER.classify_inspection)
        catalog_source = inspect.getsource(VERIFIER.evaluate_catalog_against_baseline)
        preservation = inspect.getsource(VERIFIER.evaluate_preservation)
        self.assertIn("evaluate_catalog_against_baseline", source)
        self.assertIn("after != before", catalog_source)
        self.assertIn("database_metadata_fingerprint(current_metadata) != expected_metadata", preservation)
        self.assertNotIn("restore_semantic_compare", source)
        self.assertNotIn("compare_catalog_semantics", catalog_source)

    def test_29_installer_and_rehearsal_identity_guards_remain_unchanged(self):
        self.assertEqual(INSTALL.DB_USER, "postgres")
        self.assertEqual(VERIFIER.DB_USER, "postgres")
        self.assertEqual(RESTORE.DB_USER, "postgres")
        rehearsal_source = inspect.getsource(REHEARSE.classify_restored_state)
        self.assertIn("classify_inspection", rehearsal_source)
        self.assertIn("database_metadata_fingerprint", rehearsal_source)
        install_source = Path(INSTALL.__file__).read_text(encoding="utf-8")
        self.assertIn('current_user IS DISTINCT FROM \'postgres\'', install_source)

    def test_30_no_final_evidence_after_failed_verification(self):
        source = inspect.getsource(RESTORE.restore_mode)
        verify_at = source.index("verify_restored_baseline")
        evidence_at = source.index("build_final_evidence")
        self.assertLess(verify_at, evidence_at)
        self.assertIn("EXIT_VERIFY_FAILED", inspect.getsource(RESTORE.verify_restored_baseline))

    def test_installer_checksum_unchanged(self):
        digest = hashlib.sha256((SCRIPT_DIR / "working_local_atomic_save_install.sql").read_bytes()).hexdigest()
        revision = load_module(SCRIPT_DIR / "installer_revision.py", "installer_revision")
        self.assertEqual(RESTORE.APPROVED_INSTALLER_SHA256, INSTALLER_SHA256)
        self.assertEqual(revision.HISTORICAL_INSTALLER_SHA256, INSTALLER_SHA256)
        self.assertEqual(digest, revision.APPROVED_REVISION_SHA256)
        self.assertEqual(RESTORE.load_verified_installer_checksum(), INSTALLER_SHA256)
        identity = revision.resolve_live_installer_identity()
        self.assertEqual(identity["execution_installer_sha256"], digest)


if __name__ == "__main__":
    unittest.main(verbosity=2)
