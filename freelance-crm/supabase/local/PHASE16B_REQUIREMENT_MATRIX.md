# Phase 16B requirement matrix

Sanitized. Scores use the rubric in `PHASE16B_AUDIT.md`. Requirements are recovered from `PHASE16A_RAZORPAY_CONTRACT.md`, `PHASE16A_RECEIPT_CONTRACT.md`, `PHASE15_EVENT_MATRIX.md`, and `PHASE16B_SPEC.md`.

Genuine Razorpay Test Mode acceptance is required before any gateway item can be scored 1.0. Mocked, locally signed, and SQL tests support implementation scores of 0.7 until actual Test Mode evidence exists. Locally signed webhook events are not genuine provider webhook acceptance.

| ID | Module | Requirement | Status | Score |
| --- | --- | --- | --- | --- |
| F-01 | Finance | Client collections remain in `invoice_payments` | Reused and verified | 1.0 |
| F-02 | Finance | Salary remains in `salary_records`; legacy `public.payments` unchanged | Reused and verified | 1.0 |
| F-03 | Finance | Exact monetary arithmetic and atomic invoice settlement | Reused and verified | 1.0 |
| F-04 | Finance | Existing manual payment workflows and financial authorization | Reused and verified | 1.0 |
| G-01 | Requests | Administrator payment requests with purpose, amount, history and safe cancellation | Implemented; UI verified | 0.7 |
| G-02 | Requests | Client, project and invoice relationships verified server-side | Implemented; SQL verified | 0.7 |
| G-03 | Requests | Requested amount cannot exceed authorized outstanding amount | Implemented; SQL verified | 0.7 |
| G-04 | Requests | Duplicate submissions and excessive multi-request collection prevented | Implemented; SQL verified | 0.7 |
| G-05 | Portal | Client payment-request visibility and payment history | Implemented; UI verified | 0.7 |
| G-06 | Portal | Client Pay Now through Razorpay Checkout | Genuine Test Mode Checkout verified | 1.0 |
| G-07 | Gateway | Razorpay Test Mode only | Genuine `rzp_test_` Test Mode verified | 1.0 |
| G-08 | Orders | Server-side order creation with server-authoritative amounts | Genuine provider orders verified | 1.0 |
| G-09 | Orders | Lost order-creation response handling without assumed provider idempotency beyond verified receipt uniqueness | Implemented; genuine lost-create recovery remains limited | 0.7 |
| G-10 | Checkout | Official Checkout; no custom card form; no stored payment credentials | Genuine official Checkout verified | 1.0 |
| G-11 | Verify | Payment signature verification using the stored order identifier | Genuine Checkout verification verified | 1.0 |
| G-12 | Verify | Captured payment verification; authorized-but-uncaptured is not collection | Genuine capture verified; authorized path SQL verified | 1.0 |
| G-13 | Webhook | Authenticated webhook processing on the exact raw body | Implemented; genuine webhook delivery blocked | 0.7 |
| G-14 | Webhook | Duplicate, replay, concurrent and out-of-order webhook protection | SQL and local idempotency verified; genuine webhook blocked | 0.7 |
| G-15 | Record | Idempotent financial recording of verified captured payments | Genuine captures recorded once | 1.0 |
| G-16 | Record | Partial and full invoice settlement | Genuine partial and refunded settlement verified | 1.0 |
| G-17 | Record | Failed and cancelled payments | Genuine failed attempt recovered from Razorpay APIs | 1.0 |
| G-18 | Concurrency | Durable reservation across tabs, repeated Pay Now, manual payments and delayed capture | SQL and recovery concurrency verified; genuine delayed webhook blocked | 0.7 |
| G-19 | Reconcile | Delayed webhook and uncertain provider outcome reconciliation | API recovery verified; genuine delayed webhook blocked | 0.7 |
| G-20 | Refunds | Test Mode refund handling with immutable original collection history | Genuine Test Mode refunds verified | 1.0 |
| G-21 | Notify | In-app and email notifications for request, success, reconciliation and refund | Genuine success notices verified; webhook-only notice path blocked | 0.7 |
| G-22 | History | Secure payment history for administrator and authorized client | Genuine history and attempt UI verified | 1.0 |
| G-23 | Receipts | Durable verified-payment event for Phase 16C without generating PDFs | Genuine verified-payment events stored | 1.0 |
| G-24 | Security | Backend enforcement against unauthorized access, tampering, replay and secret leakage | Inactive, anonymous, SQL and bundle checks verified; genuine webhook attacks blocked | 0.7 |

In-scope scored items: 28.  
Starting score sum: 4.0. Starting Phase 16B score: **14%**.  
Current score sum: 24.4. Current Phase 16B score: **87.1%**.

## Score discrepancy

The committed checkpoint remained **74.3%** (`20.8 / 28`) because every gateway item stayed at 0.7 until genuine Test Mode evidence existed.

Phase 16B-A later reported **86.1%** (`24.1 / 28`) after genuine Test Mode orders, Checkout, capture recording, settlement, refunds, history and Phase 16C events. That conversation score raised eleven items from 0.7 to 1.0. The committed matrix was not updated at that time, so later checkpoints continued to cite 74.3%.

This matrix uses the same requirement-level rubric. The eleven genuine items remain 1.0. `G-17` is now 1.0 because the genuine failed payment `pay_UILOyz5YK2TAwo` was recovered from Razorpay APIs and stored once. Webhook items stay at 0.7 because genuine Razorpay webhook delivery is still unverified.

This percentage covers only the 28 in-scope Phase 16B items. It is not overall CRM completion. Phase 16B is not complete while genuine webhook acceptance remains blocked.

No score was raised in Phase 16B-E merely because genuine webhook acceptance was deferred to Phase 19.

## Separate completeness dimensions

| Dimension | Result |
| --- | --- |
| Source implementation completeness | Recovery, reconciliation, retry eligibility, administrator visibility and the fail-closed Live Mode gate are implemented |
| Genuine Razorpay API acceptance | Orders, Checkout, captures, refunds and failed-attempt recovery verified; evidence preserved in `PHASE16B_PROVIDER_EVIDENCE.md` |
| Financial integrity | Disposable `INV-2026-0056` evidence remains ₹150 total, ₹90 net collected, ₹60 outstanding |
| Payment recovery resilience | Failed, created, authorized, captured and refund recovery paths exist with bounded jobs |
| Genuine webhook acceptance | Not accepted. Local signed events and ignored downtime events are not counted |
| Security and regression | Independent implementation checks remain required; genuine webhook attacks stay outstanding |
| Conditional integration readiness | Independent implementation and acceptance can support `develop` integration with webhook acceptance deferred |
| Production readiness | Blocked. Phase 19 payment release gates remain mandatory |
| Overall Phase 16B completion | **87.1%**. Conditional integration is not full Phase 16B completion |
