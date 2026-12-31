# Phase 16C acceptance checkpoint

Sanitized. Do not record credentials, tokens, original message bodies, original account emails, raw webhook payloads, or disposable login passwords.

## Result

Phase 16C is not fully accepted. Genuine Test Mode Checkout for `PR-2026-0080` recorded one ₹75 collection and receipt `RCT-2026-0008`. The browser download defect that returned `http://kong:8000` signed URLs has been repaired. Remaining Phase 16C gates are still open. Genuine Razorpay webhook acceptance remains a Phase 19 production release blocker.

## Starting identities

- Local and remote `develop`: `e58f554b548fd619188e44fba34c6886d0bef79b`
- `origin/main`: `7ba4755bf6b86525986d235c5947d92098eca237`
- PR `#12`: merged
- Accepted Phase 16B feature HEAD: `d8a4291b38538688375e3cf023825c4c4eddddc1`
- Phase 16B score: **87.1%**
- Temporary public tunnel and proxy: stopped
- Live Mode activation: disabled

## Genuine payment preservation

- Payment request `PR-2026-0080`: recorded, ₹75.00
- Invoice `INV-2026-0110`: total ₹125.00, collected ₹75.00, outstanding ₹50.00
- Captured payment: `pay_UIYneZIPtQXtw5`, Razorpay status captured, 7500 paise
- Exactly one collection, one order, and one receipt identity
- Receipt `RCT-2026-0008` remains generated
- No second provider payment was initiated during the download repair

## Download defect

Root cause: `payment-receipt-download` created signed URLs with the Edge runtime `SUPABASE_URL`, which resolves to the internal Docker origin `http://kong:8000`. The portal then opened that URL in a new tab and reported that download had started without retrieving the PDF.

Repair: signed URLs keep the same path, token, and 60-second expiry, but the origin is rewritten to the configured browser-reachable `PUBLIC_SUPABASE_URL`. The portal fetches the PDF bytes and starts a file download. Unexpected origins are rejected.

Verified after the repair:

- Automatic Chrome download event for `RCT-2026-0008.pdf`
- Client history re-download
- Administrator download of the same receipt
- Matching SHA-256 `4db2d3a3dae15736bea67c941dd20a0c16a8eb5b6fa9e1cd5f28021228787ea3`
- Mailpit attachment `RCT-2026-0008.pdf` with the same hash

## Remaining work

Refund preservation, breakpoint sweep, disposable rollback/reinstall, full regression, fixture cleanup, and the Phase 16C pull request remain outstanding. Phase 16C is not complete.
