# Phase 16C acceptance checkpoint

Sanitized. Do not record credentials, tokens, original message bodies, original account emails, raw webhook payloads, disposable login passwords, or signed URL tokens.

## Result

Phase 16C independent local receipt acceptance is complete for Test Mode, including administrator retry and client empty-state browser checks. Genuine webhook-driven receipt acceptance remains a Phase 19 production release blocker. The feature branch is ready for controlled merge review.

## Starting identities

- Feature branch: `feature/payment-pdf-receipts`
- Starting feature HEAD: `0acbe9df26c1d9b9b4ffffb15cda149db47a1770`
- `origin/develop`: `e58f554b548fd619188e44fba34c6886d0bef79b`
- `origin/main`: `7ba4755bf6b86525986d235c5947d92098eca237`
- Phase 16B score: **87.1%**
- Starting Phase 16C score: **80.3%**
- Temporary public tunnel and proxy: stopped
- Live Mode activation: disabled
- Phase 16C-C starting feature HEAD: `0b0bdad995cf67e5adb5db477c4bb8599034d574`
- Phase 16C-C starting score: **94.7%**

## Genuine payment preservation

- Payment request `PR-2026-0080`: recorded, ₹75.00
- Invoice `INV-2026-0110`: total ₹125.00, collected ₹75.00, outstanding ₹50.00
- Captured payment: `pay_UIYneZIPtQXtw5`, Razorpay status captured, 7500 paise
- Exactly one collection and one receipt identity
- Receipt `RCT-2026-0008` remains generated
- Snapshot: invoice ₹125.00, previous ₹0.00, payment ₹75.00, remaining ₹50.00
- PDF size 11085 bytes
- SHA-256 `4db2d3a3dae15736bea67c941dd20a0c16a8eb5b6fa9e1cd5f28021228787ea3`
- Inspection copies: `/tmp/phase16c-inspect/RCT-2026-0008.pdf` and the protected local evidence directory outside Git
- No genuine Razorpay refund was issued against `pay_UIYneZIPtQXtw5`
- No second genuine Checkout was initiated after the download repair

Authoritative Razorpay API verification recorded the capture. The original genuine Checkout displayed payment success, but automatic download failed because the signed URL used the internal Docker origin. After the signed-URL repair, controlled receipt-ready replay of the same receipt produced a Chrome download event. Client history and administrator downloads of that same receipt matched the stored hash. Mailpit received `RCT-2026-0008.pdf` with the same hash.

## Signed URL defect and fix

Root cause: `payment-receipt-download` created signed URLs with the Edge runtime `SUPABASE_URL`, which resolves to `http://kong:8000`. The browser cannot fetch that origin.

Repair: keep the signed path, token, and 60-second expiry, and rewrite only the origin to the configured browser-reachable public URL. Local trusted service operations continue to use the internal runtime URL. Local `PUBLIC_SUPABASE_URL` is `http://127.0.0.1:54321`. Hosted functions may use a public project `SUPABASE_URL` when it is already browser-reachable. Missing or internal public origins fail closed. Request headers cannot override the configured origin. The portal fetches PDF bytes and starts a file download.

Verified after the repair:

- Anonymous download denied
- Owning client and administrator download succeeded
- Returned origin `http://127.0.0.1:54321`
- Path and token remained present
- PDF hash matched
- Expired URL returned 400
- Recovered download matched the same hash
- Unexpected `Origin` / `X-Forwarded-Host` values were rejected and did not return a Kong URL

## Automatic download

Controlled replay of the existing genuine receipt produced:

- Chrome download event for `RCT-2026-0008.pdf`
- Matching bytes and SHA-256
- No duplicate automatic download after rerender
- Payment success remaining visible independently of download
- Client history and administrator re-download of the same file

Download completion was confirmed from the browser download event and file hash.

## Refund preservation

Local disposable refund fixtures, not genuine Razorpay refunds, verified:

- Partial refund after receipt generation
- Full refund after receipt generation
- Multiple partial refunds
- Pending refund
- Failed refund
- Duplicate refund completion
- Later payment against the same invoice
- Profile rename after receipt generation

For those cases the original receipt number, snapshot, and PDF hash remained unchanged. Pending and failed refunds did not reduce collected balances. Processed refunds updated current invoice outstanding amounts. Receipt history distinguishes the original payment from later refund status. Refund acknowledgement PDFs remain deferred; the CRM shows refund status beside the original receipt.

## Immutable snapshots

`phase16c_receipt_refund_snapshot_test.sql` passed 21/21. Later payments, refunds, and profile changes did not rewrite stored receipt amounts. Historical remaining balance stayed the recording-time snapshot.

## Recovery and concurrency

Verified:

- Duplicate verified payment events create one collection and one receipt
- Stale lease recovery
- Retry exhaustion and authorized administrator retry reuse the same receipt number
- Unauthorized retry denied
- Concurrent failed-attempt and capture recording produced one collection and one receipt
- Duplicate refund completion remained idempotent
- Payment recording stayed independent of later download

Email delivery remains at-least-once if provider acknowledgement is lost.

## PDF rendering

Inspected genuine and variant PDFs for long names, Latin Unicode, multiline addresses, unspaced tokens, missing optional details, INR formatting, receipt numbering, historical snapshot, pagination, and the 5 MiB limit. The documents are labeled as payment receipts, not tax invoices. Noto Sans Regular covers Latin Unicode and ₹. Other scripts remain a known limitation.

## Responsive UI

Populated administrator and client receipt surfaces were checked at 1920, 1440, 1280, 1024, 768, 390, and 320 CSS pixels. Document overflow failures were none. Automated axe checks on client and administrator receipt pages reported 0 violations. Manual screen-reader acceptance was not claimed.

## Security

Verified through database, RPC, Edge Function, and Storage boundaries:

- Active administrator and owning client download allowed
- Cross-client, developer, employer, pending, inactive, and anonymous download denied
- Direct REST insert denied
- Storage list returned no objects
- Direct, anonymous, and traversal Storage downloads denied
- Unauthorized upload and overwrite denied
- Client retry denied
- Forged verified-payment recording denied
- `payment-receipts` bucket remains private

## Database installation and rollback

Working-local rollback was refused. Disposable identity `freelance_crm_concurrency_test` was verified. Rollback succeeded when no generated receipts existed. Reinstall of `phase16c_payment_receipts.sql` and `phase16c_receipt_email_delivery.sql` succeeded. A second install was refused. The bucket remained private. Hardened catalog comparison passed. Relationship audit reported zero confirmed invalid relationships.

## Regression

Fresh results:

- ESLint passed
- Vitest 247/247
- Receipt identity SQL 9/9
- Receipt security SQL 19/19
- Duplicate callback SQL 4/4
- Refund and snapshot SQL 21/21
- Payment gateway 9/9, orders 2/2, recording 4/4, requests 7/7, refunds 3/3, recovery 6/6
- Phase 16A final, security, portal, timezone, readiness, file-removal, and final timezone checks passed
- Phase 15 notification and concurrency checks passed
- Administrator approval 22/22
- Disposable concurrency 307/307
- Messaging 12/12, queries 9/9, group 9/9, attachments 8/8, realtime 5/5
- Meetings 14/14
- Phase 15A receipt and project notification checks passed on disposable fixtures
- Phase 16A Storage authorization passed
- Fixture-scoped recovery concurrency passed
- Local and GitHub Pages production builds passed
- Production bundles contained no Razorpay secrets or key identifiers

The historical Phase 16B recovery-concurrency runner previously deleted every non-original notification and required empty financial tables. Maintained payment concurrency runners now refuse any database other than working-local `postgres`, clean only fixture-owned invoices, collections, receipts, notifications, outbox rows, and Storage objects, and preserve unrelated financial or notification records. Supported execution is the verified local Docker database `supabase_db_freelance-crm-local` with working-local identity `postgres`.

## Administrator retry browser acceptance

An isolated disposable receipt-generation failure was created. Genuine `RCT-2026-0008` was not modified.

Authenticated administrator browser checks verified:

- Failed receipt status and sanitized failure reason
- Retry available only when eligible
- No extra confirmation dialog on this surface
- Loading and processing states
- Successful retry reused the existing receipt identity and number
- Exactly one receipt object, one collection, and one receipt notification or outbox record
- Successful PDF download
- Unauthorized client retry denied
- Desktop and 390 CSS pixel layouts

Axe reported 0 violations after the disabled download control included its visible label.

## Client empty-state browser acceptance

An authorized disposable client with no eligible receipts verified receipt history empty state, payment history without receipts, no misleading download controls, loading-to-empty transition, keyboard access, accessible control names, and no cross-client receipt information at 1440, 390, and 320 CSS pixels. Automated axe checks reported 0 violations. Manual screen-reader acceptance was not claimed.

## Original-data preservation and cleanup

A protected working-local dump was captured before cleanup. Genuine payment evidence was copied to a protected local evidence directory outside Git. Disposable Phase 16C invoices, receipts, notifications, generated Storage objects, and the two Phase 16C acceptance accounts were removed by exact identifier after evidence preservation. Original Storage objects were retained. Late recovery jobs for the genuine request were already succeeded, and stale enqueue targets only open orders.

After cleanup:

- Original 8 Auth users, 7 Google identities, 4 active accounts, and 4 pending approval accounts remain
- Original leads 2 and 3, projects 1 and 2, grant, assignment, conversations, project messages, in-progress task, meetings, and 11 limiter rows remain
- Original 6 notifications and 6 pending outbox rows with attempt count 0 remain
- Original `phase15a.pdf` and the two original message attachment objects remain
- Original financial tables are empty
- Original pending emails were not delivered
- Original account passwords were not reset
- Unrelated untracked files were preserved

## Remaining limitations

- Genuine Razorpay webhook-driven receipt generation, replay, and out-of-order handling remain Phase 19
- Genuine dismissed Checkout was not repeated
- A second genuine Checkout was not initiated after the download repair
- Hosted signed URL, worker, Storage, email, recovery, and monitoring remain Phase 19
- Refund acknowledgement PDFs are deferred
- Email delivery is at-least-once
- Noto Sans Regular does not cover every script; unsupported characters fail closed
- Broader multilingual PDF support is scheduled for Phase 18 review
- Comprehensive live-media regression remains scheduled for Phase 17A and Phase 18 because meeting authorization and revocation transactions were not modified

## Score

Previous Phase 16C completion: **94.7%**. Current Phase 16C completion: **97.4%**. Genuine webhook-driven receipt acceptance is not counted as passed.
