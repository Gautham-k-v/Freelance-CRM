# Phase 16B requirement matrix

Sanitized. Scores use the rubric in `PHASE16B_AUDIT.md`. Requirements are recovered from `PHASE16A_RAZORPAY_CONTRACT.md`, `PHASE16A_RECEIPT_CONTRACT.md`, `PHASE15_EVENT_MATRIX.md`, and `PHASE16B_SPEC.md`.

| ID | Module | Requirement | Status | Score |
| --- | --- | --- | --- | --- |
| F-01 | Finance | Client collections remain in `invoice_payments` | Reused foundation | 1.0 |
| F-02 | Finance | Salary remains in `salary_records`; legacy `public.payments` unchanged | Reused foundation | 1.0 |
| F-03 | Finance | Exact monetary arithmetic and atomic invoice settlement | Reused foundation | 1.0 |
| F-04 | Finance | Existing manual payment workflows and financial authorization | Reused foundation | 1.0 |
| G-01 | Requests | Administrator payment requests with purpose, amount, history and safe cancellation | Missing | 0.0 |
| G-02 | Requests | Client, project and invoice relationships verified server-side | Missing | 0.0 |
| G-03 | Requests | Requested amount cannot exceed authorized outstanding amount | Missing | 0.0 |
| G-04 | Requests | Duplicate submissions and excessive multi-request collection prevented | Missing | 0.0 |
| G-05 | Portal | Client payment-request visibility and payment history | Missing | 0.0 |
| G-06 | Portal | Client Pay Now through Razorpay Checkout | Missing | 0.0 |
| G-07 | Gateway | Razorpay Test Mode only | Missing | 0.0 |
| G-08 | Orders | Server-side order creation with server-authoritative amounts | Missing | 0.0 |
| G-09 | Orders | Lost order-creation response handling without assumed provider idempotency beyond verified receipt uniqueness | Missing | 0.0 |
| G-10 | Checkout | Official Checkout; no custom card form; no stored payment credentials | Missing | 0.0 |
| G-11 | Verify | Payment signature verification using the stored order identifier | Missing | 0.0 |
| G-12 | Verify | Captured payment verification; authorized-but-uncaptured is not collection | Missing | 0.0 |
| G-13 | Webhook | Authenticated webhook processing on the exact raw body | Missing | 0.0 |
| G-14 | Webhook | Duplicate, replay, concurrent and out-of-order webhook protection | Missing | 0.0 |
| G-15 | Record | Idempotent financial recording of verified captured payments | Missing | 0.0 |
| G-16 | Record | Partial and full invoice settlement | Missing | 0.0 |
| G-17 | Record | Failed and cancelled payments | Missing | 0.0 |
| G-18 | Concurrency | Durable reservation across tabs, repeated Pay Now, manual payments and delayed capture | Missing | 0.0 |
| G-19 | Reconcile | Delayed webhook and uncertain provider outcome reconciliation | Missing | 0.0 |
| G-20 | Refunds | Test Mode refund handling with immutable original collection history | Missing | 0.0 |
| G-21 | Notify | In-app and email notifications for request, success, reconciliation and refund | Missing | 0.0 |
| G-22 | History | Secure payment history for administrator and authorized client | Missing | 0.0 |
| G-23 | Receipts | Durable verified-payment event for Phase 16C without generating PDFs | Missing | 0.0 |
| G-24 | Security | Backend enforcement against unauthorized access, tampering, replay and secret leakage | Missing | 0.0 |

In-scope scored items: 28.  
Starting score sum: 4.0. Starting Phase 16B score: **14%**.

Genuine Razorpay Test Mode acceptance is required before any gateway item can be scored 1.0. Mocked provider tests can support implementation scores of 0.7 until actual Test Mode evidence exists.
