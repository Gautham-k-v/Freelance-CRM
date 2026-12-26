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

The shared browser client uses authorization-code flow with PKCE. Google OAuth returns an authorization code, not access or refresh tokens in the URL fragment. Invitation links still arrive as Auth verify redirects; the invitation page establishes that session explicitly because the PKCE client no longer accepts implicit fragments.

Role login pages keep password sign-in and add Continue with Google. Existing-account Google login still uses Supabase OAuth or One-Tap. One-Tap uses Google Identity Services and `signInWithIdToken`.

One-Tap generates a raw nonce, sends the SHA-256 hex digest to Google, and sends the raw nonce to Supabase. `auto_select` stays off. A cancelled or unavailable prompt leaves password and standard Google OAuth available.

After Google returns a session, the app loads `profiles.role` and `profiles.status` from the database. The login page role is not taken from Google metadata. A wrong-role session is signed out. Inactive, rejected, pending-verification, and pending-approval accounts stay outside the workspace.

## Native signup limitation

Installed GoTrue `v2.198.0` refuses new Google users while `GOTRUE_DISABLE_SIGNUP=true`. Phase 10 sets `[auth] enable_signup = true` so Google can create an Auth user. Native email `/signup` stays closed through two supported Auth controls:

- `hook_guard_auth_user_created`, the before-user-created Auth hook
- `guard_auth_user_provisioning`, a deferred constraint trigger on `auth.users`

Apply `supabase/local/auth_phase10_google.sql` before enabling the hook. If the hook is enabled and the function is missing, Auth refuses new user creation. The hook and trigger allow:

- invited users after the CRM claims the email in `invitation_email_claims`
- Auth users created with `app_metadata.crm_provisioned`
- direct `postgres` maintenance inserts

Google self-signup is closed. A live registration intent in another browser does not authorize Auth to create a Google user.

Admin `createUser` does not run the before-user-created hook on this Auth version. The deferred insert trigger remains the defense for flagged Phase 9 registration. Invite `generateLink` does run the hook, and the hook payload does not include `invited_at`, so the hook allows a recently claimed invitation email.

Unflagged email signup is refused. Unknown native OTP requests also fail to create a user. Native OTP for an existing unconfirmed registration may now return HTTP 200 because signup is enabled for Google; that path still cannot skip password setup or approval.

Rollback restores closed native signup. Disable the hook, set `[auth] enable_signup = false`, restart Auth, then run `auth_phase10_google_rollback.sql`. That rollback file leaves the native-signup trigger in place.

## Public Google registration

Only developer and employer registration pages can start Google registration. The server stores a short-lived, single-use intent with the allowlisted role and a SHA-256 hash of a high-entropy transaction secret. The browser keeps that secret in `sessionStorage` for the initiating tab.

Installed GoTrue `v2.198.0` before-user-created hook payloads contain the pending user, provider, and request IP. They do not contain OAuth state, the PKCE verifier, or the registration secret. Google self-signup therefore cannot be bound to the initiating browser at Auth insert time. Public Google registration now verifies the Google ID token or authorization code on the trusted registration function, checks the intent secret, and only then creates the Auth user with `crm_provisioned`. The browser then signs in with the verified ID token. `complete_google_registration` still requires the session, the intent ID, and the transaction secret. It binds the verified Google identity, requires the provider `email_verified` claim to be boolean `true`, and assigns the trusted role. Auth `email_confirmed_at` is not accepted as a substitute for a missing or false Google claim. Admin and client accounts cannot be created or claimed through this path. An existing role is not overwritten. Rejected and inactive accounts stay rejected or inactive. Active accounts are not downgraded.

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
3. Enable `[auth.hook.before_user_created]` only after that SQL is installed.
4. Restart local Auth after the Google provider settings and hook are present.

Do not apply this file on hosted Supabase from this phase.

## Working-local acceptance

Genuine Chrome Google OAuth registered a public developer and a public employer. Both received a verified Google identity and `google_ready_at`, and both waited outside the workspace. A later genuine One-Tap `grant_type=id_token` login signed the existing public employer back in without creating a second account. Nonce verification stayed enabled.

Public Google registration still refuses admin, client, invitation, and cross-role claims. Native email `/signup` stays closed. Password accounts still need password readiness. Administrative approval remains a separate step.

Hosted Google callback URLs are not part of this phase. Login of an unknown Google account cannot create a new Auth user. An incomplete Google identity without a CRM role cannot enter the workspace. Existing role-less Google identities are preserved. An administrator may later remove an unused incomplete identity after confirming it has no CRM role, satellite record, or business data.
