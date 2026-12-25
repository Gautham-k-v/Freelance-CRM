import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent
FORWARD = (ROOT / "auth_phase6_privilege_hardening.sql").read_text()
ROLLBACK = (ROOT / "auth_phase6_privilege_hardening_rollback.sql").read_text()
CORS = (ROOT.parent / "functions" / "_shared" / "cors.ts").read_text()
CLIENT = (ROOT.parent / "functions" / "create-client" / "index.ts").read_text()
INVITE = (ROOT.parent / "functions" / "_shared" / "inviteSecurity.ts").read_text()
STORAGE = (ROOT / "auth_phase6_storage_insert_metadata.sql").read_text()
STORAGE_ROLLBACK = (ROOT / "auth_phase6_storage_insert_metadata_rollback.sql").read_text()
FILES_API = (ROOT.parent.parent / "src" / "lib" / "projectFilesApi.js").read_text()


class Phase6PrivilegeHardeningTests(unittest.TestCase):
    def test_revoke_truncate_from_authenticated(self):
        self.assertIn("revoke truncate on table", FORWARD)
        self.assertIn("public.employees", FORWARD)
        self.assertIn("public.employers", FORWARD)
        self.assertIn("public.access_grants", FORWARD)
        self.assertNotIn("grant truncate", FORWARD.lower())

    def test_claim_returns_request_token(self):
        self.assertIn("returns uuid", FORWARD)
        self.assertIn("claim_token", FORWARD)
        self.assertIn("bind_invitation_owner", FORWARD)
        self.assertIn("invitation_owner_matches", FORWARD)

    def test_release_requires_claim_token(self):
        self.assertIn("release_invitation_email(p_email text, p_token uuid)", FORWARD)
        self.assertIn("claim_token = p_token", FORWARD)
        self.assertNotIn("drop function if exists public.release_invitation_email(text, uuid)", FORWARD)

    def test_satellite_self_reads_require_active_status(self):
        self.assertIn("profile_status() = 'active'", FORWARD)
        self.assertIn("clients_select", FORWARD)
        self.assertIn("employees_select", FORWARD)

    def test_cors_does_not_use_wildcard_fallback(self):
        self.assertNotIn('"Access-Control-Allow-Origin": "*"', CORS)
        self.assertNotIn("Access-Control-Allow-Origin\": \"*\"", CLIENT)
        self.assertIn("ALLOWED_ORIGINS", CORS)
        self.assertIn("origin === \"null\"", CORS)

    def test_cleanup_requires_bound_owner(self):
        self.assertIn("invitationOwnerMatches", INVITE)
        self.assertIn("bindInvitationOwner", INVITE)
        self.assertIn("p_token: token", INVITE)

    def test_rollback_restores_previous_claim_release(self):
        self.assertIn("returns boolean", ROLLBACK)
        self.assertIn("release_invitation_email(p_email text)", ROLLBACK)
        self.assertIn("user_id = auth.uid()", ROLLBACK)

    def test_storage_insert_accepts_content_length_without_dropping_checks(self):
        self.assertIn("metadata->>'contentLength'", STORAGE)
        self.assertIn("can_read_record", STORAGE)
        self.assertIn("split_part(name, '/', 2) = auth.uid()::text", STORAGE)
        self.assertIn("26214400", STORAGE)
        self.assertIn("application/pdf", STORAGE)
        self.assertNotIn("grant ", STORAGE.lower())
        self.assertIn("metadata->>'size'", STORAGE_ROLLBACK)
        self.assertNotIn("contentLength", STORAGE_ROLLBACK)
        self.assertIn("metadata.contentLength", FILES_API)


if __name__ == "__main__":
    unittest.main()
