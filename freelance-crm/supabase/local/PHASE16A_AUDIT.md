# Phase 16A baseline audit

Sanitized. Do not record credentials, tokens, original message bodies, original account emails, or private media.

## Identities

- Branch: `feature/crm-business-completion`
- Starting HEAD: `2322f37fe24aefb58512590c4a4339c6e4fbd321`
- `origin/main`: `7ba4755bf6b86525986d235c5947d92098eca237`
- PR `#10`: merged

## Original requirement recovery

The original mentor list and original CRM module scope were recovered from the 25 December 2026 master-audit request. They are not stored as a standalone repository file. The accepted Phase 16A–20 roadmap is persisted in `PHASE15_SPEC.md` and `PHASE15_CLOSURE.md`.

Limitation: original master requirements were recovered from the recorded audit request, not from a git-persisted master-requirements document.

### Mentor requirements recovered

1. Multi-user freelance platform
2. Multiple administrators
3. Multiple developers
4. Multiple clients
5. Multiple employers
6. Dedicated admin login page
7. Dedicated developer login page
8. Dedicated client login page
9. Dedicated employer login page
10. Separate role-appropriate signup pages
11. Email verification
12. Google authentication
13. Google One-Tap
14. Unique signup OTP
15. 30-second OTP resend
16. Strict user data isolation
17. Admin-verified developer entry
18. Admin-verified employer entry
19. Complete client portal
20. Secure shareable project-status URL
21. Client credential and password setup

Public signup remains closed by later accepted authentication work. Phase 16A must not reopen it.

### Original CRM modules recovered

Database schema and migrations; admin dashboard; lead management; client management; developer and employee management; employer management; project management; project milestones; project updates; project assignments; task management; atomic project save; developer portal; client portal; employer portal; document management and storage; invoice management; payments; expenses; salary management; financial reporting; notifications; email outbox and worker; authentication; authorization and RLS; account lifecycle management; settings; responsive UI; automated testing; production deployment configuration; documentation.

Global header search was not a named row in that 31-module list. It is an accepted Phase 16A requirement and a previously recorded design gap `U-18`.

## Scoring rubric

Phase 16A scores only in-scope remaining business requirements. Deferred later-phase items are excluded. Historical phase percentages are not averaged.

| Status | Score |
| --- | --- |
| Fully implemented and verified | 1.0 |
| Implemented but insufficiently verified | 0.7 |
| Partially implemented | 0.4 |
| Missing | 0.0 |
| Deferred to an explicitly accepted later phase | excluded |

Starting score uses current source and database evidence, not earlier audit percentages.

## Baseline financial and operational records

Working-local at audit time:

- 8 Auth users, 7 Google identities, 4 active, 4 pending approval
- Leads 2 and 3
- Projects 1 and 2
- Original grant and assignment preserved
- 2 conversations, 2 project messages
- 1 original task `e8e233dd-19f0-4c2b-9876-b8ecb2c4e86c` on project 2
- 0 invoices, 0 invoice items, 0 invoice payments
- 0 legacy `public.payments` rows
- 0 expenses, 0 salary records
- 0 `project-files` storage objects
- 6 original notifications
- 6 original pending outbox rows with attempt count 0
- Completed meeting `131c8ee7-11dd-4eda-9ef6-ff9c0c92d8d4`
- Waiting meeting `861ad771-e74e-404f-8f61-b68f0af4e86a`
- 11 `rate_limit_counters` rows

## Module findings

### Dashboard

Live counts come from Supabase. Remaining gaps:

- Recent activity is a static empty state
- Active projects uses the total project row count
- Expense card shows record count, not expense amount
- No date-range filters
- Pending tasks shows total task count, not pending or overdue counts
- Collected revenue and outstanding balances exist, but billed revenue is not distinguished

### Accounts and leads

Lead, client, developer, and employer admin modules exist with invitation, approval, search, and status management. Clients, developers, and employers paginate. Leads load up to 1000 rows without pagination. Permanent account deletion is not required and must not be added without authorization.

### Projects and tasks

Atomic project save, reassignment safeguards, milestones, updates, and assignments exist. Admin project list is search-only. Tasks support create, assign, priority, deadline, status, search, and filters. Task list is capped at 200 without pagination. Developers remain isolated to assigned tasks.

### Documents

Upload, listing, signed download, type and size validation exist on private `project-files`. No in-app removal path. Signed URLs expire after 60 seconds and remain usable until expiry. MIME validation is not malware scanning.

### Invoices and payments

Invoice drafts, unique numbering, line items, tax fields, send/void, client visibility, and `invoice_payments` recording exist. Authoritative money uses `numeric(12,2)`. Client payment collections live in `invoice_payments`. Legacy `public.payments` is the earlier milestone-payment table and is not invoice collection. `/payments` is the salary admin route. `partially_paid` is a display status derived from recorded payments.

### Expenses and salary

Admin expense CRUD exists. Expenses are admin-only. Salary records support pending, scheduled, paid, and cancelled states. Developers can read only their own salary history. Clients and employers do not receive salary or internal expense details.

### Reports

Reports show project and client counts, collected invoice revenue by month, salary totals, and project status counts. Gaps: date-range filters, billed versus collected versus outstanding, expense totals, overdue invoices, and explicit metric definitions. Export is not an original named requirement.

### Search

Admin header search navigates only to the client list. This matches recorded gap `U-18`.

### Timezone

Profiles have no timezone column. Phase 15 deadline reminders use the UTC calendar date. Meeting timestamps remain authoritative scheduled instants.

### Portals

Admin, developer, client, and employer portals exist with route guards. Backend RLS remains the authorization boundary. Employer portal has no invoice or expense access, which matches accepted visibility restrictions.

## Starting completion score

See `PHASE16A_REQUIREMENT_MATRIX.md`. Starting Phase 16A score: **62%**. Final Phase 16A score after verified packages: **100%** of the 27 in-scope items. This is not overall CRM completion.

## Deferred

- Phase 16B Razorpay
- Phase 16C automatic PDF receipts
- Phase 17 GitHub integration
- Phase 17A final messaging and meeting completion
- Phase 18 full QA and documentation
- Phase 19 production readiness
- Malware scanning for production readiness
