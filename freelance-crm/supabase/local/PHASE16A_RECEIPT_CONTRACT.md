# Phase 16C receipt contract

Sanitized. Phase 16A preserves these requirements and does not generate payment receipts.

## Phase 16C requirements

- Server-generated payment receipt PDF after verified payment
- Automatic client download initiation
- Private receipt storage
- Authorized subsequent downloads
- Receipt email delivery
- Unique receipt numbering
- Duplicate receipt prevention
- Invoice and payment association
- Accurate remaining balance
- Recovery when automatic download is blocked
- Recovery when checkout is closed
- Separate original invoice and payment receipt records

Reuse Phase 15 receipt-delivery preparation: private `payment-receipts` storage, hashed receipt links, and PDF-only paths. Do not generate real payment receipts in Phase 16A.
