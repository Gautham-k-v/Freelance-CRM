# Phase 14P master specification

Complete Option C Advanced Meeting Platform requirements. This document is sufficient for recovery without chat history. It does not authorize production deployment, paid services, or merge into `develop`.

## Authorization

Implement a secure voice calling, video calling, screen-sharing, and meeting-management platform in the existing Freelance CRM.

Execute Phase 14P-A through Phase 14P-M autonomously.

Do not invent unsupported requirements, SDK capabilities, or acceptance evidence.

Do not merge the final pull request without separate explicit authorization.

Do not modify `main`. Do not deploy to production. Do not start Phase 15.

## Starting baseline

- Repository: `Gautham-k-v/Freelance-CRM`
- Feature branch: `feature/advanced-meeting-platform`
- Accepted `develop`: `2200ce2c0d8fa9930f973da749472285897c6dec`
- Phase 14U merge: `61b3efbce34879df66b4fcf54ec5866246ed1f71`
- Phase 14U feature HEAD: `fbd1d4aab612546598c5d2766847ba2a653bd3ca`
- Phase 14 messaging merge: `84e6385a12ed4c438c324c3b3fd891aa507e858f`
- `origin/main`: `7ba4755bf6b86525986d235c5947d92098eca237`
- PR #7 and PR #8 merged into `develop`

Preserve working-local original data:

- 8 Auth users, 7 Google identities, 4 active accounts, 4 pending approval accounts
- Leads 2 and 3, projects 1 and 2
- 2 structural project conversations
- 2 legitimate project messages, both on project 1
- 4 notifications, 4 outbox rows
- Original project 1 client and `projects:1` grant
- Original project 2 developer assignment
- Existing lifecycle, tracking, messaging, limiter records, and unrelated untracked files

Use disposable fixtures. Do not restore obsolete historical counts.

## Feature scope

Direct calling: one-to-one voice and video, incoming and outgoing interfaces, accept, decline, cancel, busy, missed, timeout, end, duration, audio-only.

Group meetings: project and authorized custom-group meetings, multiple participants, grid, active speaker, participant list, join/leave, host and co-host, raise hand, participant status, reconnection.

Collaboration: screen and supported window sharing, camera/microphone/speaker selection, mute, camera toggle, conversation chat during meetings, presenter layout, thumbnails.

Scheduling: title, agenda, start/end, time zone, authorized invitations, edit, cancel, upcoming, reminders, history, invitation accept/decline.

Advanced management: waiting rooms, admission, rejection, lock, removal, screen-share permission, host transfer, co-host assignment, end for everyone, network diagnostics, adaptive quality, secure lifecycle, durable media-administration recovery.

Exclusions: recording, transcription, AI summaries, telephone dial-in, livestreaming, public guest links, anonymous participation, unrestricted global calling, end-to-end encryption, external email or mobile push activation.

Do not claim transport encryption is end-to-end encryption.

## Design system

Use the accepted Phase 14U light indigo system and semantic tokens. Reuse Button, PrimaryButton, Modal, PageHeader, StatusBadge, EmptyState, ErrorState, Skeleton, ToastProvider, SearchInput, FilterDropdown, and existing role shells.

A dark media canvas is allowed for video. Surrounding controls stay in the CRM system. Incoming calls need dedicated actionable interfaces. Shared toasts are only for authoritative operation outcomes.

## Git policy

For every independently verifiable feature: implement, test, review, Conventional Commit, push immediately, verify local/remote HEAD equality, update recovery, continue.

Never commit LiveKit secrets, service-role credentials, room tokens, TURN credentials, private meeting data, backups, session state, private media, or real credentials.

Do not force-push or rewrite accepted history.

## Architecture

Supabase is authoritative for account and conversation authorization, meeting metadata, invitations, waiting-room state, call state, notifications, audit, application lifecycle, and media-administration commands.

LiveKit is the media plane for audio, video, screen share, subscriptions, transport, connection quality, and room participant administration.

Do not send raw media through Supabase Realtime or database tables. Do not treat LiveKit metadata as CRM authorization.

Preferred stack: local self-hosted LiveKit. No paid services. No public exposure of local media services.

## Security contract

Every operation requires current account eligibility. Authentication alone is insufficient.

Project meetings follow current project relationships. Direct calls require a currently authorized direct conversation. Group meetings require current membership. Invitations do not override conversation authorization. Administrators do not automatically join private direct or group meetings. Employers do not gain unrelated meeting access. Meeting membership does not grant unrelated CRM access.

Enforce authorization at database, RPC, trusted backend, token issuance, room administration, waiting room, search, notifications, history, and reconnection.

Public tracking must never grant meetings, invitations, participants, titles, agendas, call history, media, tokens, or presence. Do not load LiveKit on `/track`.

Active media revocation: future tokens, metadata, and operations fail; connected participants are removed; publication and subscription stop; reconnection is denied; previously issued tokens must not permit indefinite unauthorized rejoining. Database RLS does not terminate a LiveKit connection. Token expiry does not disconnect an already connected participant. Removing a participant does not by itself invalidate every previously issued self-hosted token.

Define and measure a revocation target and residual-access bound. If infrastructure cannot meet the contract, report a blocker.

## Subphases

### 14P-A Architecture and audit

Inspect messaging, membership, lifecycle, notifications, rate limits, Edge Functions, React architecture, Realtime, project helpers, four-role workspaces, design tokens, Git/deploy config, Docker, and test conventions.

Evaluate and pin supported LiveKit versions from official documentation.

Produce architecture, threat model, role-access matrix, meeting and call state diagrams, requirement matrix, migration and rollback plans, infrastructure inventory, token design, and media-server recovery design.

Establish a fresh evidence-based baseline. Persist this specification. Commit and push.

### 14P-B Database and meeting authorization

Normalized meetings, participants, invitations, waiting-room requests, call sessions, connection sessions, audit events, notification preferences, webhook deduplication, and media-administration outbox.

Opaque IDs, unique room IDs, conversation association, server-controlled identities, legal lifecycle states, foreign keys, indexes, transactional operations, idempotency, bounded participants, concurrency-safe transitions, server timestamps.

Meeting states: scheduled, waiting, active, completed, cancelled.

Direct-call states: ringing, accepted, declined, busy, cancelled, missed, ended, failed.

Prevent terminal-state reopen. No arbitrary client transitions. Least privilege, RLS, reviewed PUBLIC EXECUTE, SECURITY DEFINER search_path. Prevent spoofing. Bounded history pagination. Migration and reverse rollback. Disposable install before working-local. Do not destructively roll back working-local.

### 14P-C LiveKit infrastructure

Isolated local Docker, pinned versions, sanitized templates, no committed secrets, no public exposure.

Verify health, signaling, browser connectivity, media transport, local ICE, ports, secure context, restart.

Trusted token endpoint: session, eligibility, conversation authorization, lifecycle, invitation/admission, capacity, lock, host media permissions, narrowly scoped credentials, short TTL, identity bound to account and connection session, no arbitrary room or identity, no client-selected admin grants, rate limits, sanitized errors, no credential caching.

Do not expose API secrets. Do not persist room credentials in storage, URLs, or ordinary tables.

Webhook signature verification, size limits, identity validation, deduplication, delayed and out-of-order handling, forged-event rejection, authoritative reconciliation. Webhooks do not bypass authorization.

Durable media-administration outbox with bounded retry. Do not mark removal successful when the media server failed. Document production TLS, TURN, firewall, and hosting without activating hosted infrastructure.

### 14P-D Direct voice and video calling

Integrate with authorized direct conversations. Server-authoritative lifecycle and timeout. Closing the browser must not leave indefinite ringing. Prevent duplicate calls. Handle cross-calling. Deterministic multi-device ringing and acceptance. No automatic answer. No camera or microphone on page load. Permission-denied and device-unavailable states.

### 14P-E Group meetings

Start/join, grid, active speaker, participant list, mic/camera status, raise hand, leave, host transfer, end for everyone, in-meeting chat. Conservative capacity of eight unless evidence supports another limit. Membership removal affects ongoing access. Newly added members do not receive inaccessible history. Document multi-session behavior. Prevent duplicate identities from bypassing capacity.

### 14P-F Screen sharing and devices

Explicit native capture consent. Do not auto-restart screen share after reconnect. Enforce host screen-share permissions at the media server. Hosts must not remotely activate another participant's camera or microphone. Stop local tracks on leave/end. Document browser limitations.

### 14P-G Scheduled meetings

Authoritative timestamps, time-zone rendering, validation, create/edit/cancel, upcoming/ongoing/completed/cancelled views, join window, invitation status. In-app reminders only. If a worker is required, use an explicitly invoked local worker. Do not claim unattended production reminders. Prevent duplicate and stale reminders.

### 14P-H Waiting rooms and host controls

Waiting participants receive no media credential until admission. Admit, reject, cancel, timeout, lock/unlock, host transfer, co-host assign/remove, remove participant, restrict screen share and publication where supported, end for everyone. Ordinary participants cannot self-elevate. Host transfer is atomic. Rejected users cannot bypass by requesting a token. Document lock policy for reconnecting participants.

### 14P-I History and notifications

Incoming, missed, invitation, cancellation, and reminder notifications. Call and meeting history with server-observed duration. Privacy-safe previews. No tokens in notifications. History visibility follows membership and join time. Document closed-browser incoming-call limitations.

### 14P-J Network diagnostics and recovery

Use actual SDK connection-quality information. Handle interruption, reconnect, media-server restart, token expiry, rejoin authorization, refresh, device failure, participant/host disconnect, and termination during reconnect. Revalidate authorization before replacement credentials. Do not reconnect revoked participants.

### 14P-K Responsive UI, accessibility, performance

Entry points in all four messaging workspaces and authorized conversation types. Verify 1920, 1440, 1024, 768, 375, and 320 where practical. Accessibility checks without claiming full WCAG. VoiceOver/NVDA remain Phase 18. Lazy-load meeting workspace and media SDK. Do not load LiveKit on public tracking. Measure bundle before and after. Phase 19 retains unrelated global bundle work.

### 14P-L Security and integration acceptance

Role matrix, genuine two-session media, waiting-room and host security, active media revocation with measured residual windows, token and webhook security, concurrency, abuse protection, local capacity evidence, scheduled-meeting acceptance, disposable migration/rollback/reinstall.

Do not substitute source inspection for required runtime evidence. Do not claim audio/video success from connection state alone.

### 14P-M Cleanup and delivery

Review the complete diff. Remove only Phase 14P fixtures. Preserve original data. Verify service health including local LiveKit. Create a pull request against `develop`. Do not merge. Retain the feature branch.

## Scoring

Define the scoring method before implementation and keep it unchanged. Record requirement identifier, subphase, mandatory/optional, source, runtime, tests, acceptance, and remaining limitation.

Distinguish source completion, working-local runtime acceptance, security acceptance, design consistency, Git delivery, and hosted readiness.

Mandatory security failures block acceptance regardless of percentage. Do not force 100%. Do not claim production readiness.

## Stop conditions

Stop only for an invalid prerequisite, unresolved privacy or architecture decision, destructive original-data operation, unrecoverable mandatory blocker, hosted/production operation, paid infrastructure, or final merge authorization.

If every mandatory local gate passes: PHASE 14P ADVANCED MEETING PLATFORM COMPLETE — READY FOR FINAL MERGE AUTHORIZATION.
