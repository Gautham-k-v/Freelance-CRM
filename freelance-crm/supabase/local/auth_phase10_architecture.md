# Authentication Phase 10 Google architecture

Google OAuth and Google One-Tap use the installed Supabase Auth Google provider. The browser does not verify Google ID tokens itself.

## Provider configuration

Local CLI `3.4.0` reads:

- `[auth.external.google] enabled = true`
- `client_id = "env(VITE_GOOGLE_CLIENT_ID)"`
- `secret = "env(SUPABASE_AUTH_EXTERNAL_GOOGLE_SECRET)"`
- `redirect_uri = "http://127.0.0.1:54321/auth/v1/callback"`
- `skip_nonce_check = false`

The client ID and secret stay in gitignored local environment files. They are not committed.

Local Google Cloud settings:

- Authorized JavaScript origins: `http://127.0.0.1:5173`, `http://localhost:5173`
- Authorized redirect URI: `http://127.0.0.1:54321/auth/v1/callback`

Hosted callback URLs are a later deployment step. This phase does not change hosted Supabase.

## Sign-in paths

Role login pages keep password sign-in and add Continue with Google. One-Tap uses Google Identity Services and `signInWithIdToken`.

One-Tap generates a raw nonce, sends the SHA-256 hex digest to Google, and sends the raw nonce to Supabase. `auto_select` stays off. A cancelled or unavailable prompt leaves password and standard Google OAuth available.

After Google returns a session, the app loads `profiles.role` and `profiles.status` from the database. The login page role is not taken from Google metadata. A wrong-role session is signed out. Inactive, rejected, pending-verification, and pending-approval accounts stay outside the workspace.

## Native signup limitation

Installed GoTrue `v2.198.0` refuses new Google users while `GOTRUE_DISABLE_SIGNUP=true`. Phase 10 sets `[auth] enable_signup = true` so Google can create an Auth user. Native email `/signup` is closed by `guard_auth_user_provisioning`, a deferred constraint trigger on `auth.users`. The trigger re-reads the committed row and allows:

- Google provider users
- invited users (`invited_at` is set)
- Auth users created with `app_metadata.crm_provisioned`
- direct `postgres` maintenance inserts

Unflagged email signup is rolled back. Unknown native OTP requests also fail to create a user. Native OTP for an existing unconfirmed registration may now return HTTP 200 because signup is enabled for Google; that path still cannot skip password setup or approval.

## Public Google registration

Only developer and employer registration pages can start Google registration. The server stores a short-lived intent with the allowlisted role. After Google sign-in, `complete_google_registration` binds the session user, requires a Google identity, and assigns that trusted role. Admin and client accounts cannot be created or claimed through this path. An existing role is not overwritten.

Google-verified email is treated as email-ownership evidence. The account moves to `pending_approval`. It is not activated.

If Google returns a session and registration is refused, the app signs that session out and keeps the refusal on the signup or login panel. The refusal stays visible after the callback remounts the page.

## Credential readiness

Password registrations still need Phase 9 email verification and password setup. `profile_password_is_ready` is unchanged.

Google-only public accounts do not receive a fabricated password. Readiness is recorded in `registration_setup_state.google_ready_at` after a verified Google identity is present. Approval requires email verification plus either password readiness or Google readiness.

## Identity linking

GoTrue automatically links a Google identity to an existing non-SSO user when the emails match. Linking does not change CRM role, status, or origin. Manual linking stays disabled. Public Google registration cannot take over an admin, client, or invitation account.

## Local apply order

On working-local and the comparator database only:

1. Keep the Phase 9 files already installed.
2. Apply `supabase/local/auth_phase10_google.sql`.
3. Restart local Auth after the Google provider settings are present.

Do not apply this file on hosted Supabase from this phase.

## Working-local acceptance

Genuine Chrome Google OAuth registered a public developer and a public employer. Both received a verified Google identity and `google_ready_at`, and both waited outside the workspace. A later genuine One-Tap `grant_type=id_token` login signed the existing public employer back in without creating a second account. Nonce verification stayed enabled.

Public Google registration still refuses admin, client, invitation, and cross-role claims. Native email `/signup` stays closed. Password accounts still need password readiness. Administrative approval remains a separate step.

Hosted Google callback URLs are not part of this phase. A Google sign-in that is not a public registration can leave an Auth user without a CRM role; that session is signed out.
