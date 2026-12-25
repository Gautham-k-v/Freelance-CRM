#!/usr/bin/env python3
"""Regression checks for the Phase 4 invitation password-ready gate."""

from pathlib import Path
import unittest

SQL = Path(__file__).with_name("auth_phase4_invite_password_ready.sql").read_text()


class InvitePasswordReadyContract(unittest.TestCase):
    def test_confirmation_hash_is_not_password_setup(self):
        self.assertIn("old.email_confirmed_at is null", SQL)
        self.assertIn("return new;", SQL)

    def test_later_password_change_marks_ready(self):
        self.assertIn("old.encrypted_password is distinct from new.encrypted_password", SQL)
        self.assertIn("public.invite_password_ready", SQL)

    def test_activation_probe_requires_ready_row(self):
        self.assertIn("join public.invite_password_ready", SQL)
        self.assertIn("profile_password_is_ready", SQL)

    def test_ready_table_is_not_granted_to_api_roles(self):
        self.assertIn(
            "revoke all on table public.invite_password_ready from public, anon, authenticated, service_role",
            SQL,
        )


if __name__ == "__main__":
    unittest.main()
