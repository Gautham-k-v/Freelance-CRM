# Phase 17B — Dashboard & Financial Reports Accuracy Audit

Sanitized. Every Admin Dashboard metric and `/reports` financial total was audited directly against authoritative SQL queries on working-local `postgres` using a controlled mixed-data disposable fixture set containing:
- Non-void invoices across Dec 2026 & Jan 2027 (Invoice 1: `₹10,000 + 18% GST = ₹11,800` issued `2026-12-20`, paid `2027-01-02`; Invoice 2: `₹20,000` issued `2026-12-10`, overdue due `2026-12-20`, partial payment `₹5,000` on `2026-12-15`).
- A **voided invoice with a recorded payment** (Invoice 3: `₹4,000` paid `2026-12-12`, then status set to `void`).
- Two expenses (`₹3,500` in Jan 2027, `₹1,500` in Dec 2026 = `₹5,000`).
- Two salary records (`₹51,000` net `paid` on `2026-12-31`, `₹60,000` net `scheduled` for Jan 2027).

---

## 1. Admin Dashboard (`/dashboard`) — 13-Metric Authoritative Reconciliation

| Dashboard Card | Authoritative DB Formula | DB Truth | Pre-Fix UI | Post-Fix UI | Verdict |
|---|---|---|---|---|---|
| Total clients | `count(public.clients)` | `4` | `4` | `4` | **EXACT MATCH** |
| Total developers | `count(public.employees)` | `5` | `5` | `5` | **EXACT MATCH** |
| Total employers | `count(public.employers)` | `3` | `3` | `3` | **EXACT MATCH** |
| Active projects | `count(projects WHERE status IN ('pending','in_progress'))` | `3` | `3` | `3` | **EXACT MATCH** |
| Completed projects | `count(projects WHERE status IN ('completed','done'))` | `0` | `0` | `0` | **EXACT MATCH** |
| Pending tasks | `count(tasks WHERE status <> 'completed')` | `3` | `3` | `3` | **EXACT MATCH** |
| Overdue tasks | `count(tasks WHERE status <> 'completed' AND due_date < today)` | `1` | `1` | `1` | **EXACT MATCH** |
| Billed revenue | `sum(invoices.total_amount WHERE status IN ('sent','paid'))` | `₹31,800.00` | `₹31,800.00` | `₹31,800.00` | **EXACT MATCH** |
| **Collected revenue** | `sum(recorded payments on NON-VOID invoices) - sum(processed refunds on NON-VOID invoices)` | **`₹16,800.00`** | ~~`₹20,800.00`~~ (**DEF-17B-09**) | **`₹16,800.00`** | **FIXED & EXACT** |
| Outstanding balances | `sum(sent invoice balance_due)` | `₹15,000.00` | `₹15,000.00` | `₹15,000.00` | **EXACT MATCH** (`31,800 - 16,800 = 15,000`) |
| Overdue invoices | `count(sent invoices with balance > 0 AND due_date < today)` | `1` | `1` | `1` | **EXACT MATCH** |
| Expenses | `sum(expenses.amount)` | `₹5,000.00` | `₹5,000.00` | `₹5,000.00` | **EXACT MATCH** |
| Salary obligations | `sum(salary_records.net_amount WHERE status IN ('pending','scheduled'))` | `₹60,000.00` | `₹60,000.00` | `₹60,000.00` | **EXACT MATCH** |

### Dashboard Panel & Navigation Verification (`DEF-17B-04`)
- **Upcoming deadlines:** Pre-fix scanned only `recentProjects` (top 5 newest created), included completed/past projects, and was unsorted. Post-fix computes `upcomingDeadlines` across **all** active projects with `deadline >= today`, sorted ascending by nearest deadline, top 5, clickable links to `/projects/:id`, formatted with `formatDate`.
- **Recent projects / Recent clients / Recent activity:** All rows now navigate to their exact target routes (`/projects/:id`, `/clients/:id`, `/invoices/:id`, `/tasks`, `/leads`) and display human-readable status labels (`In progress`, `Active`, `Sent`) instead of raw database enum tokens (`in_progress`).

---

## 2. Financial Reports (`/reports`) — Date-Range Filter & Cross-Month Reconciliation (`DEF-17B-02`, `DEF-17B-09`)

Tested with date filter **`From = 2027-01-01`**, **`To = 2027-01-31`**:

| Reports Section | Expected Truth for Jan 2027 | Pre-Fix UI | Post-Fix UI | Verdict |
|---|---|---|---|---|
| Billed revenue | `₹0.00` (all fixture invoices issued in Dec 2026) | `₹0.00` | `₹0.00` | **EXACT MATCH** |
| Collected revenue | `₹11,800.00` (Invoice 1 paid `2027-01-02`; voided Invoice 3 excluded) | `₹11,800.00` (unfiltered leaked void `₹4,000`) | `₹11,800.00` (void excluded always) | **FIXED & EXACT** |
| **Project revenue** | **`Alpha Platform`: Billed `₹0.00` · Collected `₹11,800.00`** | ~~`No project revenue yet`~~ (**DEF-17B-02a**) | **Clickable link `Alpha Platform` — `Billed ₹0.00 · Collected ₹11,800.00`** | **FIXED & EXACT** |
| **Paid salary card** | **`₹0.00`** (Dec 2026 `₹51,000` is outside Jan 2027) | ~~`₹51,000.00`~~ (**DEF-17B-02b**) | **`₹0.00`** | **FIXED & EXACT** |
| **Paid salary by month chart** | **Empty for Jan 2027** (excludes Dec 2026) | ~~Showed Dec 2026 `₹51,000.00`~~ (**DEF-17B-02b**) | **Empty (`No paid salary yet` for Jan 2027)** | **FIXED & EXACT** |
| **Revenue monthly chart** | **Jan 2027 `₹11,800.00` only** (excludes Dec 2026 & void invoices) | Showed all months regardless of filter | **Filtered by `[from, to]`** | **FIXED & EXACT** |

---

## 3. Automated Regression Locks Added

- `src/test/dashboardApi.test.js`: Added test locking void-invoice payment exclusion (`DEF-17B-09`) and full-set active `upcomingDeadlines` sorting (`DEF-17B-04`).
- `src/test/reportsApi.test.js`: Added test locking void-invoice payment exclusion (`DEF-17B-09`), cross-month `Project revenue` inclusion (`DEF-17B-02`), and `projectName` propagation.
- Zero fabricated metrics, zero hardcoded totals, and strict separation between invoice collections, expenses, salary obligations, and legacy milestone payment records verified.
