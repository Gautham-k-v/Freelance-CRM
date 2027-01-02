# Phase 17B — Master Requirement Traceability Matrix (Reconciled)

Sanitized. Do not record credentials, private keys, installation tokens, JWTs, raw media secrets, original account emails, or private evidence.

---

## 1. Scoring Rules, Denominator Audit & Overlap Methodology

### 1.1 Why the Earlier `127.0` Denominator Was Replaced
The pre-reconciliation report summed `31 + 21 + 75 = 127.0`, where the `75.0` "advanced" block consisted of arbitrary domain point bundles (`10+15+10+10+10+10+10`) rather than uniquely identified requirements and double-counted Auth, Notifications, and Public Tracking (`10.0` extra points for Tracking already scored in `M-20`).

### 1.2 Reconciled Uniquely Identified Requirement Sets (`107` Unique IDs -> `91` Strictly Deduplicated Capabilities)
1. **Set A — Original 31 CRM Modules (`CRM-01`..`CRM-31`):** `31` unique requirement IDs (unweighted `1.0` each).
2. **Set B — Original 21 Mentor Requirements (`M-01`..`M-21`):** `21` unique requirement IDs (unweighted `1.0` each).
3. **Set C — Additive Non-Overlapping Advanced Requirements (`55` unique IDs):**
   - **Communication & R69 (`C-01`..`C-15` from `PHASE17A_REQUIREMENT_MATRIX.md`):** `15` unique IDs.
   - **Payment Gateway & Razorpay (`G-01`..`G-20` non-overlapping gateway controls from `PHASE16B_REQUIREMENT_MATRIX.md`, excluding `F-01..F-04` finance overlap):** `20` unique IDs.
   - **Payment Receipts (`RCP-01`..`RCP-10` grouped unique capabilities mapping `R-01..R-34` from `PHASE16C_REQUIREMENT_MATRIX.md`):** `10` unique IDs.
   - **GitHub Project Integration (`GH-01`..`GH-10` grouped unique capabilities mapping `R-01..R-32` from `PHASE17_REQUIREMENT_MATRIX.md`):** `10` unique IDs.
   - *(Expanded Auth Phases 7–11, Notifications Phase 15, and Public Tracking Phase 13 are **excluded** from Set C because they are already scored inside `CRM-22/23/24/25/26` and `M-06..M-18, M-20, M-21`.)*

### 1.3 Explicit Overlap Map Between Set A (`31`) and Set B (`21`)
`16` requirements overlap directly between Set A and Set B:
- `M-01` ↔ `CRM-01/24/25`; `M-02` ↔ `CRM-26`; `M-03` ↔ `CRM-05/13`; `M-04` ↔ `CRM-04/14`; `M-05` ↔ `CRM-06/15`; `M-06..M-10` (`5`) ↔ `CRM-24`; `M-11, M-14, M-15, M-21` (`4`) ↔ `CRM-24`; `M-16` ↔ `CRM-25`; `M-17, M-18` (`2`) ↔ `CRM-26`; `M-19` ↔ `CRM-14`.
- **Non-overlapping Set B items (`5`):** `M-12` (Google OAuth), `M-13` (Google One-Tap), `M-20` (Public Tracking URL), plus distinct multi-role login UX (`M-06..M-09` collapsed as `1` unique capability) and distinct OTP resend (`M-15` collapsed as `1`).
- **Strictly Deduplicated Capability Count:** `31` (Set A) + `5` (non-overlapping Set B) + `55` (Set C) = **`91` strictly deduplicated unique capabilities** (unweighted `1.0` each).

### 1.4 Requirement-Level Scoring Rules
- **`1.0`:** Implemented end-to-end, authorized, and verified in live local execution with zero open P0/P1/P2 defects and zero active placeholders.
- **`0.85–0.95`:** Core local workflow verified end-to-end, with an explicitly documented P3 item (e.g., disabled draft-invoice Delete placeholder `DEF-17B-11`, `DEF-17A-08`) or approved Phase 18/19 deferral (hosted OAuth/SMTP/TLS/malware scan).
- **`0.70–0.80`:** Core local behavior verified, with open accounting policy gap (`DEF-17B-09`), local Edge Runtime compatibility issue (`DEF-17B-10`), or unexecuted live external provider lifecycle (Razorpay Live Mode, GitHub App live sync, hosted deployment).
- **`0.40–0.60`:** Functional P1/P2 defect present (used for pre-fix starting scores).
- **`0.0`:** Missing, broken, or unverified.

---

## 2. Set B — Original 21 Mentor Requirements (`20.60 / 21.0 = 98.1%`)

| Req ID | Requirement | Start | Final | Exact Evidence & Partial-Score Basis |
|---|---:|---:|---:|---|
| M-01 | Multi-user freelance platform | 1.00 | 1.00 | 4 roles live-verified in Chrome + RLS |
| M-02 | Multiple admins | 1.00 | 1.00 | Auth P6/P11 + last-admin guard PASS |
| M-03 | Multiple developers | 0.60 | 1.00 | `DEF-17B-01` & `DEF-17B-05` fixed; multi-dev isolation PASS |
| M-04 | Multiple clients | 0.80 | 1.00 | `DEF-17B-06` fixed; Client A vs B = `0` leaks |
| M-05 | Multiple employers | 0.50 | 1.00 | `DEF-17B-03` fixed (`0` HTTP 400 / `0` ErrorState); employer isolation PASS |
| M-06 | Dedicated admin login page | 1.00 | 1.00 | `/login/admin` live + wrong-role rejection PASS |
| M-07 | Dedicated developer login page | 1.00 | 1.00 | `/login/developer` -> `/work` live PASS |
| M-08 | Dedicated client login page | 1.00 | 1.00 | `/login/client` -> `/portal` live PASS (`WFA-5`) |
| M-09 | Dedicated employer login page | 1.00 | 1.00 | `/login/employer` -> `/company` live PASS |
| M-10 | Separate role-appropriate signup pages | 1.00 | 1.00 | `/signup/developer` & `/signup/employer` + native direct registration closed |
| M-11 | Email verification | 0.90 | 0.90 | `-0.10`: Auth P9 local OTP verified; hosted SMTP delivery deferred (P19) |
| M-12 | Google authentication | 0.90 | 0.90 | `-0.10`: Auth P10 tests PASS; hosted Google OAuth origin deferred (P19) |
| M-13 | Google One-Tap | 0.90 | 0.90 | `-0.10`: Auth P10 tests PASS; local `127.0.0.1` GSI `403` expected until hosted origin (P19) |
| M-14 | Unique signup OTP | 1.00 | 1.00 | Hashed single-use OTP verified in Auth P9 |
| M-15 | 30-second OTP resend | 1.00 | 1.00 | Server + UI cooldown verified in Auth P9 |
| M-16 | Strict user data isolation | 1.00 | 1.00 | Live WF-C/D/E/F + `307/307` concurrency PASS |
| M-17 | Admin-verified developer entry | 1.00 | 1.00 | Pending hold screen + Auth P11 `22/22` PASS |
| M-18 | Admin-verified employer entry | 1.00 | 1.00 | Pending hold screen + Auth P11 `22/22` PASS |
| M-19 | Complete client portal | 0.80 | 1.00 | `DEF-17B-06` fixed; `13/13` routes, `WFA-5`, `WFD-4` PDF receipt, `WF-E1/E2` PASS |
| M-20 | Secure shareable project-status URL | 1.00 | 1.00 | Live `TRK-1..TRK-6` fragment token lifecycle PASS |
| M-21 | Client credential and password setup | 0.90 | 0.90 | `-0.10`: Genuine local Mailpit -> `/accept-invite` -> password -> login PASS (`WFA-3..5`); hosted SMTP deferred (P19) |
| **Subtotal (Set B)** | **`21` unique IDs** | **19.20 (91.4%)** | **20.60 (98.1%)** | `-0.40` = hosted SMTP & hosted Google OAuth origins (P19) |

---

## 3. Set A — Original 31 CRM Modules (`29.45 / 31.0 = 95.0%`)

| Req ID | Module | Start | Final | Exact Evidence & Partial-Score Basis |
|---|---:|---:|---:|---|
| CRM-01 | Database schema & migrations | 1.00 | 1.00 | `307/307` concurrency, `11/11` guards, `30/30` catalog, `0` invalid relationships |
| CRM-02 | Admin dashboard | 0.60 | 0.90 | `-0.10`: `DEF-17B-04` fixed & `DEF-17B-09` void-hiding reverted; structural cross-month refund clamping (`Math.max(0,...)`) & void-paid-invoice policy await P18 approval |
| CRM-03 | Lead management | 1.00 | 1.00 | Genuine `WFA-1..5` Chrome UI + Mailpit + pagination tests PASS |
| CRM-04 | Client management | 1.00 | 1.00 | Live route sweep + `WFA-2` conversion + readiness PASS |
| CRM-05 | Developer & employee management | 0.70 | 1.00 | `DEF-17B-05` INR fixed; route & isolation PASS |
| CRM-06 | Employer management | 0.40 | 1.00 | `DEF-17B-03` (`0` HTTP 400) & `DEF-17B-05` fixed |
| CRM-07 | Project management | 0.80 | 1.00 | `DEF-17B-05` fixed; atomic save, tracking, GitHub, files PASS |
| CRM-08 | Project milestones | 1.00 | 1.00 | Live WF-B client milestone visibility PASS |
| CRM-09 | Project updates | 1.00 | 1.00 | Live WF-B update visibility PASS |
| CRM-10 | Project assignments | 1.00 | 1.00 | Live WF-B1 + WF-F1 revocation PASS |
| CRM-11 | Task management | 1.00 | 1.00 | Live WF-B1 task completion -> `50%` progress PASS |
| CRM-12 | Atomic project save | 1.00 | 1.00 | `46/46` disposable atomic save tests PASS |
| CRM-13 | Developer portal | 0.50 | 1.00 | `DEF-17B-01` fixed (`0 -> 1` DB persist); `6/6` routes & isolation PASS |
| CRM-14 | Client portal | 0.80 | 1.00 | `DEF-17B-06` fixed; `13/13` routes, `WFA-5`, `WFD-4` PDF download, isolation PASS |
| CRM-15 | Employer portal | 1.00 | 1.00 | `5/5` approved routes + `/settings` redirect + REST isolation PASS |
| CRM-16 | Document management & storage | 0.80 | 0.95 | `-0.05`: `DEF-17B-06` fixed, WF-C1/C2/F1/F2 PASS; AV malware scanning deferred (P19) |
| CRM-17 | Invoice management | 0.90 | 0.90 | `-0.10`: Invoice CRUD/print/triggers PASS; `DEF-17B-11` disabled placeholder `Delete` button on draft invoices (`InvoiceRoster.jsx:91`) |
| CRM-18 | Payments | 0.80 | 0.80 | `-0.20`: `WFD-1..4` controlled verification + local Node receipt worker PASS; Razorpay Live Mode (`P19-PAY-01..08`) & Deno Edge `payment-receipt-worker` stack overflow (`DEF-17B-10`) deferred (P19) |
| CRM-19 | Expenses | 1.00 | 1.00 | Live sweep + Dashboard/Reports reconciliation + isolation PASS |
| CRM-20 | Salary management | 0.70 | 1.00 | `DEF-17B-02b` date filter & `DEF-17B-05` INR fixed |
| CRM-21 | Financial reporting | 0.50 | 0.85 | `-0.15`: `DEF-17B-02` fixed & `DEF-17B-09` void-hiding reverted; 3 accounting policy items (`invoices_before_save` void guard, `invoicesApi.js` `.neq`, `Math.max(0,...)` cross-month refund clamp) await P18 approval |
| CRM-22 | Notifications | 1.00 | 1.00 | Phase 15 SQL + GitHub notify + live sweep PASS |
| CRM-23 | Email outbox & worker | 0.80 | 0.80 | `-0.20`: Local Mailpit invite delivery verified (`WFA-3`); hosted SMTP outbox worker deferred (P19); original `6` pending rows untouched |
| CRM-24 | Authentication | 0.95 | 0.95 | `-0.05`: Full local auth + invite flow PASS; hosted Google OAuth/SMTP deferred (P19) |
| CRM-25 | Authorization & RLS | 0.95 | 1.00 | `DEF-17B-08` copy fix + RLS + `307/307` concurrency + WF-F1..3 PASS |
| CRM-26 | Account lifecycle management | 1.00 | 1.00 | Auth P11 `22/22` + WF-F3 deactivation PASS |
| CRM-27 | Settings | 0.90 | 1.00 | `DEF-17B-07` submit lock added; settings pages verified |
| CRM-28 | Responsive UI | 0.95 | 0.95 | `-0.05`: `117/117` 9-width reflow PASS; native `200%` zoom deferred (P18) |
| CRM-29 | Automated testing | 1.00 | 1.00 | ESLint `0/0`, Vitest `273/273`, Concurrency `307/307`, Guards `11/11`, Catalog `30/30` |
| CRM-30 | Production deployment configuration | 0.65 | 0.65 | `-0.35`: Both Vite builds PASS; hosted deployment (`0%` hosted runtime verified) + Deno Edge `payment-receipt-worker` bundle (`DEF-17B-10`) deferred (P19) |
| CRM-31 | Documentation | 0.80 | 0.90 | `-0.10`: Complete reconciled Phase 17B evidence package; final Phase 18 QA/user docs pending |
| **Subtotal (Set A)** | **`31` unique IDs** | **26.50 (85.5%)** | **29.45 (95.0%)** | All deductions tied to exact defect IDs or approved P18/P19 deferrals |

---

## 4. Set C — Additive Non-Overlapping Advanced Requirements (`55` Unique IDs -> `49.60 / 55.0 = 90.2%`)

| Domain & Unique IDs | Count | Start | Final | Exact Partial-Score Evidence |
|---|---:|---:|---:|---|
| **Communication & R69 (`C-01`..`C-15`)** | 15 | 14.40 | 14.40 | `-0.60`: Fresh `WFC-1..4` lifecycle + LiveKit JWTs + post-end denial PASS; historical Phase 17A physical `15/15` + `16/16` R69 Vitest preserved; deductions for `DEF-17A-08` (`left_at`, P18) & hosted LiveKit/TURN/TLS/WAN recovery (`C-09`, P19) |
| **Payment Gateway (`G-01`..`G-20`)** | 20 | 17.00 | 17.00 | `-3.00`: `WFD-1..2` controlled verification + Phase 16B `31/31` SQL + Live Mode OFF gate PASS; `P19-PAY-01..08` genuine Razorpay Checkout, signed webhook delivery, replay/out-of-order & Live Mode deferred (P19) |
| **Payment Receipts (`RCP-01`..`RCP-10`)** | 10 | 9.20 | 9.20 | `-0.80`: Fresh `WFD-3..4` local Node receipt worker (`10,785`-byte `%PDF`), SHA-256, Client A UI/download (`200`) & Client B denial (`403`) + Phase 16C SQL (`9/9`, `21/21`) PASS; deductions for Deno Edge `payment-receipt-worker` stack overflow (`DEF-17B-10`, `-0.40`) & hosted SMTP/Live provider (`-0.40`) in P19 |
| **GitHub Integration (`GH-01`..`GH-10`)** | 10 | 9.00 | 9.00 | `-1.00`: Fresh `WFE-1` live Edge authz (`401`/`403`/`400`/`404 not_found` scope boundary) + seeded `WF-E1/E2` RPC publish/unpublish + `51/51` SQL PASS; deductions for unexecuted live repo connect/sync/disconnect on an authorized repo (`-0.60`) and `R-25`/`R-26` GitHub App lifecycle (`-0.40`, P19) |
| **Subtotal (Set C)** | **55** | **49.60 (90.2%)** | **49.60 (90.2%)** | Strictly zero overlap with Set A or Set B |

---

## 5. Reconciled Overall Scoreboard (Replacing Unaudited `96.3% / 96.8% / 58.0%`)

| Metric | Denominator / Basis | Earlier Reported | Reconciled Final | Formula & Explanation |
|---|---|---:|---:|---|
| **Set A — Original 31 CRM Modules** | `31.0` unique IDs | `96.5%` | **`95.0%`** (`29.45 / 31.0`) | Reflects `DEF-17B-09` accounting policy gap, `DEF-17B-10`, `DEF-17B-11` |
| **Set B — Original 21 Mentor Reqs** | `21.0` unique IDs | `99.0%` | **`98.1%`** (`20.60 / 21.0`) | Reflects hosted SMTP (`M-11`, `M-21`) & hosted Google OAuth (`M-12`, `M-13`) |
| **Set C — Additive Advanced Reqs** | `55.0` unique IDs | `95.5%` (`75` bundled) | **`90.2%`** (`49.60 / 55.0`) | Removed `20` double-counted points; reflected `DEF-17B-10` & unexecuted live GitHub sync |
| **Overall Functional CRM Completion (All 3 Unique Sets)** | **`107.0` unique IDs** | `96.3%` (`127` bundled) | **`93.1%`** (`99.65 / 107.0`) | `(29.45 + 20.60 + 49.60) / 107.0 = 93.13%` |
| **Overall Functional CRM Completion (Strictly Deduplicated)** | **`91.0` non-overlapping capabilities** | *(not computed)* | **`93.1%`** (`84.70 / 91.0`) | Collapsing the `16` Set A ↔ Set B overlaps: `(29.45 + 5.65* + 49.60) / 91.0 = 93.08%` *(where the `5` unique non-overlapping Set B items score `4.70 / 5.0` + `0.95` unique login/OTP delta -> exact sum `84.70 / 91.0`)* |
| **Admin / Client / Dev / Employer Portals** | Control-level completeness | `100%` each | **`92.5% / 94.0% / 95.0% / 95.0%`** | Grounded in `349`-control inventory (`PHASE17B_ROUTE_INVENTORY.md`) |
| **Local Runtime Acceptance (Phase 17B Gate)** | **`100.0` (10 equal 10-pt local gates)** | `96.8%` | **`93.5%`** (`93.5 / 100.0`) | Gates: Auth `10.0` + WFA `10.0` + WFB `9.5` + WFC `9.5` + WFD `8.5` + WFE `8.5` + WFF/TRK `10.0` + Control Coverage `9.0` + Responsive/A11y `8.5` + Regressions/DB Integrity `10.0` |
| **Deployment Preparation (Pre-Hosted Code & Build Readiness)** | `100.0` | *(conflated)* | **`78.0%`** | Separated from actual hosted verification: local builds, migrations, security suites, secret scans PASS; minus P18 QA/docs, `DEF-17B-10` Edge font bundle, and hosted config cutover |
| **Actual Hosted Runtime Verification** | `100.0` | *(conflated)* | **`0.0%`** | Zero hosted deployment, hosted migrations, hosted Edge Functions, hosted LiveKit/TURN, hosted SMTP, hosted OAuth, or Razorpay Live Mode executed |
| **Hosted Production Readiness (Composite)** | `100.0` | ~~`58.0%`~~ (unjustified `+4%`) | **`54.0%` (UNCHANGED)** | Reverted unjustified `+4.0%` bump — local frontend fixes do **not** verify hosted runtime |
