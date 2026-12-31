# Phase 16C requirement matrix

Sanitized. Scores use the established rubric:

- 1.0 = implemented and fully verified
- 0.7 = implemented with remaining acceptance gap
- 0.4 = partially implemented
- 0.0 = missing

Genuine Razorpay webhook acceptance remains a Phase 19 production release blocker. Locally signed webhook fixtures are not genuine provider webhook acceptance. Deferred genuine webhook-driven receipt tests are not counted as passed.

Phase 16B remains conditionally integrated at **87.1%**. This matrix covers Phase 16C only.

Phase 16C is not fully accepted. Automatic PDF download now works for the genuine Test Mode receipt, and remaining Phase 16C gates are still open.

| ID | Area | Requirement | Status | Score |
| --- | --- | --- | --- | --- |
| R-01 | Eligibility | Generate a receipt only after authoritative verification, capture where required, and durable collection recording | Genuine ₹75 capture recorded one receipt | 1.0 |
| R-02 | Eligibility | Refuse receipts for failed, dismissed, unverified, uncaptured, unallocated, duplicate, or unverified provider outcomes | Failed/created attempts did not create extra receipts; broader negative paths remain | 0.7 |
| R-03 | Eligibility | Eligible recording through API reconciliation and signed webhook processing, without depending on the browser remaining open | API verification path recorded the genuine payment; genuine webhook receipt remains Phase 19 | 0.7 |
| R-04 | Schema | Minimum receipt identity, relationships, snapshot, status, storage, hash, attempts, and audit structures | Implemented | 1.0 |
| R-05 | Schema | Database uniqueness of one receipt per authoritative financial collection | One receipt for the genuine collection | 1.0 |
| R-06 | Schema | Transactional eligibility and immutable financial snapshots using exact decimal or paise arithmetic | Snapshot stored ₹125 / ₹0 / ₹75 / ₹50 | 1.0 |
| R-07 | Numbering | Collision-safe `RCT-YYYY-NNNN` numbering that retries reuse and never reassign | RCT-2026-0008 preserved | 1.0 |
| R-08 | PDF | Server-side PDF generation with a maintained library and no paid PDF service | pdf-lib worker generated the genuine PDF | 1.0 |
| R-09 | PDF | Required receipt content, A4 layout, overflow handling, and omission of invented tax or business data | Genuine PDF inspected; long-text overflow previously covered in unit tests | 1.0 |
| R-10 | PDF | No GST tax-invoice labeling and no card numbers, secrets, or raw provider payloads | Genuine PDF labeled as not a tax invoice | 1.0 |
| R-11 | Snapshot | Historical amounts remain the recording-time snapshot after later payments, refunds, profile, or invoice changes | Snapshot stored; refund rewrite checks remain | 0.7 |
| R-12 | Worker | Durable pending, processing, generated, retryable, and terminal statuses with leases, backoff, and stale recovery | Worker generated the genuine receipt; remaining recovery drills | 0.7 |
| R-13 | Worker | Payment success is independent of PDF generation; interruptions do not create duplicate receipts | Payment remained recorded independently of download failure | 1.0 |
| R-14 | Storage | Private `payment-receipts` bucket, PDF-only, 5 MiB, deterministic paths, signed downloads, and isolation | Private object verified; browser signed URLs now use the public local origin | 1.0 |
| R-15 | Storage | Verify actual PDF bytes and integrity; preserve the original payment-receipts object | SHA-256 matched stored metadata | 1.0 |
| R-16 | Download | Immediate payment success, preparation status, bounded wait, automatic download, and manual fallback | Automatic Chrome download of RCT-2026-0008.pdf verified after the signed-URL fix | 1.0 |
| R-17 | Download | Later re-download after page close; generation failure does not imply payment failure | Client history and administrator re-download verified | 1.0 |
| R-18 | Client | Client receipt history, status, authorized download, and empty/loading/error states | History and authorized download verified; remaining empty/error sweep | 0.7 |
| R-19 | Client | Clients cannot access another client's receipt metadata, path, or signed URL | Cross-client download denied | 1.0 |
| R-20 | Admin | Administrator receipt status, download, attempts, sanitized failure, and authorized retry | Status and download verified; retry UI not re-run in this checkpoint | 0.7 |
| R-21 | Admin | Retry reuses the same receipt number; no unrestricted edit/delete or unverified manual generation | SQL retry reuse passed; UI retry remaining | 0.7 |
| R-22 | Email | Receipt notification, PDF attachment, outbox delivery, isolation, and deduplication through Phase 15 | Mailpit received RCT-2026-0008.pdf with matching hash | 1.0 |
| R-23 | Email | Local Mailpit acceptance with disposable recipients; original pending emails remain untouched | Original six pending outbox rows remain pending with attempt count 0 | 1.0 |
| R-24 | Refunds | Original receipts preserved; refunds do not silently rewrite historical PDFs | Policy documented; refund preservation tests remain | 0.4 |
| R-25 | Refunds | Partial, full, multiple, pending, failed, and duplicate refunds distinguished from receipts | Not yet accepted | 0.0 |
| R-26 | Concurrency | Duplicate callbacks, concurrent workers, webhook/API order, retry, restart, and repeated download | Duplicate collection/receipt SQL passed; remaining concurrency drills | 0.7 |
| R-27 | Security | Role, inactive, anonymous, REST write, retry, signed URL, path, upload, and forged-event denial | Security SQL 19/19 plus download origin, expiry, and traversal probes | 0.7 |
| R-28 | UI | Administrator and client receipt surfaces across required breakpoints with accessible states | Desktop surfaces verified; required breakpoint sweep remains | 0.4 |
| R-29 | Acceptance | Genuine Test Mode Checkout receipt workflow after explicit user authorization | Genuine Checkout recorded; download defect repaired on the same receipt | 0.7 |
| R-30 | Acceptance | Inspect actual generated PDF structure, content, integrity, and sanitized visual evidence | Genuine PDF rendered and text-extracted | 1.0 |
| R-31 | Database | Ordered install, disposable rollback/reinstall, catalog comparison, and relationship audit | Remaining | 0.4 |
| R-32 | Regression | Full lint, unit, SQL, concurrency, storage, payment, notification, messaging, meeting, and build regression | ESLint and Vitest 244/244 passed; remaining full regression | 0.4 |
| R-33 | Preservation | Media, notification, payment recovery, original baseline, and original receipt object preserved | Original outbox preserved; full baseline audit remains | 0.7 |
| R-34 | Release | Phase 16B webhook blockers remain; genuine webhook-driven receipt acceptance stays in Phase 19 | Blockers retained | 1.0 |

In-scope scored items: 34.  
Current score sum: 27.3. Current Phase 16C score: **80.3%**.

## Separate completeness dimensions

| Dimension | Result |
| --- | --- |
| Receipt generation | 90% |
| Financial accuracy | 100% |
| PDF design and content | 100% |
| Automatic download | 100% |
| Client receipt history | 85% |
| Administrator receipt management | 70% |
| Private storage | 100% |
| Email delivery | 100% |
| Recovery and concurrency | 70% |
| Security | 85% |
| Responsive UI | 40% |
| Genuine Test Mode acceptance | 70% |
| Overall Phase 16C completion | **80.3%** |

Local Phase 16C acceptance is distinct from production readiness. Production payment activation remains blocked by `P19-PAY-01` through `P19-PAY-08`. Genuine webhook-driven receipt generation, storage, download, and email remain Phase 19 integration tests.
