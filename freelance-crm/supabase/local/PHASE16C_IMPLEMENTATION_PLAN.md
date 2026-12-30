# Phase 16C implementation plan

Sanitized. This plan does not implement Phase 16C. Do not start implementation until the next phase authorization.

Recovered from `PHASE16A_RECEIPT_CONTRACT.md`, `PHASE16A_RAZORPAY_CONTRACT.md`, Phase 15 receipt-delivery preparation, `payment_verified_events`, `invoice_payments`, `payment_captures`, `payment_refunds`, and private `payment-receipts` storage.

## Receipt eligibility

Only authoritative, verified and financially recorded successful payments may generate payment receipts.

Eligible source records:

- `payment_captures.recorded = true`
- matching `invoice_payments.status = 'recorded'`
- matching `payment_verified_events.receipt_status = 'pending_phase_16c'`

No receipt for:

- Failed payments
- Dismissed Checkout
- Authorized but uncaptured payments
- Unverified browser callbacks
- Unallocated captures that have not become valid financial collections

## Automatic PDF generation

Generate the PDF on the server after authoritative recording.

Each receipt includes:

- Unique receipt number
- Business identity already stored by the CRM
- Client identity
- Invoice reference
- Payment request reference
- Payment date
- Verified payment amount
- Currency
- Razorpay payment reference
- Payment method where available and appropriate
- Invoice total
- Remaining balance at the time of payment
- Clear receipt status

Do not invent GST registration or tax details. If a stored tax field is absent, omit it.

Use the remaining balance captured on `payment_verified_events` at recording time.

## Automatic client download

After authoritative payment recording:

- Generate the receipt asynchronously if required
- Show a clear receipt preparation state
- Automatically initiate the PDF download when available
- Handle browser-blocked downloads
- Handle delayed receipt generation
- Handle page closure and later return
- Provide a permanent authorized re-download option

The client portal payment-request and invoice history pages are the natural surfaces. Reuse Phase 14U components.

## Private receipt storage

- Keep the private `payment-receipts` bucket
- Authorized metadata access only
- Short-lived signed downloads
- Cross-client isolation
- Unsafe path rejection
- File size and content validation
- PDF-only paths under `receipts/{recipient}/`
- No public receipt URLs

Reuse Phase 15 hashed receipt links and the 5 MiB PDF limit.

## Receipt idempotency

One authoritative payment must not generate duplicate receipts.

Use a unique receipt per `payment_capture_id` or `invoice_payment_id`.

Handle:

- Duplicate callbacks
- Duplicate webhooks
- API reconciliation
- Worker retries
- Interrupted PDF generation
- Concurrent receipt-generation attempts

If generation fails after the financial record exists, retry generation. Do not create a second collection.

## Refund behavior

Preserve original payment receipt history.

A refund does not rewrite or delete the original payment receipt. Represent refunds as separate refund acknowledgements or later correction documents.

Distinguish:

- Payment receipts
- Invoices
- Refund acknowledgements

## Email delivery

Reuse Phase 15 receipt-delivery infrastructure.

Plan:

- `payment.receipt` notification
- Authorized PDF attachment or secure download
- Retry handling
- Duplicate protection
- Private recipient isolation

Do not deliver original pending CRM emails as part of receipt work.

## Acceptance

Plan:

- Genuine Test Mode payment receipt acceptance
- Authorized local receipt fixtures
- Financial reconciliation
- PDF content validation
- Automatic download
- Re-download
- Failure recovery
- Concurrency
- Access security
- Responsive UI
- Full regression

Genuine webhook-driven receipt tests that require provider-originated capture or refund delivery remain dependent on Phase 19 `P19-PAY-02` through `P19-PAY-05`. Local authorized fixtures and API-reconciled Test Mode captures can still prove receipt generation, storage, download and access control.

## Out of scope until later authorization

- Phase 16C implementation
- Live Mode
- Production deployment
- Public receipt URLs
- Invented tax registration data
