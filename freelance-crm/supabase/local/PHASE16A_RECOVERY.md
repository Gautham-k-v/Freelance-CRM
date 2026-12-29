# Phase 16A recovery

Sanitized checkpoint log. Do not record credentials, tokens, original message bodies, original account emails, or private media.

## Current checkpoint

- Subphase: administrator dashboard completed from authorized records
- Branch: `feature/crm-business-completion`
- Starting `develop`: `2322f37fe24aefb58512590c4a4339c6e4fbd321`
- `origin/main`: `7ba4755bf6b86525986d235c5947d92098eca237`
- Starting Phase 16A score: 62%
- Production: unchanged
- Phase 16B: not started
- Disposable dashboard fixture remains for remaining admin browser checks and will be removed with fixture-specific cleanup

## Dashboard package

- Metrics load from authorized CRM tables and distinguish billed, collected, outstanding, expenses, and salary obligations
- Recent activity uses project updates, invoices, tasks, and leads; conversation bodies are omitted
- Date-range filters apply to money and activity
- Dashboard list rows no longer stretch from a column flex-basis on `.plain-list`

## Accounts package

- Lead lists paginate and load every authorized lead row
- Client, developer, and employer lists load every authorized row
- Client approval uses the same readiness review as developers and employers
- Client readiness is included in the administrator readiness RPC

## Projects and tasks package

- Admin project list loads every authorized project, filters by status, and paginates
- Admin and developer task lists load every authorized task
- Admin tasks filter by project and due date; developer tasks add search, priority, and due filters

## Documents package

- Project file lists page through storage folders
- Authorized administrators and uploaders can remove a file through a private delete policy
- Signed URLs still expire after 60 seconds
- MIME and size checks are not malware scanning

## Finance package

- Reports distinguish billed, collected, outstanding, overdue, expenses, and salary
- Developer salary history reads `salary_records`
- Invoice, expense, and salary lists load every authorized row
- Fixture totals verify that invoice collections are not added to salary or expenses

## Search package

- Header search queries authorized CRM records for the signed-in role
- Results are grouped, debounced, and limited
- Keyboard selection, empty, loading, and error states are present
- Mobile header keeps a usable search field and a full-width result panel

## Timezone package

- Profiles store a validated IANA timezone
- Date-only project, task, and invoice reminders use the recipient local calendar date
- Meeting reminder timestamps are unchanged
- Settings and employer account security can save the timezone

## Portal package

- Developer home reads `salary_records` instead of legacy milestone payments
- Developer and client navigation include Settings
- Client overview empty lists show zero counts
- Direct URL checks redirect unauthorized roles
- Portal SQL authorization checks passed

## Payment idempotency package

- Recorded payment references are unique per invoice
- Optional `invoice_payments.idempotency_key` rejects a retried insert
- Negative, zero, and overpayment amounts are rejected
- Concurrent 60.00 inserts against a 100.00 invoice leave one 60.00 row
- Security SQL checks passed and rolled back

## Regression and cleanup

- ESLint passed
- Vitest 226/226
- Security, portal, timezone, document, notification, messaging, meeting, and atomic-save suites passed
- Catalog and relationship comparators passed
- Disposable dashboard and portal fixtures were removed
- Original baseline restored: 8 Auth users, 7 Google identities, 4 active, 4 pending, 6 notifications, 6 pending outbox rows

## Next operation

Open the develop pull request. Do not merge without explicit authorization.
