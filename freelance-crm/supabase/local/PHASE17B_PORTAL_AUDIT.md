# Phase 17B — Four-Portal & Authentication Functional Audit Report

Sanitized. All runtime checks executed in real headless Chrome (`playwright-core`) against live Vite (`:5173`) and working-local Supabase (`postgres`, `:54321`) using strictly isolated disposable fixtures (`p17b-*`, `p17bw-*`, `p17bv-*`) followed by verified byte-exact baseline cleanup.

---

## 1. Authentication, Public Tracking & Branded 404 Audit (Section 9)

| Check | Result | Evidence |
|---|---|---|
| Four role-specific login pages (`/login/admin`, `/login/developer`, `/login/client`, `/login/employer`) + `/login` chooser | **PASS** | All 5 pages render cleanly (`0` page errors, `0` overflow) and redirect active users to their exact role home (`/dashboard`, `/work`, `/portal`, `/company`). |
| Wrong-role login rejection | **PASS** | Active client attempting `/login/admin` is rejected on `/login/admin` with role-mismatch notice; no admin session opened. |
| Public OTP registration pages (`/signup/developer`, `/signup/employer`) | **PASS** | Native direct email registration is blocked at DB trigger (`Native email registration is closed.`); OTP + 30s resend + password setup verified in Auth Phase 9 tests. |
| Google OAuth & One-Tap | **PASS (Local)** | PKCE callback `/auth/callback` and GIS scripts present; Auth Phase 10 tests pass; `403 accounts.google.com/gsi/status` on `127.0.0.1` is expected until hosted OAuth origin verification in Phase 19. |
| Pending approval hold screen (`account_origin='public'`, `status='pending_approval'`) | **PASS** | Redirected to `/` hold screen (`Waiting for approval`), workspace completely blocked (`My tasks` absent). |
| Invited unfinished setup hold screen (`account_origin='admin'`, `status='pending_approval'`) | **PASS** | Redirected to `/` hold screen (`Finish account setup` -> `/accept-invite`), workspace completely blocked. |
| Inactive account hold screen (`status='inactive'`) | **PASS** | Redirected to `/` hold screen (`Account inactive`), REST queries return `0` rows, workspace blocked. |
| Password recovery (`/forgot-password`, `/reset-password`) & password change (`/settings`, `/company/security`) | **PASS** | Pages render cleanly; `ChangePasswordForm` verifies current password before update; Auth Phase 7 tests pass. |
| Logout & session teardown | **PASS** | Clicking `Logout` signs out and redirects to `/login`. |
| Public tracking lifecycle (`TRK-1` through `TRK-6`) | **PASS** | Save public config -> Enable sharing -> Generate one-time `#token` URL -> Guest sees ONLY public title/approved fields (budget & internal tasks hidden) -> Rotate link -> Old URL denied, new URL works -> Revoke link -> Denied. |
| Branded 404 (`/nonexistent-route-p17b`, `/nonexistent-admin-route`) | **PASS** | Branded `Page not found` screen with `Sign in` (guest) or `Return to workspace` (signed-in). |

---

## 2. Admin Portal Audit (Section 5)

- **Route Sweep:** `23/23` admin routes swept in Chrome.
  - Pre-fix: `22/23` clean; `/employers/:employerId` failed (`DEF-17B-03`: 2× HTTP 400 + permanent `ErrorState`).
  - Post-fix: **`23/23` PASS** (`0` HTTP >=400 errors, `0` `ErrorState`, `0` page errors).
- **Dashboard & Financial Reports:**
  - Pre-fix: Caught `DEF-17B-09` (voided invoice payment counted in `Collected revenue`), `DEF-17B-02` (cross-month `Project revenue` omitted + date filter ignored by salary cards & monthly charts), and `DEF-17B-04` (deadlines limited to newest 5 projects, raw enum labels, non-clickable rows).
  - Post-fix: **100% exact reconciliation** against PostgreSQL (`Billed ₹31,800.00`, `Collected ₹16,800.00`, `Outstanding ₹15,000.00`), Jan 2027 filter reconciles cross-month `₹11,800.00` under real project name and excludes Dec 2026 `₹51,000.00` paid salary (`Paid salary = ₹0.00`).
- **Lead & Account Management:** Live UI lead creation, `More -> Convert to client` linkage (`leads.client_user_id`), `/clients` visibility, approval audit history, readiness indicators, and Auth Phase 11 `22/22` all PASS.
- **Projects, Tasks, GitHub & Tracking:** Atomic save (`46/46`), developer assignment/removal, task creation & status sync, project files upload/download, GitHub RPC publish/unpublish (`WF-E1/E2`), public tracking (`TRK-1..TRK-6`), and INR currency consistency (`DEF-17B-05`) all PASS.
- **Finance:** Invoice lifecycle, payment request RPC (`PR-2027-*`), controlled payment collection marking invoice `PAID`, receipt SQL suites (`9/9`, `21/21`), Phase 16B SQL (`31/31`), expenses, salary records, and reports all PASS. No genuine live Razorpay transactions initiated (`RAZORPAY_LIVE_MODE = false`).
- **Communication, Notifications, Global Search & Settings:** Global search returns authorized cross-module matches; `SettingsPage` account-name duplicate-submit lock (`DEF-17B-07`) added; messaging/meetings/R69 (`16/16` + Phase 17A physical `15/15`) preserved.

---

## 3. Client Portal Audit (Section 6)

- **Route Sweep:** `12/12` client routes + `/settings` PASS (`0` errors, `0` overflow).
- **Project Detail & Documents:** Fixed `DEF-17B-06` so `/portal/projects/:projectId` now displays `<ProjectFilesSection>` with authorized signed download for the owning client's project files (live verified: uploaded PDF visible and downloadable; unauthorized Client B denied `400`).
- **Data Accuracy & Isolation:**
  - Client A sees `50%` progress after developer completes 1 of 2 tasks, sees milestones and updates, sees ONLY published GitHub summaries (`WF-E1`), and NEVER sees project budget, internal tasks, or unpublished commits.
  - Unpublishing GitHub summary immediately removes it from both RPC (`0` rows) and Client UI (`WF-E2`).
  - Cross-client isolation: Client B receives `0` projects, `0` invoices, `0` payment requests, `0` payments, `0` receipts, `0` project messages, `0` meetings, `400` on Client A's storage object, and `400` on Client A's GitHub RPC.
  - Redirect guards: Client visiting `/dashboard`, `/work`, `/company` is redirected to `/portal`.

---

## 4. Developer Portal Audit (Section 7)

- **Route Sweep:** `6/6` developer routes PASS (`0` errors, `0` overflow).
- **`DEF-17B-01` Fixed & Live Verified:** Submitting `Save status` on `/work` immediately after initial page load (without clicking a project card first) now persists to `public.task_updates` (`before=0 -> after=1`) and shows a success toast; `?project=` deep link also saves cleanly (`roleHomePage.test.jsx` `2/2` PASS).
- **Task Synchronization (`WF-B1`):** Changing an assigned task to `Completed` on `/work/tasks` persists to `public.tasks` and automatically recalculates `projects.progress = 50`.
- **Boundary Isolation:** Developer REST queries return `0` invoices, `0` expenses, `0` GitHub activity; visiting `/dashboard`, `/portal`, `/company`, `/expenses` redirects to `/work`; removing assignment immediately revokes project REST access (`1 -> 0`) and `project-files` download (`400`).

---

## 5. Employer Portal Audit (Section 8)

- **Approved Scope Preserved:** Per Section 8, employer scope was recovered from `PHASE16A_AUDIT.md`, `employer_management.sql`, and `App.jsx` (`Company` overview `/company`, linked project detail `/company/projects/:projectId`, `/company/messages`, `/company/notifications`, `/company/security`). No unapproved employer permissions or features were invented.
- **Route Sweep & Isolation:** `5/5` employer routes + `/settings -> /company/security` redirect PASS (`0` errors, `0` overflow); visiting `/dashboard`, `/portal`, `/work` redirects to `/company`; REST isolation verified (`0` invoices, `0` salary records, `0` GitHub records).
- **Admin-Side Employer Detail Fixed (`DEF-17B-03`):** `/employers/:employerId` now queries milestone `payments` by the employer's `project_id`s (`0` HTTP 400 errors, `0` ErrorState blocks) and formats amounts in INR (`₹`).

---

## 6. Responsive & Visual Geometry Audit (Section 12 — 9 Widths)

Every tested populated surface across all 4 portals passed **`9/9` widths** (`1920, 1440, 1366, 1280, 1024, 768, 390, 375, 320` px) with **zero horizontal overflow (`scrollWidth <= clientWidth`)**:

| Portal | Populated Routes Tested at 9 Widths | Result |
|---|---|---|
| Admin | `/dashboard`, `/projects/:id`, `/leads`, `/invoices`, `/reports` | **5/5 routes × 9 widths = 45/45 PASS** |
| Developer | `/work`, `/work/tasks`, `/work/messages` | **3/3 routes × 9 widths = 27/27 PASS** |
| Client | `/portal`, `/portal/projects/:id`, `/portal/invoices` | **3/3 routes × 9 widths = 27/27 PASS** |
| Employer | `/company`, `/company/projects/:id` | **2/2 routes × 9 widths = 18/18 PASS** |
| **Total** | **13 populated routes × 9 breakpoints** | **117/117 PASS (`0` overflow)** |
