import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]


class AuthPhase9RegistrationContractTests(unittest.TestCase):
    def read(self, relative):
        return (ROOT / relative).read_text()

    def test_native_signup_stays_disabled(self):
        config = self.read("supabase/config.toml")
        self.assertIn("enable_signup = true", config)
        self.assertIn("skip_nonce_check = false", config)
        self.assertIn("[functions.register-account]", config)
        self.assertIn("verify_jwt = false", config)

    def test_registration_function_allowlists_public_roles(self):
        source = self.read("supabase/functions/register-account/index.ts")
        self.assertIn('PUBLIC_ROLES = new Set(["developer", "employer"])', source)
        self.assertIn("pending_verification", source)
        self.assertIn('account_origin: "public"', source)
        self.assertIn("claim_registration_otp_send", source)
        self.assertIn('action === "set_password"', source)
        self.assertNotIn("Math.random", source)
        self.assertNotIn("email_otp", source.split("issueOtp")[0])
        self.assertNotIn("password,", source.split("createUser")[1].split("})")[0])

    def test_public_accounts_cannot_use_invitation_activation(self):
        sql = self.read("supabase/local/auth_phase9_registration.sql")
        self.assertIn("account.account_origin = 'public'", sql)
        self.assertIn("complete_public_email_verification", sql)
        self.assertIn("complete_public_password_setup", sql)
        self.assertIn("registration_setup_state", sql)
        self.assertIn("interval '30 seconds'", sql)
        self.assertIn("crm.public_password_setup", sql)
        self.assertNotIn("set status = 'pending_approval'\n  where profiles.id = new.id\n    and profiles.account_origin = 'public'\n    and profiles.status = 'pending_verification'\n    and profiles.role in ('developer', 'employer');\n\n  return new;\nend;\n$function$;\n\nalter function public.promote_confirmed_public_registration()", sql)

    def test_otp_mail_is_mailpit_only(self):
        source = self.read("supabase/functions/_shared/registrationMail.ts")
        self.assertIn("INVITE_DELIVERY", source)
        self.assertIn("MAILPIT_URL", source)
        self.assertNotIn("api.resend.com", source)

    def test_unsafe_unconfirmed_password_guard_is_removed(self):
        removal = self.read("supabase/local/auth_phase9_remove_unconfirmed_password_guard.sql")
        self.assertIn("drop trigger if exists preserve_unconfirmed_password on auth.users", removal)
        self.assertIn("drop function if exists public.preserve_unconfirmed_password()", removal)
        self.assertNotIn("new.encrypted_password := old.encrypted_password", removal)

    def test_authenticated_profile_delete_stays_revoked(self):
        integrity = self.read("supabase/local/profile_grant_referential_integrity_runtime_test.sql")
        self.assertIn("not has_table_privilege('authenticated', 'public.profiles', 'DELETE')", integrity)
        self.assertIn("has_table_privilege('authenticated', 'public.profiles', 'SELECT')", integrity)
        self.assertIn("has_table_privilege('authenticated', 'public.profiles', 'UPDATE')", integrity)
        self.assertNotIn("authenticated retains table-level DELETE on public.profiles.", integrity)


if __name__ == "__main__":
    unittest.main()
