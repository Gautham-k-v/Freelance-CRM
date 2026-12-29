# Phase 16B Razorpay financial contract

Sanitized. Phase 16A prepares this contract and does not implement the gateway.

## Authoritative records

- Client invoice collections: `public.invoice_payments`
- Invoice balances: invoice `total_amount` minus recorded `invoice_payments`
- Salary payments: `public.salary_records`
- Legacy milestone payments: `public.payments`
- Expenses: `public.expenses`

Do not record Razorpay collections in `salary_records` or legacy `public.payments`.

## Phase 16B requirements

- Administrator payment requests
- Client payment-request visibility
- Client Pay Now action
- Razorpay Test Mode
- Server-side order creation
- Server-authoritative payable amounts
- Payment signature verification
- Authenticated webhook processing
- Payment capture verification
- Duplicate and replay protection
- Idempotent financial recording
- Partial and full invoice settlement
- Failed and cancelled payments
- Delayed webhook reconciliation
- Refund handling
- In-app and email notifications
- Secure payment history

Phase 16A must keep invoice totals, recorded payments, and outstanding balances consistent so Phase 16B can settle invoices idempotently.

`invoice_payments.idempotency_key` is optional and unique per invoice when present. A recorded payment reference is unique per invoice. Phase 16B gateway recording must reuse these constraints instead of writing a second collection for the same order or reference.

Invoice payment recording locks the invoice row, rejects a recorded total above `total_amount`, and updates invoice status in the same transaction. Concurrent collections cannot overpay an invoice.

Phase 16B must also prevent duplicate or excessive collections when more than one payment request exists for the same invoice. Each request must use a server-authoritative remaining balance at capture time. A captured payment that would exceed the outstanding amount must not create a second collection. Duplicate order, payment, or webhook identifiers must reuse the existing `invoice_payments` row or return a safe conflict. Partial settlement of one request does not authorize another request to collect more than the remaining balance.
