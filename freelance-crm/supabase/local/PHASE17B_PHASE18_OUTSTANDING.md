# Phase 17B — Outstanding Items for Phase 18 & Phase 19

Sanitized. Consolidates every approved deferral and minor P3 item carried forward out of Phase 17B into Phase 18 (Comprehensive QA & Documentation) and Phase 19 (Hosted Production Release).

---

## 1. Phase 18 Queue (Comprehensive QA, Accessibility & Cleanup)

1. **`DEF-17A-08` (P3 — Approved Phase 18 Deferral):** `public.end_meeting_for_everyone(uuid)` leaves `meeting_participants.left_at = NULL` for remaining participants when host ends a meeting for everyone (zero security or R69 media-revocation impact; low-severity attendance-reporting hygiene fix).
2. **`DEF-17B-08` (P3 — Legacy Orphan Cleanup):** After explicit scope confirmation, remove the 6 unreferenced legacy files identified in `PHASE17B_ROUTE_INVENTORY.md` (`AdminModulePage.jsx`, `AdminMessagesPage.jsx`, `ClientMessagesPage.jsx`, `ConversationDesk.jsx`, `MobileNav.jsx`, `useMediaQuery.js`).
3. **Manual Screen-Reader Acceptance (Approved Phase 18 Deferral):** Manual VoiceOver (macOS) and NVDA (Windows) walkthrough across populated portals, forms, dialogs, and communication surfaces (automated `axe-core` `0` violations and keyboard/Escape already verified).
4. **Native Browser `200%` Zoom Acceptance (Approved Phase 18 Deferral):** Native OS/browser `200%` zoom reflow verification across populated dashboards, tables, and meeting surfaces.
5. **Startup `crm_connection_check` Console Noise (Informational P3):** Evaluate replacing or gating the intentional `404 PGRST205` `crm_connection_check` startup probe in `src/lib/supabase.js` so production/dev DevTools console logs stay 100% free of expected 404 noise.
6. **Phase 18 Final QA, User Guides & Release Documentation:** End-to-end QA sign-off package, operator runbooks, and final user documentation (`CRM-31` remaining `0.10`).

---

## 2. Phase 19 Queue (Hosted Production Release Blockers — Explicitly Deferred)

1. **Hosted Media Infrastructure (`P19-MED-01..08`):** Hosted LiveKit Server, TURN/STUN over TLS, WAN/cellular NAT media recovery, and multi-network physical acceptance (`C-09` remaining `0.30`).
2. **Hosted Razorpay Live Mode & Webhooks (`P19-PAY-01..08`):** Genuine provider webhook verification, reconciliation, refund/receipt lifecycle under Live Mode (currently disabled by design: `RAZORPAY_LIVE_MODE = false`).
3. **Hosted Email Delivery & Edge Functions:** Hosted Supabase deployment, production SMTP credentials, and `process-email-outbox` worker verification (`CRM-23`, `CRM-30`).
4. **Hosted Google OAuth & One-Tap Origins:** Production origin registration and end-to-end verification of Google OAuth + One-Tap (`M-12`, `M-13` remaining `0.20`).
5. **Genuine GitHub App Lifecycle (`R-25`, `R-26`):** Production GitHub App installation, webhook/permission revocation, and repository transfer acceptance (`CRM` GitHub remaining `0.20`).
6. **Attachment Malware Scanning:** Server-side AV/malware scanning pipeline for `project-files` and `message-attachments` before hosted public rollout.
7. **Local Supabase Wildcard Port Policy:** Review explicit approval for loopback-only local Supabase binding (`127.0.0.1:54321–54324`) or keep `supabase stop` operational discipline.

---

## 3. Items NOT Blocking Phase 17B Acceptance

- All `4/4` P1 defects (`DEF-17B-01`, `DEF-17B-02`, `DEF-17B-03`, `DEF-17B-09`) are **CLOSED & LIVE-VERIFIED**.
- All `4/4` P2 defects (`DEF-17B-04`, `DEF-17B-05`, `DEF-17B-06`, `DEF-17B-07`) are **CLOSED & LIVE-VERIFIED**.
- Zero P0 defects were found.
- Working-local `postgres` baseline is preserved byte-for-byte.
