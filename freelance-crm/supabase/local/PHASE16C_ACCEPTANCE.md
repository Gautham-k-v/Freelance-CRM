# Phase 16C acceptance checkpoint

Sanitized. Do not record credentials, tokens, original message bodies, original account emails, raw webhook payloads, disposable login passwords, or signed URL tokens.

## Result

Phase 16C independent receipt acceptance is complete for local Test Mode. Genuine webhook-driven receipt acceptance remains a Phase 19 production release blocker. The feature branch is ready for review and is not merged.

## Starting identities

- Feature branch: `feature/payment-pdf-receipts`
- Starting feature HEAD: `0acbe9df26c1d9b9b4ffffb15cda149db47a1770`
- `origin/develop`: `e58f554b548fd619188e44fba34c6886d0bef79b`
- `origin/main`: `7ba4755bf6b86525986d235c5947d92098eca237`
- Phase 16B score: **87.1%**
- Starting Phase 16C score: **80.3%**
- Temporary public tunnel and proxy: stopped
- Live Mode activation: disabled

## Genuine payment preservation

- Payment request `PR-2026-0080`: recorded, ₹75.00
- Invoice `INV-2026-0110`: total ₹125.00, collected ₹75.00, outstanding ₹50.00
- Captured payment: `pay_UIYneZIPtQXtw5`, Razorpay status captured, 7500 paise
- Exactly one collection and one receipt identity
- Receipt `RCT-2026-0008` remains generated
- Snapshot: invoice ₹125.00, previous ₹0.00, payment ₹75.00, remaining ₹50.00
- PDF size 11085 bytes
- SHA-256 `4db2d3a3dae15736bea67c941dd20a0c16a8eb5b6fa9e1cd5f28021228787ea3`
- Inspection copies: `/tmp/phase16c-RCT-2026-0008.pdf` and `/tmp/phase16c-inspect/RCT-2026-0008.pdf`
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
- Vitest 246/246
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

The historical Phase 16B recovery-concurrency runner deletes every non-original notification and requires empty financial tables. That cleanup is incompatible with preserved genuine payment evidence, so a fixture-scoped equivalent was used.

## Original-data preservation and cleanup

A protected working-local dump was captured before cleanup. Disposable Phase 16C invoices, receipts, notifications, and generated Storage objects were removed by exact identifier. Original Storage objects were retained.

After cleanup:

- Original 8 Auth users, 7 Google identities, and 4 pending approval accounts remain
- Two Phase 16C acceptance accounts remain because they own the genuine payment evidence
- Original leads 2 and 3, projects 1 and 2, grant, assignment, conversations, project messages, in-progress task, meetings, and 11 limiter rows remain
- Original 6 notifications and 6 pending outbox rows with attempt count 0 remain
- Original `phase15a.pdf` remains
- Genuine `INV-2026-0110`, `PR-2026-0080`, `pay_UIYneZIPtQXtw5`, and `RCT-2026-0008` remain
- Original pending emails were not delivered
- Unrelated untracked files were preserved

## Remaining limitations

- Genuine Razorpay webhook-driven receipt generation, replay, and out-of-order handling remain Phase 19
- Hosted signed URL, worker, Storage, email, recovery, and monitoring remain Phase 19
- Refund acknowledgement PDFs are deferred
- Email delivery is at-least-once
- Noto Sans Regular does not cover every script
- Administrator retry UI was verified in SQL rather than against a failed genuine receipt
- Client empty-state browser sweep remains
- Comprehensive live-media regression remains scheduled for Phase 17A and Phase 18 because meeting authorization and revocation transactions were not modified

## Score

Phase 16C completion: **94.7%**. Genuine webhook-driven receipt acceptance is not counted as passed.
