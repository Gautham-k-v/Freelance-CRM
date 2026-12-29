# Phase 16B baseline audit

Sanitized. Do not record credentials, tokens, original message bodies, original account emails, or private media.

## Identities verified

- Branch: `feature/razorpay-payment-integration`
- Starting HEAD: `92a492a164d31c2064e3ede800e76b5928b6a3ac`
- `develop` and `origin/develop`: `92a492a164d31c2064e3ede800e76b5928b6a3ac`
- Phase 16A accepted feature HEAD: `dd32cca372324e288a4982f82e66953dc432cb99`
- Phase 16A merge commit: `f54fd1026380e0c595cdc11e50f5536f6a14f215`
- PR `#11`: merged into `develop`
- `origin/main`: `7ba4755bf6b86525986d235c5947d92098eca237`
- Local `main` remains ahead of `origin/main` and was not modified

## Original payment-gateway audit

Phase 16A prepared the financial contract and did not implement Razorpay.

| Area | Starting state |
| --- | --- |
| Client collections | `public.invoice_payments` with recorded/void rows, invoice lock, overpay rejection, and status sync |
| Invoice balances | `invoices.total_amount` minus recorded `invoice_payments` |
| Manual payments | Administrator insert/update/void on `invoice_payments` |
| Salary | `public.salary_records` on `/payments` |
| Legacy milestone payments | `public.payments` unchanged |
| Idempotency | Optional `invoice_payments.idempotency_key` unique per invoice; recorded reference unique per invoice |
| Notifications | Catalog contains prepared `payment.request`, `payment.succeeded`, `payment.failed`, `payment.cancelled`, `payment.refunded`, `payment.receipt` |
| Receipts | Phase 15 private receipt-link preparation exists. No payment receipt PDFs |
| Gateway tables | None |
| Razorpay Edge Functions | None |
| Client Pay Now | None |
| Administrator payment requests | None |
| Credentials | `RAZORPAY_KEY_ID`, `RAZORPAY_KEY_SECRET`, and `RAZORPAY_WEBHOOK_SECRET` are not configured locally |

## Financial recording decision

Advance, milestone, partial and final-settlement requests all require an existing `sent` invoice for the selected client. The CRM does not silently create an invoice or write a gateway collection into `salary_records` or legacy `public.payments`. If no suitable invoice exists, the administrator must create and send one first.

## Refund accounting decision

Original `invoice_payments` rows stay recorded. Processed refunds are stored as adjustments. Net collected amount is recorded collections minus processed refunds. Invoice outstanding, settlement status and financial reports use the net amount. Partial refunds therefore restore outstanding balance without deleting the original collection.

## Starting original-data baseline

Captured on working-local before Phase 16B testing:

- 8 Auth users
- 7 Google identities
- 4 active accounts
- 4 `pending_approval` accounts
- Leads 2 and 3
- Projects 1 and 2
- 1 original grant and 1 original assignment
- 2 conversations
- 2 legitimate project messages
- 1 original task remaining `in_progress`
- 6 original notifications
- 6 original pending `email_outbox` records with attempt count 0
- Completed meeting `131c8ee7-11dd-4eda-9ef6-ff9c0c92d8d4`
- Waiting meeting `861ad771-e74e-404f-8f61-b68f0af4e86a`
- 11 original `rate_limit_counters` rows
- 0 invoices, 0 invoice payments, 0 salary records, 0 expenses, 0 legacy payments

## Starting completion score

Scoring rubric: 1.0 fully implemented and verified, 0.7 implemented with a remaining gap, 0.4 partial, 0.0 missing.

In-scope Phase 16B items are listed in `PHASE16B_REQUIREMENT_MATRIX.md`. Reused financial foundations score 1.0. Gateway items start at 0.0.

Starting score: **4.0 / 28 = 14%**.

This percentage covers only the 28 in-scope Phase 16B items. It is not overall CRM completion.
