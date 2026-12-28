# Phase 14P threat model

Sanitized. No secrets or private meeting content.

## Assets

- Meeting metadata, invitations, agendas, participant lists
- Call state and history
- LiveKit API secret and webhook signing key
- Short-lived room tokens
- Audio, video, and screen-share streams
- Existing CRM records and public tracking isolation

## Actors

- Active admin, developer, client, employer
- Pending, rejected, inactive, incomplete, anonymous
- Removed group member, revoked project participant
- Network attacker on the local machine
- Forged webhook sender

## Trust boundaries

1. Browser to Vite
2. Browser to Supabase Auth/REST/Realtime
3. Browser to local LiveKit signaling and media
4. Edge Function to Postgres
5. Edge Function to LiveKit Room Service
6. LiveKit webhook to Edge Function
7. Public `/track` versus authenticated CRM

## Threats and controls

| Threat | Control |
| --- | --- |
| Unauthenticated join | Token endpoint requires a valid session and active profile |
| Cross-conversation join | Meeting is bound to one conversation; `can_access_conversation` is required |
| Admin reads private DM meetings | Admin role alone does not grant direct or group meeting access |
| Employer joins unrelated meetings | Employer project rule plus explicit membership |
| Waiting-room bypass | No token until admission |
| Token theft from storage or URL | Token kept in memory; never written to storage, query strings, or tables |
| Client-selected room or identity | Server chooses room and connection-session identity |
| Privilege escalation in token | `roomAdmin`, `roomCreate`, `roomRecord` denied to ordinary tokens |
| Stale token reuse after removal | Session revoked, participant removed, replacement token denied, 60s TTL residual documented |
| RLS assumed to drop media | Explicit LiveKit removal and reconciliation |
| Forged webhook | Official signature verification over raw body; reject otherwise |
| Duplicate or late webhook | Event-id dedupe; terminal states ignore stale events |
| Spoofed duration or attendance | Server timestamps and webhook/session records |
| Notification leakage | Generic previews; recipient isolation; mute |
| Public tracking leakage | Separate bundle; no meeting APIs or LiveKit |
| Secret commit | Local env files gitignored; templates only |
| Local media exposure | Bind LiveKit to loopback; do not publish ports publicly |
| Capacity exhaustion | Per-meeting capacity 8; per-user rate limits; unique connection sessions |
| Screen-share without consent | Browser native prompt only |
| Host remotely enabling camera | Not implemented; host may mute/restrict publication only |
| XSS in titles or names | Render as text; no HTML injection |

## Residual risks

- Self-hosted LiveKit cannot revoke an already issued JWT. Residual reconnect window equals remaining token TTL, designed as at most 60 seconds.
- Already downloaded media cannot be remotely erased.
- Browser or OS may keep a capture indicator until tracks stop.
- Closed-browser incoming calls are not native telephony.
- Local capacity evidence is not enterprise scale.
- Transport encryption is not end-to-end encryption.
