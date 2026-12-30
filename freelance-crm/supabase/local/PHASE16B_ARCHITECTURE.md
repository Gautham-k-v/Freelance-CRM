# Phase 16B payment-gateway architecture

Sanitized. Secrets are not stored in these tables.

## Record separation

| Record | Table | Meaning |
| --- | --- | --- |
| Payment request | `payment_requests` | Administrator asks a client to pay an invoice amount |
| Provider order | `payment_orders` | Razorpay order created for one request |
| Payment attempt | `payment_attempts` | Provider payment attempt, including failures |
| Captured payment | `payment_captures` | Verified captured provider payment |
| Financial collection | `invoice_payments` | CRM collection that changes invoice balance |
| Refund | `payment_refunds` | Provider refund against a captured payment |
| Payment receipt | `payment_verified_events` | Durable Phase 16C input. No PDF is generated here |
| Webhook | `payment_webhook_events` | Durable provider event processing |
| Reconciliation | `payment_reconciliations` | Uncertain or unallocated money |
| Audit | `payment_audit_events` | Sanitized gateway history |

These records are not interchangeable.

## ERD

```mermaid
erDiagram
  invoices ||--o{ payment_requests : "invoice_id"
  clients ||--o{ payment_requests : "client_user_id"
  payment_requests ||--o{ payment_orders : "payment_request_id"
  payment_orders ||--o{ payment_attempts : "payment_order_id"
  payment_orders ||--o{ payment_captures : "payment_order_id"
  payment_captures ||--o| invoice_payments : "invoice_payment_id"
  payment_captures ||--o{ payment_refunds : "payment_capture_id"
  payment_captures ||--o| payment_verified_events : "payment_capture_id"
  payment_requests ||--o{ payment_reconciliations : "payment_request_id"
  payment_webhook_events }o--o| payment_orders : "razorpay_order_id"
```

## Money

- CRM amounts use `numeric(12,2)` rupees.
- Razorpay amounts use integer paise.
- Conversion multiplies by 100 and rejects non-integer paise, zero, negative values and currencies other than INR.
- Minimum request amount is ₹1.00 because Razorpay INR orders require at least 100 paise.

## Invoice-backed requests

Every payment purpose requires an existing sent invoice for the selected client. Advance or milestone collection without an invoice is rejected. The administrator creates and sends an invoice first.

## Reservation

Outstanding requests reserve their remaining unpaid amount against the invoice. The sum of reservations cannot exceed the current outstanding balance. Manual payments, later requests and capture-time recording all re-read the locked invoice balance.

Cancelling an internal request releases the reservation. It does not assume the Razorpay order is invalid. A later genuine capture is preserved and either allocated or marked for reconciliation.

## Order creation

1. Authenticated client calls the order Edge Function.
2. The database locks the invoice, verifies eligibility, and inserts a local order in `creating` with a unique receipt.
3. The function calls Razorpay outside the database transaction.
4. The provider order id is attached.
5. If the provider response is lost, reconciliation looks up `GET /v1/orders?receipt=`.

The Orders create API is not treated as supporting a separate idempotency header. Receipt uniqueness is the verified recovery key.

## Verification and recording

Checkout callback and webhook processing both call the same capture-recording operation. The operation verifies the stored order, captured status, amount, currency, request and invoice, then inserts one `invoice_payments` row keyed by the Razorpay payment id.

A captured payment that cannot be allocated is stored, marked for reconciliation, and never discarded.

## Refunds

Refunds use Razorpay Test Mode. Original collections remain recorded. Processed refunds reduce net collected amount and can reopen invoice outstanding. A refund is not complete until the provider confirms it.

## Notifications

Phase 15 `create_notification` produces `payment.request`, `payment.succeeded`, `payment.cancelled`, `payment.refunded` and reconciliation notices. Dedup keys prevent repeated provider events from notifying twice. Phase 16C `payment.receipt` is not emitted in this phase.

## Authoritative recovery

Checkout success, Checkout failure, Checkout dismissal and the recovery worker are reconciliation signals. They do not supply trusted payment status or amounts.

The server fetches the stored Razorpay order and its payments, confirms payment-to-order and order-to-request relationships, and then:

- stores created, authorized and failed attempts idempotently
- records a collection only for a confirmed captured payment
- updates known local refunds from provider refund status
- leaves a failed attempt retryable as `payment_attempted`

Webhook processing and API reconciliation share `record_verified_razorpay_payment`, `mark_razorpay_payment_failed`, `record_razorpay_payment_attempt` and `complete_payment_refund`.

Durable `payment_recovery_jobs` use bounded retries, backoff, a 90-second worker lease and a 60-second local worker interval. The worker does not poll aggressively and does not share the meeting-media or notification schedulers.

## Remaining provider races

- Razorpay may capture after the CRM cancelled a request.
- Checkout dismissal does not prove that no payment occurred.
- Webhook retries can arrive after Checkout verification.
- Refund confirmation can arrive after the create-refund response is lost.
- Dashboard webhooks cannot target localhost.

These cases keep the provider payment, avoid duplicate accounting, and surface reconciliation to an administrator.

## Production payment activation gate

Local Test Mode remains available with `rzp_test_` keys. Live keys are rejected unless the server-side `RAZORPAY_LIVE_MODE_ENABLED` flag is exactly `true`. The flag defaults to disabled. Browser configuration cannot override it. Order creation, verification, refund, reconciliation and webhook financial recording enforce the gate. If the gate is closed, webhook events that need financial recording stay failed and retryable. This configuration gate is not operational release approval. Phase 19 remains responsible for `P19-PAY-01` through `P19-PAY-08`.
