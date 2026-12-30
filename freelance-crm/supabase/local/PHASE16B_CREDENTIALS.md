# Phase 16B Razorpay Test Mode credentials

Sanitized. Do not paste secrets into chat, Git, screenshots, logs or reports.

## Required server secrets

Configure these only in the local Edge Function environment, for example `freelance-crm/supabase/functions/.env.local`:

- `RAZORPAY_KEY_ID`
- `RAZORPAY_KEY_SECRET`
- `RAZORPAY_WEBHOOK_SECRET`
- `payment_recovery_secret` for the local recovery worker only
- `RAZORPAY_LIVE_MODE_ENABLED` defaults to `false`. Only the exact server value `true` can open Live Mode. Browser variables cannot override this gate.

The key id is the publishable identifier returned to Checkout by the order function. The key secret and webhook secret stay server-side.

Do not add `VITE_RAZORPAY_KEY_SECRET` or `VITE_RAZORPAY_WEBHOOK_SECRET`.

## How to create Test Mode credentials

1. Sign in to the Razorpay Dashboard.
2. Switch the Dashboard to Test Mode.
3. Open Account & Settings, then API Keys, and generate a Test Mode key pair.
4. Copy the key id and key secret into the local function environment file. Do not commit that file.
5. Create a webhook secret in the Dashboard only after a public HTTPS webhook URL is authorized. Localhost webhook URLs are rejected.
6. Restart local Edge Functions after saving the environment file.

## Current local status

Test Mode credentials are configured only in the local function environment file. Secret values are not recorded here. Live Mode remains disabled. `RAZORPAY_LIVE_MODE_ENABLED` must stay `false` until Phase 19 release authorization.

Configure the secrets only in the local function environment file. Do not paste them into chat. After saving, restart local Edge Functions.

Do not activate Live Mode. Do not collect real money. Do not create a paid account without authorization. The configuration gate is not a substitute for operational release approval.
