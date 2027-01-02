# Phase 17B — Four-Portal & Authentication Functional Audit Report (Reconciled)

Sanitized. Distinguishes route availability from functional control completeness, separates fresh Phase 17B runtime execution from historical Phase 17A evidence, and reports reconciled non-inflated portal scores.

---

## 1. Authentication, Public Tracking & Branded 404 Audit (`95.0%` Local)

| Check | Result | Evidence |
|---|---|---|
| Four role-specific login pages (`/login/admin`, `/login/developer`, `/login/client`, `/login/employer`) + `/login` chooser | **PASS** | All 5 pages render cleanly (`0` page errors, `0` overflow) and redirect active users to exact role homes. |
| Wrong-role login rejection | **PASS** | Active client attempting `/login/admin` rejected on `/login/admin`; no admin session opened. |
| Full invite onboarding (`WFA-1..5`) | **PASS (Fresh End-to-End)** | Lead created -> converted -> real Mailpit invite email delivered -> unauthenticated Chrome opened real verify link -> `/accept-invite` password set -> `active\|client` -> fresh `/login/client` -> `/portal`. |
| Public OTP registration (`/signup/developer`, `/signup/employer`, `/verify`, `/password`) | **PASS (Unit + SQL + Route)** | Native direct email registration blocked at DB trigger; OTP + 30s resend + password setup verified in Auth P9 suite. |
| Google OAuth & One-Tap | **PASS (Local / Deferred P19 Hosted)** | PKCE via `AuthContext` + GIS scripts verified in Auth P10 tests; `403 accounts.google.com/gsi/status` on `127.0.0.1` expected until hosted origin verification in Phase 19. |
| Pending approval, invited-unfinished & inactive account holds | **PASS** | Redirected to `/` hold screens (`Waiting for approval`, `Finish account setup`, `Account inactive`); REST returns `0` rows; workspace blocked. |
| Public tracking lifecycle (`TRK-1..TRK-6`) & Branded 404 | **PASS** | Save config -> Enable -> Generate one-time `#token` -> Guest view hides budget/tasks -> Rotate -> Revoke; branded 404 for guest & signed-in admin. |

---

## 2. Admin Portal Audit — Reconciled Functional Score: **`92.5%`** (Revised from inflated `100.0%`)

- **Route Availability:** `24/24` admin routes render with zero errors (`DEF-17B-03` fixed on `/employers/:employerId`).
- **Functional Control Coverage:** `214` inventoried controls (`79` browser-executed, `74` API/RPC/SQL, `41` Vitest, `16` untested secondary UI controls, `3` deferred Phase 19 live-provider controls, **`1` disabled placeholder control**).
- **Verified Fixes & Workflows:** `DEF-17B-02` (cross-month project revenue + `[from, to]` salary/monthly charts), `DEF-17B-03` (employer payments by `project_id`), `DEF-17B-04` (full-set sorted deadlines + links + human labels), `DEF-17B-05` (INR formatting), `DEF-17B-07` (`SettingsPage` submit lock), `WFA-1..2`, `WFC-1..4`, `WFD-1..3`, `WFD-5`, `WFE-1`, `WF-E1/E2`, `TRK-1..6`.
- **Why Not `100%`:**
  1. `DEF-17B-11`: Draft Invoice `Delete` button (`InvoiceRoster.jsx:91`) is permanently disabled (`"Invoice deletion is not available yet."`).
  2. `DEF-17B-09` reassessment: Backend `invoices_before_save` still allows voiding paid/partially paid invoices with unreversed recorded collections (frontend hiding reverted so real cash stays visible; structural accounting policy + `Math.max(0, ...)` cross-month refund clamping + `invoicesApi.js` alignment await Phase 18 approval).
  3. `DEF-17B-10`: Deno Edge `payment-receipt-worker` overflows stack in local `supabase-edge-runtime-1.79.5` (local Node worker passes; hosted Edge bundle must be verified in Phase 19).
  4. `16` secondary UI controls were not individually browser-clicked, and `3` live-provider operations remain Phase 19.

---

## 3. Client Portal Audit — Reconciled Functional Score: **`94.0%`** (Revised from inflated `100.0%`)

- **Route Availability:** `13/13` client routes + `/settings` render cleanly (`0` errors, `0` overflow).
- **Functional Control Coverage:** `54` inventoried controls (`31` browser-executed, `13` API/RPC/SQL, `6` Vitest, `2` untested secondary controls, `2` Phase 19 deferred live Razorpay checkout controls, `0` disabled placeholders).
- **Verified Fixes & Workflows:** `DEF-17B-06` (`<ProjectFilesSection>` on `/portal/projects/:projectId`), genuine `WFA-4..5` invite acceptance & login, `WFC-2..4` meeting RSVP/join/LiveKit JWT/end, `WFD-4` `/portal/receipts` UI + `10,785`-byte `%PDF` signed download + `/portal/payments` history, `WF-E1/E2` published GitHub summary, and cross-client isolation (`0` leaks; `403` on Client B receipt/meeting token; `400` on Client B Storage/GitHub RPC).
- **Why Not `100%`:** Live Razorpay Checkout payment submission (`Pay now` on `/portal/payments/:requestId`) and hosted receipt SMTP delivery remain deferred to Phase 19; `2` secondary UI controls were not individually browser-clicked.

---

## 4. Developer Portal Audit — Reconciled Functional Score: **`95.0%`** (Revised from inflated `100.0%`)

- **Route Availability:** `6/6` developer routes render cleanly (`0` errors, `0` overflow).
- **Functional Control Coverage:** `31` inventoried controls (`15` browser-executed, `9` API/RPC/SQL, `5` Vitest, `2` untested secondary UI controls, `0` disabled placeholders).
- **Verified Fixes & Workflows:** `DEF-17B-01` (`/work` `Save status` persists `task_updates` `0 -> 1` on initial load and `?project=`), `WF-B1` task completion -> `50%` project progress, `WF-F1` immediate project + Storage revocation on assignment removal, and REST isolation (`0` invoices/expenses/GitHub).
- **Why Not `100%`:** Two secondary settings/notification UI toggles were covered via shared tests rather than dedicated developer browser clicks, and live 2-device browser WebRTC audio/video is historical Phase 17A evidence rather than fresh Phase 17B execution.

---

## 5. Employer Portal Audit — Reconciled Functional Score: **`95.0%`** (Revised from inflated `100.0%`)

- **Approved Scope Preserved:** `Company` overview (`/company`), linked project detail (`/company/projects/:projectId`), `/company/messages`, `/company/notifications`, `/company/security`, and `/settings -> /company/security` redirect. No unapproved permissions or features added.
- **Functional Control Coverage:** `22` inventoried controls (`9` browser-executed, `7` API/RPC/SQL, `4` Vitest, `2` untested secondary UI controls, `0` disabled placeholders).
- **Why Not `100%`:** Employer-initiated message sending and `/company/security` password mutation were verified through route/API/shared-component suites rather than fresh dedicated employer browser mutation clicks.

---

## 6. Responsive & Visual Geometry Audit (`9` Widths — `117/117 PASS`)

| Portal | Populated Routes Tested at 9 Widths (`1920..320px`) | Result |
|---|---|---|
| Admin | `/dashboard`, `/projects/:id`, `/leads`, `/invoices`, `/reports` | **45/45 PASS (`0` overflow)** |
| Developer | `/work`, `/work/tasks`, `/work/messages` | **27/27 PASS (`0` overflow)** |
| Client | `/portal`, `/portal/projects/:id`, `/portal/invoices` | **27/27 PASS (`0` overflow)** |
| Employer | `/company`, `/company/projects/:id` | **18/18 PASS (`0` overflow)** |
| **Total** | **13 populated routes × 9 breakpoints** | **117/117 PASS (`0` overflow)** |
