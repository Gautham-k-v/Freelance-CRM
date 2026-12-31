# Phase 16C receipt architecture

Sanitized. Do not record credentials, tokens, original message bodies, original account emails, raw webhook payloads, or disposable login passwords.

## Reused contracts

Phase 16C reuses:

- `invoice_payments` as the authoritative client collection
- `payment_captures` and `payment_refunds` as gateway evidence
- `payment_verified_events` as the durable Phase 16C input created at recording time
- Phase 15 private `payment-receipts` storage, hashed receipt links, PDF-only paths, and 5 MiB limit
- `payment.receipt` notification catalog entry and email outbox attachment preparation
- Existing payment recovery jobs, which remain independent of receipt generation

No second financial ledger, competing receipt-event table, or parallel notification system is introduced.

## Eligibility

A receipt may be created only when all of the following are true:

- `payment_captures.recorded = true`
- matching `invoice_payments.status = 'recorded'`
- matching `payment_verified_events` row exists
- the capture, collection, invoice, and client belong together
- the verified event is still eligible for receipt processing

No receipt is created for failed payments, dismissed Checkout, unverified browser callbacks, authorized-but-uncaptured payments, unallocated captures, duplicate callbacks, or unverified provider responses.

Recording may arrive from Checkout verification, authoritative API reconciliation, or signed webhook processing. Receipt generation does not depend on the browser remaining open. Payment success is committed before PDF generation starts.

## Receipt identity

`payment_receipts` stores one row per `invoice_payment_id` and one row per `payment_verified_event_id`. Database unique constraints enforce that rule. Worker retries reuse the same receipt identity and receipt number.

Display numbers use `RCT-YYYY-NNNN`, matching the existing `INV-YYYY-NNNN` and `PR-YYYY-NNNN` pattern. A dedicated sequence assigns numbers. Numbers are never reused or reassigned. Numbering does not imply statutory tax compliance.

## Immutable snapshot

At eligibility time the receipt stores:

- client identity snapshot
- invoice number and invoice total
- payment request number when present
- verified amount and currency
- previous collected amount
- remaining balance from `payment_verified_events.remaining_balance`
- payment date, method, and Razorpay payment reference when safely available

Later payments, refunds, profile edits, or invoice edits do not rewrite the stored snapshot or the generated PDF. Re-download serves the stored file. Refunds remain separate financial adjustments. Refund acknowledgement PDFs are deferred; the CRM shows refund status beside the original receipt. Pending or failed refunds do not reduce collected balances. Processed refunds update current invoice outstanding amounts without changing historical receipt files.

## Generation lifecycle

Statuses:

- `pending` / `pending_phase_16c`
- `processing`
- `generated`
- `retryable_failed`
- `terminal_failed`

The worker claims due jobs with a lease, generates the PDF, uploads to the private bucket, verifies stored bytes and SHA-256, then finalizes the receipt. Interrupted uploads reuse the same object path. Orphaned incomplete objects for the same receipt path may be replaced by the trusted worker. Generated receipts are not overwritten by clients.

Local generation runs in the trusted Node worker because the local Edge compiler does not bundle font files. The Edge worker remains available for hosted runtimes and embeds Noto Sans so Unicode and wrapping stay consistent. Both paths reuse the same receipt identity, storage path, and finalization RPCs.

If generation fails, the collection remains recorded. Administrators may retry eligible failed generation, including exhausted jobs. Retry reopens one existing job when needed and does not create a second collection or receipt number.

## PDF content

The PDF is generated server-side with `pdf-lib` and Noto Sans Regular. It includes configured business identity when stored, client identity, receipt number, payment date, invoice and request references, verified amount, currency, method, Razorpay payment reference, invoice total, previous collected amount, current payment, remaining balance at recording time, receipt status, and a system-generated footer. Long unspaced values wrap, multiline addresses keep their line breaks, and the footer stays together across pages.

Noto Sans Regular covers Latin letters, Latin-1 and Latin Extended characters used in the verified fixtures, common punctuation, and ₹. Amounts are rendered as `INR` with Indian grouping rather than as a universal currency glyph set. The generator now refuses a snapshot when any stored text character has no glyph in this font. That fail-closed check prevents a receipt from being issued with missing or substituted characters. Devanagari, CJK, Arabic, and other uncovered scripts are not supported. Broader multilingual PDF support needs additional licensed fonts and layout work, and is scheduled for Phase 18 review. Universal Unicode support is not claimed.

The CRM currently stores tax rate and label in `workspace_settings`, and client company, address, and profile name. Optional business name, contact, address, and logo fields may be stored later. Missing optional values are omitted. Business addresses, GST numbers, tax registration, and signatures are never invented. The document is labeled as a payment receipt, not a GST tax invoice.

## Storage and download

Object path: `receipts/{client_user_id}/{receipt_number}.pdf`

The bucket remains private. Authenticated users do not receive unrestricted storage listing. Authorized download uses a short-lived signed URL created by a trusted function after ownership checks. Public receipt URLs are not issued.

Edge Functions keep using the runtime `SUPABASE_URL` for internal Storage access. Browser downloads must receive a configured public origin instead. The original download defect returned `http://kong:8000` to the browser. Local runtime URLs are rewritten to `PUBLIC_SUPABASE_URL` (`http://127.0.0.1:54321` locally). Hosted functions may use the public project `SUPABASE_URL` when it is already browser-reachable. Missing, unsafe, or internal public origins fail closed. Request headers cannot override the configured origin. The signed path, token, and 60-second expiry stay unchanged. Unexpected origins and unsafe paths are rejected. Signed tokens are not written to operational logs. The portal then fetches the PDF as a blob and starts a file download instead of opening the signed URL in a new tab. Hosted frontend builds must receive the hosted `VITE_SUPABASE_URL`; they do not hardcode the local development origin.

After authoritative payment recording the client portal shows payment success immediately, then receipt preparation status. When the receipt is ready, the portal initiates one automatic download and keeps a visible Download receipt button. Browser download restrictions fall back to the manual button. Closing the page does not cancel generation. A download is reported as started only after the PDF bytes are retrieved.

## Email

When a receipt is generated, the worker creates one `payment.receipt` notification with a stable dedupe key, prepares the PDF attachment through `prepare_receipt_email_attachment`, and lets the existing email worker deliver it. The email worker reads the prepared attachment through `get_email_outbox_receipt_attachment`, verifies PDF bytes, and attaches the file. If the attachment is not ready, delivery retries instead of sending an incomplete receipt email. Local acceptance uses Mailpit and disposable `example.invalid` recipients. Original pending CRM emails are not sent. Email delivery remains at-least-once if provider acknowledgement is lost.

## Security

RLS, RPC privileges, Edge Function authorization, and storage policy enforce access. Frontend routes are not the authorization boundary. Active administrators can read and retry. Active owning clients can read and download their receipts. Developers, employers, pending, inactive, anonymous, and cross-client callers are denied.

## Numbering policy

- Format: `RCT-YYYY-NNNN`
- Year is the UTC year of receipt identity creation
- Sequence values are unique and never recycled
- Concurrent workers cannot allocate the same number because identity creation is transactional and unique
- Historical receipts remain traceable by number, collection, and verified event

## Correction policy

The original PDF is historical evidence of the collection at recording time. Corrections are represented in CRM status, refunds, and later documents. The original receipt file is not silently rewritten.

## Local regression tooling

`run_phase16b_recovery_concurrency.py`, `run_phase16a_payment_concurrency.py`, and `run_phase16a_final_payment_concurrency.py` run only against working-local `postgres` in `supabase_db_freelance-crm-local`. They create named fixture invoices and delete only those fixture invoices, collections, receipts, jobs, notifications, outbox rows, audit rows, and generated Storage objects. They do not delete unrelated notifications or require empty financial tables. Do not run them against a hosted database.

## Out of scope

- Live Mode
- Production deployment
- Public receipt URLs
- Statutory credit notes or tax invoices
- Genuine Razorpay webhook-driven receipt acceptance, which remains Phase 19
- Reopening the temporary public webhook tunnel
