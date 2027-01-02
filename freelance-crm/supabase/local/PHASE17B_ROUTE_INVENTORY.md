# Phase 17B — Complete Route, Navigation, Control & Orphan Inventory

Sanitized. Inspected directly from `freelance-crm/src/App.jsx`, `freelance-crm/src/components/navigation.js`, layouts, and page components.

## 1. Complete Application Router Inventory (`src/App.jsx`)

### Public & Authentication Routes (`13` routes)
| Route | Guard | Page Component | Live Audit Result |
|---|---|---|---|
| `/login` | `GuestOnly` | `LoginChooserPage` | PASS (`0` reqErr, `0` ovf) |
| `/login/admin` | `GuestOnly` | `LoginPage (role="admin")` | PASS + wrong-role rejection verified |
| `/login/developer` | `GuestOnly` | `LoginPage (role="developer")` | PASS + login -> `/work` verified |
| `/login/client` | `GuestOnly` | `LoginPage (role="client")` | PASS + login -> `/portal` verified |
| `/login/employer` | `GuestOnly` | `LoginPage (role="employer")` | PASS + login -> `/company` verified |
| `/signup/developer` | `GuestOnly` | `PublicRegisterPage (role="developer")` | PASS |
| `/signup/employer` | `GuestOnly` | `PublicRegisterPage (role="employer")` | PASS |
| `/signup/developer/password` | Authenticated hold | `PublicRegisterPasswordPage (role="developer")` | Verified via Auth P9 |
| `/signup/employer/password` | Authenticated hold | `PublicRegisterPasswordPage (role="employer")` | Verified via Auth P9 |
| `/forgot-password` | `GuestOnly` | `ForgotPasswordPage` | PASS |
| `/reset-password` | Public token | `ResetPasswordPage` | Verified via Auth P7 |
| `/accept-invite` | Public invite | `AcceptInvitePage` | Verified via Auth P4/P7 |
| `/auth/callback` | Public OAuth PKCE | `AuthCallbackPage` | Verified via Auth P10 |
| `/track` | Public fragment token | `PublicProjectTrackPage` | PASS + TRK-1..TRK-6 full lifecycle verified |
| `/` | `RequireAuth` | `RoleRedirect` | Redirects active users to role home; holds pending/inactive users |
| `*` (unmatched) | Public / Authenticated | `NotFoundPage` | PASS (branded 404 for both guest and signed-in admin) |

### Admin Portal Routes (`23` routes — `RequireRole allow={["admin"]}`)
| Route | Nav Label | Page Component | Pre-Fix | Post-Fix |
|---|---|---|---|---|
| `/dashboard` | Dashboard | `DashboardPage` | `DEF-17B-09`, `DEF-17B-04` | **PASS** (13/13 metrics exact, clickable links, sorted deadlines) |
| `/clients` | Clients | `ClientsAdminPage` | PASS | **PASS** |
| `/clients/:clientId` | (detail) | `ClientDetailPage` | PASS | **PASS** |
| `/leads` | Leads | `LeadsAdminPage` | PASS | **PASS** (WF-A1..A4 verified) |
| `/projects` | Projects | `ProjectsPage` | PASS | **PASS** |
| `/projects/:projectId` | (detail) | `ProjectDetailPage` | `DEF-17B-05` (USD `$`) | **PASS** (INR `₹`, tracking, GitHub, files) |
| `/developers` | Developers / Employees | `DevelopersAdminPage` | PASS | **PASS** |
| `/developers/:developerId` | (detail) | `DeveloperDetailPage` | `DEF-17B-05` (USD `$`) | **PASS** (INR `₹`) |
| `/employers` | Employers | `EmployersAdminPage` | PASS | **PASS** |
| `/employers/:employerId` | (detail) | `EmployerDetailPage` | **FAIL** (`DEF-17B-03`: 2× HTTP 400 + ErrorState) | **PASS** (`0` HTTP 400, `0` ErrorState, INR `₹`) |
| `/tasks` | Tasks | `TasksAdminPage` | PASS | **PASS** |
| `/messages` | Messages | `MessagingPage` | PASS | **PASS** |
| `/notifications` | Notifications | `NotificationsPage` | PASS | **PASS** |
| `/invoices` | Invoices | `InvoicesPage` | PASS | **PASS** |
| `/invoices/:invoiceId` | (detail) | `InvoiceDetailPage` | PASS | **PASS** |
| `/invoices/:invoiceId/print` | (print) | `InvoicePrintPage` | PASS | **PASS** |
| `/payment-requests` | Payment requests | `PaymentRequestsPage` | PASS | **PASS** |
| `/receipts` | Receipts | `ReceiptsPage` | PASS | **PASS** |
| `/expenses` | Expenses | `ExpensesPage` | PASS | **PASS** |
| `/payments` | Salary | `PaymentsPage` | PASS | **PASS** |
| `/reports` | Reports & Analytics | `ReportsPage` | `DEF-17B-02`, `DEF-17B-09` | **PASS** (date-filtered, cross-month reconciled, real project names) |
| `/profile` | (header menu) | `AdminProfilePage` | PASS | **PASS** |
| `/settings` | Settings | `SettingsPage` | `DEF-17B-07` | **PASS** (duplicate-submit lock added) |

### Client Portal Routes (`12` routes — `RequireRole allow={["client"]}`)
| Route | Nav Label | Page Component | Pre-Fix | Post-Fix |
|---|---|---|---|---|
| `/portal` | Overview | `ClientHomePage` | PASS | **PASS** |
| `/portal/projects` | My Projects | `ClientProjectsPage` | PASS | **PASS** |
| `/portal/projects/:projectId` | (detail) | `ClientProjectPage` | `DEF-17B-06` (no files) | **PASS** (files + published GitHub + progress/milestones/updates; hides budget/tasks) |
| `/portal/messages` | Messages | `MessagingPage` | PASS | **PASS** |
| `/portal/documents` | Documents | `ClientDocumentsPage` | PASS | **PASS** |
| `/portal/invoices` | Invoices | `ClientInvoicesPage` | PASS | **PASS** |
| `/portal/invoices/:invoiceId` | (detail) | `ClientInvoiceDetailPage` | PASS | **PASS** |
| `/portal/invoices/:invoiceId/print` | (print) | `InvoicePrintPage` | PASS | **PASS** |
| `/portal/payments` | Payments | `ClientPaymentRequestsPage` | PASS | **PASS** (WF-D2 verified) |
| `/portal/payments/:requestId` | (detail) | `ClientPaymentRequestDetailPage` | PASS | **PASS** |
| `/portal/receipts` | Receipts | `ClientReceiptsPage` | PASS | **PASS** |
| `/portal/notifications` | Notifications | `NotificationsPage` | PASS | **PASS** |
| `/portal/profile` | My Profile | `ClientProfilePage` | PASS | **PASS** |
| `/settings` | Settings | `SettingsPage` | `DEF-17B-07` | **PASS** |

### Developer Portal Routes (`6` routes — `RequireRole allow={["developer"]}`)
| Route | Nav Label | Page Component | Pre-Fix | Post-Fix |
|---|---|---|---|---|
| `/work` | My work | `RoleHomePage` | **FAIL** (`DEF-17B-01`: silent Save status) | **PASS** (persists `task_updates` on initial load & `?project=`) |
| `/work/tasks` | My tasks | `DeveloperTasksPage` | PASS | **PASS** (WF-B1 updates task & auto-updates project progress) |
| `/work/salary` | Salary | `DeveloperSalaryPage` | PASS | **PASS** |
| `/work/messages` | Messages | `MessagingPage` | PASS | **PASS** |
| `/work/notifications` | Notifications | `NotificationsPage` | PASS | **PASS** |
| `/settings` | Settings | `SettingsPage` | `DEF-17B-07` | **PASS** |

### Employer Portal Routes (`5` routes — `RequireRole allow={["employer"]}`)
| Route | Nav Label | Page Component | Pre-Fix | Post-Fix |
|---|---|---|---|---|
| `/company` | Company | `EmployerHomePage` | PASS | **PASS** |
| `/company/projects/:projectId` | (detail) | `EmployerProjectPage` | PASS | **PASS** |
| `/company/messages` | Messages | `MessagingPage` | PASS | **PASS** |
| `/company/notifications` | Notifications | `NotificationsPage` | PASS | **PASS** |
| `/company/security` | Account security | `EmployerSecurityPage` | PASS | **PASS** |
| `/settings` | (redirect) | `SettingsPage` -> `/company/security` | PASS | **PASS** |

---

## 2. Shared Interactive Controls Inventory

- **Shell & Global Navigation (`AppShell.jsx`, `Sidebar.jsx`, `TopHeader.jsx`):** Skip-to-content link, role-scoped sidebar navigation links, mobile drawer toggle, `#header-search` Global Search (role-scoped live verified), notification bell badge + dropdown, profile link, and `Logout` (`button.sign-out`).
- **Modals & Dialogs (`Modal.jsx`):** Lead create/edit/delete/convert/link-projects modals; Client/Developer/Employer create/edit/status-transition modals; Project atomic create/edit modal; Task create/edit modal; Invoice create/item/payment/refund/void modals; Payment request create/cancel modals; Expense & Salary modals; Tracking link rotate/revoke/disable confirmation modals; Meeting schedule/controls/end-for-everyone dialogs.
- **Tables, Search, Filters, Pagination & Action Menus:** Shared `SearchInput.jsx`, `FilterDropdown.jsx`, `ActionMenu.jsx`, responsive desktop table + mobile card dual rendering, pagination (`Previous`/`Next`), status transition dropdowns (`DeveloperTaskList`, `LeadsAdminPage`, `InvoicesPage`).
- **File Upload & Download (`ProjectFilesSection.jsx`, `MessagingPage` attachments, `ReceiptsPage` PDF download):** Private Storage signed URLs with MIME allowlist (`application/pdf`, images, Office docs, zip) and RLS enforcement.

---

## 3. Orphaned / Unreferenced Legacy Source Files Identified (P3 — Preserved for Phase 18 Review)

Per Section 4 (*"Do not remove or expand features without establishing their intended scope"*), these 6 unreferenced legacy files were identified and **not** deleted in Phase 17B; they are logged under `DEF-17B-08` for approved Phase 18 cleanup:

1. `freelance-crm/src/pages/AdminModulePage.jsx` — early scaffold placeholder with disabled action buttons; completely superseded by dedicated admin pages.
2. `freelance-crm/src/pages/AdminMessagesPage.jsx` — superseded by unified `MessagingPage.jsx`.
3. `freelance-crm/src/pages/portal/ClientMessagesPage.jsx` — superseded by unified `MessagingPage.jsx`.
4. `freelance-crm/src/components/ConversationDesk.jsx` — only imported by the two orphaned message pages above.
5. `freelance-crm/src/components/MobileNav.jsx` — superseded by responsive `Sidebar.jsx` drawer in `AppShell.jsx`.
6. `freelance-crm/src/hooks/useMediaQuery.js` — unreferenced hook.

**Informational Boot Probe Observation:** `checkSupabaseConnection()` in `src/lib/supabase.js` intentionally queries nonexistent `crm_connection_check` (`404 PGRST205`) once at startup to verify the publishable key without mutating data. This is intentional design, not a route failure, and is documented as a minor console-noise observation for Phase 18 polish.
