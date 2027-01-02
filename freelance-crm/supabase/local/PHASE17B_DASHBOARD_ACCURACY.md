# Phase 17B — Dashboard & Financial Reports Accuracy Audit (Reconciled)

Sanitized. Every Admin Dashboard metric, `/reports` total, and PostgreSQL financial lifecycle rule was audited directly against authoritative SQL on working-local `postgres` and disposable `freelance_crm_concurrency_test`.

---

## 1. Authoritative Financial Category Definitions

| Financial Category | Authoritative Definition | Current Implementation Status |
|---|---|---|
| **Invoice-based billed revenue** | `SUM(invoices.total_amount)` where `status IN ('sent', 'paid')` (filtered by `issue_date` in `[from, to]`). Excludes `draft` and `void`. | **Exact match** in `dashboardApi.js` and `reportsApi.js`. |
| **Outstanding receivables** | `SUM(GREATEST(0, total_amount - GREATEST(0, recorded_payments - processed_refunds)))` across `status = 'sent'` invoices. | **Exact match** in `dashboardApi.js` and `reportsApi.js`. |
| **Gross recorded cash collections** | `SUM(invoice_payments.amount)` where `status = 'recorded'` (filtered by `paid_on` in `[from, to]`). Excludes `invoice_payments.status = 'void'`. | Computed internally; displayed net of refunds as `Collected revenue`. |
| **Refunds** | `SUM(payment_refunds.amount)` where `status = 'processed'` (filtered by `created_at` in `[from, to]`). | Subtracted from gross recorded cash to yield `Collected revenue`. |
| **Net cash collections** | `Gross recorded cash collections - Refunds` within `[from, to]`. | **Caveat documented:** `Math.max(0, collected - refunded)` clamps net-negative cross-month refund periods to `0` (logged for Phase 18 accounting policy approval). |
| **Voided invoice amounts** | `SUM(invoices.total_amount)` where `status = 'void'`. | Excluded from `Billed revenue` and `Outstanding receivables`. |
| **Unallocated / void-invoice collections** | `invoice_payments.status = 'recorded'` attached to an invoice later transitioned to `status = 'void'` (currently permitted by PostgreSQL `invoices_before_save`). | **Reconciled (`DEF-17B-09` reassessment):** Retained in `Collected revenue` (and `Project revenue` with `billed = 0`) so real unreversed cash transactions are **never** silently hidden. |

---

## 2. Controlled 8-Scenario Lifecycle Verification (Disposable DB Rollback)

Executed against live PostgreSQL triggers (`invoices_before_save`, `invoice_payments_before_save`, `payment_refunds_sync_invoice`):

1. **Unpaid void (`draft -> sent -> void`):** Allowed (`status = void`); excluded from billed & outstanding.
2. **Partially paid (`20,000` billed, `8,000` paid):** `status = sent`, `net_collected = 8,000`, `outstanding = 12,000`.
3. **Fully paid (`15,000` billed, `15,000` paid):** Auto-transitions to `status = paid`, `outstanding = 0`.
4. **Same-month refund (`12,000` paid Dec 15, `5,000` refunded Dec 18):** Auto-reverts to `status = sent`, `net = 7,000`, `outstanding = 5,000`.
5. **Cross-month payment (`30,000` billed Dec 28, paid Jan 4):** `status = paid`; Dec billed `30,000` / collected `0`; Jan billed `0` / collected `30,000`.
6. **Cross-month refund (`10,000` paid Dec 20, refunded Jan 5):** Auto-reverts to `status = sent`, lifetime net `0`. Exposed `Math.max(0, ...)` clamping in Jan-only view.
7. **Voiding paid (`25,000`) or partially paid (`6,000`) invoice WITH recorded collections:** **Permitted by `invoices_before_save`** without reversing `invoice_payments` (`status` stays `'recorded'`). Therefore hiding void-invoice payments in JS would conceal real recorded cash; reverted in reconciliation commit.
8. **New payment on already-`void` invoice vs voiding an existing payment on a `void` invoice:** New payment blocked (`A payment can only be added to a sent or paid invoice.`); updating an existing payment to `status = 'void'` allowed.

---

## 3. Admin Dashboard (`/dashboard`) — 13-Metric Authoritative Reconciliation

| Dashboard Card | Authoritative DB Formula | Verified Behavior |
|---|---|---|
| Total clients / developers / employers | Exact `COUNT(*)` on `clients`, `employees`, `employers` | **EXACT MATCH** |
| Active / Completed projects | `status IN ('pending','in_progress')` / `status IN ('completed','done')` | **EXACT MATCH** |
| Pending / Overdue tasks | `status <> 'completed'` (+ `due_date < today`) | **EXACT MATCH** |
| Billed revenue | `SUM(total_amount)` for `status IN ('sent','paid')` | **EXACT MATCH** |
| Collected revenue | `MAX(0, SUM(recorded payments) - SUM(processed refunds))` (retains unreversed recorded cash even on voided invoices; excludes `invoice_payments.status = 'void'`) | **RECONCILED & EXACT** |
| Outstanding balances & Overdue invoices | `SUM(remaining > 0)` & `COUNT(*)` on `status = 'sent'` invoices | **EXACT MATCH** |
| Expenses & Salary obligations | `SUM(expenses.amount)` & `SUM(salary_records.net_amount WHERE status IN ('pending','scheduled'))` | **EXACT MATCH** |
| Upcoming deadlines & clickable panels (`DEF-17B-04`) | Sorted ascending across all active projects with `deadline >= today`; clickable links + human-readable status labels | **FIXED & VERIFIED** |

---

## 4. Financial Reports (`/reports`) — Date-Range Filter & Cross-Month Reconciliation (`DEF-17B-02`)

Verified with **`From = 2027-01-01`**, **`To = 2027-01-31`**:
- **Cross-month `Project revenue`:** Invoice issued Dec 2026 (`₹11,800`), paid Jan 2027 now appears under clickable real project name (`Alpha Platform — Billed ₹0.00 · Collected ₹11,800.00`).
- **Date-filtered salary & monthly charts:** `Paid salary` card (`₹0.00`), `Paid salary by month`, and `Revenue` monthly chart all honor `[from, to]`.
- **Reconciled void-invoice cash treatment:** Unreversed `invoice_payments.status = 'recorded'` on a voided invoice is preserved in both top-level `Collected revenue` and `Project revenue` (`billed = 0`, `collected = recorded amount`), preventing silent loss of financial transactions.

## 5. Pending Accounting Policy Approvals (Phase 18)
1. Whether `invoices_before_save` should forbid `sent/paid -> void` while net recorded collections `> 0`, OR whether `/reports` should surface a dedicated "Void-Invoice / Unallocated Collections" line.
2. Whether `invoicesApi.js:fetchRecordedInvoiceRevenueByMonth` should drop its pre-existing `.neq("invoice.status", "void")` filter to align with `dashboardApi.js` / `reportsApi.js`.
3. Whether cross-month refund periods should display signed negative net cash flow (`-₹10,000.00`) plus explicit Gross Collections and Refunds cards instead of `Math.max(0, ...)`.
