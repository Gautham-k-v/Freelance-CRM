import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent
FORWARD = (ROOT / "auth_phase7_session_security.sql").read_text()
ROLLBACK = (ROOT / "auth_phase7_session_security_rollback.sql").read_text()
INVITE = (ROOT.parent / "functions" / "_shared" / "inviteSecurity.ts").read_text()
CORS_SCRIPT = (ROOT.parent.parent / "scripts" / "apply-local-kong-cors.py").read_text()
AUTH = (ROOT.parent.parent / "src" / "context" / "AuthContext.jsx").read_text()


class Phase7SessionSecurityTests(unittest.TestCase):
    def test_revoke_handle_new_user_from_api_roles(self):
        self.assertIn("revoke all on function public.handle_new_user() from public, anon, authenticated", FORWARD)
        self.assertIn("supabase_auth_admin", FORWARD)
        self.assertNotIn("grant execute on function public.handle_new_user() to anon", FORWARD)

    def test_bind_requires_invited_at(self):
        self.assertIn("users.invited_at", FORWARD)
        self.assertIn("user_invited is null", FORWARD)
        self.assertIn("claim_token = p_token", FORWARD)

    def test_create_invited_user_requires_invite_issuance(self):
        self.assertIn("data.user.invited_at", INVITE)
        self.assertIn("resendPendingInvite", INVITE)
        self.assertIn("pending_approval", INVITE)

    def test_password_change_verifies_current_password(self):
        self.assertIn("signInWithPassword", AUTH)
        self.assertIn('scope: "others"', AUTH)

    def test_kong_script_is_local_only(self):
        self.assertIn("supabase_kong_freelance-crm-local", CORS_SCRIPT)
        self.assertIn("http://127.0.0.1:5173", CORS_SCRIPT)
        self.assertNotIn("supabase.co", CORS_SCRIPT)

    def test_rollback_restores_previous_bind(self):
        self.assertNotIn("user_invited", ROLLBACK)
        self.assertIn("grant execute on function public.handle_new_user() to public, anon, authenticated", ROLLBACK)


if __name__ == "__main__":
    unittest.main()
