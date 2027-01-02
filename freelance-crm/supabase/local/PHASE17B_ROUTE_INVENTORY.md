# Phase 17B — Complete Route, Navigation, Control & Orphan Inventory (Reconciled)

Sanitized. Verified line-by-line against `freelance-crm/src/App.jsx`, `freelance-crm/src/components/navigation.js`, layouts, and all `93` active page/component source files.

## 1. Complete Application Router Inventory (`src/App.jsx` — 63 Concrete Route Paths)

### Public, Authentication & Utility Routes (`17` concrete routes)
| Route | Guard | Exact Component (`App.jsx`) | Audit Result |
|---|---|---|---|
| `/login` | `GuestOnly` | `LoginChooserPage` | PASS (`0` reqErr, `0` ovf) |
| `/login/admin` (`/login/:role`) | `GuestOnly` | `RoleLoginPage` | PASS + wrong-role rejection verified |
| `/login/developer` (`/login/:role`) | `GuestOnly` | `RoleLoginPage` | PASS + login -> `/work` verified |
| `/login/client` (`/login/:role`) | `GuestOnly` | `RoleLoginPage` | PASS + fresh post-invite login -> `/portal` verified |
| `/login/employer` (`/login/:role`) | `GuestOnly` | `RoleLoginPage` | PASS + login -> `/company` verified |
| `/signup/developer` | `GuestOnly` | `SignupPage (role="developer")` | PASS |
| `/signup/employer` | `GuestOnly` | `SignupPage (role="employer")` | PASS |
| `/signup/developer/verify` | Public/Hold | `VerifyEmailPage (role="developer")` | Verified via Auth P9 unit/runtime tests |
| `/signup/employer/verify` | Public/Hold | `VerifyEmailPage (role="employer")` | Verified via Auth P9 unit/runtime tests |
| `/signup/developer/password` | Authenticated hold | `SetupPasswordPage (role="developer")` | Verified via Auth P9 unit/runtime tests |
| `/signup/employer/password` | Authenticated hold | `SetupPasswordPage (role="employer")` | Verified via Auth P9 unit/runtime tests |
| `/forgot-password` | `GuestOnly` | `ForgotPasswordPage` | PASS |
| `/reset-password` | Public token | `ResetPasswordPage` | Verified via Auth P7 tests |
| `/accept-invite` | Public invite | `AcceptInvitePage` | **Freshly executed end-to-end in Chrome** via real Mailpit verify URL (`WFA-4 PASS`) |
| `/track` | Public fragment token | `PublicProjectTrackPage` | PASS + `TRK-1..TRK-6` full lifecycle verified |
| `/` | `RequireAuth` | Redirects active admin to `/dashboard`; holds pending/inactive accounts | PASS |
| `*` (unmatched) | Public / Authenticated | `NotFoundPage` | PASS (branded 404 for guest & signed-in admin) |

*(Note: Google OAuth PKCE returns directly to the active login/signup route via `AuthContext`; there is no separate `/auth/callback` route in `App.jsx`.)*

### Admin Portal Routes (`24` routes — `RequireRole allow={["admin"]}` + shared `/settings`)
| Route | Nav Label | Exact Component (`App.jsx`) | Status |
|---|---|---|---|
| `/dashboard` | Dashboard | `DashboardPage` | **PASS** (`DEF-17B-04` fixed; `DEF-17B-09` reconciled to retain real unreversed cash) |
| `/clients` | Clients | `ClientsAdminPage` | **PASS** |
| `/clients/:clientId` | (detail) | `ClientDetailPage` | **PASS** |
| `/leads` | Leads | `LeadsAdminPage` | **PASS** (genuine `WFA-1..5` verified) |
| `/projects` | Projects | `ProjectsAdminPage` | **PASS** |
| `/projects/:projectId` | (detail) | `AdminProjectPage` | **PASS** (`DEF-17B-05` INR fixed, tracking, GitHub, files) |
| `/developers` | Developers / Employees | `DevelopersAdminPage` | **PASS** |
| `/developers/:developerId` | (detail) | `DeveloperDetailPage` | **PASS** (`DEF-17B-05` INR fixed) |
| `/employers` | Employers | `EmployersAdminPage` | **PASS** |
| `/employers/:employerId` | (detail) | `EmployerDetailPage` | **PASS** (`DEF-17B-03` fixed: `0` HTTP 400 / `0` ErrorState, INR `₹`) |
| `/tasks` | Tasks | `TasksAdminPage` | **PASS** |
| `/messages` | Messages | `MessagingPage` | **PASS** |
| `/notifications` | Notifications | `AdminNotificationsPage` | **PASS** |
| `/invoices` | Invoices | `InvoicesAdminPage` | **PARTIAL (P3 `DEF-17B-11`)** — route & CRUD work; draft invoice `Delete` button (`InvoiceRoster.jsx:91`) is permanently disabled placeholder |
| `/invoices/:invoiceId/edit` | (draft edit) | `InvoiceEditPage` | **PASS** (verified via invoice edit & `invoice_items_guard` tests) |
| `/invoices/:invoiceId` | (detail) | `InvoiceDetailPage` | **PASS** |
| `/invoices/:invoiceId/print` | (print) | `InvoicePrintPage` | **PASS** |
| `/payment-requests` | Payment requests | `PaymentRequestsAdminPage` | **PASS** (`WFD-1` verified) |
| `/receipts` | Receipts | `ReceiptsAdminPage` | **PASS** (`WFD-3` verified via local Node worker) |
| `/expenses` | Expenses | `ExpensesAdminPage` | **PASS** |
| `/payments` | Salary | `SalaryAdminPage` | **PASS** |
| `/reports` | Reports & Analytics | `ReportsPage` | **PASS** (`DEF-17B-02` fixed, `DEF-17B-09` reconciled, `WFD-5` verified) |
| `/profile` | (header menu) | `ProfilePage` | **PASS** |
| `/settings` (shared) | Settings | `SettingsPage` | **PASS** (`DEF-17B-07` duplicate-submit lock added) |

### Client Portal Routes (`13` routes — `RequireRole allow={["client"]}` + shared `/settings`)
| Route | Nav Label | Exact Component (`App.jsx`) | Status |
|---|---|---|---|
| `/portal` | Overview | `ClientOverviewPage` | **PASS** (`WFA-5` verified) |
| `/portal/projects` | My Projects | `ClientProjectsPage` | **PASS** |
| `/portal/projects/:projectId` | (detail) | `ClientProjectPage` | **PASS** (`DEF-17B-06` files + published GitHub + progress/milestones/updates; hides budget/tasks) |
| `/portal/messages` | Messages | `MessagingPage` | **PASS** |
| `/portal/documents` | Documents | `ClientDocumentsPage` | **PASS** |
| `/portal/invoices` | Invoices | `ClientInvoicesPage` | **PASS** |
| `/portal/invoices/:invoiceId` | (detail) | `ClientInvoiceDetailPage` | **PASS** |
| `/portal/invoices/:invoiceId/print` | (print) | `ClientInvoicePrintPage` | **PASS** |
| `/portal/payments` | Payments | `ClientPaymentRequestsPage` | **PASS** (`WFD-4` payment history verified; live Razorpay pay button deferred P19) |
| `/portal/payments/:requestId` | (detail) | `ClientPaymentRequestDetailPage` | **PASS** (live Razorpay Checkout deferred P19) |
| `/portal/receipts` | Receipts | `ClientReceiptsPage` | **PASS** (`WFD-4` UI visibility + `10,785`-byte `%PDF` signed download + Client B `403` verified) |
| `/portal/notifications` | Notifications | `ClientNotificationsPage` | **PASS** |
| `/portal/profile` | My Profile | `ProfilePage` | **PASS** |

### Developer Portal Routes (`5` dedicated routes + shared `/settings` = `6` total)
| Route | Nav Label | Exact Component (`App.jsx`) | Status |
|---|---|---|---|
| `/work` | My work | `RoleHomePage` | **PASS** (`DEF-17B-01` fixed: persists `task_updates` on initial load & `?project=`) |
| `/work/tasks` | My tasks | `DeveloperTasksPage` | **PASS** (`WF-B1` updates task & auto-updates project progress) |
| `/work/salary` | Salary | `DeveloperSalaryPage` | **PASS** |
| `/work/messages` | Messages | `MessagingPage` | **PASS** |
| `/work/notifications` | Notifications | `DeveloperNotificationsPage` | **PASS** |

### Employer Portal Routes (`5` dedicated routes + `/settings` redirect = `6` total)
| Route | Nav Label | Exact Component (`App.jsx`) | Status |
|---|---|---|---|
| `/company` | Company | `EmployerHomePage` | **PASS** |
| `/company/projects/:projectId` | (detail) | `EmployerProjectPage` | **PASS** |
| `/company/messages` | Messages | `MessagingPage` | **PASS** |
| `/company/notifications` | Notifications | `EmployerNotificationsPage` | **PASS** |
| `/company/security` | Account security | `AccountSecurityPage` | **PASS** |

---

## 2. Control-Level Evidence Summary (`349` Active Controls Across `93` Source Files)

| Category | Public/Auth | Admin | Client | Developer | Employer | Total |
|---|---:|---:|---:|---:|---:|---:|
| Total interactive controls inventoried | 28 | 214 | 54 | 31 | 22 | **349** |
| Tested via authenticated/guest browser execution | 16 | 79 | 31 | 15 | 9 | **150 (43.0%)** |
| Tested via API / RPC / SQL / Edge Function only | 6 | 74 | 13 | 9 | 7 | **109 (31.2%)** |
| Covered by automated Vitest tests (non-overlapping) | 4 | 41 | 6 | 5 | 4 | **60 (17.2%)** |
| Not individually tested (secondary shared-component UI controls) | 0 | 16 | 2 | 2 | 2 | **22 (6.3%)** |
| Intentionally deferred (Phase 19 live providers) | 2 | 3 | 2 | 0 | 0 | **7 (2.0%)** |
| Disabled or placeholder controls | 0 | **1** (`InvoiceRoster.jsx:91` Draft `Delete`) | 0 | 0 | 0 | **1 (0.3%)** |
| Incomplete backend persistence | 0 | **1** (`DEF-17B-11`) | 0 | 0 | 0 | **1** |
| Incomplete authorization verification | 0 | 0 | 0 | 0 | 0 | **0** |

---

## 3. Orphaned / Unreferenced Legacy Source Files (P3 — Preserved for Phase 18 Review)

1. `freelance-crm/src/pages/AdminModulePage.jsx`
2. `freelance-crm/src/pages/AdminMessagesPage.jsx`
3. `freelance-crm/src/pages/portal/ClientMessagesPage.jsx`
4. `freelance-crm/src/components/ConversationDesk.jsx`
5. `freelance-crm/src/components/MobileNav.jsx`
6. `freelance-crm/src/hooks/useMediaQuery.js`

**Informational Boot Probe Observation:** `checkSupabaseConnection()` in `src/lib/supabase.js` intentionally queries nonexistent `crm_connection_check` (`404 PGRST205`) once at startup; documented for Phase 18 hygiene review.
