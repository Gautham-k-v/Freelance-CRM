# Authentication Phase 9 registration architecture

Native Supabase public signup stays disabled (`GOTRUE_DISABLE_SIGNUP=true`). Direct `POST /auth/v1/signup` and `POST /auth/v1/otp` remain rejected with `signup_disabled`.

Developer and employer registration goes through the `register-account` Edge Function:

1. The function allowlists `developer` and `employer`. Request-body role, user metadata, and client status are not trusted.
2. The service role creates an unconfirmed Auth user. The password is hashed by GoTrue. The function does not store or log the password.
3. The server writes `role`, `pending_verification`, and `account_origin = public`, then creates the matching employee or employer row.
4. GoTrue `admin.generateLink({ type: "signup" })` issues a 6-digit OTP. The installed Auth OTP expiry is 3600 seconds. A later issuance supersedes the previous code.
5. The OTP is delivered only through local Mailpit. The function never returns or logs the code.
6. Verification uses GoTrue `verifyOtp` with type `signup`. Success confirms the email and keeps the password chosen at registration. Magic-link verification was rejected because this GoTrue version clears `encrypted_password` after a magic-link OTP. The public-verification path then moves the profile from `pending_verification` to `pending_approval`.
7. Public `pending_approval` accounts cannot call `activate_invited_account`. Invitation setup stays limited to non-public origin.

Rejected alternatives: enabling unrestricted native signup, trusting metadata for role, custom `Math.random` OTPs, custom password hashing, and automatic activation after verification.

The frontend countdown is a usability display of the server cooldown. `claim_registration_otp_send` enforces the 30-second gap under a row lock. `consume_registration_limit` enforces longer-window attempt limits. The existing `consume_rate_limit` helper cannot express a 30-second window because it requires 60–86400 seconds.
