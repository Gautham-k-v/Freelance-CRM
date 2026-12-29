# Phase 15 production email and scheduling notes for Phase 19

Sanitized. Do not record credentials, tokens, original account emails, or private message bodies.

Phase 15 verified local Mailpit delivery only. Paid email, hosted scheduling, and production SMTP were not activated.

## Provider setup deferred to Phase 19

1. Keep `NOTIFICATION_DELIVERY` unset or set to `resend` on hosted workers. Local Mailpit mode must stay off hosted environments.
2. Store `resend_api_key`, `email_from`, and `email_worker_secret` only in the Edge Function environment. Do not place them in Vite variables or frontend bundles.
3. Keep the existing Resend `Idempotency-Key` equal to the outbox `dedupe_key`. This reduces duplicate sends. It does not guarantee exactly-once delivery.
4. Install hosted `pg_cron` and `pg_net` only after Phase 19 approval. Local Phase 15 uses `scripts/start-notification-workers.mjs` and does not depend on those extensions.
5. Keep the notification scheduler independent of the meeting-media watchdog, supervisor, and reconciler.
6. Do not send production mail until recipient domains, sender verification, and rate limits are reviewed.
7. Phase 16B and Phase 16C still require Razorpay credentials, webhook secrets, and private receipt storage. Those values are not introduced in Phase 15.

## Local acceptance boundary

- Local worker claims only `example.invalid` recipients.
- The six original outbox rows remain pending until an authorized production delivery decision.
- A queued email is not a delivered email. Local acceptance requires Mailpit contents.
