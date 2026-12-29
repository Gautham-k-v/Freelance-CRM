# Phase 16B recovery

Sanitized. Do not record credentials, tokens, original message bodies, original account emails, or private media.

## Current recovery point

- Branch: `feature/razorpay-payment-integration`
- Starting HEAD: `92a492a164d31c2064e3ede800e76b5928b6a3ac`
- Packages A–F implemented, tested and pushed
- Package G in progress: responsive payment lists verified; genuine Razorpay Test Mode still blocked
- Genuine Razorpay Test Mode: blocked until local secrets are configured
- Public webhook endpoint: not authorized
- `main` unchanged
- Production not deployed
- Phase 16C not started

## Resume

1. Confirm the feature branch and latest pushed commit.
2. Read `PHASE16B_SPEC.md`, `PHASE16B_AUDIT.md`, `PHASE16B_ARCHITECTURE.md`, `PHASE16B_CREDENTIALS.md` and this file.
3. Configure Test Mode secrets locally without pasting them into chat.
4. Restart local Edge Functions.
5. Run genuine Test Mode order, Checkout, verification, webhook and refund acceptance.
6. Do not merge, deploy, activate Live Mode, or start Phase 16C.
