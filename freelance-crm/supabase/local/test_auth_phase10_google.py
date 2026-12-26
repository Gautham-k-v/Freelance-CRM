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
        self.assertIn("[auth.hook.before_user_created]", config)
        self.assertIn("hook_guard_auth_user_created", sql)
        self.assertIn("pg-functions://postgres/public/hook_guard_auth_user_created", config)
        rollback = self.read("supabase/local/auth_phase10_google_rollback.sql")
        self.assertIn("Native email registration is closed.", rollback)
        self.assertIn("enable_signup = false", rollback)
        self.assertIn("Google account creation requires a trusted registration request.", sql)
        self.assertNotIn("google_registration_intent_is_open()", sql.split("hook_guard_auth_user_created")[1].split("alter function public.hook_guard_auth_user_created")[0])

    def test_google_email_verification_requires_provider_claim(self):
        sql = self.read("supabase/local/auth_phase10_google.sql")
        fn = self.read("supabase/functions/register-account/index.ts")
        self.assertIn("identities.identity_data -> 'email_verified' = 'true'::jsonb", sql)
        self.assertNotIn("or users.email_confirmed_at is not null", sql.split("google_identity_is_verified")[1].split("alter function public.google_identity_is_verified")[0])
        self.assertIn("identity?.identity_data?.email_verified === true", fn)
        self.assertNotIn("verified_email", fn)
        self.assertNotIn("return Boolean(user?.email_confirmed_at)", fn)

    def test_google_registration_intents_require_transaction_proof(self):
        sql = self.read("supabase/local/auth_phase10_google.sql")
        fn = self.read("supabase/functions/register-account/index.ts")
        self.assertIn("secret_hash", sql)
        self.assertIn("consume_google_registration_intent", sql)
        self.assertIn("intentSecret", fn)
        self.assertIn("replay_same_user", sql)
        self.assertIn("This account was rejected and cannot be reopened through Google registration.", fn)
        self.assertIn("This account is inactive and cannot be reopened through Google registration.", fn)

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

    def test_google_oauth_uses_pkce_and_trusted_provisioning(self):
        client = self.read("src/lib/supabase.js")
        fn = self.read("supabase/functions/register-account/index.ts")
        panel = self.read("src/components/GoogleAuthPanel.jsx")
        self.assertIn('flowType: "pkce"', client)
        self.assertIn("provision_google_registration", fn)
        self.assertIn("verifyGoogleIdToken", self.read("supabase/functions/_shared/googleCredential.ts"))
        self.assertIn("requestGoogleAuthCode", panel)
        self.assertIn("payload?.nonce !== hashed", self.read("supabase/functions/_shared/googleCredential.ts"))
        self.assertNotIn("payload?.nonce !== expectedNonce", self.read("supabase/functions/_shared/googleCredential.ts"))
        self.assertIn('.eq("email", email)', self.read("supabase/functions/register-account/index.ts"))
        self.assertNotIn('.ilike("email", email)', self.read("supabase/functions/register-account/index.ts"))
        self.assertIn("registerWithGoogleCredential", panel)


if __name__ == "__main__":
    unittest.main()
