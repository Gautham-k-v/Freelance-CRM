# Phase 17B — Outstanding Items for Phase 18 & Phase 19 (Reconciled)

Sanitized. Consolidates every approved deferral, newly surfaced reconciliation item, and minor P3 item carried forward out of Phase 17B into Phase 18 (Comprehensive QA & Documentation) and Phase 19 (Hosted Production Release).

---

## 1. Phase 18 Queue (Comprehensive QA, Accounting Policy Approvals, Accessibility & Cleanup)

1. **`DEF-17B-09` Structural Accounting Policy Decisions (Requires Explicit Approval):**
   - Decide whether PostgreSQL `invoices_before_save` should forbid `sent/paid -> void` while net recorded collections `> 0` (requiring refund or payment-void first), OR whether `/reports` should add a dedicated "Void-Invoice / Unallocated Collections" line.
   - Decide whether `invoicesApi.js:fetchRecordedInvoiceRevenueByMonth` should drop its pre-existing `.neq("invoice.status", "void")` filter to match `dashboardApi.js` / `reportsApi.js`.
   - Decide whether cross-month refund periods should display signed negative net cash collections (removing `Math.max(0, collected - refunded)`) plus explicit Gross Collections and Refunds cards.
2. **`DEF-17B-11` (P3 — Disabled Placeholder Control):** Draft invoices in `InvoiceRoster.jsx:91` render a permanently disabled `Delete` button (`"Invoice deletion is not available yet."`) while PostgreSQL `invoices_guard_delete()` allows draft deletion. Decide whether to implement draft deletion with confirmation modal or remove the placeholder button.
3. **`DEF-17A-08` (P3 — Approved Phase 18 Deferral):** `public.end_meeting_for_everyone(uuid)` leaves `meeting_participants.left_at = NULL` for remaining participants when host ends a meeting for everyone.
4. **`DEF-17B-08` (P3 — Legacy Orphan Cleanup):** Confirm scope and remove the 6 unreferenced legacy files (`AdminModulePage.jsx`, `AdminMessagesPage.jsx`, `ClientMessagesPage.jsx`, `ConversationDesk.jsx`, `MobileNav.jsx`, `useMediaQuery.js`).
5. **Manual Screen-Reader Acceptance (Approved Phase 18 Deferral):** Manual VoiceOver (macOS) and NVDA (Windows) walkthrough across populated portals, forms, dialogs, and communication surfaces.
6. **Native Browser `200%` Zoom Acceptance (Approved Phase 18 Deferral):** Native OS/browser `200%` zoom reflow verification across populated dashboards, tables, and meeting surfaces.
7. **Startup `crm_connection_check` Console Noise (Informational P3):** Evaluate replacing or gating the intentional `404 PGRST205` `crm_connection_check` startup probe in `src/lib/supabase.js`.
8. **Phase 18 Final QA, User Guides & Release Documentation:** End-to-end QA sign-off package, operator runbooks, and final user documentation.

---

## 2. Phase 19 Queue (Hosted Production Release Blockers — Explicitly Deferred)

1. **`DEF-17B-10` (P2 — Hosted Edge Function Bundling Blocker):** `supabase/functions/payment-receipt-worker/index.ts` overflows `sb-main`'s stack in local `supabase-edge-runtime-1.79.5` due to the 785 KB inline base64 `notoSansRegularFont.ts` module + `pdf-lib`/`fontkit`. Refactor font loading (e.g., private Storage asset or hosted Deno verification) and verify hosted `payment-receipt-worker` execution before hosted payment activation.
2. **Hosted Media Infrastructure (`P19-MED-01..08`):** Hosted LiveKit Server, TURN/STUN over TLS, WAN/cellular NAT media recovery, and multi-network physical acceptance.
3. **Hosted Razorpay Live Mode & Webhooks (`P19-PAY-01..08`):** Genuine provider Checkout, signed webhook verification, replay/out-of-order handling, reconciliation, and Live Mode activation (currently strictly OFF: `RAZORPAY_LIVE_MODE = false`).
4. **Hosted Email Delivery & Edge Functions:** Hosted Supabase deployment, production SMTP credentials, and `process-email-outbox` worker verification (`Actual Hosted Runtime Verification` is currently **`0.0%`**).
5. **Hosted Google OAuth & One-Tap Origins:** Production origin registration and end-to-end verification of Google OAuth + One-Tap (`M-12`, `M-13`).
6. **Genuine GitHub App Lifecycle (`R-25`, `R-26`):** Production GitHub App installation, live repo connect/sync/disconnect, webhook/permission revocation, and repository transfer acceptance.
7. **Attachment Malware Scanning:** Server-side AV/malware scanning pipeline for `project-files` and `message-attachments`.
8. **Local Supabase Wildcard Port Policy:** Review explicit approval for loopback-only local Supabase binding (`127.0.0.1:54321–54324`) or maintain `supabase stop` operational discipline.
