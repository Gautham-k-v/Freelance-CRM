# Phase 17A requirement-to-evidence matrix

Sanitized. Do not record credentials, passwords, tokens, private keys, raw media credentials, or private acceptance data.

## Scoring rubric

Scores use the established rubric across all Phase 17A in-scope items:

- `1.0` = implemented and fully verified with current applicable evidence
- `0.7` = implemented with remaining acceptance gap (synthetic-only evidence, partial coverage, or minor defect)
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

## Starting matrix (before Phase 17A corrections and fresh testing)

Starting checkpoint: `develop` at `4def7bf436ab5397ac70ca584b4db0043852f4b9`, branch `feature/communication-platform-finalization`.

| ID | Dimension | Original ID(s) | Requirement description | Existing implementation | Previous acceptance evidence | Current acceptance evidence | Missing evidence | Known defect | Required correction | Score | Remaining limitation |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| C-01 | Messaging impl | P14 `#1–#7`, `#21–#27`, `#29`, `#40` | Direct, project, and group conversation model, role workspaces, authorship, and idempotency | `conversations`, `conversation_members`, `project_messages`, `conversation_messages`, `MessagingWorkspace.jsx`, `messagingApi.js` | Phase 14O 40/40 Option C; SQL 12/12, 9/9, 9/9 | Source audit complete | Fresh post-Phase 17 two-session browser verification | `MessagingWorkspace.jsx` `onReceipt` clears messages and flashes skeleton; `Hide presence` cannot toggle back; `retry()` skips pending attachment bind | Fix receipt refresh flicker, presence toggle, and failed-send retry handling | 0.7 | None after local fix |
| C-02 | Messaging runtime | P14 `#8–#13`, `#15–#18`, `#34–#36` | Realtime delivery, unread counts, receipts, typing, presence, pagination, reconnect recovery | `subscribeConversation`, private `messaging:<id>` channels, `recoverConversationMessages`, cursor pagination | Phase 14O two-session browser & 5/5 realtime SQL | Source audit complete | Fresh two-session live browser verification post-Phase 17 | `onReceipt` triggers full `loadThread()` blanking message list | Refresh receipts without clearing rendered messages | 0.7 | Receipt `postgres_changes` channel remains unfiltered (RLS enforced) |
| C-03 | Messaging runtime | P14 `#14`, `#33` | Private chat attachments: upload, magic-byte verify, download, expiry, revocation, safe filenames | `message-attachments` bucket, `verify-message-attachment` Edge Function, `messaging_attachment_ops.sql` | Phase 14O live upload/download & 8/8 SQL | Source audit complete | Fresh upload/download, unauthorized denial, and mobile attachment check | `downloadMessageAttachment` return error ignored in UI | Surface download errors via toast/banner | 0.7 | Malware scanning deferred to Phase 19; 60 s signed URL lifetime |
| C-04 | Messaging runtime | P14 `#31`, `#22–#23`; P14P `R23–R24` | Project reassignment, membership removal, group admin, history visibility boundary, held-open revocation | `messaging_group_management.sql`, 5 s `authorizeMessagingRealtime` check, `history_visible_from` | Phase 14O 9/9 group SQL & 19/19 HTTP | Source audit complete | Fresh project reassignment and held-open revocation check | None found in source | Run fresh runtime & browser revocation verification | 0.7 | Already-downloaded text cannot be remotely erased |
| C-05 | Voice calling | P14P `R12`, `R14–R18`, `UI-11–UI-12` | Direct voice call lifecycle: outgoing, incoming, accept, decline, cancel, busy, missed, timeout, end, cleanup | `call_sessions`, `MeetingHost.jsx`, `MeetingPrejoin.jsx`, `MeetingStage.jsx`, `meeting_platform_access.sql` | Phase 14P-FINAL synthetic browser & 41/41 runtime | Source audit complete | Fresh voice-call lifecycle + physical mic/speaker check | `MeetingHost.jsx` never resets `audioOnly` after call ends; `MeetingPrejoin` selected devices dropped; `toggleMute` lacks error handling | Reset `audioOnly` on end/cancel, pass prejoin devices, handle mute/device errors, guard track cleanup on unmount | 0.4 | Physical mic/speaker still unverified |
| C-06 | Video meetings | P14P `R13`, `R19–R22`, `R25–R28`, `UI-01–UI-10`, `UI-13–UI-16` | Instant/group/project video meetings, camera/mic toggles, screen share, device switching, grid/active-speaker/presenter, chat, capacity 8 | `MeetingStage.jsx`, `MeetingPanel.jsx`, `MeetingChat.jsx`, LiveKit `v1.14.1` + `livekit-client` `2.26.3` | Phase 14P-FINAL synthetic 1–8 participant & headed screen-share | Source audit complete | Fresh multi-session video, screen-share, and physical camera check | `toggleCamera` lacks error handling; newly subscribed audio misses selected `audiooutput` sink; prejoin device selection lost; `audioOnly` leak blocks subsequent video calls | Fix camera error handling, audiooutput propagation, prejoin device pass-through, and `audioOnly` reset | 0.4 | Physical camera & screen capture still unverified |
| C-07 | Video meetings | P14P `R29–R36`, `UI-17–UI-19`; P16A | Scheduled meetings, timezone handling, invitations, waiting room, admit/reject/cancel, lock, host/co-host transfer, end for everyone | `MeetingPanel.jsx`, `schedule_meeting`, `update_scheduled_meeting`, `cancel_meeting`, waiting room RPCs | Phase 14P-FINAL & 14/14 SQL | Source audit complete | Fresh waiting-room, host controls, multi-scheduled invite, and timezone check | `MeetingPanel.jsx` loads invitations only for the first scheduled meeting | Load invitations across all upcoming scheduled meetings | 0.7 | None after local fix |
| C-08 | Physical media | P14P `R49–R50`; P14P-O; P16A `D-04` | Physical microphone, physical speakers, physical camera, physical screen share on real devices | Local MacBook Air has FaceTime HD Camera, MacBook Air Mic & Speakers; LiveKit bound to loopback `127.0.0.1` | None (previous runs used synthetic Chromium devices only) | Hardware & network audited; not yet exercised on physical devices | Genuine physical mic, speaker, camera, screen share, and two-physical-device LAN test | Local LAN lacks trusted HTTPS & LAN-reachable signaling-gate proxy for remote device secure context | Design trusted local HTTPS architecture, get operator approval, execute manual two-device checklist | 0.0 | Requires operator participation and trusted local HTTPS approval |
| C-09 | Network reliability | P14 `#34`; P14P `R11`, `R16`, `R40–R42`, `R54` | Interruption, reconnect, missed messages, refresh, tab close, worker/LiveKit restart, stale state, duplicate prevention | `recoverConversationMessages`, LiveKit auto-reconnect, `meeting_media_commands`, reconciler, restart hold | Phase 14O & 14P-O restart race (`phase14p-o-b536c44b`) | Source audit complete | Fresh reconnect, worker restart, and media restart verification | None found in source | Run fresh controlled interruption, reconnect, and restart checks | 0.7 | Genuine WAN/mobile network conditions remain Phase 19 |
| C-10 | Meeting security | P14P `R04`, `R09–R10`, `R46`, `R48`, `R51`, `R53`, `R55`, `R61–R68`, `R70` | Role boundaries, private admin exclusion, token binding, no roomAdmin grants, webhook signature, waiting-room denial, rate limits, `/track` isolation | `issue-meeting-token`, `livekit-webhook`, RLS policies, opaque `mcs_` identity, `list_meeting_participant_labels` | Phase 14P-FINAL 41/41 runtime, 27/27 labels, 33/33 concurrency | Source audit complete | Fresh post-Phase 17 role & security regression across all 7 actor types | None found in source | Execute fresh security & privacy regression | 0.7 | Hosted TURN/TLS/WAF remain Phase 19 |
| C-11 | R69 enforcement | P14P `R52`, `R68`, `R69`; P14P-R69-FIX; P14P-O | Conditional 8000 ms revocation bound, signaling gate, reconciler, watchdog, supervisor, 4 triggers, 65 s restart hold, emergency `docker kill` | `ENFORCED_BOUND_MS = 8000`, `start-meeting-media-gate/reconciler/watchdog/supervisor.mjs`, 4 DB revoke triggers | Phase 14P-R69-FIX max observed 2743 ms; Phase 14P-O restart gate; Vitest 16/16 | Processes running, `ENFORCED_BOUND_MS = 8000`, 4 triggers installed | Fresh connected-media revocation across project/client/account/group/direct/meeting removal | None found in source | Execute fresh connected-media revocation matrix against running gate/watchdog | 0.7 | Conditional local bound only; simultaneous loss of worker+watchdog+supervisor outside model |
| C-12 | Responsive UI | P14U; P14V `V-01–V-12`; P14P `R44`, `UI-20`; P17 header | Populated communication UI across 10 widths (1920–320), shared design system, no overflow, touch targets, long names/text | Shared design tokens, responsive `.messaging-*` and `.meeting-*` CSS, Phase 17 header search fix | Phase 14V 6-width matrix; Phase 14P-FINAL 6 widths | Source audit complete | Populated 10-width (1920, 1600, 1440, 1366, 1280, 1024, 768, 390, 375, 320) browser check of all comm surfaces | Potential narrow-screen clipping/overflow on populated comm surfaces not yet checked at 1600/1366/390/375/320 | Inspect all populated comm surfaces at all 10 widths and fix defects | 0.7 | Native browser zoom remains separate manual check |
| C-13 | Accessibility | P14U; P14V `V-13`; P14P `R45`, `UI-21`; P18 | Keyboard nav, focus order, dialog focus restoration, accessible names, status announcements, axe checks | `Modal.jsx` focus trap/restore, `MeetingHost` incoming focus restore, ARIA labels/roles | Phase 14P-FINAL & 14V axe 0 violations on representative surfaces | Source audit complete | Fresh axe on populated comm surfaces + dialog focus restoration check | `MessagingWorkspace.jsx` `composerOpen` dialog does not restore focus to trigger on close | Restore focus when `composerOpen` closes; run fresh axe on populated comm surfaces | 0.4 | Manual screen-reader (VoiceOver/NVDA) remains Phase 18 unless manually executed |
| C-14 | Notifications | P15 event matrix; P14 `#30`; P14P `R32`, `R38–R39`; P16A timezone | Direct/project/group message, incoming/missed call, meeting invite/reminder/cancel notifications, preferences, dedupe, privacy, outbox isolation | `messaging_notifications.sql`, `meeting_notifications.sql`, `meeting_platform_followup.sql`, `deliver_meeting_reminders.py`, `phase15_notification_delivery.sql` | Phase 15 & 15A acceptance; Phase 14P reminder check | Source audit complete | Fresh end-to-end communication notification, preference mute, Mailpit fixture check, and reschedule/cancel check | `update_scheduled_meeting` resets reminder to pending but does not emit a reschedule notification (verify contract vs Phase 15 matrix) | Verify all communication events, preferences, dedupe, timezone, and outbox isolation; document or add reschedule notice only if contract requires | 0.7 | Hosted email delivery remains Phase 19 |
| C-15 | DB & baseline | P17 guards; P14P `R58–R60`; P16A | DB identity guards, pre-acceptance backup, fixture-only cleanup, original baseline fingerprint preservation, full regression | `run_phase17_database_guard_test.py`, disposable rollback scripts, pre-acceptance backup created | Phase 17 closure 408/408, Vitest 260/260, 307/307 disposable | Pre-acceptance backup created & verified; baseline fingerprints match | Fresh full Phase 17A regression across all SQL, concurrency, build, and secret-scan suites | None | Run full fresh regression & verify fingerprints after cleanup | 0.7 | None after fresh regression |

### Starting Phase 17A scores (before corrections and fresh testing)

| Dimension | Items | Starting Score |
| --- | --- | --- |
| Messaging implementation | C-01 | 0.7 / 1.0 (70.0%) |
| Messaging local runtime acceptance | C-02, C-03, C-04 | 2.1 / 3.0 (70.0%) |
| Voice calling | C-05 | 0.4 / 1.0 (40.0%) |
| Video meetings | C-06, C-07 | 1.1 / 2.0 (55.0%) |
| Physical media acceptance | C-08 | 0.0 / 1.0 (0.0%) |
| Network reliability | C-09 | 0.7 / 1.0 (70.0%) |
| Meeting security | C-10 | 0.7 / 1.0 (70.0%) |
| R69 conditional enforcement | C-11 | 0.7 / 1.0 (70.0%) |
| Responsive UI | C-12 | 0.7 / 1.0 (70.0%) |
| Accessibility | C-13 | 0.4 / 1.0 (40.0%) |
| Notification integration | C-14 | 0.7 / 1.0 (70.0%) |
| Database safeguards & baseline | C-15 | 0.7 / 1.0 (70.0%) |
| **Overall Phase 17A starting score** | **15 items** | **8.9 / 15.0 = 59.3%** |

This starting score reflects existing source implementation and prior Phase 14/14P/14U/14V/15/16A evidence before Phase 17A defect fixes, fresh connected-media runtime verification, and genuine physical-device acceptance.
