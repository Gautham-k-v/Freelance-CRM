# Phase 15 — notification, email delivery and scheduled worker infrastructure

Sanitized. Do not record credentials, tokens, original message bodies, original account emails, or private media.

## Objective

Complete reliable in-app notifications, email delivery, scheduled reminders, durable background processing, delivery tracking, failure recovery and notification preferences across administrator, developer, client and employer roles.

Prepare reusable notification infrastructure for the mandatory upcoming Razorpay payment integration and automatic PDF receipts. Do not implement Razorpay Checkout, collect real money, or introduce Razorpay credentials during Phase 15.

Do not repeat completed authentication, messaging, meeting or visual design phases.

## Starting identities

- Repository: `Gautham-k-v/Freelance-CRM`
- Expected synchronized `develop` HEAD: `3932cd6f2419ac77518076a9a0d628ad92b08e83`
- Accepted Phase 14 feature HEAD: `34a994fbd314e158447eb7eaa65364c00fab9589`
- Phase 14 merge commit: `795d30968fb0bcd93bbb1db9f1010cc461f450c5`
- Expected `origin/main`: `7ba4755bf6b86525986d235c5947d92098eca237`
- PR `#9` is merged

Preserve subsequent legitimate authorized commits.

Feature branch: `feature/notification-delivery-workers`

## Required work

1. Audit existing notification infrastructure and produce an evidence-based baseline.
2. Document event coverage, recipients, channels, preferences and deduplication.
3. Complete the durable notification outbox with concurrency-safe claiming, retry, idempotency and recovery.
4. Complete the email worker with local Mailpit acceptance. Do not activate paid email services or send test mail to original users.
5. Complete scheduled reminders using authoritative timestamps and time zones.
6. Complete user-specific notification preferences, including mandatory security communications.
7. Complete notification UI across all four roles using the accepted design system.
8. Complete administrator-only delivery monitoring without exposing secrets or private conversation contents.
9. Persist Phase 16B and Phase 16C Razorpay and PDF receipt roadmap requirements and prepare reusable event/template/attachment infrastructure.
10. Verify security, runtime, database installation, original-data preservation and Phase 14 media-security independence.
11. Open a pull request targeting `develop`. Do not merge without explicit authorization.

## Constraints

- Do not modify `main`
- Do not deploy
- Do not activate paid services
- Do not start Phase 16
- Do not weaken Phase 14 meeting-media security
- Do not deliver the six original outbox records during disposable testing
- Do not send test emails to legitimate original users

## Mandatory upcoming roadmap

### Phase 16A

Complete remaining CRM business modules. Review user-timezone handling for reminders and correct it where required.

### Phase 16B

Razorpay payment integration.

- Administrator creates a payment request linked to client, project and invoice where applicable
- Client receives an in-app notification and email
- Client pays through Razorpay Checkout
- Server-side payment order creation and signature verification
- Authenticated Razorpay webhook processing
- Idempotent payment recording
- Automatic invoice and financial balance synchronization
- Payment failure, cancellation and refund handling

### Phase 16C

Automatic server-generated payment receipt PDF, automatic client download after verified payment, private receipt storage, authorized downloads, email delivery and financial synchronization.

- Generate a server-side payment receipt PDF after verified successful payment
- Automatically initiate client PDF download
- Retain the receipt in private storage
- Provide authorized receipt download from the client portal
- Email the receipt
- Prevent duplicate receipts
- Preserve the original invoice separately
- Handle interrupted checkout and blocked automatic downloads

### Phase 17

GitHub integration.

### Phase 17A

Final messaging, video-call and meeting completion, including physical devices, real-device testing, network recovery, accessibility and fresh acceptance scoring.

### Phase 18

Full CRM functional QA, end-to-end testing, security, UI, accessibility, error correction, regression testing and complete technical and user documentation.

### Phase 19

Production readiness, hosted email, scheduling, Razorpay live activation subject to authorization, public media infrastructure, TLS, TURN, monitoring, recovery and hosted acceptance.

### Phase 20

Final demo and portfolio preparation.
