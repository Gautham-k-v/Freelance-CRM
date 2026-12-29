# Phase 16B official Razorpay documentation references

Sanitized. These notes record verified official behavior. They do not invent unsupported API features.

## References

- Orders create: https://razorpay.com/docs/api/orders/create
- Orders fetch by id: https://razorpay.com/docs/api/orders/fetch-with-id
- Orders fetch all, including `receipt` filter: https://razorpay.com/docs/api/orders/fetch-all
- Standard Checkout integration: https://razorpay.com/docs/payments/payment-gateway/web-integration/standard/integration-steps
- Standard Checkout build guide: https://razorpay.com/docs/payments/payment-gateway/web-integration/standard/build-integration
- Checkout script: `https://checkout.razorpay.com/v1/checkout.js`
- Payments fetch by id: https://razorpay.com/docs/api/payments/fetch-with-id
- Payments capture: https://razorpay.com/docs/api/payments/capture
- Capture settings: https://razorpay.com/docs/payments/payments/capture-settings
- Refunds: https://razorpay.com/docs/api/refunds
- Create a normal refund: https://razorpay.com/docs/api/refunds/create-normal
- Webhook setup: https://razorpay.com/docs/webhooks/setup-edit-payments
- Webhook validation: https://razorpay.com/docs/webhooks/validate-test
- Payment webhook payloads: https://razorpay.com/docs/webhooks/payloads/payments
- Payment methods: https://razorpay.com/docs/payments/payments/payment-methods

## Verified behavior used by this phase

- Test Mode keys use the `rzp_test_` prefix. Live Mode is out of scope.
- Orders are created with HTTP Basic Auth against `https://api.razorpay.com/v1/orders`.
- Order `amount` is an integer in currency subunits. INR uses paise. The documented INR minimum is 100 paise.
- Order `currency` is a 3-letter ISO code. This phase accepts INR only.
- Order `receipt` has a maximum length of 40 characters and must be unique. Duplicate receipt creation is rejected.
- Orders can be recovered after a lost create response by `GET /v1/orders?receipt=<receipt>`.
- Order statuses are `created`, `attempted` and `paid`. A paid order accepts no further payment. The order stays `paid` after a later refund.
- Checkout is loaded from the official script. Standard web integrations use the handler callback, not `callback_url`.
- Checkout success returns `razorpay_payment_id`, `razorpay_order_id` and `razorpay_signature`.
- Checkout signature is HMAC-SHA256 of `order_id|payment_id` using the key secret. Verification must use the server-stored order id.
- Payment statuses include `created`, `authorized`, `captured`, `refunded` and `failed`.
- Default capture settings auto-capture authorized payments. An authorized but uncaptured payment is not a completed collection.
- Captured payments can be fetched with `GET /v1/payments/:id`.
- Refunds are created only against captured payments with `POST /v1/payments/:id/refund`.
- Refund creation supports `X-Refund-Idempotency` with a minimum length of 10 characters. A 409 response can mean a previous refund request is still in progress.
- Webhook signatures use HMAC-SHA256 of the exact raw request body with the webhook secret and the `X-Razorpay-Signature` header.
- Official Checkout guidance says to use `x-razorpay-event-id` / `event.id` to skip duplicate webhook deliveries.
- Webhook endpoints must return 2XX. Official setup documents retries with exponential backoff for 24 hours.
- Documented payment webhook events include `payment.authorized`, `payment.captured`, `payment.failed` and `order.paid`. Refund events include `refund.created`, `refund.processed` and `refund.failed`.
- Dashboard webhook URLs must be publicly reachable HTTPS. Localhost is rejected.
- Checkout payment methods depend on the merchant account. Cards, netbanking, UPI, wallets and EMI are generally available; some methods require approval.

## Runtime choice

Supabase Edge Functions call the Razorpay HTTPS API directly. No separate backend is introduced. The Deno runtime can compute HMAC-SHA256 with Web Crypto.

## Local acceptance limits

Genuine webhook delivery from the Razorpay Dashboard requires a public HTTPS endpoint. This phase will not expose the local Supabase environment unless the user later authorizes a bounded public webhook path.
