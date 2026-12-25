import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent
FORWARD = (ROOT / "auth_phase5_account_status_reads.sql").read_text()
ROLLBACK = (ROOT / "auth_phase5_account_status_reads_rollback.sql").read_text()


class AccountStatusReadPolicyTests(unittest.TestCase):
    def test_salary_self_read_requires_active_developer(self):
        self.assertIn("public.profile_status() = 'active'", FORWARD)
        self.assertIn("public.app_role() = 'developer'", FORWARD)
        self.assertIn("employee_user_id = auth.uid()", FORWARD)
        self.assertIn("public.is_admin()", FORWARD)

    def test_grant_self_read_requires_active_status(self):
        self.assertIn("user_id = auth.uid()", FORWARD)
        self.assertIn("public.profile_status() = 'active'", FORWARD)
        self.assertNotIn("user_id = auth.uid()\n    or public.is_admin()", FORWARD)

    def test_does_not_change_app_role(self):
        self.assertNotIn("create or replace function public.app_role()", FORWARD.lower())
        self.assertNotIn("create or replace function public.app_role()", ROLLBACK.lower())

    def test_rollback_restores_previous_self_reads(self):
        self.assertIn("and public.app_role() = 'developer'", ROLLBACK)
        self.assertNotIn("profile_status()", ROLLBACK)
        self.assertIn("user_id = auth.uid()", ROLLBACK)
        self.assertIn("or public.is_admin()", ROLLBACK)


if __name__ == "__main__":
    unittest.main()
