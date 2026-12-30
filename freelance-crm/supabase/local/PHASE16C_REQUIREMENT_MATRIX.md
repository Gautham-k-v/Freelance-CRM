# Phase 16C requirement matrix

Sanitized. Scores use the established rubric:

- 1.0 = implemented and fully verified
- 0.7 = implemented with remaining acceptance gap
- 0.4 = partially implemented
- 0.0 = missing

Genuine Razorpay webhook acceptance remains a Phase 19 production release blocker. Locally signed webhook fixtures are not genuine provider webhook acceptance. Deferred genuine webhook-driven receipt tests are not counted as passed.

Phase 16B remains conditionally integrated at **87.1%**. This matrix covers Phase 16C only.

| ID | Area | Requirement | Status | Score |
| --- | --- | --- | --- | --- |
| R-01 | Eligibility | Generate a receipt only after authoritative verification, capture where required, and durable collection recording | Not started | 0.0 |
| R-02 | Eligibility | Refuse receipts for failed, dismissed, unverified, uncaptured, unallocated, duplicate, or unverified provider outcomes | Not started | 0.0 |
| R-03 | Eligibility | Eligible recording through API reconciliation and signed webhook processing, without depending on the browser remaining open | Not started | 0.0 |
| R-04 | Schema | Minimum receipt identity, relationships, snapshot, status, storage, hash, attempts, and audit structures | Not started | 0.0 |
| R-05 | Schema | Database uniqueness of one receipt per authoritative financial collection | Not started | 0.0 |
| R-06 | Schema | Transactional eligibility and immutable financial snapshots using exact decimal or paise arithmetic | Not started | 0.0 |
| R-07 | Numbering | Collision-safe `RCT-YYYY-NNNN` numbering that retries reuse and never reassign | Not started | 0.0 |
| R-08 | PDF | Server-side PDF generation with a maintained library and no paid PDF service | Not started | 0.0 |
| R-09 | PDF | Required receipt content, A4 layout, overflow handling, and omission of invented tax or business data | Not started | 0.0 |
| R-10 | PDF | No GST tax-invoice labeling and no card numbers, secrets, or raw provider payloads | Not started | 0.0 |
| R-11 | Snapshot | Historical amounts remain the recording-time snapshot after later payments, refunds, profile, or invoice changes | Not started | 0.0 |
| R-12 | Worker | Durable pending, processing, generated, retryable, and terminal statuses with leases, backoff, and stale recovery | Not started | 0.0 |
| R-13 | Worker | Payment success is independent of PDF generation; interruptions do not create duplicate receipts | Not started | 0.0 |
| R-14 | Storage | Private `payment-receipts` bucket, PDF-only, 5 MiB, deterministic paths, signed downloads, and isolation | Not started | 0.0 |
| R-15 | Storage | Verify actual PDF bytes and integrity; preserve the original payment-receipts object | Not started | 0.0 |
| R-16 | Download | Immediate payment success, preparation status, bounded wait, automatic download, and manual fallback | Not started | 0.0 |
| R-17 | Download | Later re-download after page close; generation failure does not imply payment failure | Not started | 0.0 |
| R-18 | Client | Client receipt history, status, authorized download, and empty/loading/error states | Not started | 0.0 |
| R-19 | Client | Clients cannot access another client's receipt metadata, path, or signed URL | Not started | 0.0 |
| R-20 | Admin | Administrator receipt status, download, attempts, sanitized failure, and authorized retry | Not started | 0.0 |
| R-21 | Admin | Retry reuses the same receipt number; no unrestricted edit/delete or unverified manual generation | Not started | 0.0 |
| R-22 | Email | Receipt notification, PDF attachment, outbox delivery, isolation, and deduplication through Phase 15 | Not started | 0.0 |
| R-23 | Email | Local Mailpit acceptance with disposable recipients; original pending emails remain untouched | Not started | 0.0 |
| R-24 | Refunds | Original receipts preserved; refunds do not silently rewrite historical PDFs | Not started | 0.0 |
| R-25 | Refunds | Partial, full, multiple, pending, failed, and duplicate refunds distinguished from receipts | Not started | 0.0 |
| R-26 | Concurrency | Duplicate callbacks, concurrent workers, webhook/API order, retry, restart, and repeated download | Not started | 0.0 |
| R-27 | Security | Role, inactive, anonymous, REST write, retry, signed URL, path, upload, and forged-event denial | Not started | 0.0 |
| R-28 | UI | Administrator and client receipt surfaces across required breakpoints with accessible states | Not started | 0.0 |
| R-29 | Acceptance | Genuine Test Mode Checkout receipt workflow after explicit user authorization | Not started | 0.0 |
| R-30 | Acceptance | Inspect actual generated PDF structure, content, integrity, and sanitized visual evidence | Not started | 0.0 |
| R-31 | Database | Ordered install, disposable rollback/reinstall, catalog comparison, and relationship audit | Not started | 0.0 |
| R-32 | Regression | Full lint, unit, SQL, concurrency, storage, payment, notification, messaging, meeting, and build regression | Not started | 0.0 |
| R-33 | Preservation | Media, notification, payment recovery, original baseline, and original receipt object preserved | Not started | 0.0 |
| R-34 | Release | Phase 16B webhook blockers remain; genuine webhook-driven receipt acceptance stays in Phase 19 | Not started | 0.0 |

In-scope scored items: 34.  
Starting score sum: 0.0. Starting Phase 16C score: **0%**.

## Separate completeness dimensions

| Dimension | Result |
| --- | --- |
| Receipt generation | Not started |
| Financial accuracy | Not started |
| PDF design and content | Not started |
| Automatic download | Not started |
| Client receipt history | Not started |
| Administrator receipt management | Not started |
| Private storage | Not started |
| Email delivery | Not started |
| Recovery and concurrency | Not started |
| Security | Not started |
| Responsive UI | Not started |
| Genuine Test Mode acceptance | Not started |
| Overall Phase 16C completion | **0%** |

Local Phase 16C acceptance is distinct from production readiness. Production payment activation remains blocked by `P19-PAY-01` through `P19-PAY-08`.
