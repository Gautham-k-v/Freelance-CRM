# Phase 16B — Secure Razorpay payment gateway integration

Sanitized. Do not record credentials, tokens, original message bodies, original account emails, or private media.

## Objective

Implement a complete, secure Razorpay payment collection system in Freelance CRM using Razorpay Test Mode.

The administrator must be able to request payment from a client. The client must be able to view the payment request and complete payment through Razorpay Checkout. After verified captured payment, the CRM must automatically record the collection, update the invoice balance, update financial reports and notify the appropriate users.

Prepare the verified-payment event required for Phase 16C automatic PDF receipt generation.

Do not collect real money. Do not activate Razorpay Live Mode.

## Starting identities

- Repository: `Gautham-k-v/Freelance-CRM`
- Expected synchronized `develop` HEAD: `92a492a164d31c2064e3ede800e76b5928b6a3ac`
- Phase 16A accepted feature HEAD: `dd32cca372324e288a4982f82e66953dc432cb99`
- Phase 16A merge commit: `f54fd1026380e0c595cdc11e50f5536f6a14f215`
- Expected `origin/main`: `7ba4755bf6b86525986d235c5947d92098eca237`
- PR `#11` is merged
- Feature branch: `feature/razorpay-payment-integration`

## Recovered contracts

- `PHASE16A_RAZORPAY_CONTRACT.md`
- `PHASE16A_RECEIPT_CONTRACT.md`
- `PHASE16A_CLOSURE.md`
- `PHASE16A_REQUIREMENT_MATRIX.md`
- `PHASE15_CLOSURE.md`
- `PHASE15_EVENT_MATRIX.md`

Preserve client collections in `invoice_payments`, developer salary in `salary_records`, legacy milestone-payment semantics in `public.payments`, exact monetary arithmetic, atomic invoice settlement, existing manual payment workflows, and existing financial authorization.

## Mandatory work

1. Research current official Razorpay Orders, Checkout, Test Mode, signature, webhook, capture, refund, retry, idempotency, currency and payment-method behavior.
2. Keep Razorpay key secret and webhook secret server-side. Never place secrets in `VITE`-prefixed variables. Never commit credentials.
3. Design normalized payment-gateway tables that separate payment request, provider order, payment attempt, captured payment, financial collection, refund and payment receipt.
4. Implement administrator payment requests for advance, milestone, partial and final settlement against an existing sent invoice.
5. Implement a client payment-request portal with Pay Now through official Razorpay Checkout.
6. Create Razorpay orders server-side from authoritative remaining payable amounts.
7. Protect concurrent collection with a durable reservation. Do not rely on frontend button disabling.
8. Verify Checkout signatures and captured provider payment state before financial recording.
9. Process signed Razorpay webhooks with durable, idempotent, retry-safe handling.
10. Record verified captured payments exactly once in `invoice_payments`.
11. Support Test Mode refunds, reconciliation, notifications, and administrator monitoring.
12. Persist a durable verified-payment event for Phase 16C. Do not generate receipt PDFs in Phase 16B.
13. Verify security, genuine Test Mode acceptance where credentials exist, UI, database install/rollback, original-data preservation and regression.
14. Open a pull request targeting `develop`. Do not merge without explicit final authorization.

## Packages

- A. Architecture, requirements and database foundation
- B. Administrator payment requests
- C. Server-side order creation and client Checkout
- D. Verification and webhook processing
- E. Atomic financial recording and concurrency protection
- F. Refunds, reconciliation and notifications
- G. Security, genuine Test Mode acceptance and final regression

## Out of scope

- Razorpay Live Mode
- Real-money collection
- Hosted Supabase deployment
- Production `main` changes
- Phase 16C PDF receipt generation
- Custom card collection forms
