#!/usr/bin/env python3
"""Offline source assertions for the candidate installer PL/pgSQL correction.

These tests inspect SQL source only. They do not execute the installer and
are not proof of successful PostgreSQL runtime execution.
"""

from __future__ import annotations

import ast
import hashlib
import re
import unittest
from pathlib import Path

SCRIPT_DIR = Path(__file__).resolve().parent
INSTALLER_PATH = SCRIPT_DIR / "working_local_atomic_save_install.sql"
ORIGINAL_COPY = Path(
    "/Users/gautham/FreelanceCRM-working-local-rehearsals/"
    "installer-revision-wlb_20261223T173833Z_12139d0c697d10f9/"
    "working_local_atomic_save_install.sql.original-"
    "c43e3b4957e53f97cc7314c25c11bfe32c33e5736ee71627498071ff53fdd558"
)
ORIGINAL_SHA256 = "c43e3b4957e53f97cc7314c25c11bfe32c33e5736ee71627498071ff53fdd558"
CANDIDATE_SHA256 = "03077bec155d9b5ec75ef5ea0d5189f6d79f62c7aa4033a8a6ea06067954e683"
EVIDENCE_PATH = Path(
    "/Users/gautham/FreelanceCRM-working-local-rehearsals/"
    "finalize-wlb_20261223T173833Z_12139d0c697d10f9/"
    "wlb_20261223T173833Z_12139d0c697d10f9-backup-evidence.json"
)
SEMANTIC_PATH = Path(
    "/Users/gautham/FreelanceCRM-working-local-rehearsals/"
    "finalize-wlb_20261223T173833Z_12139d0c697d10f9/"
    "wlb_20261223T173833Z_12139d0c697d10f9-restore-semantic-evidence.json"
)
PENDING_PATH = Path(
    "/Users/gautham/FreelanceCRM-working-local-backups/"
    "wlb_20261223T173833Z_12139d0c697d10f9/pending-manifest.json"
)
FIRST_RESULT = Path(
    "/Users/gautham/FreelanceCRM-working-local-rehearsals/"
    "restore-retry-wlb_20261223T173833Z_12139d0c697d10f9/"
    "wlr_20261223T174557Z_4e80450564eb-resources-rehearsal-result.json"
)
FIRST_LOG = Path(
    "/Users/gautham/FreelanceCRM-working-local-rehearsals/"
    "restore-retry-wlb_20261223T173833Z_12139d0c697d10f9/"
    "wlr_20261223T174557Z_4e80450564eb-success-rehearsal.log"
)
SECOND_RESULT = Path(
    "/Users/gautham/FreelanceCRM-working-local-rehearsals/"
    "restore-retry-wlb_20261223T173833Z_12139d0c697d10f9/"
    "wlr_20261223T174557Z_4e80450564eb-resources-rehearsal-result-2a0d760994d58f70.json"
)
SECOND_LOG = Path(
    "/Users/gautham/FreelanceCRM-working-local-rehearsals/"
    "privilege-correction-wlr_20261223T174557Z_4e80450564eb/"
    "success-rehearsal-wlr_20261223T174557Z_4e80450564eb.log"
)
PRIVILEGE_EVIDENCE = Path(
    "/Users/gautham/FreelanceCRM-working-local-rehearsals/"
    "privilege-correction-wlr_20261223T174557Z_4e80450564eb/"
    "wlb_20261223T173833Z_12139d0c697d10f9-isolated-privilege-correction.json"
)
FINAL_SIGNATURES = (
    "public.projects_guard_client_eligibility()",
    "public.reassign_project_client(text,uuid)",
    "public.reassign_project_client_expected(text,uuid,uuid)",
    "public.clear_project_client(text,uuid)",
    "public.revoke_project_access(text,uuid,boolean)",
    "public.save_project_atomic(text,uuid,text,uuid,uuid,text,uuid,text,integer,numeric,text,text,date,date,text)",
)
LOCK_LINES = (
    "LOCK TABLE auth.users IN SHARE ROW EXCLUSIVE MODE;",
    "LOCK TABLE auth.identities IN SHARE ROW EXCLUSIVE MODE;",
    "LOCK TABLE auth.sessions IN SHARE ROW EXCLUSIVE MODE;",
    "LOCK TABLE auth.refresh_tokens IN SHARE ROW EXCLUSIVE MODE;",
    "LOCK TABLE public.profiles IN SHARE ROW EXCLUSIVE MODE;",
    "LOCK TABLE public.users IN SHARE ROW EXCLUSIVE MODE;",
    "LOCK TABLE public.clients IN SHARE ROW EXCLUSIVE MODE;",
    "LOCK TABLE public.employees IN SHARE ROW EXCLUSIVE MODE;",
    "LOCK TABLE public.employers IN SHARE ROW EXCLUSIVE MODE;",
    "LOCK TABLE public.leads IN SHARE ROW EXCLUSIVE MODE;",
    "LOCK TABLE public.projects IN ACCESS EXCLUSIVE MODE;",
    "LOCK TABLE public.access_grants IN ACCESS EXCLUSIVE MODE;",
    "LOCK TABLE public.project_assignments IN SHARE ROW EXCLUSIVE MODE;",
    "LOCK TABLE public.tasks IN SHARE ROW EXCLUSIVE MODE;",
    "LOCK TABLE public.task_updates IN SHARE ROW EXCLUSIVE MODE;",
    "LOCK TABLE public.project_messages IN SHARE ROW EXCLUSIVE MODE;",
    "LOCK TABLE public.project_message_reads IN SHARE ROW EXCLUSIVE MODE;",
    "LOCK TABLE public.project_updates IN SHARE ROW EXCLUSIVE MODE;",
    "LOCK TABLE public.project_milestones IN SHARE ROW EXCLUSIVE MODE;",
    "LOCK TABLE public.invoices IN SHARE ROW EXCLUSIVE MODE;",
    "LOCK TABLE public.invoice_items IN SHARE ROW EXCLUSIVE MODE;",
    "LOCK TABLE public.invoice_payments IN SHARE ROW EXCLUSIVE MODE;",
    "LOCK TABLE public.expenses IN SHARE ROW EXCLUSIVE MODE;",
    "LOCK TABLE public.salary_records IN SHARE ROW EXCLUSIVE MODE;",
    "LOCK TABLE public.payments IN SHARE ROW EXCLUSIVE MODE;",
    "LOCK TABLE public.notifications IN SHARE ROW EXCLUSIVE MODE;",
    "LOCK TABLE public.notification_email_status IN SHARE ROW EXCLUSIVE MODE;",
    "LOCK TABLE public.email_outbox IN SHARE ROW EXCLUSIVE MODE;",
    "LOCK TABLE public.workspace_settings IN SHARE ROW EXCLUSIVE MODE;",
    "LOCK TABLE public.rate_limit_counters IN SHARE ROW EXCLUSIVE MODE;",
    "LOCK TABLE public.project_github_connections IN SHARE ROW EXCLUSIVE MODE;",
    "LOCK TABLE public.project_github_activity IN SHARE ROW EXCLUSIVE MODE;",
    "LOCK TABLE storage.buckets IN SHARE ROW EXCLUSIVE MODE;",
    "LOCK TABLE storage.objects IN SHARE ROW EXCLUSIVE MODE;",
)


def sha256_file(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def extract_block(text: str, tag: str) -> str:
    match = re.search(rf"DO \${tag}\$(.*?)\$" + tag + r"\$;", text, re.S)
    if not match:
        raise AssertionError("Missing DO block: " + tag)
    return match.group(1)


def extract_final_bodies(text: str) -> dict[str, str]:
    bodies = {}
    pattern = re.compile(
        r"INSERT INTO working_local_expected_body \(phase, signature, exact_body\) VALUES \('final', '([^']+)', \$expected_body\$(.*?)\$expected_body\$\);",
        re.S,
    )
    for signature, body in pattern.findall(text):
        bodies[signature] = body
    return bodies


def extract_locks(text: str) -> list[str]:
    return [line.strip() for line in text.splitlines() if line.startswith("LOCK TABLE ")]


def imported_modules(path: Path) -> set[str]:
    tree = ast.parse(path.read_text(encoding="utf-8"))
    names = set()
    for node in ast.walk(tree):
        if isinstance(node, ast.Import):
            names.update(alias.name.split(".", 1)[0] for alias in node.names)
        elif isinstance(node, ast.ImportFrom) and node.module:
            names.add(node.module.split(".", 1)[0])
    return names


ORIGINAL = ORIGINAL_COPY.read_text(encoding="utf-8")
CANDIDATE = INSTALLER_PATH.read_text(encoding="utf-8")
ORIGINAL_POSTFLIGHT = extract_block(ORIGINAL, "postflight")
CANDIDATE_POSTFLIGHT = extract_block(CANDIDATE, "postflight")


class InstallerRevisionAmbiguityTests(unittest.TestCase):
    def test_01_original_sequence_name_ambiguity_is_detected(self):
        self.assertIn("sequence_name text;", ORIGINAL_POSTFLIGHT)
        self.assertIn("AND before_row.sequence_name = sequence_name;", ORIGINAL_POSTFLIGHT)
        self.assertIn("CREATE TEMP TABLE working_local_sequence_snapshot", ORIGINAL)
        self.assertIn("sequence_name text NOT NULL", ORIGINAL)

    def test_02_corrected_procedural_variable_names_are_unambiguous(self):
        self.assertIn("v_sequence_schema text;", CANDIDATE_POSTFLIGHT)
        self.assertIn("v_sequence_name text;", CANDIDATE_POSTFLIGHT)
        self.assertIsNone(re.search(r"(?m)^\s+sequence_name text;$", CANDIDATE_POSTFLIGHT))
        self.assertIsNone(re.search(r"(?m)^\s+sequence_schema text;$", CANDIDATE_POSTFLIGHT))
        self.assertNotRegex(CANDIDATE_POSTFLIGHT, r"(?<![\w.])sequence_name(?![\w])")

    def test_03_all_renamed_variable_references_remain_consistent(self):
        self.assertEqual(CANDIDATE_POSTFLIGHT.count("v_sequence_schema"), 4)
        self.assertEqual(CANDIDATE_POSTFLIGHT.count("v_sequence_name"), 4)
        self.assertEqual(CANDIDATE_POSTFLIGHT.count("v_relation_name"), 6)
        self.assertNotIn("sequence_schema", CANDIDATE_POSTFLIGHT.replace("v_sequence_schema", ""))
        self.assertNotRegex(
            CANDIDATE_POSTFLIGHT.replace("v_relation_name", ""),
            r"(?<![\w.])relation_name(?![\w])",
        )

    def test_04_sequence_schema_matching_is_preserved(self):
        self.assertIn("WHERE before_row.schema_name = v_sequence_schema", CANDIDATE_POSTFLIGHT)
        self.assertIn("AND n.nspname = before_row.schema_name", CANDIDATE_POSTFLIGHT)

    def test_05_sequence_name_matching_is_preserved(self):
        self.assertIn("AND before_row.sequence_name = v_sequence_name;", CANDIDATE_POSTFLIGHT)
        self.assertIn("AND c.relname = before_row.sequence_name", CANDIDATE_POSTFLIGHT)

    def test_06_sequence_last_value_verification_is_preserved(self):
        self.assertIn("INTO sequence_last_value, sequence_is_called;", CANDIDATE_POSTFLIGHT)
        self.assertIn("SELECT before_row.last_value, before_row.is_called", CANDIDATE_POSTFLIGHT)
        self.assertIn("IF before_last_value IS DISTINCT FROM sequence_last_value", CANDIDATE_POSTFLIGHT)

    def test_07_sequence_is_called_verification_is_preserved(self):
        self.assertIn("OR before_is_called IS DISTINCT FROM sequence_is_called", CANDIDATE_POSTFLIGHT)

    def test_08_missing_sequence_remains_rejected(self):
        self.assertIn("FROM working_local_sequence_snapshot AS before_row", CANDIDATE_POSTFLIGHT)
        self.assertIn("WHERE NOT EXISTS (", CANDIDATE_POSTFLIGHT)
        self.assertIn("RAISE EXCEPTION 'An existing sequence value changed.';", CANDIDATE_POSTFLIGHT)
        original_missing = ORIGINAL_POSTFLIGHT.split("AND c.relname = before_row.sequence_name", 1)[0]
        candidate_missing = CANDIDATE_POSTFLIGHT.split("AND c.relname = before_row.sequence_name", 1)[0]
        self.assertIn("WHERE NOT EXISTS (", original_missing)
        self.assertIn("WHERE NOT EXISTS (", candidate_missing)
        self.assertEqual(
            original_missing.split("working_local_sequence_snapshot AS before_row\n    WHERE NOT EXISTS", 1)[1],
            candidate_missing.split("working_local_sequence_snapshot AS before_row\n    WHERE NOT EXISTS", 1)[1],
        )

    def test_09_changed_sequence_state_remains_rejected(self):
        self.assertEqual(
            ORIGINAL_POSTFLIGHT.count("RAISE EXCEPTION 'An existing sequence value changed.';"),
            CANDIDATE_POSTFLIGHT.count("RAISE EXCEPTION 'An existing sequence value changed.';"),
        )
        self.assertIn("RAISE EXCEPTION 'An existing sequence value changed.';", CANDIDATE_POSTFLIGHT)

    def test_10_approved_six_application_function_bodies_remain_unchanged(self):
        original_bodies = extract_final_bodies(ORIGINAL)
        candidate_bodies = extract_final_bodies(CANDIDATE)
        for signature in FINAL_SIGNATURES:
            self.assertIn(signature, original_bodies)
            self.assertEqual(original_bodies[signature], candidate_bodies[signature], signature)
        for name in (
            "projects_guard_client_eligibility",
            "reassign_project_client",
            "reassign_project_client_expected",
            "clear_project_client",
            "revoke_project_access",
            "save_project_atomic",
        ):
            self.assertEqual(ORIGINAL.count("FUNCTION public." + name) + ORIGINAL.count("function public." + name),
                             CANDIDATE.count("FUNCTION public." + name) + CANDIDATE.count("function public." + name))

    def test_11_original_lock_inventory_remains_unchanged(self):
        self.assertEqual(extract_locks(ORIGINAL), extract_locks(CANDIDATE))
        self.assertEqual(extract_locks(CANDIDATE), list(LOCK_LINES))
        self.assertIn("'storage.migrations'", CANDIDATE)

    def test_12_original_lock_modes_remain_unchanged(self):
        self.assertEqual(
            [line for line in extract_locks(ORIGINAL) if "ACCESS EXCLUSIVE" in line],
            [line for line in extract_locks(CANDIDATE) if "ACCESS EXCLUSIVE" in line],
        )
        self.assertIn("LOCK TABLE %s IN SHARE ROW EXCLUSIVE MODE", CANDIDATE)

    def test_13_original_relation_fingerprint_coverage_remains_unchanged(self):
        original_insert = ORIGINAL.split("INSERT INTO working_local_preserved_relation", 1)[1].split("CREATE TEMP TABLE working_local_function_snapshot", 1)[0]
        candidate_insert = CANDIDATE.split("INSERT INTO working_local_preserved_relation", 1)[1].split("CREATE TEMP TABLE working_local_function_snapshot", 1)[0]
        self.assertEqual(original_insert, candidate_insert)
        self.assertIn("working_local_row_fingerprint", CANDIDATE)
        self.assertIn("Application or storage metadata rows changed in %.", CANDIDATE_POSTFLIGHT)

    def test_14_original_privilege_rewrite_remains_unchanged(self):
        original_grant = ORIGINAL.split("GRANT UPDATE (", 1)[1].split(") ON TABLE public.projects TO authenticated;", 1)[0]
        candidate_grant = CANDIDATE.split("GRANT UPDATE (", 1)[1].split(") ON TABLE public.projects TO authenticated;", 1)[0]
        self.assertEqual(original_grant, candidate_grant)
        self.assertIn("REVOKE UPDATE (%I) ON TABLE public.projects FROM PUBLIC, anon, authenticated, service_role", CANDIDATE)

    def test_15_original_fk_definition_remains_unchanged(self):
        fk = (
            "ALTER TABLE public.access_grants\n"
            "  ADD CONSTRAINT access_grants_profile_user_id_fkey\n"
            "  FOREIGN KEY (user_id)\n"
            "  REFERENCES public.profiles(id)\n"
            "  ON DELETE CASCADE;"
        )
        self.assertIn(fk, ORIGINAL)
        self.assertIn(fk, CANDIDATE)

    def test_16_original_transaction_boundaries_remain_unchanged(self):
        self.assertEqual(ORIGINAL.count("BEGIN TRANSACTION ISOLATION LEVEL READ COMMITTED;"), 1)
        self.assertEqual(CANDIDATE.count("BEGIN TRANSACTION ISOLATION LEVEL READ COMMITTED;"), 1)
        self.assertEqual(len(re.findall(r"(?m)^COMMIT;$", ORIGINAL)), 1)
        self.assertEqual(len(re.findall(r"(?m)^COMMIT;$", CANDIDATE)), 1)
        self.assertTrue(CANDIDATE.strip().endswith("COMMIT;"))
        self.assertIn("SET LOCAL lock_timeout = '5s';", CANDIDATE)
        self.assertIn("SET LOCAL statement_timeout = '180s';", CANDIDATE)

    def test_17_original_preflight_safeguards_remain_unchanged(self):
        self.assertEqual(extract_block(ORIGINAL, "preflight"), extract_block(CANDIDATE, "preflight"))
        self.assertEqual(extract_block(ORIGINAL, "identity"), extract_block(CANDIDATE, "identity"))
        self.assertEqual(extract_block(ORIGINAL, "data_ready"), extract_block(CANDIDATE, "data_ready"))
        self.assertEqual(extract_block(ORIGINAL, "sequence_before"), extract_block(CANDIDATE, "sequence_before"))
        self.assertEqual(extract_block(ORIGINAL, "fingerprint_before"), extract_block(CANDIDATE, "fingerprint_before"))

    def test_18_original_postflight_safeguards_remain_unchanged(self):
        original_norm = (
            ORIGINAL_POSTFLIGHT
            .replace("sequence_schema", "v_sequence_schema")
            .replace("sequence_name", "v_sequence_name")
            .replace("relation_name", "v_relation_name")
        )
        # Column names must remain unprefixed after the variable rename.
        original_norm = original_norm.replace("before_row.v_sequence_name", "before_row.sequence_name")
        original_norm = original_norm.replace("preserved.v_relation_name", "preserved.relation_name")
        original_norm = original_norm.replace("before_row.v_relation_name", "before_row.relation_name")
        self.assertEqual(original_norm, CANDIDATE_POSTFLIGHT)
        self.assertIn("RAISE EXCEPTION 'An unrelated table privilege changed.';", CANDIDATE_POSTFLIGHT)
        self.assertIn("RAISE EXCEPTION 'An existing RLS policy changed.';", CANDIDATE_POSTFLIGHT)
        self.assertIn("The installed profile-grant foreign key does not match the reviewed definition.", CANDIDATE_POSTFLIGHT)

    def test_19_candidate_checksum_differs_from_original(self):
        self.assertEqual(sha256_file(ORIGINAL_COPY), ORIGINAL_SHA256)
        self.assertEqual(sha256_file(INSTALLER_PATH), CANDIDATE_SHA256)
        self.assertNotEqual(ORIGINAL_SHA256, CANDIDATE_SHA256)

    def test_20_original_installer_copy_retains_original_checksum(self):
        self.assertTrue(ORIGINAL_COPY.is_file())
        self.assertEqual(oct(ORIGINAL_COPY.stat().st_mode & 0o777), "0o600")
        self.assertEqual(sha256_file(ORIGINAL_COPY), ORIGINAL_SHA256)

    def test_21_historical_evidence_remains_unchanged(self):
        self.assertEqual(sha256_file(EVIDENCE_PATH), "06304516cf321b2d4c5d58994578060ec0bd99ec42152bccb87b49e3c34e362d")
        self.assertEqual(sha256_file(SEMANTIC_PATH), "630acc34e0541a662eab77b1b611aa871fc9b3c8268a58eaa024bedf48f5ddab")
        self.assertEqual(sha256_file(PENDING_PATH), "c3d7229ec7730d37f318d678af3ec2c3981008a934e526076227403e9d54abc7")
        self.assertEqual(sha256_file(PRIVILEGE_EVIDENCE), "44d128d6279e121b9a8d2a7407b3e46d4ef0ceb81bf731a3c654706fd6ff43b5")
        self.assertEqual(sha256_file(FIRST_RESULT), "0bc04b8df8b9da3e7c210901de2f10cac6f067140b1292f08200bc271623ffb4")
        self.assertEqual(sha256_file(FIRST_LOG), "f2553ea6632a3507df4e67ba1d4644dd31e44456ddb38c48fc475fba5d4c0aa4")
        self.assertEqual(sha256_file(SECOND_RESULT), "5a61fbc209a290a4da107b38341a03b1a11b3ff322a27d13e9be01cde14306cb")
        self.assertEqual(sha256_file(SECOND_LOG), "a26f4cb84ba831a5e52a2902cb59cf90b0710c74212e47bc9b8b6eb09016113f")

    def test_22_candidate_checksum_is_not_automatically_approved(self):
        wrapper = (SCRIPT_DIR / "install_working_local_atomic_save.py").read_text(encoding="utf-8")
        verifier = (SCRIPT_DIR / "verify_working_local_atomic_save_postinstall.py").read_text(encoding="utf-8")
        rehearsal = (SCRIPT_DIR / "rehearse_working_local_atomic_save.py").read_text(encoding="utf-8")
        restore = (SCRIPT_DIR / "restore_working_local_backup.py").read_text(encoding="utf-8")
        self.assertIn(ORIGINAL_SHA256, wrapper)
        self.assertIn(ORIGINAL_SHA256, verifier)
        self.assertIn(ORIGINAL_SHA256, rehearsal)
        self.assertIn(ORIGINAL_SHA256, restore)
        self.assertIn("APPROVED_INSTALLER_SHA256 = \"" + ORIGINAL_SHA256 + "\"", wrapper)
        self.assertIn("APPROVED_REVISION_SHA256 = \"" + CANDIDATE_SHA256 + "\"", wrapper)
        self.assertIn("failure derivative is rejected", wrapper)
        revision = (SCRIPT_DIR / "installer_revision.py").read_text(encoding="utf-8")
        self.assertIn(CANDIDATE_SHA256, revision)
        self.assertIn("working_installation_authorized", revision)

    def test_23_no_installer_execution_occurs(self):
        imported = imported_modules(Path(__file__))
        self.assertEqual(imported, {"__future__", "ast", "hashlib", "re", "unittest", "pathlib"})
        self.assertIn("do not execute the installer", Path(__file__).read_text(encoding="utf-8"))

    def test_24_no_database_mutation_occurs(self):
        imported = imported_modules(Path(__file__))
        self.assertNotIn("subprocess", imported)
        self.assertNotIn("socket", imported)
        self.assertIn("inspect SQL source only", Path(__file__).read_text(encoding="utf-8"))

    def test_25_no_automatic_rehearsal_retry_occurs(self):
        imported = imported_modules(Path(__file__))
        self.assertNotIn("subprocess", imported)
        rehearsal = (SCRIPT_DIR / "rehearse_working_local_atomic_save.py").read_text(encoding="utf-8")
        self.assertEqual(rehearsal.count("execute_sql_bytes"), 2)
        self.assertNotIn("for attempt", rehearsal)


if __name__ == "__main__":
    unittest.main(verbosity=2)
