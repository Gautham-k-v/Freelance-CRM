# Phase 17A -> Phase 18 / Phase 19 outstanding items

Sanitized. These items remain open after Phase 17A local & two-device physical acceptance and are explicitly **not** claimed as completed.

---

## 1. Carried into Phase 18 (Manual Accessibility, Lifecycle Hygiene & Cross-Module Audit)

### Accessibility (`C-13`, currently `0.7 / 1.0`)
- Manual screen-reader acceptance (VoiceOver on macOS, NVDA on Windows, or equivalent) across populated communication surfaces:
  - Conversation inbox, direct/project/group chat threads, attachment upload/download alerts
  - Incoming/outgoing voice call dialog, pre-join device preview, waiting room, active video stage, participants panel, meeting chat, and scheduled meeting dialog
- Native browser 200% zoom reflow inspection across populated communication surfaces (automated 10-width `1920–320` CSS pixel geometry checks and `axe-core` `0`-violation checks plus physical keyboard/Escape navigation passed in Phase 17A, but full WCAG / screen-reader / 200% zoom compliance is explicitly not claimed).
- Carry-over Phase 17 manual screen-reader checks on populated administrator GitHub project page and client development-activity page (also recorded in `PHASE18_OUTSTANDING.md`).

### Low-severity lifecycle / attendance-reporting hygiene (`DEF-17A-08`)
- `public.end_meeting_for_everyone(uuid)` currently marks `meetings.status = 'completed'`, sets `meetings.ended_at`, revokes all `meeting_connection_sessions`, and deletes the LiveKit room via R69, but leaves `meeting_participants.left_at = NULL` (and `admission_state = 'admitted'`) for participants present when the host ends the room for everyone.
- **No security, authorization, or R69 media impact**; follow-up SQL migration should stamp `meeting_participants.left_at = COALESCE(left_at, meeting_row.ended_at)` on bulk room termination and reporting queries should coalesce with `meetings.ended_at`.

### Optional additional physical coverage
- Optional 3rd physical device (mobile phone iOS/Android) real-hardware messaging, attachment download, and video/audio testing.
- Comprehensive cross-module CRM completion scoring (must not be derived by averaging historical phase scores).

---

## 2. Carried into Phase 19 (Hosted Production Readiness — strictly separate from local acceptance)

Local acceptance (`14.4 / 15.0 = 96.0%`) does **not** equal hosted production readiness. The following remain mandatory before production launch:

- **Hosted media & WAN/TURN (`C-09`, currently `0.7 / 1.0`)**:
  - Provision hosted LiveKit Cloud or dedicated production SFU with production TLS certificates and TURN/STUN relay servers for asymmetric NAT / corporate firewall / cellular WAN traversal.
  - Independently verify two-device audio/video/screen-share and network drop/reconnect over real WAN / cellular networks (including UDP vs TCP/TURN transport telemetry).
  - Deploy hosted R69 media reconciliation, watchdog, and fail-closed admission infrastructure appropriate to the hosted topology (preserving `ENFORCED_BOUND_MS = 8000` contract or documenting hosted SLA).
- **Hosted Supabase & Edge Functions**:
  - Deploy database migrations and Edge Functions (`issue-meeting-token`, `verify-message-attachment`, `reconcile-meeting-media`, `livekit-webhook`, notification/payment/GitHub workers) with production secrets, restricted `ALLOWED_ORIGINS`, and WAF/rate-limiting.
  - Configure production transactional email delivery (local Mailpit used in local dev; original 6 pending `email_outbox` records remain preserved locally).
- **Security & release gates**:
  - Malware scanning for uploaded chat/project attachments (out-of-scope `R80` locally; Phase 19).
  - Razorpay Live Mode activation (`P19-PAY-01` through `P19-PAY-08` preserved; Live Mode remains `false`).
  - Explicit production release approval before any merge to `main` or hosted deployment.
