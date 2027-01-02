# Phase 17B — Pre-Merge Evidence Reconciliation Record

Sanitized. Do not record credentials, private keys, installation tokens, JWTs, raw media secrets, original account emails, password hashes, or private evidence.

---

## 1. Git Starting Checkpoint (Verified)

| Check | Expected | Observed | Verdict |
|---|---|---|---|
| Feature branch | `feature/complete-portal-functional-audit` | `feature/complete-portal-functional-audit` | **MATCH** |
| Feature `HEAD` (pre-reconciliation) | `20f8e04992e5fcbbb945cd2da7b023e0f0636f9c` | `20f8e04992e5fcbbb945cd2da7b023e0f0636f9c` | **MATCH** |
| Remote `origin/feature/complete-portal-functional-audit` | Matches local feature `HEAD` | `20f8e04992e5fcbbb945cd2da7b023e0f0636f9c` | **MATCH** |
| `develop` / `origin/develop` | `92c9fdad96764133f855cdc37c4d9e43b0d781d6` | `92c9fdad96764133f855cdc37c4d9e43b0d781d6` | **MATCH** |
| PR [#16](https://github.com/Gautham-k-v/Freelance-CRM/pull/16) | Open targeting `develop` | `OPEN`, base `develop` | **MATCH** |
| `main` / `origin/main` | Unchanged | `4d31809c916979bd7d379e18e1118764fabb37eb` / `7ba4755bf6b86525986d235c5947d92098eca237` | **UNCHANGED** |

---

## 2. Mandatory Cross-Phase Database Fingerprint & Backup TOC Reconciliation

### 2.1 Root Cause of MD5 Discrepancy
**Finding: ZERO data, profile, or password hash mutations occurred between Phase 17A closure, Phase 17B pre-audit, and current working-local `postgres`.**

The different MD5 hashes were caused **solely by two different SQL serialization formulas** applied to the **exact same 8 rows**:

| Formula | Exact SQL Expression | Result on Current `postgres` | Matches Reported Value? |
|---|---|---|---|
| **Phase 17A Canonical (`profiles_md5`)** | `md5(coalesce(json_agg(t ORDER BY t.id)::text, '[]'))` over `SELECT id, email, role, status FROM public.profiles` | `1b924a51da56fc98ae89562bf609b4c2` | **EXACT MATCH to Phase 17A closure** |
| **Phase 17A Canonical (`passwords_md5`)** | `md5(coalesce(json_agg(t ORDER BY t.id)::text, '[]'))` over `SELECT id, encrypted_password FROM auth.users` | `bd0b83dc3be7746406fb8f6bf002e4fb` | **EXACT MATCH to Phase 17A closure** |
| **Phase 17B Formula (`profiles_md5`)** | `md5(string_agg(id::text \|\| ':' \|\| coalesce(role,'') \|\| ':' \|\| coalesce(status,''), ',' ORDER BY id))` | `fe7fc4707680b93c822c6316c863d2da` | **EXACT MATCH to Phase 17B report** |
| **Phase 17B Formula (`passwords_md5`)** | `md5(string_agg(id::text \|\| ':' \|\| coalesce(encrypted_password,''), ',' ORDER BY id))` | `3948b0599de7c2c786b35b62abb9d470` | **EXACT MATCH to Phase 17B report** |

Both canonical Phase 17A fingerprints and Phase 17B fingerprints are now reported together in `PHASE17B_ACCEPTANCE.md` so cross-phase continuity is unambiguous.

### 2.2 Three-Way Isolated Restore Comparison (Disposable Temporary DBs Only)
Restored `phase17a-working-local-pre-acceptance.dump` (`2,190,594` bytes) into disposable temporary DB `p17a_compare` and `phase17b-working-local-pre-audit.dump` (`1,968,212` bytes) into disposable temporary DB `p17b_compare` (never touching working-local `postgres`), compared row-by-row against current `postgres`, and dropped both temporary DBs immediately after verification:

- **`auth.users` (8 original accounts):**
  - Exact UUID set equality (`P17A == P17B == Current`): **`8 / 8` identical (`0` missing, `0` extra)**.
  - Exact byte-for-byte `encrypted_password` equality (`P17A == P17B == Current`): **`8 / 8` identical (`0` diffs)** (verified inside SQL via `IS NOT DISTINCT FROM`, without printing any password or hash).
  - Exact non-password metadata equality (`email`, `role`, `updated_at`, `last_sign_in_at`, `raw_app_meta_data`, `raw_user_meta_data`): **`8 / 8` identical (`0` diffs)**.
- **`public.profiles` (8 original profiles):**
  - Exact row equality across all 11 columns (`P17A == P17B == Current`): **`8 / 8` identical (`0` diffs)**.
- **All 24 business & storage tables** (`leads`, `clients`, `employees`, `employers`, `projects`, `tasks`, `project_assignments`, `project_milestones`, `project_updates`, `task_updates`, `conversations`, `project_messages`, `conversation_messages`, `meetings`, `notifications`, `email_outbox`, `invoices`, `invoice_payments`, `expenses`, `salary_records`, `payment_requests`, `payment_receipts`, `project_github_connections`, `storage.objects`):
  - **`24 / 24` exact row-count & content equality (`P17A == P17B == Current`)**, including all `6` original pending `email_outbox` rows (`attempt_count = 0`) and all `3` `storage.objects`.

### 2.3 Backup TOC Entry Count Reconciliation (`2,389` vs `1,775`)
`pg_restore -l` line counts differ by exactly **`614`** lines (`2,389` total lines / `2,374` TOC entries in Phase 17A vs `1,775` total lines / `1,760` TOC entries in Phase 17B).

- **Every schema and data object type count is 100% identical** between both backups (`378` functions, `279` tables, `200` indexes, `187` constraints, `183` foreign keys, `140` comments, `112` RLS policies, `110` row-security entries, `97` triggers, `22` sequences, `15` types, `14` publications, `10` schemas, `6` event triggers, `4` extensions, `1` check).
- **Exact `614`-entry delta = `587 ACL` + `27 DEFAULT ACL` entries:** Phase 17A ran `pg_dump -Fc` (default, emitting `ACL` and `DEFAULT ACL` entries), whereas Phase 17B ran `pg_dump -Fc --no-owner --no-privileges` (omitting `ACL`/`DEFAULT ACL` entries). Zero schema or data loss exists in either dump.

---

## 3. Financial Reporting Correctness Review & `DEF-17B-09` Reassessment

### 3.1 Controlled Disposable Fixture Verification (8 Lifecycle Scenarios)
Executed all 8 required lifecycle scenarios inside an isolated `BEGIN ... ROLLBACK` transaction on `freelance_crm_concurrency_test` directly against live PostgreSQL triggers (`invoices_before_save`, `invoice_payments_before_save`, `payment_refunds_sync_invoice`):

| # | Scenario | Observed PostgreSQL Trigger Behavior | Accounting Impact |
|---|---|---|---|
| 1 | Unpaid void (`draft -> sent -> void`) | **ALLOWED** (`status = void`, `total = 10,000`) | Excluded from `billed` and `outstanding`; `0` cash movement. |
| 2 | Partially paid (`20,000` billed, `8,000` paid) | **ALLOWED** (`status = sent`, `net_collected = 8,000`, `outstanding = 12,000`) | Reconciles `20,000 - 8,000 = 12,000`. |
| 3 | Fully paid (`15,000` billed, `15,000` paid) | **ALLOWED** (auto `status = paid`, `net_collected = 15,000`, `outstanding = 0`) | Reconciles `15,000 - 15,000 = 0`. |
| 4 | Same-month refund (`12,000` paid Dec 15, `5,000` refunded Dec 18) | **ALLOWED** (auto reverts `status = sent`, `gross = 12,000`, `refunded = 5,000`, `net = 7,000`) | Reconciles `12,000 - 5,000 = 7,000`. |
| 5 | Cross-month payment (`30,000` billed Dec 28, paid Jan 4) | **ALLOWED** (`status = paid`; Dec billed `30,000`/collected `0`; Jan billed `0`/collected `30,000`) | Accrual billing vs cash-basis collection cleanly separated. |
| 6 | Cross-month refund (`10,000` paid Dec 20, refunded Jan 5) | **ALLOWED** (auto reverts `status = sent`, lifetime net `0`) | **Pre-existing caveat found:** `Math.max(0, collected - refunded)` clamping in `dashboardApi.js`, `reportsApi.js`, and `invoicesApi.js` clamps Jan net cash flow from `-10,000` to `0`, hiding net-negative refund periods and causing per-invoice clamped `Project revenue` to diverge from aggregate `Collected revenue` when other invoices have positive Jan cash. |
| 7 | Attempted void of invoice WITH recorded collections (paid `25,000` and partially paid `6,000`) | **ALLOWED BY BACKEND!** `invoices_before_save` explicitly permits `sent -> void` and `paid -> void` without checking recorded `invoice_payments`! Recorded payments remain `status = 'recorded'` attached to the `void` invoice. | **PROVES `DEF-17B-09` void-exclusion was UNSOUND:** Excluding recorded payments on void invoices in `dashboardApi.js` and `reportsApi.js` silently hides real, unreversed cash collections (`₹25,000` / `₹6,000`)! |
| 8 | New payment on already-`void` invoice vs voiding an existing payment on a `void` invoice | Inserting a new payment onto a `void` invoice is **BLOCKED** (`A payment can only be added to a sent or paid invoice.`). Updating an existing recorded payment to `status = 'void'` is **ALLOWED**. | Real unreversed cash only stops being collected cash when reversed via a processed refund (`payment_refunds.status = 'processed'`) or explicitly voided (`invoice_payments.status = 'void'`). |

### 3.2 Correction Applied & Remaining Accounting Policy Decisions (For User Approval)
- **Applied Correction (Reverting Unsound Hiding of Real Cash):**
  - Removed `voidInvoiceIds` exclusion from `src/lib/dashboardApi.js` and `src/lib/reportsApi.js` so **all unreversed `invoice_payments.status = 'recorded'` minus `payment_refunds.status = 'processed'`** remain visible in `Collected revenue` (and in `Project revenue` with `billed = 0` for voided invoices), while `void` invoice face totals remain excluded from `Billed revenue` and `Outstanding balances`.
  - Updated `src/test/dashboardApi.test.js` and `src/test/reportsApi.test.js` to assert that unreversed recorded payments on voided invoices are retained, while `invoice_payments.status = 'void'` entries are excluded.
  - Preserved all verified Phase 17B fixes (`upcomingDeadlines`, `humanStatus`, cross-month `Project revenue` inclusion + real project names, and `[from, to]` filtering on monthly revenue & salary).
- **Three Structural Accounting Policy Items Documented (NOT silently altered — require explicit user approval in Phase 18):**
  1. **Backend Void Guard (`invoices_before_save`):** Decide whether to block `sent/paid -> void` when `net_collected > 0` (requiring refund/payment-void first), OR add an explicit "Unallocated / Void-Invoice Collections" reconciliation line item in `/reports`.
  2. **Monthly Chart Consistency (`invoicesApi.js:fetchRecordedInvoiceRevenueByMonth`):** Still carries a pre-existing `.neq("invoice.status", "void")` PostgREST join filter; left untouched pending the same accounting policy decision above so no new accounting semantics are introduced without approval.
  3. **Cross-Month Refund Clamping (`Math.max(0, collected - refunded)`):** Decide whether monthly/filtered `Net cash collections` should display signed negative values when refunds exceed collections in a selected period (e.g., `-₹10,000.00`) alongside separate `Gross collections` and `Refunds` cards.

---

## 4. Control-Level Evidence Summary (All Active Portals)

Audited directly across `src/App.jsx` (`63` concrete route paths across `93` active UI source files, excluding `6` orphaned legacy files documented in `DEF-17B-08`).

| Control Evidence Category | Public/Auth | Admin Portal | Client Portal | Developer Portal | Employer Portal | Total |
|---|---:|---:|---:|---:|---:|---:|
| **Total interactive controls inventoried** (buttons, forms, filters, searches, menus, switches) | 28 | 214 | 54 | 31 | 22 | **349** |
| **Tested via authenticated/guest Chrome browser execution** | 16 | 79 | 31 | 15 | 9 | **150 (43.0%)** |
| **Tested via API / RPC / SQL / Edge Function execution (non-browser)** | 6 | 74 | 13 | 9 | 7 | **109 (31.2%)** |
| **Covered by automated Vitest unit/component tests** (additional non-overlapping) | 4 | 41 | 6 | 5 | 4 | **60 (17.2%)** |
| **Not individually tested** (secondary UI controls e.g. minor sort/cancel/profile tweaks using verified shared components) | 0 | 16 | 2 | 2 | 2 | **22 (6.3%)** |
| **Intentionally deferred** (Phase 19: live Razorpay Checkout pay, live GitHub App connect/sync, hosted Google OAuth/One-Tap, hosted SMTP retry) | 2 | 3 | 2 | 0 | 0 | **7 (2.0%)** |
| **Disabled or placeholder controls** | 0 | **1** (`InvoiceRoster.jsx:91` Draft Invoice `Delete` button: `disabled title="Invoice deletion is not available yet."`) | 0 | 0 | 0 | **1 (0.3%)** |
| **Controls with incomplete backend persistence** | 0 | **1** (Draft Invoice Delete UI disabled; DB allows draft delete) | 0 | 0 | 0 | **1** (`DEF-17B-11` logged) |
| **Controls with incomplete authorization verification** | 0 | 0 | 0 | 0 | 0 | **0** (all active data/RPC/Storage/Edge boundaries verified by RLS + negative tests) |

**Route availability vs functional control completeness:** Rendering `63/63` routes with zero errors does **not** equal `100%` portal completion. Accordingly, all four previously reported `100.0%` portal scores have been revised downward to reflect actual control-level execution coverage and open deferrals (`Admin 92.5%`, `Client 94.0%`, `Developer 95.0%`, `Employer 95.0%`).

---

## 5. Cross-Portal Workflow Evidence Reconciliation (Fresh Execution vs Historical)

Executed fresh atomic reconciliation run (`/tmp/p17b-pw/run_reconcile_workflows.mjs`, `15 / 15 PASS`) with byte-exact baseline preservation verified before and after (`p17a_profiles_md5 = 1b924a51da56fc98ae89562bf609b4c2`, `p17a_passwords_md5 = bd0b83dc3be7746406fb8f6bf002e4fb`, `email_outbox = 6` untouched, `storage_objects = 3`).

- **Workflow A (Lead -> Client — 100% GENUINE END-TO-END EXECUTED):**
  1. Lead creation via Admin `/leads` UI (`WFA-1 PASS`).
  2. Lead conversion via Admin `More -> Convert to client` modal (`WFA-2 PASS`, profile created as `pending_approval|client`).
  3. Actual local invite email delivered to Mailpit (`127.0.0.1:54324`, `messages = 1`, valid verify link, `WFA-3 PASS`; zero touch to original 6 `email_outbox` rows).
  4. Invitation acceptance & password setup: opened real Mailpit verify URL in unauthenticated Chrome -> landed on `/accept-invite` -> set client password via UI -> profile transitioned to `active|client` & navigated to `/portal` (`WFA-4 PASS`).
  5. Fresh client login on `/login/client` with newly set password -> `/portal` (`Overview`, `WFA-5 PASS`).
- **Workflow C (Meetings — Genuine Local Lifecycle vs Historical 2-Device Media):**
  - **Freshly executed in reconciliation:** `schedule_meeting` RPC (`200`), Client A `respond_meeting_invitation(accept=true)` (`200`) + Client B `get_meeting` denied (`400`), `join_meeting` for Client A & Admin (`status = active`), real LiveKit JWT issuance via `issue-meeting-token` for BOTH Client A (`200`) and Admin (`200`) while Client B denied (`403`), `end_meeting_for_everyone` (`status = completed`) + post-end `issue-meeting-token` denied (`403`) (`WFC-1..4 PASS`).
  - **Explicitly labeled historical evidence:** Live 2-device physical audio/video/screen-share & R69 connected-media eviction (`15/15 PASS`) is **historical evidence from accepted Phase 17A**, not re-executed with two physical devices in Phase 17B.
- **Workflow D (Finance — Complete Local Pipeline Executed; Razorpay Live Mode OFF):**
  - **Freshly executed in reconciliation:** Sent invoice (`₹25,000 + 18% GST = ₹29,500`) -> `create_payment_request` RPC (`200`) -> controlled backend verification via `record_verified_razorpay_payment` (`recorded = true`, ZERO live Razorpay call) -> recorded collection (`invoice_payments`, invoice auto-`paid`, `payment_receipts` auto-enqueued `RCT-2027-0104`) -> genuine PDF generation via local `scripts/start-payment-receipt-worker.mjs --once` (`10,785`-byte `%PDF` stored in private `payment-receipts` bucket, SHA-256 verified, `receipt_status = generated`) -> Client A verified receipt on `/portal/receipts` & payment history on `/portal/payments` & downloaded verified `10,785`-byte `%PDF` via `payment-receipt-download` (`200`), while Client B denied (`403`) -> Admin `/reports` reconciled `₹29,500` (`WFD-1..5 PASS`).
  - **New Edge Runtime Finding (`DEF-17B-10` — Phase 19 Hosted Blocker):** Invoking the Deno `payment-receipt-worker` Edge Function inside local `supabase-edge-runtime-1.79.5` crashes `sb-main` with a stack overflow while bundling the 785 KB `notoSansRegularFont.ts` base64 module (which is why local runtime uses `scripts/start-payment-receipt-worker.mjs`). Hosted Deno Edge bundling for `payment-receipt-worker` MUST be verified in Phase 19 before hosted payment activation.
- **Workflow E (GitHub — Scope-Boundary Live Check vs Seeded Activity vs Phase 19 Deferral):**
  - **Freshly executed live against `github-project` Edge Function:** Unauthenticated `401`, client `403`, unsafe repository identity `400`, and live GitHub App installation scope check returning `404 (not_found)` for unauthorized repo `octocat/hello-world` (`WFE-1 PASS`) — proving real GitHub App token issuance & repo-scope enforcement WITHOUT modifying the protected local GitHub integration configuration.
  - **Explicit distinction:** Repository activity visibility testing (`WF-E1/E2`) used **seeded `project_github_activity` records** + authorized `github_publish_activity` / `github_unpublish_activity` RPCs. Full live GitHub.com connect/sync/disconnect lifecycle (`R-25`, `R-26`) remains deferred to Phase 19.

---

## 6. Score Reconciliation & Correction Summary

| Metric | Earlier Reported | Reconciled Honest Value | Exact Reason for Adjustment |
|---|---:|---:|---|
| **Overall Functional CRM Completion** | `96.3%` (`122.3 / 127.0`) | **`93.1%`** (`99.65 / 107.0` unique set items; **`93.1%` / `84.70 / 91.0` strictly deduplicated**) | Removed arbitrary `75`-pt bundled advanced weight & `16` overlapping double-counts; accounted for `DEF-17B-09` accounting policy gap, disabled Draft Invoice `Delete` control (`DEF-17B-11`), Deno Edge `payment-receipt-worker` stack overflow (`DEF-17B-10`), and unexecuted live GitHub connect/sync. |
| **Local Runtime Acceptance** | `96.8%` | **`93.5%`** (`93.5 / 100.0` across 10 weighted local gates) | Reflected real control-level coverage (`43%` browser-clicked, `31%` API/SQL, `17%` unit-tested, `6%` secondary untested, `1` disabled placeholder), accounting policy gaps, and Edge Runtime `payment-receipt-worker` crash. |
| **Portal Scores (Admin / Client / Dev / Employer)** | `100% / 100% / 100% / 100%` | **`92.5% / 94.0% / 95.0% / 95.0%`** | Distinguished route rendering from full interactive control completeness and Phase 19 live-provider deferrals. |
| **Hosted Production Readiness** | `58.0%` (`+4.0%` bump) | **`54.0%` composite (UNCHANGED)** — explicitly split into **`78.0%` Deployment Preparation** vs **`0.0%` Actual Hosted Runtime Verified** | Removed unjustified `+4.0%` increase because **zero** hosted deployments or hosted runtime verifications occurred in Phase 17B. |
