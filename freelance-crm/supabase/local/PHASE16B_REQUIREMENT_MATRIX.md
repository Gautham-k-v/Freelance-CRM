# Phase 16B requirement matrix

Sanitized. Scores use the rubric in `PHASE16B_AUDIT.md`. Requirements are recovered from `PHASE16A_RAZORPAY_CONTRACT.md`, `PHASE16A_RECEIPT_CONTRACT.md`, `PHASE15_EVENT_MATRIX.md`, and `PHASE16B_SPEC.md`.

Genuine Razorpay Test Mode acceptance is required before any gateway item can be scored 1.0. Mocked and SQL tests support implementation scores of 0.7 until actual Test Mode evidence exists.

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
| G-06 | Portal | Client Pay Now through Razorpay Checkout | UI path verified; genuine Checkout blocked | 0.7 |
| G-07 | Gateway | Razorpay Test Mode only | Code requires `rzp_test_`; genuine Test Mode blocked | 0.7 |
| G-08 | Orders | Server-side order creation with server-authoritative amounts | Implemented; genuine provider order blocked | 0.7 |
| G-09 | Orders | Lost order-creation response handling without assumed provider idempotency beyond verified receipt uniqueness | Implemented; genuine recovery blocked | 0.7 |
| G-10 | Checkout | Official Checkout; no custom card form; no stored payment credentials | Implemented; genuine Checkout blocked | 0.7 |
| G-11 | Verify | Payment signature verification using the stored order identifier | Implemented; unit and function checks | 0.7 |
| G-12 | Verify | Captured payment verification; authorized-but-uncaptured is not collection | Implemented; SQL verified | 0.7 |
| G-13 | Webhook | Authenticated webhook processing on the exact raw body | Implemented; genuine webhook blocked | 0.7 |
| G-14 | Webhook | Duplicate, replay, concurrent and out-of-order webhook protection | Implemented; SQL verified | 0.7 |
| G-15 | Record | Idempotent financial recording of verified captured payments | Implemented; SQL verified | 0.7 |
| G-16 | Record | Partial and full invoice settlement | Implemented; SQL verified with simulated captures | 0.7 |
| G-17 | Record | Failed and cancelled payments | Implemented; SQL verified | 0.7 |
| G-18 | Concurrency | Durable reservation across tabs, repeated Pay Now, manual payments and delayed capture | Implemented; SQL verified | 0.7 |
| G-19 | Reconcile | Delayed webhook and uncertain provider outcome reconciliation | Implemented; genuine delayed capture blocked | 0.7 |
| G-20 | Refunds | Test Mode refund handling with immutable original collection history | Implemented; genuine Razorpay refund blocked | 0.7 |
| G-21 | Notify | In-app and email notifications for request, success, reconciliation and refund | Request notice verified; genuine payment notices blocked | 0.7 |
| G-22 | History | Secure payment history for administrator and authorized client | Implemented; UI verified | 0.7 |
| G-23 | Receipts | Durable verified-payment event for Phase 16C without generating PDFs | Implemented; SQL verified | 0.7 |
| G-24 | Security | Backend enforcement against unauthorized access, tampering, replay and secret leakage | SQL, bundle scan and UI authorization verified; genuine provider attacks blocked | 0.7 |

In-scope scored items: 28.  
Starting score sum: 4.0. Starting Phase 16B score: **14%**.  
Current score sum: 20.8. Current Phase 16B score: **74.3%**.

This percentage covers only the 28 in-scope Phase 16B items. It is not overall CRM completion. Phase 16B is not complete while genuine Razorpay Test Mode acceptance remains blocked.
