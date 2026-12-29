#!/usr/bin/env python3
"""Offline regression tests for catalog comparison modes."""

from __future__ import annotations

import copy
import importlib.util
import inspect
import unittest
from pathlib import Path

SCRIPT_DIR = Path(__file__).resolve().parent


def load_module(path: Path, name: str):
    spec = importlib.util.spec_from_file_location(name, path)
    if spec is None or spec.loader is None:
        raise RuntimeError(path.name + " could not be loaded.")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


COMPARE = load_module(SCRIPT_DIR / "compare_concurrency_catalogs.py", "compare_concurrency_catalogs")
REVIEWED_BODY = COMPARE.reviewed_atomic_save_body()


def approved_atomic_row(**overrides) -> dict:
    row = {
        "name": COMPARE.ATOMIC_SAVE_NAME,
        "signature": COMPARE.ATOMIC_SAVE_SIGNATURE,
        "owner": "postgres",
        "security_definer": True,
        "config": [COMPARE.HARDENED_SEARCH_PATH_CONFIG],
        "volatility": "v",
        "definition": (
            "CREATE FUNCTION public.save_project_atomic() RETURNS integer "
            "LANGUAGE plpgsql AS $function$"
            + REVIEWED_BODY
            + "$function$"
        ),
        "argument_names": list(COMPARE.ATOMIC_SAVE_ARGUMENT_NAMES),
        "return_type": "integer",
        "execute": COMPARE.expected_hardened_execute(),
    }
    row.update(overrides)
    return row


def catalog_with(*rows: dict) -> dict:
    return {"functions": [copy.deepcopy(row) for row in rows]}


class ParseModeTests(unittest.TestCase):
    def test_01_preinstall_atomic_mode_is_accepted(self):
        self.assertEqual(
            COMPARE.parse_mode(
                [
                    "--hardened",
                    "--profile-grant-integrity",
                    "--profile-eligibility-concurrency",
                    "--atomic-project-save",
                ]
            ),
            (True, True, True, True, False, False, False, False),
        )

    def test_02_postinstall_atomic_mode_is_accepted(self):
        self.assertEqual(
            COMPARE.parse_mode(
                [
                    "--hardened",
                    "--profile-grant-integrity",
                    "--profile-eligibility-concurrency",
                    "--atomic-project-save-installed",
                ]
            ),
            (True, True, True, False, True, False, False, False),
        )

    def test_02b_relationship_integrity_installed_mode_is_accepted(self):
        self.assertEqual(
            COMPARE.parse_mode(
                [
                    "--hardened",
                    "--profile-grant-integrity",
                    "--profile-eligibility-concurrency",
                    "--atomic-project-save-installed",
                    "--relationship-integrity-installed",
                ]
            ),
            (True, True, True, False, True, True, False, False),
        )

    def test_02d_public_tracking_installed_mode_is_accepted(self):
        self.assertEqual(
            COMPARE.parse_mode(
                [
                    "--hardened",
                    "--profile-grant-integrity",
                    "--profile-eligibility-concurrency",
                    "--atomic-project-save-installed",
                    "--relationship-integrity-installed",
                    "--public-tracking-installed",
                ]
            ),
            (True, True, True, False, True, True, True, False),
        )

    def test_02f_messaging_installed_mode_is_accepted(self):
        self.assertEqual(
            COMPARE.parse_mode(
                [
                    "--hardened",
                    "--profile-grant-integrity",
                    "--profile-eligibility-concurrency",
                    "--atomic-project-save-installed",
                    "--relationship-integrity-installed",
                    "--public-tracking-installed",
                    "--messaging-installed",
                ]
            ),
            (True, True, True, False, True, True, True, True),
        )

    def test_02g_messaging_mode_requires_public_tracking(self):
        with self.assertRaises(COMPARE.CatalogError):
            COMPARE.parse_mode(
                [
                    "--hardened",
                    "--profile-grant-integrity",
                    "--profile-eligibility-concurrency",
                    "--atomic-project-save-installed",
                    "--relationship-integrity-installed",
                    "--messaging-installed",
                ]
            )

    def test_02e_public_tracking_mode_requires_relationship_integrity(self):
        with self.assertRaises(COMPARE.CatalogError):
            COMPARE.parse_mode(
                [
                    "--hardened",
                    "--profile-grant-integrity",
                    "--profile-eligibility-concurrency",
                    "--atomic-project-save-installed",
                    "--public-tracking-installed",
                ]
            )

    def test_02c_relationship_mode_requires_installed_atomic_save(self):
        with self.assertRaises(COMPARE.CatalogError):
            COMPARE.parse_mode(
                [
                    "--hardened",
                    "--profile-grant-integrity",
                    "--profile-eligibility-concurrency",
                    "--relationship-integrity-installed",
                ]
            )

    def test_03_combined_atomic_modes_are_rejected(self):
        with self.assertRaises(COMPARE.CatalogError):
            COMPARE.parse_mode(
                [
                    "--hardened",
                    "--profile-grant-integrity",
                    "--profile-eligibility-concurrency",
                    "--atomic-project-save",
                    "--atomic-project-save-installed",
                ]
            )

    def test_04_installed_mode_requires_the_hardened_stack(self):
        with self.assertRaises(COMPARE.CatalogError):
            COMPARE.parse_mode(["--atomic-project-save-installed"])


class PreinstallAtomicSaveTests(unittest.TestCase):
    def test_05_preinstall_rejects_working_save_project_atomic(self):
        source = catalog_with(approved_atomic_row())
        dest = catalog_with(approved_atomic_row())
        issues = COMPARE.validate_atomic_project_save(source, dest, REVIEWED_BODY)
        self.assertIn(
            "working database contains an unexpected save_project_atomic function",
            issues,
        )

    def test_06_preinstall_accepts_missing_working_function_and_approved_destination(self):
        source = catalog_with()
        dest = catalog_with(approved_atomic_row())
        self.assertEqual(
            COMPARE.validate_atomic_project_save(source, dest, REVIEWED_BODY),
            [],
        )

    def test_07_unapproved_mode_rejects_working_save_project_atomic(self):
        source = catalog_with(approved_atomic_row())
        dest = catalog_with()
        issues = COMPARE.reject_unapproved_atomic_project_save(source, dest)
        self.assertIn(
            "working database contains an unexpected save_project_atomic function",
            issues,
        )

    def test_08_preinstall_source_still_treats_working_function_as_unexpected(self):
        source = inspect.getsource(COMPARE.validate_atomic_project_save)
        self.assertIn(
            "working database contains an unexpected save_project_atomic function",
            source,
        )
        self.assertNotIn("validate_installed_atomic_project_save", source)


class PostinstallAtomicSaveTests(unittest.TestCase):
    def test_09_postinstall_requires_working_save_project_atomic(self):
        source = catalog_with()
        dest = catalog_with(approved_atomic_row())
        issues = COMPARE.validate_installed_atomic_project_save(source, dest, REVIEWED_BODY)
        self.assertIn(
            f"working database is missing {COMPARE.ATOMIC_SAVE_SIGNATURE}",
            issues,
        )
        self.assertNotIn(
            "working database contains an unexpected save_project_atomic function",
            issues,
        )

    def test_10_postinstall_accepts_approved_working_and_destination_definitions(self):
        source = catalog_with(approved_atomic_row())
        dest = catalog_with(approved_atomic_row())
        self.assertEqual(
            COMPARE.validate_installed_atomic_project_save(source, dest, REVIEWED_BODY),
            [],
        )

    def test_11_postinstall_rejects_working_body_mismatch(self):
        source = catalog_with(
            approved_atomic_row(
                definition=(
                    "CREATE FUNCTION public.save_project_atomic() RETURNS integer "
                    "LANGUAGE plpgsql AS $function$BEGIN RETURN 0; END;$function$"
                )
            )
        )
        dest = catalog_with(approved_atomic_row())
        issues = COMPARE.validate_installed_atomic_project_save(source, dest, REVIEWED_BODY)
        self.assertIn(
            "atomic save working database body differs from the reviewed source",
            issues,
        )

    def test_12_postinstall_rejects_destination_body_mismatch(self):
        source = catalog_with(approved_atomic_row())
        dest = catalog_with(
            approved_atomic_row(
                definition=(
                    "CREATE FUNCTION public.save_project_atomic() RETURNS integer "
                    "LANGUAGE plpgsql AS $function$BEGIN RETURN 0; END;$function$"
                )
            )
        )
        issues = COMPARE.validate_installed_atomic_project_save(source, dest, REVIEWED_BODY)
        self.assertIn(
            "atomic save destination body differs from the reviewed source",
            issues,
        )

    def test_13_postinstall_rejects_working_execute_mismatch(self):
        execute = COMPARE.expected_hardened_execute()
        execute["anon"] = True
        source = catalog_with(approved_atomic_row(execute=execute))
        dest = catalog_with(approved_atomic_row())
        issues = COMPARE.validate_installed_atomic_project_save(source, dest, REVIEWED_BODY)
        self.assertTrue(
            any("atomic save working database EXECUTE differs: anon=True" in issue for issue in issues)
        )

    def test_14_postinstall_does_not_ignore_save_project_atomic(self):
        source = inspect.getsource(COMPARE.validate_installed_atomic_project_save)
        self.assertIn("reviewed_body", source)
        self.assertIn("atomic_save_row_issues", source)
        self.assertNotIn("return []", source.split("if not source_rows", 1)[0])


REVIEWED_RELATIONSHIP_BODIES = COMPARE.reviewed_relationship_bodies()


def approved_relationship_row(signature: str, **overrides) -> dict:
    spec = COMPARE.relationship_row_spec(signature)
    name = signature.split("(", 1)[0]
    row = {
        "name": name,
        "signature": signature,
        "owner": "postgres",
        "security_definer": True,
        "config": [COMPARE.HARDENED_SEARCH_PATH_CONFIG],
        "volatility": spec["volatility"],
        "definition": (
            "CREATE FUNCTION "
            + name
            + "() LANGUAGE plpgsql AS $function$"
            + REVIEWED_RELATIONSHIP_BODIES[signature]
            + "$function$"
        ),
        "argument_names": list(spec["argument_names"]),
        "return_type": spec["return_type"],
        "execute": COMPARE.expected_hardened_execute(),
    }
    row.update(overrides)
    return row


def relationship_catalog(*signatures: str) -> dict:
    chosen = signatures or COMPARE.RELATIONSHIP_SIGNATURES
    return catalog_with(*[approved_relationship_row(signature) for signature in chosen])


class RelationshipIntegrityCatalogTests(unittest.TestCase):
    def test_15_unapproved_mode_rejects_working_relationship_functions(self):
        source = relationship_catalog()
        dest = catalog_with()
        issues = COMPARE.reject_unapproved_relationship_integrity(source, dest)
        self.assertIn(
            "working database contains an unexpected Phase 12 relationship function",
            issues,
        )

    def test_16_installed_mode_requires_working_relationship_functions(self):
        source = catalog_with()
        dest = relationship_catalog()
        issues = COMPARE.validate_installed_relationship_integrity(
            source, dest, REVIEWED_RELATIONSHIP_BODIES
        )
        self.assertIn(
            f"working database is missing {COMPARE.REVIEW_PROJECTS_SIGNATURE}",
            issues,
        )

    def test_17_installed_mode_accepts_approved_definitions(self):
        catalog = relationship_catalog()
        self.assertEqual(
            COMPARE.validate_installed_relationship_integrity(
                catalog, catalog, REVIEWED_RELATIONSHIP_BODIES
            ),
            [],
        )

    def test_18_installed_mode_rejects_working_execute_mismatch(self):
        execute = COMPARE.expected_hardened_execute()
        execute["anon"] = True
        source = catalog_with(
            approved_relationship_row(COMPARE.REVIEW_PROJECTS_SIGNATURE, execute=execute),
            approved_relationship_row(COMPARE.LINK_PROJECTS_SIGNATURE),
            approved_relationship_row(COMPARE.CREATE_PROJECT_SIGNATURE),
        )
        dest = relationship_catalog()
        issues = COMPARE.validate_installed_relationship_integrity(
            source, dest, REVIEWED_RELATIONSHIP_BODIES
        )
        self.assertTrue(
            any(
                "relationship working database EXECUTE differs: "
                + COMPARE.REVIEW_PROJECTS_SIGNATURE
                + " anon=True" in issue
                for issue in issues
            )
        )

    def test_19_installed_mode_rejects_body_mismatch(self):
        source = catalog_with(
            approved_relationship_row(
                COMPARE.LINK_PROJECTS_SIGNATURE,
                definition=(
                    "CREATE FUNCTION public.link_lead_unassigned_projects() "
                    "LANGUAGE plpgsql AS $function$BEGIN RETURN 0; END;$function$"
                ),
            ),
            approved_relationship_row(COMPARE.REVIEW_PROJECTS_SIGNATURE),
            approved_relationship_row(COMPARE.CREATE_PROJECT_SIGNATURE),
        )
        dest = relationship_catalog()
        issues = COMPARE.validate_installed_relationship_integrity(
            source, dest, REVIEWED_RELATIONSHIP_BODIES
        )
        self.assertIn(
            "relationship working database body differs from the reviewed source: "
            + COMPARE.LINK_PROJECTS_SIGNATURE,
            issues,
        )

    def test_20_hardened_insert_expectation_changes_only_in_relationship_mode(self):
        source = inspect.getsource(COMPARE.validate_hardened_destination)
        self.assertIn('"insert": not relationship_integrity_installed', source)
        self.assertIn("DENIED_INSERT_COLUMNS", source)
        self.assertIn("APPROVED_INSERT_COLUMNS", source)

    def test_21_unapproved_mode_rejects_public_tracking_objects(self):
        catalog = {
            "functions": [{"name": "public.read_public_project_tracking"}],
            "columns": [{"schema": "public", "table": "project_tracking_links", "column": "id"}],
        }
        issues = COMPARE.reject_unapproved_public_tracking(catalog, catalog)
        self.assertIn(
            "working database contains unexpected Phase 13 public tracking objects",
            issues,
        )

    def test_22_installed_mode_rejects_broad_reader_execute(self):
        reader = {
            "name": "public.read_public_project_tracking",
            "owner": "postgres",
            "security_definer": True,
            "config": [COMPARE.HARDENED_SEARCH_PATH_CONFIG],
            "execute": {
                "anon": True,
                "authenticated": False,
                "service_role": True,
                "public": False,
            },
        }
        catalog = {
            "functions": [reader],
            "columns": [
                {"schema": "public", "table": "project_public_profiles", "column": "project_id"},
                {"schema": "public", "table": "project_tracking_links", "column": "id"},
                {"schema": "public", "table": "project_tracking_rate_limits", "column": "bucket"},
                {"schema": "public", "table": "project_milestones", "column": "is_public"},
                {"schema": "public", "table": "project_milestones", "column": "public_title"},
                {"schema": "public", "table": "project_updates", "column": "is_public"},
                {"schema": "public", "table": "project_updates", "column": "public_body"},
            ],
            "rls": [],
            "table_privileges": [],
        }
        issues = COMPARE.validate_installed_public_tracking(catalog, catalog)
        self.assertIn("working database public reader EXECUTE is too broad", issues)

    def test_23_eligibility_keyword_case_is_equivalent(self):
        reviewed = COMPARE.reviewed_eligibility_concurrency_bodies()[COMPARE.ELIGIBILITY_SIGNATURE]
        live = COMPARE._fold_unquoted_sql(reviewed)
        self.assertNotEqual(reviewed, live)
        self.assertTrue(COMPARE.sql_bodies_equivalent(reviewed, live))
        self.assertIn("for share", live)

    def test_24_eligibility_missing_lock_is_not_equivalent(self):
        reviewed = COMPARE.reviewed_eligibility_concurrency_bodies()[COMPARE.ELIGIBILITY_SIGNATURE]
        unlocked = reviewed.lower().replace("for share", "")
        self.assertFalse(COMPARE.sql_bodies_equivalent(reviewed, unlocked))


if __name__ == "__main__":
    unittest.main(verbosity=2)
