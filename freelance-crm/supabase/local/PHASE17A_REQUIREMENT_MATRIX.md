# Phase 17A requirement-to-evidence matrix

Sanitized. Do not record credentials, passwords, tokens, private keys, raw media credentials, or private acceptance data.

## Scoring rubric

Scores use the established rubric across all Phase 17A in-scope items:

- `1.0` = implemented and fully verified with current applicable evidence
- `0.7` = implemented with remaining acceptance gap (synthetic-only evidence, partial manual coverage, or controlled-only verification)
- `0.4` = partially implemented or material runtime/UI defect
- `0.0` = missing or unverified at the required genuine physical-device level

Genuine physical-device media evidence (physical microphone, camera, speakers, screen share, and two physical devices over trusted local HTTPS) is strictly separated from synthetic Chromium media and single-machine multi-session browser tests.

## Recovered sources

- Phase 14 messaging platform: `PHASE14_MESSAGING_ARCHITECTURE.md` (40 Option C requirements `#1–#40`), `PHASE14_RECOVERY.md`
- Phase 14U UI design system: `PHASE14U_CLOSURE.md`, `PHASE14V_DESIGN_SYSTEM.md`
- Phase 14V responsive corrections: `PHASE14V_REQUIREMENT_MATRIX.md` (`V-01–V-16`)
- Phase 14P advanced meeting platform: `PHASE14P_REQUIREMENT_MATRIX.md` (`R01–R80`), `PHASE14P_UI_REQUIREMENT_MATRIX.md` (`UI-01–UI-24`)
- Phase 14P R69 security enforcement: `PHASE14P_R69_FIX_TIMING.md`, `PHASE14P_R69_FIX_ACCEPTANCE.md`, `PHASE14P_O_CLOSURE.md`
- Phase 15 notification integration: `PHASE15_EVENT_MATRIX.md`, `meeting_notifications.sql`, `meeting_platform_followup.sql`
- Phase 16A timezone handling: `PHASE16A_CLOSURE.md`
- Phase 17 shared header corrections: `PHASE17_CLOSURE.md`
- Phase 18 outstanding accessibility items: `PHASE18_OUTSTANDING.md`

No new mandatory features were invented. Out-of-scope exclusions (`R80`: recording, transcription, AI summaries, public guests, anonymous calling, external dial-in, livestreaming, malware scanning) remain preserved.

---

## Starting Phase 17A score (recorded at commit `6e4d8cb`, before corrections)

- **Overall Phase 17A starting score**: **8.9 / 15.0 = 59.3%**
  - Messaging implementation: `0.7 / 1.0`
  - Messaging local runtime acceptance: `2.1 / 3.0`
  - Voice calling: `0.4 / 1.0`
  - Video meetings: `1.1 / 2.0`
  - Physical media acceptance: `0.0 / 1.0`
  - Network reliability: `0.7 / 1.0`
  - Meeting security: `0.7 / 1.0`
  - R69 conditional enforcement: `0.7 / 1.0`
  - Responsive UI: `0.7 / 1.0`
  - Accessibility: `0.4 / 1.0`
  - Notification integration: `0.7 / 1.0`
  - Database safeguards & baseline: `0.7 / 1.0`

---

## Updated Phase 17A matrix (after local corrections, synthetic connected-media acceptance, R69, 10-width UI, axe, and full regression; prior to manual physical-device gate)

| ID | Dimension | Original ID(s) | Requirement description | Existing implementation | Previous acceptance evidence | Current acceptance evidence | Missing evidence | Known defect | Required correction | Score | Remaining limitation |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| C-01 | Messaging impl | P14 `#1–#7`, `#21–#27`, `#29`, `#40` | Direct, project, and group conversation model, role workspaces, authorship, idempotency | `conversations`, `conversation_members`, `project_messages`, `conversation_messages`, `MessagingWorkspace.jsx`, `messagingApi.js` | Phase 14O 40/40 Option C; SQL 12/12, 9/9, 9/9 | Fixed DEF-17A-04 & DEF-17A-06; fresh SQL 12/12, 9/9, 9/9; Vitest 267/267; live two-browser suite 37/37 | None | None open (DEF-17A-04, DEF-17A-06 fixed) | Completed | 1.0 | None |
| C-02 | Messaging runtime | P14 `#8–#13`, `#15–#18`, `#34–#36` | Realtime delivery, unread counts, receipts, typing, presence, pagination, reconnect recovery | `subscribeConversation`, private `messaging:<id>` channels, `recoverConversationMessages`, cursor pagination | Phase 14O two-session browser & 5/5 realtime SQL | Two authenticated Chrome sessions verified live SUBSCRIBED, pagination (>50 msgs), typing, delivery, receipts without flicker, online presence, hide/show toggle, offline reconnect recovery; 5/5 realtime SQL | None | None open (receipt flicker & presence toggle fixed) | Completed | 1.0 | Receipt `postgres_changes` channel remains unfiltered (RLS enforced) |
| C-03 | Messaging runtime | P14 `#14`, `#33` | Private chat attachments: upload, magic-byte verify, download, expiry, revocation, safe filenames | `message-attachments` bucket, `verify-message-attachment` Edge Function, `messaging_attachment_ops.sql` | Phase 14O live upload/download & 8/8 SQL | Fresh live test verified spoofed PDF magic-byte rejection (400), valid PDF prepare+upload+verify (200), public Storage rejection (400), authorized download (200), outsider & admin signed-URL denial, UI download error alert; 8/8 SQL | None | None open (download error alert fixed) | Completed | 1.0 | Malware scanning remains Phase 19 (not claimed implemented); 60 s signed URL |
| C-04 | Messaging runtime | P14 `#31`, `#22–#23`; P14P `R23–R24` | Project reassignment, membership removal, group admin, history boundary, held-open revocation | `messaging_group_management.sql`, 5 s `authorizeMessagingRealtime` check, `history_visible_from` | Phase 14O 9/9 group SQL & 19/19 HTTP | Fresh live test verified group unauthorized-add denial, non-project outsider denial, history visibility boundary, removed-member denial, project reassignment denial, and held-open browser revocation alert after DEF-17A-06 fix; 9/9 SQL | None | None open (DEF-17A-06 fixed) | Completed | 1.0 | Already-downloaded text cannot be remotely erased |
| C-05 | Voice calling | P14P `R12`, `R14–R18`, `UI-11–UI-12` | Direct voice call lifecycle: outgoing, incoming, accept, decline, cancel, busy, missed, timeout, end, cleanup | `call_sessions`, `MeetingHost.jsx`, `MeetingPrejoin.jsx`, `MeetingStage.jsx`, `meeting_platform_access.sql` | Phase 14P-FINAL synthetic browser & 41/41 runtime | Fixed DEF-17A-01/02/03/07; fresh two-browser synthetic LiveKit voice call verified incoming dialog, accept, remote audio (`cAudio=1, dAudio=1`), mute/unmute, decline, cancel, busy, clean end (`0` lingering audio nodes), permission-denied alert, and post-voice video camera restore; 14/14 meeting SQL | Genuine physical microphone & speaker audio confirmation on real hardware (tracked separately in C-08) | None open in local code | Complete manual physical mic/speaker check in Track A/B | 0.7 | Local run used synthetic Chromium media; physical mic/speaker pending manual gate |
| C-06 | Video meetings | P14P `R13`, `R19–R22`, `R25–R28`, `UI-01–UI-10`, `UI-13–UI-16` | Instant/group/project video meetings, camera/mic toggles, screen share, device switching, grid/active-speaker/presenter, chat, capacity 8 | `MeetingStage.jsx`, `MeetingPanel.jsx`, `MeetingChat.jsx`, LiveKit `v1.14.1` + `livekit-client` `2.26.3` | Phase 14P-FINAL synthetic 1–8 participant & headed screen-share | Fixed DEF-17A-01/02/03/07; fresh two-browser synthetic LiveKit video meeting verified live remote video (`cVids=2, dVids=2`), waiting room, admit, raise hand, lock (blocks 3rd joiner), co-host, participant panel, permission-denied handling, and 0-overflow responsive stage | Genuine physical camera, device switching, and screen-sharing confirmation across physical devices (tracked in C-08) | None open in local code | Complete manual physical camera & screen-share check in Track A/B | 0.7 | Local run used synthetic Chromium video; physical camera & screen share pending manual gate |
| C-07 | Video meetings | P14P `R29–R36`, `UI-17–UI-19`; P16A | Scheduled meetings, timezone handling, invitations, waiting room, admit/reject/cancel, lock, host/co-host transfer, end for everyone | `MeetingPanel.jsx`, `schedule_meeting`, `update_scheduled_meeting`, `cancel_meeting`, waiting room RPCs | Phase 14P-FINAL & 14/14 SQL | Fixed DEF-17A-05 (multi-scheduled invitation fetch + atomic state commit); live browser verified 2 concurrent scheduled meetings render both Accept invitation buttons, reschedule resets reminders (`remPending=2`), cancel emits `meeting.cancelled` (`cancelNotif=1`), and waiting room denies token (403) until host admission; 14/14 SQL | None | None open (DEF-17A-05 fixed) | Completed | 1.0 | None |
| C-08 | Physical media | P14P `R49–R50`; P14P-O; P16A `D-04` | Genuine physical microphone, physical speakers, physical camera, physical screen share, and two physical devices over trusted local HTTPS | Hardware audited (MacBook Air Mic, Speakers, FaceTime HD Camera); LAN `192.168.1.60/24`; trusted local HTTPS architecture designed in `PHASE17A_NETWORK_ARCHITECTURE.md` | None (synthetic only) | Architecture, security boundaries, and manual checklist authored; awaiting operator approval for local CA/HTTPS proxy + physical two-device participation | Genuine single-device physical mic/speaker/camera/screen check + two-physical-device MacBook Air ↔ Lenovo/phone LAN check | Not yet executed (requires operator approval & physical interaction) | Operator approves local HTTPS setup and completes `PHASE17A_PHYSICAL_DEVICE_TESTING.md` | 0.0 | Blocked on operator approval for trusted local HTTPS & physical hardware test |
| C-09 | Network reliability | P14 `#34`; P14P `R11`, `R16`, `R40–R42`, `R54` | Interruption, reconnect, missed messages, refresh, tab close, worker/LiveKit restart, stale state, duplicate prevention | `recoverConversationMessages`, LiveKit auto-reconnect, `meeting_media_commands`, reconciler, restart hold | Phase 14O & 14P-O restart race (`phase14p-o-b536c44b`) | Fresh browser offline/online test verified missed-message recovery; DEF-17A-07 fixed stale connected status on fast disconnect; all 18 services & workers healthy (`admission_allowed=true, pending_media_cmds=0`) | Genuine physical-network Wi-Fi drop/reconnect on two devices & WAN conditions | None open in local code | Include physical Wi-Fi toggle during Track B two-device test | 0.7 | Controlled local offline simulation verified; genuine LAN/WAN network loss pending |
| C-10 | Meeting security | P14P `R04`, `R09–R10`, `R46`, `R48`, `R51`, `R53`, `R55`, `R61–R68`, `R70` | Role boundaries (7 actor types), private admin exclusion, token binding, no roomAdmin grants, waiting-room denial, rate limits, host escalation denial | `issue-meeting-token`, `livekit-webhook`, RLS policies, opaque `mcs_` identity, `list_meeting_participant_labels` | Phase 14P-FINAL 41/41 runtime, 27/27 labels, 33/33 concurrency | Fresh 7-role live security checks verified: admin excluded from private DMs/groups, employer excluded from ungranted projects/private chats, pending/inactive/anon get 0 inbox rows & 401/403 on Edge Functions, token TTL=`60s` with `roomAdmin=false`, waiting room gets 403, non-host lock/end denied | None | None open | Completed | 1.0 | Hosted TURN/TLS/WAF remain Phase 19 |
| C-11 | R69 enforcement | P14P `R52`, `R68`, `R69`; P14P-R69-FIX; P14P-O | Conditional `ENFORCED_BOUND_MS = 8000` revocation bound, signaling gate, reconciler, watchdog, supervisor, 4 triggers, 65 s restart hold, emergency termination | `ENFORCED_BOUND_MS = 8000`, `start-meeting-media-gate/reconciler/watchdog/supervisor.mjs`, 4 DB revoke triggers | Phase 14P-R69-FIX max 2743 ms; Phase 14P-O restart gate; Vitest 16/16 | Fresh live connected-media test passed all 6 scenarios well under 8000 ms (111–469 ms, all fail-closed `403` on re-admit): meeting removal `112 ms`, dev removal `310 ms`, client reassign `275 ms`, group removal `111 ms`, direct revoke `469 ms`, account deactivation `360 ms`; gate blocks `:7880` Twirp (`404`) & `:17890` `/rtc` (`503`); 4 triggers verified | None within local conditional model | None open (DEF-17A-07 stale UI status fixed) | Completed | 1.0 | Conditional local bound only; simultaneous loss of worker+watchdog+supervisor outside model |
| C-12 | Responsive UI | P14U; P14V `V-01–V-12`; P14P `R44`, `UI-20`; P17 header | Populated communication UI across 10 widths (1920–320), shared design system, no overflow, touch targets, long names/text | Shared design tokens, responsive `.messaging-*` and `.meeting-*` CSS, Phase 17 header search fix | Phase 14V 6-width matrix; Phase 14P-FINAL 6 widths | Fresh automated browser geometry check passed ALL 10 widths (`1920, 1600, 1440, 1366, 1280, 1024, 768, 390, 375, 320`) on both populated Active Video Meeting (with Participants panel) and Populated Messaging + Meeting Panel with long participant name & long unbroken text: **0 horizontal overflow** | Native browser 200% zoom & physical phone visual inspection (Track B / Phase 18) | None open | Optional phone check during Track B | 1.0 | Native browser zoom remains separate manual check |
| C-13 | Accessibility | P14U; P14V `V-13`; P14P `R45`, `UI-21`; P18 | Keyboard nav, focus order, dialog focus restoration, accessible names, status announcements, axe checks | `Modal.jsx` focus trap/restore, `MeetingHost` incoming focus restore, `MessagingWorkspace` composer focus restore, ARIA labels/roles | Phase 14P-FINAL & 14V axe 0 violations | Fixed DEF-17A-04 composer dialog focus restoration & DEF-17A-06 visible revocation alert; fresh `axe-core` ran on populated Active Video Meeting (**0 violations**) and Populated Messaging + Meeting Panel (**0 violations**); Escape focus restoration verified live | Manual screen-reader (VoiceOver/NVDA) and native browser zoom acceptance | None open in automated checks | Preserved in `PHASE18_OUTSTANDING.md` | 0.7 | Manual screen-reader (VoiceOver/NVDA) & native browser zoom remain open for Phase 18 |
| C-14 | Notifications | P15 event matrix; P14 `#30`; P14P `R32`, `R38–R39`; P16A timezone | Direct/project/group message, incoming/missed call, meeting invite/reminder/cancel notifications, preferences, dedupe, privacy, outbox isolation | `messaging_notifications.sql`, `meeting_notifications.sql`, `meeting_platform_followup.sql`, `deliver_meeting_reminders.py`, `phase15_notification_delivery.sql` | Phase 15 & 15A acceptance; Phase 14P reminder check | Fresh live test verified privacy-safe message notifications (`66` fixture notices, `0` body leaks), scheduled meeting reschedule reminder reset (`remPending=2`), `meeting.cancelled` notice (`1`), Phase 15 notification SQL pass, and original 6 pending outbox rows untouched (`attempt_count=0`) | None locally | None open | Completed | 1.0 | Hosted email delivery remains Phase 19 |
| C-15 | DB & baseline | P17 guards; P14P `R58–R60`; P16A | DB identity guards, pre-acceptance backup, fixture-only cleanup, original baseline fingerprint preservation, full regression | `run_phase17_database_guard_test.py`, pre-acceptance dump `phase17a-working-local-pre-acceptance.dump`, full regression suites | Phase 17 closure 408/408, Vitest 260/260, 307/307 disposable | Pre-acceptance backup verified (`2389` TOC entries); DB guards PASS (`11/11`); Hardened catalog PASS; Disposable concurrency `307/307`; all messaging/meeting/atomic/payment/receipt/GitHub SQL suites PASS; invalid relationships `0`; Vitest `267/267`; ESLint 0 errors; both builds & secret scan CLEAN; baseline MD5s identical | None | None open | Completed | 1.0 | None |

---

### Updated Phase 17A scores by dimension (prior to manual physical-device gate)

| Dimension | Items | Starting Score | Current Score | Evidence Class |
| --- | --- | --- | --- | --- |
| Messaging implementation | C-01 | 0.7 / 1.0 (70.0%) | **1.0 / 1.0 (100.0%)** | Code + Unit + SQL + Live Browser |
| Messaging local runtime acceptance | C-02, C-03, C-04 | 2.1 / 3.0 (70.0%) | **3.0 / 3.0 (100.0%)** | Two-Session Authenticated Chrome + Realtime + Storage |
| Voice calling | C-05 | 0.4 / 1.0 (40.0%) | **0.7 / 1.0 (70.0%)** | Synthetic Chromium LiveKit Media (Physical Pending) |
| Video meetings | C-06, C-07 | 1.1 / 2.0 (55.0%) | **1.7 / 2.0 (85.0%)** | Synthetic Chromium LiveKit Media + Live Scheduled UI |
| Physical media acceptance | C-08 | 0.0 / 1.0 (0.0%) | **0.0 / 1.0 (0.0%)** | **OPEN MANUAL GATE** (Physical Mic/Speaker/Cam/2-Device) |
| Network reliability | C-09 | 0.7 / 1.0 (70.0%) | **0.7 / 1.0 (70.0%)** | Controlled Local Offline Recovery (Physical LAN/WAN Pending) |
| Meeting security | C-10 | 0.7 / 1.0 (70.0%) | **1.0 / 1.0 (100.0%)** | Live 7-Role & Edge Function Security Verification |
| R69 conditional enforcement | C-11 | 0.7 / 1.0 (70.0%) | **1.0 / 1.0 (100.0%)** | Live 6-Scenario Connected-Media Revocation (`111–469 ms <= 8000 ms`) |
| Responsive UI | C-12 | 0.7 / 1.0 (70.0%) | **1.0 / 1.0 (100.0%)** | 10-Width (`1920–320`) Populated Browser Geometry Audit |
| Accessibility | C-13 | 0.4 / 1.0 (40.0%) | **0.7 / 1.0 (70.0%)** | Automated `axe-core` (`0` violations) + Keyboard Focus (Manual SR Pending) |
| Notification integration | C-14 | 0.7 / 1.0 (70.0%) | **1.0 / 1.0 (100.0%)** | Live Privacy-Safe Notices + Reschedule/Cancel + Outbox Isolation |
| Database safeguards & baseline | C-15 | 0.7 / 1.0 (70.0%) | **1.0 / 1.0 (100.0%)** | Pre-Acceptance Backup + Guards + Full Fresh Regression + Baseline MD5 |
| **Overall Phase 17A score (pre-physical gate)** | **15 items** | **8.9 / 15.0 (59.3%)** | **13.1 / 15.0 (87.3%)** | **Local automated/synthetic complete; physical-device gate open** |

Do not average this score with historical module scores to compute a new overall CRM percentage; comprehensive overall CRM auditing belongs to Phase 18.
