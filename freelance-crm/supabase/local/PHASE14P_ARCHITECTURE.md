# Phase 14P architecture

Sanitized. Do not record secrets, tokens, original message bodies, or original account emails here.

## Fresh audit

Accepted starting identities:

- Branch: `feature/advanced-meeting-platform` at `2200ce2c0d8fa9930f973da749472285897c6dec`
- `origin/develop`: same
- `origin/main`: `7ba4755bf6b86525986d235c5947d92098eca237`
- Vite, REST, Auth: HTTP 200
- No LiveKit container, no meeting tables, no meeting UI

Working-local data at audit:

- Auth users 8, Google identities 7, active 4, pending 4
- Leads 2 and 3, projects 1 and 2
- Project 1 client `38766705-2897-452f-8ae0-295ac6214872`, grant `projects:1`
- Project 2 developer assignment present in `project_assignments`
- Conversations 2, both project; direct 0; group 0
- Project messages 2, both on project 1; conversation messages 0
- Notifications 4, outbox 4
- Tracking profiles 0, tracking links 0
- Limiters: rate_limit_counters 10, registration_rate_limits 260, messaging_rate_limits 1, project_tracking_rate_limits 2

Existing reusable authorization:

- `messaging_account_ready()`, `can_access_conversation()`, `can_write_conversation()`
- Project access from current project relationships, not stored project-chat membership
- Direct access requires current membership and `messaging_direct_allowed()`
- Group access requires current membership
- Administrators can access project conversations; they do not automatically receive private direct or group membership
- Employers access only their own project conversations plus explicit direct/group membership
- Public `/track` loads a separate bundle and skips CRM fonts

Existing gaps:

- No call or meeting tables
- No media server
- No token issuer
- Messaging headers have no call controls
- App chunk is already 710.21 kB; public tracking chunk is 54.34 kB and must stay LiveKit-free

## Selected media plane

LiveKit self-hosted, local Docker, loopback only.

Pinned versions from official sources on 2026-12-28:

| Component | Version | Source |
| --- | --- | --- |
| LiveKit server | `v1.14.1` | GitHub release 2026-12-16 |
| `livekit-client` | `2.26.3` | npm |
| `@livekit/components-react` | `2.9.26` | npm; peer React `>=18`, `livekit-client` `^2.20.1` |
| `livekit-server-sdk` | `2.21.0` | npm; Deno-capable |

Server 1.14.0 added untrusted-input limits. Tokens must not rely on the removed `/rtc?publish=` parameter. Ordinary participant tokens set `canUpdateOwnMetadata` false unless a later requirement needs it.

React 19.3.1 satisfies the components peer range.

## Separation of duties

Supabase remains authoritative for identity, eligibility, conversation access, meeting metadata, invitations, waiting rooms, call state, notifications, audit, and media-administration commands.

LiveKit carries audio, video, screen share, subscriptions, transport, and connection quality. Room administration is performed only by the trusted backend.

LiveKit participant metadata is display-only. CRM authorization is rechecked on every token request and every privileged meeting RPC.

Raw media never enters Postgres or Supabase Realtime. Realtime may carry call-state and waiting-room rows after RLS.

## Data model

Opaque UUIDs for meetings, calls, invitations, waiting-room requests, connection sessions, webhook events, and media-admin commands.

`meetings`

- `id`, `conversation_id`, `room_name` unique opaque value
- `kind` in (`direct_call`, `project`, `group`, `scheduled`)
- `status` in (`scheduled`, `waiting`, `active`, `completed`, `cancelled`)
- `media_mode` in (`audio`, `video`)
- host, optional co-host, title, agenda, timezone, start/end, lock, waiting-room flag, screen-share policy, capacity default 8
- server timestamps

`meeting_participants`

- meeting, user, role (`host`, `cohost`, `participant`)
- admission state, joined/left, hand raised, removed flag
- unique active participant per meeting and user

`meeting_invitations`

- scheduled invitee, status (`pending`, `accepted`, `declined`, `revoked`)

`meeting_waiting_requests`

- requester, status (`pending`, `admitted`, `rejected`, `cancelled`, `expired`)

`call_sessions`

- direct-call lifecycle independent of media connection
- states: `ringing`, `accepted`, `declined`, `busy`, `cancelled`, `missed`, `ended`, `failed`
- caller, callee, meeting, timeout at, accepted device/session

`meeting_connection_sessions`

- binds one issued token identity to one authenticated account and one browser session
- LiveKit identity is this session UUID, not email or display name

`meeting_audit_events`, `meeting_webhook_events`, `meeting_media_commands`

- append-only audit
- webhook dedupe by LiveKit event id
- media commands: `requested`, `pending`, `confirmed`, `failed`

`meeting_notification_preferences` may reuse conversation mute where sufficient.

History visibility: a participant sees meeting history only if currently authorized for the conversation and the meeting started at or after their history-visible boundary. Newly added group members do not receive earlier meetings.

## Legal transitions

Meetings:

- `scheduled` → `waiting` | `active` | `cancelled`
- `waiting` → `active` | `cancelled` | `completed`
- `active` → `completed` | `cancelled`
- `completed` and `cancelled` are terminal

Direct calls:

- `ringing` → `accepted` | `declined` | `busy` | `cancelled` | `missed` | `failed`
- `accepted` → `ended` | `failed`
- all other states terminal

Clients cannot write these states directly. RPCs apply transitions under row locks.

## Token issuance

Trusted Edge Function `issue-meeting-token`:

1. Verify Supabase JWT and active eligible account.
2. Load meeting and conversation; require `can_access_conversation`.
3. Require admitted connection session; waiting users receive no token.
4. Enforce lock, capacity, invitation, and host media policy.
5. Mint a LiveKit token with TTL 60 seconds, `roomJoin` for that room only, identity = connection session UUID, `roomAdmin` false, `roomCreate` false, `roomRecord` false.
6. Set `canPublishSources` from meeting policy. Subscribe-only tokens set `canPublish` and `canPublishData` false.
7. Return token and `ws://127.0.0.1:7880` only to the authenticated caller. Do not store the JWT.

API key and secret stay in local Edge Function environment files that are not committed.

## Token revocation and residual access

Official public documentation still describes token revocation as a Cloud feature. Installed self-hosted LiveKit `v1.14.1` supports `token_revocation.enabled` and `RemoveParticipant.revokeTokenTs`. Local configuration enables revocation with an 11m10s revocation TTL. Removal sends an explicit cutoff so a previously issued join token is rejected while the revocation remains in memory.

Chosen self-hosted contract:

- Join TTL: 60 seconds
- Target: connected media removed within 5 seconds of a confirmed local `RemoveParticipant` or `DeleteRoom`
- Reconnect denial requires a successful `RemoveParticipant` with revocation enabled
- JWT expiry does not disconnect an already connected participant
- Compensating controls: mark the connection session revoked; deny replacement tokens; remove the participant; delete the room on meeting end; reconcile with webhooks, the media-admin outbox, and an independent reconciler
- Observed local removal latency is not a guaranteed bound
- If reconciliation does not run, an unauthorized established connection can persist beyond token expiration
- Production still lacks an authorized durable reconciler schedule

LiveKit also refreshes tokens for already connected clients. Refresh does not restore CRM authorization. Revocation still requires server-side removal. Local in-memory revocation is lost on LiveKit restart.

## Direct-call policy

- Only an authorized direct conversation may start a call
- One non-terminal call per conversation
- Simultaneous starts: the first committed ringing row wins; the later request joins that call or receives busy
- Cross-call: if both sides start at once, the earlier `created_at`, then lower call UUID, remains ringing; the other request is treated as accept of the winning call when the callee matches
- Multi-device: every eligible session of the callee may ring; the first successful accept binds `accepted_session_id`; other ringing UIs dismiss
- Timeout: server `timeout_at` default 45 seconds; a reconciliation function marks missed; browser timers only refresh UI
- Browser close does not itself end ringing; timeout and reconciliation do

## Group and scheduled policy

- Project or group conversation required
- Starter becomes host if currently authorized to write the conversation
- Capacity 8 simultaneous admitted participants
- Duplicate LiveKit identities are rejected by unique connection sessions
- Waiting room preferred: no token until admission
- Lock denies new admissions; already admitted reconnecting participants may rejoin only while still admitted, eligible, and within policy
- Host departure: if a co-host remains, transfer to the earliest co-host; otherwise transfer to the earliest remaining admitted participant; if none remain, complete the meeting
- Scheduled join window: 10 minutes before start through scheduled end, unless the host starts earlier

## Waiting room

Application waiting state issues no LiveKit credential. Direct token requests fail until `admitted`. Rejected and removed users cannot obtain tokens. Capacity is enforced in the admission transaction.

## Media administration recovery

Database commit and LiveKit RPC are not atomic. Privileged operations insert a `meeting_media_commands` row, attempt LiveKit, then confirm or fail. A local reconciler retries pending/failed commands with bounds. UI and audit distinguish requested, pending, confirmed, and failed. A failed removal is not reported as success.

## Notifications

Use existing `notifications` with privacy-safe titles such as "Incoming call" or "Meeting invitation". No tokens, agendas with secrets, or media URLs. Deep links stay inside role prefixes already enforced by `notificationHref`. Mute suppresses meeting notifications for that conversation. Closed browsers cannot ring like a telephone.

## Reminders

Durable reminder rows plus an explicitly invoked local worker. Phase 15 is not activated. Cancelled meetings suppress unsent reminders.

## Frontend loading

Meeting workspace and LiveKit load through dynamic import from authenticated messaging routes only. `main.jsx` public tracking path must not import meeting modules. Camera and microphone permission is requested only after start, accept, or join.

## Design

Meeting chrome uses existing tokens and buttons. The in-call stage may use a dark canvas. Incoming calls use a dedicated dialog, not a toast.

## Migration and rollback

Install order: schema, access/RPCs, notifications, then Edge Functions and local LiveKit. Rehearse on a disposable database cloned from working-local. Working-local rollback is forbidden. Reverse rollback drops meeting objects and restores prior grants. Meeting rows created after install would be lost on rollback.

## Scoring method

Defined in `PHASE14P_REQUIREMENT_MATRIX.md` before implementation. Weights stay fixed.
