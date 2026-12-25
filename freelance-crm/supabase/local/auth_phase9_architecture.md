# Authentication Phase 9 registration architecture

Phase 9 originally kept native public signup disabled (`GOTRUE_DISABLE_SIGNUP=true`). Phase 10 enables Auth signup so Google can create users, and a database insert guard keeps native email signup closed. Direct `POST /auth/v1/signup` remains rejected. Direct `POST /auth/v1/otp` is GoTrue magic-link handling. For an unconfirmed user it can clear `encrypted_password`. For a confirmed user it can return HTTP 200 and send a magic-link email. Magic-link authentication is not disabled. A magic-link session still cannot open the workspace while the profile is not `active`, and it cannot skip password setup or administrative approval. Unknown OTP requests cannot create a user.

Developer and employer registration goes through the `register-account` Edge Function:

1. The function allowlists `developer` and `employer`. Request-body role, user metadata, and client status are not trusted.
2. The service role creates an unconfirmed Auth user without a user-chosen password. Installed GoTrue v2.198.0 generates an undisclosed temporary password when admin create omits one. The function never stores, returns, or logs that temporary credential. The registrant cannot use it as a registration bypass.
3. The server writes `role`, `pending_verification`, and `account_origin = public`, then creates the matching employee or employer row.
4. GoTrue `admin.generateLink({ type: "signup" })` issues a 6-digit OTP. The installed Auth OTP expiry is 3600 seconds. A later issuance supersedes the previous code.
5. The OTP is delivered only through local Mailpit. The function never returns or logs the code.
6. Verification uses GoTrue `verifyOtp` with type `signup`. Success confirms the email and records `registration_setup_state.email_verified_at`. The profile stays `pending_verification`. The function returns a session so the verified user can choose a password.
7. Password setup requires that session, a public `pending_verification` profile, and a confirmed email. The function binds setup to the session user, ignores a mismatched `userId`, and saves the password through GoTrue `updateUser`. `complete_public_password_setup` then records `password_ready_at` and moves the profile to `pending_approval`.
8. Public `pending_approval` accounts cannot call `activate_invited_account`. Invitation setup stays limited to non-public origin. Administrative approval remains a later step and cannot activate a public account before email verification and password setup are recorded.

Trusted lifecycle state lives in Auth confirmation, `invite_password_ready` / `profile_password_is_ready`, `registration_setup_state`, and `profiles.status`. Frontend flags and editable user metadata are not used for those decisions.

`preserve_unconfirmed_password` was removed. That trigger restored any cleared unconfirmed hash, including hashes GoTrue intentionally removes. Public registration no longer stores the registrant password before verification, so native `/otp` password clearing is allowed to proceed.

Rejected alternatives: enabling unrestricted native signup, trusting metadata for role, custom `Math.random` OTPs, custom password hashing, automatic activation after verification, restoring the unsafe password guard, and claiming that magic-link authentication is disabled.

The frontend countdown is a usability display of the server cooldown. `claim_registration_otp_send` enforces the 30-second gap under a row lock. `consume_registration_limit` enforces longer-window attempt limits. The existing `consume_rate_limit` helper cannot express a 30-second window because it requires 60–86400 seconds.

## Local apply order

On working-local and the comparator database only:

1. `supabase/local/auth_phase9_registration.sql`
2. `supabase/local/auth_phase4_invite_password_ready.sql` if it is not already installed
3. `supabase/local/auth_phase9_remove_unconfirmed_password_guard.sql`
4. `supabase/local/auth_phase9_verified_email_first.sql`

Do not apply `auth_phase9_unconfirmed_password_guard.sql`. Do not run these files on hosted Supabase from this phase.

## Hosted deployment

Hosted rollout still needs the same SQL, the `register-account` function, Mailpit replacement with the approved mail path, and confirmation that native signup stays disabled. Hosted magic-link disable remains a separate Auth setting and is not part of this correction. Do not deploy hosted Supabase from this phase.
