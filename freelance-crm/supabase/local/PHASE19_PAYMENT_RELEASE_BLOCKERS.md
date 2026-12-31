# Phase 19 payment release blockers

Sanitized. These gates are mandatory. Documentation-only waivers are not permitted.

Phase 16B is conditionally integrated. Production payment activation remains blocked until every gate below passes.

## P19-PAY-01 — Stable HTTPS infrastructure

Configure an explicitly authorized stable HTTPS endpoint.

Verify:

- Stable DNS
- Valid TLS certificate
- Correct endpoint routing
- Restricted public exposure
- Availability monitoring
- Secure environment configuration

Do not expose the database, Studio, Mailpit, local Auth, unrestricted Kong or unrelated services.

A named Cloudflare Tunnel on a domain the operator already controls is one acceptable later option. Do not purchase a domain or external service without authorization.

## P19-PAY-02 — Genuine provider webhook delivery

Verify actual Razorpay Test Mode delivery for all required payment and refund event types.

Distinguish provider-originated events from local fixtures.

Capture sanitized evidence of successful HTTP responses and durable processing.

Required event coverage includes captured payment, failed payment, and refund processed or failed outcomes that the CRM records.

## P19-PAY-03 — Genuine signature verification

Verify:

- Exact raw-body integrity
- Signature-header preservation
- HMAC-SHA256 verification
- Correct environment secret
- Rejection of invalid signatures
- Rejection of modified payloads
- No insecure signature bypass

Keep `[functions.razorpay-webhook] verify_jwt = false` only because Razorpay cannot send a Supabase JWT. Signature verification remains mandatory.

## P19-PAY-04 — Provider event idempotency and ordering

Verify:

- Duplicate genuine provider events
- Genuine replay
- Delayed delivery
- Out-of-order processing
- Webhook before API reconciliation
- API reconciliation before webhook
- Concurrent processing

Confirm no duplicate financial collections, refunds, notifications or receipt events.

## P19-PAY-05 — Genuine financial acceptance

Complete any remaining genuine provider acceptance for:

- Full invoice settlement
- Concurrent payment attempts
- Delayed capture
- Cancellation against an open order
- Refund lifecycle
- Overpayment reconciliation
- Failed payment recovery
- Receipt-generation integration
- Genuine webhook-driven receipt generation, storage, download, and email after provider-originated capture delivery
- Genuine signed webhook replay and receipt idempotency
- Genuine out-of-order event receipt handling

Reuse previous verified evidence where valid, but rerun affected acceptance against the final integrated architecture.

Local Phase 16C receipts generated from authoritative API reconciliation do not replace this webhook-driven receipt test. Controlled local replay of an already generated receipt is not genuine webhook acceptance.

## P19-PAY-06 — Hosted recovery and monitoring

Verify:

- Hosted reconciliation scheduling
- Hosted receipt worker scheduling
- Hosted signed URL configuration
- Hosted private Storage access
- Hosted email receipt delivery
- Durable retry behavior
- Recovery job monitoring
- Provider outage handling
- Worker restart recovery
- Secret rotation procedures
- Webhook failure alerting
- Administrator reconciliation visibility

## P19-PAY-07 — Production payment security

Verify hosted credentials, environment isolation, least privilege, RLS, rate limiting, auditability, secret handling and production bundle safety.

Test Mode and Live Mode credentials must remain strictly separated.

`RAZORPAY_LIVE_MODE_ENABLED` must remain server-side. Browser configuration cannot open Live Mode.

## P19-PAY-08 — Final release authorization

Production payment activation requires:

- All mandatory payment release gates passed
- Fresh requirement-level evidence
- Phase 16B fully accepted
- Phase 16C receipt acceptance completed
- Phase 18 QA completed
- Hosted payment security verified
- Hosted receipt signed URL, worker, Storage, email, recovery, and monitoring verified
- Explicit user authorization for Live Mode
- Final production payment activation approval

No documentation-only waiver is permitted. None of the deferred genuine webhook or hosted receipt requirements above are marked verified.

## Optional GitHub hosted webhook delivery

Phase 17 selected scheduled polling. Recovered GitHub requirements did not mandate webhook ingestion. If a hosted GitHub webhook receiver is later authorized, Phase 19 must provide stable HTTPS infrastructure, verify `X-Hub-Signature-256` on exact raw bytes, and keep GitHub secrets server-side. That optional GitHub path does not waive `P19-PAY-01` through `P19-PAY-08`.

## Production activation gate

Local Test Mode remains available with `rzp_test_` keys.

Live credentials are rejected unless `RAZORPAY_LIVE_MODE_ENABLED` is exactly `true`.

The gate defaults to disabled. Order creation, verification, refund, reconciliation and webhook financial recording enforce it.

If the gate is closed, webhook events that need financial recording stay failed and retryable. They are not silently discarded as processed.

Opening this flag is not release approval. Phase 19 must still complete `P19-PAY-01` through `P19-PAY-08` and obtain explicit Live Mode authorization.
