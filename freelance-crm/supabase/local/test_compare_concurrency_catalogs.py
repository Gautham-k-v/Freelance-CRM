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
            (True, True, True, True, False),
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
            (True, True, True, False, True),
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


if __name__ == "__main__":
    unittest.main(verbosity=2)
