# Phase 16A requirement matrix

Sanitized. Scores use the rubric in `PHASE16A_AUDIT.md`. Deferred later-phase items are listed and excluded from the Phase 16A percentage.

| ID | Module | Requirement | Status | Score | Phase |
| --- | --- | --- | --- | --- | --- |
| M-01 | Platform | Multi-user freelance platform | Fully implemented and verified | 1.0 | reused |
| M-02 | Auth | Dedicated role login pages | Fully implemented and verified | 1.0 | reused |
| M-03 | Auth | Google authentication and closed public signup | Fully implemented and verified | 1.0 | reused |
| M-04 | Auth | Admin-verified developer and employer entry | Fully implemented and verified | 1.0 | reused |
| M-05 | Security | Strict user data isolation | Implemented but insufficiently verified | 0.7 | 16A |
| M-06 | Portal | Complete client portal business views | Partially implemented | 0.4 | 16A |
| M-07 | Tracking | Secure shareable project-status URL | Fully implemented and verified | 1.0 | reused |
| C-01 | Dashboard | Authorized live dashboard metrics | Partially implemented | 0.4 | 16A |
| C-02 | Dashboard | Recent business activity without conversation content | Missing | 0.0 | 16A |
| C-03 | Dashboard | Date-range filters | Missing | 0.0 | 16A |
| C-04 | Leads | Lead create, edit, search, filter, convert | Implemented but insufficiently verified | 0.7 | 16A |
| C-05 | Accounts | Client, developer, employer lifecycle without destructive deletion | Implemented but insufficiently verified | 0.7 | 16A |
| C-06 | Projects | Atomic save, lifecycle, milestones, updates, assignments | Implemented but insufficiently verified | 0.7 | 16A |
| C-07 | Tasks | Admin and developer task workflows with isolation | Implemented but insufficiently verified | 0.7 | 16A |
| C-08 | Documents | Private upload, list, download, validation, isolation | Partially implemented | 0.4 | 16A |
| C-09 | Invoices | Authoritative invoice lifecycle and client visibility | Implemented but insufficiently verified | 0.7 | 16A |
| C-10 | Payments | Manual invoice payment recording and balance integrity | Implemented but insufficiently verified | 0.7 | 16A |
| C-11 | Payments | Separate salary payments from invoice collections | Partially implemented | 0.4 | 16A |
| C-12 | Expenses | Expense create, edit, category, amount, filters | Implemented but insufficiently verified | 0.7 | 16A |
| C-13 | Salary | Salary period, status, history, developer isolation | Implemented but insufficiently verified | 0.7 | 16A |
| C-14 | Reports | Invoiced, collected, outstanding, expenses, salary | Partially implemented | 0.4 | 16A |
| C-15 | Search | Authorized global search | Missing | 0.0 | 16A |
| C-16 | Settings | Profile, preferences, tax defaults | Implemented but insufficiently verified | 0.7 | 16A |
| C-17 | Reminders | User-timezone-aware deadline reminders | Missing | 0.0 | 16A |
| C-18 | Portals | Four-role navigation and direct URL authorization | Implemented but insufficiently verified | 0.7 | 16A |
| C-19 | Finance | Phase 16B-compatible financial contract | Missing | 0.0 | 16A |
| C-20 | Receipts | Preserve Phase 16C receipt requirements without generating receipts | Partially implemented | 0.4 | 16A |
| D-01 | Payments | Razorpay Checkout, webhooks, refunds | Deferred | — | 16B |
| D-02 | Receipts | Server-generated payment receipt PDF | Deferred | — | 16C |
| D-03 | GitHub | GitHub integration | Deferred | — | 17 |
| D-04 | Meetings | Final device and live-media acceptance | Deferred | — | 17A |
| D-05 | QA | Full CRM QA and documentation | Deferred | — | 18 |
| D-06 | Production | Hosted email, TLS, TURN, malware scanning | Deferred | — | 19 |

In-scope scored items: 27.  
Score sum: 16.7.  
Starting Phase 16A score: **16.7 / 27 = 61.85%**, reported as **62%**.

## Acceptance criteria for remaining 16A work

- Dashboard metrics come from authorized records and distinguish billed, collected, outstanding, and expenses.
- Recent activity uses CRM business records and omits conversation bodies.
- Global search returns only authorized entities.
- Deadline reminders use the recipient timezone for date-only deadlines and do not shift the stored date.
- Invoice collections remain in `invoice_payments`. Salary remains in `salary_records`. Legacy `public.payments` stays the milestone-payment table.
- Phase 16B and 16C contracts are persisted. Gateway checkout and receipt PDFs are not implemented.
