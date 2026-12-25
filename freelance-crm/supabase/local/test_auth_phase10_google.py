import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]


class AuthPhase10GoogleContractTests(unittest.TestCase):
    def read(self, relative):
        return (ROOT / relative).read_text()

    def test_google_provider_keeps_nonce_and_hides_secrets(self):
        config = self.read("supabase/config.toml")
        self.assertIn("[auth.external.google]", config)
        self.assertIn("skip_nonce_check = false", config)
        self.assertIn('secret = "env(SUPABASE_AUTH_EXTERNAL_GOOGLE_SECRET)"', config)
        self.assertIn('client_id = "env(VITE_GOOGLE_CLIENT_ID)"', config)
        self.assertNotIn("apps.googleusercontent.com", config)

    def test_native_email_signup_stays_closed_without_disabling_google_creation(self):
        config = self.read("supabase/config.toml")
        sql = self.read("supabase/local/auth_phase10_google.sql")
        self.assertIn("enable_signup = true", config)
        self.assertIn("Native email registration is closed.", sql)
        self.assertIn("session_user", sql)
        self.assertIn("crm_provisioned", sql)
        self.assertIn("invited_at", sql)

    def test_google_only_readiness_does_not_fabricate_passwords(self):
        sql = self.read("supabase/local/auth_phase10_google.sql")
        self.assertIn("google_ready_at", sql)
        self.assertIn("profile_google_credential_is_ready", sql)
        self.assertIn("profile_credential_is_ready", sql)
        self.assertNotIn("encrypted_password =", sql)
        fn = self.read("supabase/functions/register-account/index.ts")
        self.assertIn("complete_google_registration", fn)
        self.assertIn("pending_approval", fn)
        self.assertNotIn("password_ready_at", fn.split("handleCompleteGoogleRegistration")[1])

    def test_public_google_registration_cannot_create_admin_or_client(self):
        fn = self.read("supabase/functions/register-account/index.ts")
        self.assertIn('PUBLIC_ROLES = new Set(["developer", "employer"])', fn)
        self.assertIn("This account cannot be claimed through public Google registration.", fn)
        self.assertIn("already belongs to a different account role.", fn)


if __name__ == "__main__":
    unittest.main()
