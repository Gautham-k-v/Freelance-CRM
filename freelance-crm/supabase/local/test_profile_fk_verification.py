#!/usr/bin/env python3
"""Offline tests for structured profile-grant foreign key verification."""

from __future__ import annotations

import copy
import hashlib
import importlib.util
import inspect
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


VERIFIER = load_module(SCRIPT_DIR / "verify_working_local_atomic_save_postinstall.py", "verify_working_local_atomic_save_postinstall")
INSTALL = load_module(SCRIPT_DIR / "install_working_local_atomic_save.py", "install_working_local_atomic_save")
REVISION = load_module(SCRIPT_DIR / "installer_revision.py", "installer_revision")


def sha256_file(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def valid_profile_fk(**overrides) -> dict:
    row = {
        "name": VERIFIER.PROFILE_FK_NAME,
        "constraint_type": "f",
        "validated": True,
        "deferrable": False,
        "deferred": False,
        "match_type": "s",
        "delete_action": "c",
        "update_action": "a",
        "source_schema": "public",
        "source_table": "access_grants",
        "referenced_schema": "public",
        "referenced_table": "profiles",
        "source_column_count": 1,
        "referenced_column_count": 1,
        "source_column": "user_id",
        "referenced_column": "id",
        "definition": "FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE",
    }
    row.update(overrides)
    return row


def valid_ri_triggers() -> list[dict]:
    return [
        {
            "schema": "public",
            "table": "access_grants",
            "name": "RI_ConstraintTrigger_c_1",
            "internal": True,
            "constraint_name": VERIFIER.PROFILE_FK_NAME,
        },
        {
            "schema": "public",
            "table": "profiles",
            "name": "RI_ConstraintTrigger_a_1",
            "internal": True,
            "constraint_name": VERIFIER.PROFILE_FK_NAME,
        },
    ]


def valid_catalog(**overrides) -> dict:
    catalog = {
        "profile_fk": valid_profile_fk(),
        "profile_fk_count": 1,
        "profile_fk_named_count": 1,
        "triggers": valid_ri_triggers(),
        "auth_fk": [{
            "name": "access_grants_user_id_fkey",
            "validated": True,
            "delete_action": "c",
            "update_action": "a",
            "definition": "FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE",
        }],
    }
    catalog.update(overrides)
    return catalog


def present_ok(catalog: dict) -> bool:
    findings: list[dict] = []
    return VERIFIER.evaluate_profile_fk_present(catalog, findings)


class ProfileFkVerificationTests(unittest.TestCase):
    def test_01_correct_schema_qualified_foreign_key_accepted(self):
        self.assertTrue(present_ok(valid_catalog()))

    def test_02_unqualified_pretty_printed_definition_accepted_when_structured_identities_match(self):
        catalog = valid_catalog()
        catalog["profile_fk"]["definition"] = "FOREIGN KEY (user_id) REFERENCES profiles(id) ON DELETE CASCADE"
        self.assertTrue(present_ok(catalog))

    def test_03_wrong_referenced_schema_rejected(self):
        catalog = valid_catalog()
        catalog["profile_fk"]["referenced_schema"] = "auth"
        self.assertFalse(present_ok(catalog))

    def test_04_wrong_referenced_table_rejected(self):
        catalog = valid_catalog()
        catalog["profile_fk"]["referenced_table"] = "users"
        self.assertFalse(present_ok(catalog))

    def test_05_wrong_referenced_column_rejected(self):
        catalog = valid_catalog()
        catalog["profile_fk"]["referenced_column"] = "user_id"
        self.assertFalse(present_ok(catalog))

    def test_06_wrong_source_schema_rejected(self):
        catalog = valid_catalog()
        catalog["profile_fk"]["source_schema"] = "auth"
        self.assertFalse(present_ok(catalog))

    def test_07_wrong_source_table_rejected(self):
        catalog = valid_catalog()
        catalog["profile_fk"]["source_table"] = "projects"
        self.assertFalse(present_ok(catalog))

    def test_08_wrong_source_column_rejected(self):
        catalog = valid_catalog()
        catalog["profile_fk"]["source_column"] = "id"
        self.assertFalse(present_ok(catalog))

    def test_09_incorrect_on_delete_behavior_rejected(self):
        catalog = valid_catalog()
        catalog["profile_fk"]["delete_action"] = "a"
        self.assertFalse(present_ok(catalog))

    def test_10_incorrect_on_update_behavior_rejected(self):
        catalog = valid_catalog()
        catalog["profile_fk"]["update_action"] = "c"
        self.assertFalse(present_ok(catalog))

    def test_11_unvalidated_constraint_rejected(self):
        catalog = valid_catalog()
        catalog["profile_fk"]["validated"] = False
        self.assertFalse(present_ok(catalog))

    def test_12_deferrable_constraint_rejected(self):
        catalog = valid_catalog()
        catalog["profile_fk"]["deferrable"] = True
        self.assertFalse(present_ok(catalog))

    def test_13_initially_deferred_constraint_rejected(self):
        catalog = valid_catalog()
        catalog["profile_fk"]["deferred"] = True
        self.assertFalse(present_ok(catalog))

    def test_14_incorrect_match_type_rejected(self):
        catalog = valid_catalog()
        catalog["profile_fk"]["match_type"] = "f"
        self.assertFalse(present_ok(catalog))

    def test_15_composite_foreign_key_rejected(self):
        catalog = valid_catalog()
        catalog["profile_fk"]["source_column_count"] = 2
        catalog["profile_fk"]["referenced_column_count"] = 2
        self.assertFalse(present_ok(catalog))

    def test_16_missing_constraint_rejected(self):
        catalog = valid_catalog(profile_fk=None, profile_fk_count=0, profile_fk_named_count=0)
        self.assertFalse(present_ok(catalog))

    def test_17_unexpected_duplicate_constraint_rejected(self):
        catalog = valid_catalog(profile_fk_count=2, profile_fk_named_count=2)
        self.assertFalse(present_ok(catalog))

    def test_18_incorrect_constraint_type_rejected(self):
        catalog = valid_catalog()
        catalog["profile_fk"]["constraint_type"] = "u"
        self.assertFalse(present_ok(catalog))

    def test_19_misleading_formatted_sql_cannot_override_incorrect_catalog_fields(self):
        catalog = valid_catalog()
        catalog["profile_fk"]["definition"] = VERIFIER.PROFILE_FK_DEFINITION
        catalog["profile_fk"]["referenced_schema"] = "shadow"
        catalog["profile_fk"]["referenced_table"] = "profiles"
        self.assertFalse(present_ok(catalog))
        source = inspect.getsource(VERIFIER.evaluate_profile_fk_present)
        self.assertNotIn('replace("public.", "public.")', source)
        self.assertNotIn("PROFILE_FK_DEFINITION in", source)

    def test_20_original_auth_fk_preservation_remains_required(self):
        findings: list[dict] = []
        self.assertTrue(VERIFIER.evaluate_auth_fk(valid_catalog(), findings))
        broken = valid_catalog(auth_fk=[])
        findings = []
        self.assertFalse(VERIFIER.evaluate_auth_fk(broken, findings))
        source = inspect.getsource(VERIFIER.classify_inspection)
        self.assertIn("evaluate_auth_fk", source)

    def test_21_unexpected_ri_trigger_differences_remain_rejected(self):
        catalog = valid_catalog()
        catalog["triggers"].append({
            "schema": "public",
            "table": "projects",
            "name": "RI_ConstraintTrigger_x_1",
            "internal": True,
            "constraint_name": VERIFIER.PROFILE_FK_NAME,
        })
        self.assertFalse(present_ok(catalog))
        missing = valid_catalog(triggers=[])
        self.assertFalse(present_ok(missing))

    def test_22_unexpected_catalog_changes_remain_rejected(self):
        baseline = {
            "functions": [],
            "triggers": [],
            "policies": [],
            "rls": [],
            "columns": [],
            "constraints": [{
                "schema": "public",
                "table": "access_grants",
                "name": "access_grants_user_id_fkey",
                "type": "f",
                "validated": True,
                "deferrable": False,
                "deferred": False,
                "delete_action": "c",
                "update_action": "a",
                "definition": "FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE",
            }],
            "indexes": [],
            "table_acls": [],
            "column_acls": [],
            "sequences": [],
        }
        current = copy.deepcopy(baseline)
        current["constraints"].append({
            "schema": "public",
            "table": "projects",
            "name": "unexpected_constraint",
            "type": "c",
            "validated": True,
            "deferrable": False,
            "deferred": False,
            "delete_action": None,
            "update_action": None,
            "definition": "CHECK (true)",
        })
        findings: list[dict] = []
        self.assertFalse(
            VERIFIER.evaluate_catalog_against_baseline(current, baseline, final_state=True, findings=findings)
        )

    def test_23_historical_fingerprint_serialization_remains_unchanged(self):
        source = inspect.getsource(VERIFIER.inspection_sql)
        constraints_block = source.split("'constraints'", 1)[1].split("'indexes'", 1)[0]
        self.assertIn("'definition', pg_catalog.pg_get_constraintdef(con.oid, true)", constraints_block)
        self.assertNotIn("source_schema", constraints_block)
        self.assertNotIn("match_type", constraints_block)
        snapshot_source = inspect.getsource(VERIFIER.catalog_snapshot_from_inspection)
        self.assertIn('"constraints": catalog.get("constraints") or []', snapshot_source)
        snapshot = {
            "functions": [],
            "triggers": [],
            "policies": [],
            "rls": [],
            "columns": [],
            "constraints": [{
                "schema": "public",
                "table": "access_grants",
                "name": "access_grants_user_id_fkey",
                "type": "f",
                "validated": True,
                "deferrable": False,
                "deferred": False,
                "delete_action": "c",
                "update_action": "a",
                "definition": "FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE",
            }],
            "indexes": [],
            "table_acls": [],
            "column_acls": [],
            "sequences": [],
        }
        first = VERIFIER.catalog_fingerprint_from_snapshot(snapshot)
        catalog = {
            "functions": [],
            "triggers": [],
            "policies": [],
            "rls": [],
            "columns": [],
            "constraints": snapshot["constraints"],
            "indexes": [],
            "table_acls": [],
            "column_acls": [],
            "sequences": [],
            "profile_fk": valid_profile_fk(),
        }
        rebuilt = VERIFIER.catalog_snapshot_from_inspection(catalog)
        self.assertEqual(VERIFIER.catalog_fingerprint_from_snapshot(rebuilt), first)
        self.assertNotIn("profile_fk", rebuilt)

    def test_24_working_local_installation_remains_unauthorized(self):
        REVISION.wrapper_still_requires_historical_checksum()
        _, _, checksum, _ = INSTALL.load_verified_installer_bytes()
        self.assertEqual(checksum, R2)
        self.assertEqual(INSTALL.APPROVED_INSTALLER_SHA256, R1)
        self.assertIn("APPROVED_REVISION_SHA256", Path(INSTALL.__file__).read_text(encoding="utf-8"))
        with self.assertRaises(INSTALL.WrapperError):
            INSTALL.validate_authorization("", checksum)
        self.assertEqual(VERIFIER.CONTAINER, "supabase_db_freelance-crm-local")

    def test_25_r1_and_r2_installer_checksums_remain_unchanged(self):
        live = SCRIPT_DIR / "working_local_atomic_save_install.sql"
        self.assertEqual(sha256_file(live), R2)
        self.assertEqual(sha256_file(REVISION.ORIGINAL_COPY), R1)
        self.assertEqual(sha256_file(REVISION.CANDIDATE_COPY), R2)
        self.assertEqual(VERIFIER.REPORTED_INSTALLER_SHA256, R1)
        self.assertEqual(REVISION.HISTORICAL_INSTALLER_SHA256, R1)
        self.assertEqual(REVISION.APPROVED_REVISION_SHA256, R2)


if __name__ == "__main__":
    unittest.main(verbosity=2)
