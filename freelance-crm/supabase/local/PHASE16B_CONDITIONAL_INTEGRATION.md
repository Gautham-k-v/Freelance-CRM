# Phase 16B conditional integration

Sanitized. Do not record credentials, tokens, original message bodies, original account emails, raw webhook payloads, or disposable login passwords.

## Classification

**CONDITIONALLY INTEGRATED — GENUINE WEBHOOK ACCEPTANCE DEFERRED — PRODUCTION RELEASE BLOCKED**

This is not full Phase 16B completion. The 28-item score remains **87.1%** (`24.4 / 28`).

## Explicit user authorization

The user authorized Option C: conditionally integrate Phase 16B into `develop` and defer genuine Razorpay webhook acceptance until Phase 19.

This authorization changes the previous Phase 16B closure policy only for integration into `develop`.

It does not authorize:

- Declaring Phase 16B 100% complete
- Activating Razorpay Live Mode
- Deploying production
- Disabling webhook signature verification
- Removing outstanding acceptance requirements
- Merging or pushing into `main`
- Purchasing a domain or external service
- Automatically starting Phase 16C implementation

## Reason for conditional integration

Independent payment implementation and acceptance are complete. Genuine Razorpay Test Mode APIs verified orders, Checkout, capture recording, refunds and failed-attempt recovery. Genuine signed webhook delivery did not reach a durable accepted state. Waiting indefinitely on an unreliable temporary tunnel would block `develop` integration without improving the remaining production gates. Those gates move to Phase 19 as mandatory release blockers.

## Completed implementation and independent acceptance

- Administrator payment requests, client visibility, Test Mode order creation and Checkout
- Server-authoritative INR paise amounts and request-level reservations
- Checkout signature verification and raw-body webhook signature verification
- Captured-payment verification and atomic invoice recording
- Duplicate collection prevention
- Failed-payment recovery that keeps the request retryable
- Partial and full refunds with net invoice balances
- Payment attempt history and durable reconciliation jobs
- Notification integration and pending Phase 16C receipt events
- Inactive-account, anonymous, SQL, concurrency, catalog, relationship, lint, Vitest and production-build checks

Browser success or failure is never trusted as a financial outcome. The server fetches Razorpay records and records money only through authoritative RPCs.

## Genuine Razorpay API evidence

See `PHASE16B_PROVIDER_EVIDENCE.md`. No new payment was requested for this conditional-integration checkpoint.

## Genuine webhook delivery limitations

- Genuine Razorpay webhook acceptance has not passed
- Locally signed webhook fixtures are not genuine provider evidence
- Genuine signed capture, failure and refund webhook acceptance remains outstanding
- Provider-originated duplicate, replay and out-of-order delivery acceptance remains outstanding
- The precise cause of earlier genuine signature failures was not conclusively established
- Later genuine delivery attempts did not reach the local environment
- Authoritative API reconciliation reduces operational dependence on webhooks and does not replace mandatory webhook acceptance

## Previous temporary tunnel failures

Quick Tunnels were used because Dashboard webhooks cannot target localhost. Observed failures included DNS resolution failure, tunnel request timeouts, URL replacement, and delivery attempts that left no `Razorpay-Webhook/` user agent in local diagnostics. Signature verification remained mandatory. Unsigned POSTs continued to receive 400.

The user confirmed that the temporary Test Mode webhook at `https://exotic-pick-ana-deaths.trycloudflare.com/razorpay-webhook` was disabled. The enabled event configuration before disabling was:

- `payment.authorized`
- `payment.captured`
- `payment.failed`
- `order.paid`
- `refund.created`
- `refund.processed`
- `refund.failed`
- `payment.downtime.updated`
- `payment.downtime.resolved`
- `payment.downtime.started`
- `payment.downtime.cancelled`
- `payment.downtime.scheduled`

Unrelated webhooks, Live Mode and API credentials were not changed.

## Authoritative API recovery architecture

Checkout callbacks and the recovery worker are reconciliation signals. `razorpay-reconcile` verifies caller ownership or an active administrator, fetches stored orders and payments from Razorpay, and records outcomes through the same RPCs used by webhook processing. Failed attempts do not mark a request permanently failed. Uncaptured payments never create collections.

## Remaining requirement IDs

These items remain below 1.0 because genuine acceptance is incomplete:

- `G-01`, `G-02`, `G-03`, `G-04`, `G-05`: implemented; genuine end-to-end coverage still depends on later hosted acceptance
- `G-09`: genuine lost order-creation recovery remains limited
- `G-13`, `G-14`: genuine webhook delivery blocked
- `G-18`, `G-19`: genuine delayed webhook blocked
- `G-21`: webhook-only notice path blocked
- `G-24`: genuine webhook attack acceptance blocked

No score was raised merely because a requirement was deferred.

## Current 28-item completion matrix

The requirement-level matrix remains in `PHASE16B_REQUIREMENT_MATRIX.md`. Current score: **24.4 / 28 = 87.1%**.

## Mandatory Phase 19 acceptance requirements

See `PHASE19_PAYMENT_RELEASE_BLOCKERS.md` for `P19-PAY-01` through `P19-PAY-08`.

## Production release restrictions

- Live Mode stays disabled
- `RAZORPAY_LIVE_MODE_ENABLED` defaults to disabled
- Production deployment is not authorized
- `main` must not be modified
- Signature verification remains mandatory
- The configuration gate is not operational release approval

## Conditions required to declare Phase 16B fully complete

Phase 16B can be declared fully complete only after:

1. All Phase 19 payment release blockers pass with fresh evidence
2. Genuine signed webhook delivery is accepted
3. Genuine duplicate, replay and out-of-order webhook acceptance passes
4. The 28-item matrix can award 1.0 to remaining webhook-dependent items without deferral
5. Explicit user authorization accepts full Phase 16B completion

Until then the classification remains conditional integration.
