# Phase 16B genuine provider evidence

Sanitized. Do not record credentials, tokens, original message bodies, original account emails, raw webhook payloads, or disposable login passwords.

This evidence was captured from working-local before disposable fixture cleanup. Razorpay Test Mode provider history may remain in the Razorpay account after local cleanup.

## Invoice baseline

- Invoice: `INV-2026-0056`
- Total: ₹150
- Gross collections: ₹130
- Processed refunds: ₹40
- Net collected: ₹90
- Outstanding: ₹60
- Successful collections: 4
- Success notifications: 4
- Pending Phase 16C receipt events: 4
- Salary records, expenses and legacy `public.payments` remained unused for these collections

## Genuine Test Mode orders and captures

| Request | Order | Payment | Amount | Local result |
| --- | --- | --- | --- | --- |
| `PR-2026-0027` | `order_UI8fI8ey48xfB4` | `pay_UI8r5Hv4T0q9kB` | ₹50 | Captured and recorded once; later partial refund |
| `PR-2026-0028` | `order_UI8tISOjeWRsjt` | `pay_UI8tu20Uf3wAcC` | ₹20 | Captured and recorded once; later full refund |
| `PR-2026-0029` | `order_UI8t6GFnvO9IRg` | none | ₹20 | Order created; no capture |
| `PR-2026-0030` | `order_UIAUDhQVpw5o6h` | `pay_UIAVaAAp1YYT65` | ₹50 | Captured and recorded once |
| `PR-2026-0031` | `order_UI93GvgZama3pv` | see failed attempts | ₹10 | Failed Checkout; no collection |
| `PR-2026-0032` | `order_UI9vDXkOx4Zj5o` | `pay_UIAcAR4uP1SDzt` | ₹10 | Captured and recorded once |

All stored orders used INR and server-authoritative paise amounts.

## Failed Checkout and authoritative recovery

Request `PR-2026-0031`, order `order_UI93GvgZama3pv`:

- `pay_UI96TiiUg1FUpD` stored as `created`
- `pay_UI98GxZghvILsU` stored as `created`
- `pay_UILOyz5YK2TAwo` stored once as `failed`
- Sanitized reason: `BAD_REQUEST_ERROR: payment_failed: Payment failed`
- Request status remained `payment_attempted`
- Retry remained available
- No capture, collection, success notification, or receipt event was created for the failed payment

The failed attempt was recovered from Razorpay server APIs. Browser failure status was treated only as a reconciliation signal.

## Refunds

- `rfnd_UI9AcYLUtgVbSR` ₹20 processed
- `rfnd_UI9AeQAT3abO52` ₹20 processed
- Original `invoice_payments` rows remained recorded
- `PR-2026-0027` became `partially_refunded`
- `PR-2026-0028` became `fully_refunded`

## Duplicate prevention and history

- Each captured payment id appears once in `payment_captures` and once as an `invoice_payments.reference`
- Four `payment_verified_events` remain `pending_phase_16c` with remaining balances ₹100, ₹80, ₹70 and ₹60
- Administrator and client history showed request, capture, refund and failed-attempt records

## Recovery jobs

- `PR-2026-0031` `webhook_missing` succeeded
- `PR-2026-0029` `stale_open_order` succeeded
- Recovery did not change net collected ₹90 or outstanding ₹60

## Notifications

- `payment.request`: 6
- `payment.succeeded`: 4
- `payment.refunded`: 2
- Original six CRM notifications remained separate

## Security restrictions previously verified

- Inactive client and administrator fixtures were denied payment request, order, verification, reconciliation and refund access
- Anonymous callers received 401
- Production bundles contained no Razorpay key secret, webhook secret, recovery secret, or `rzp_live_` value

## Webhook evidence limitation

Stored local webhook rows were ignored `payment.authorized` and `payment.downtime.started` probes. They are not genuine Razorpay capture, failure or refund delivery.

The temporary Test Mode webhook was later disabled by the user. Its event configuration is preserved in `PHASE16B_CONDITIONAL_INTEGRATION.md`. Genuine webhook acceptance remains a Phase 19 blocker.
