# Phase 14P-CLOSURE acceptance

Sanitized. Screenshots stay in the gitignored local directory because they can include original account names. Do not record credentials, tokens, original message bodies, original account emails, or private media here.

## Result

Visual recapture, the table-to-card breakpoint review, the dedicated not-found page, and local LiveKit token revocation were completed. R69 remains a mandatory blocker because an unauthorized established media connection persisted beyond token expiration when independent reconciliation was interrupted. PR `#9` remains open. `main` is unchanged. Production was not deployed. Phase 15 was not started.

PHASE 14P-CLOSURE is not complete. Final merge readiness is not declared.

## Visual acceptance

- Non-table and not-found routes recaptured at 1920, 1600, 1440, 1366, 1280, 1024, 768, 375, and 320
- Document overflow: none on the recaptured routes
- Probe overlap flags on settings and messages were reviewed against screenshots and treated as false positives
- Employers cards at 1366 remained readable, including long names and readiness
- Employers table at 1440 kept essential columns visible
- Dedicated not-found page verified for direct navigation and refresh
- Native browser zoom was not confirmed

Broken-layout acceptance remains 15 / 16 because native zoom is still unverified. Global design consistency remains 15.5 / 16 because VoiceOver and NVDA remain deferred. Meeting UI remains 23 / 24.

## Table-to-card breakpoint

The shared lists still switch to cards below 1440px.

Forced Employers tables:

- 1366px: table region about 1030px, table scroll width about 1038px, readiness text crowded
- 1280px: readiness values clipped
- 1024px: Status and Readiness no longer usable

Clients, developers, and tasks can fit as tables at 1366px and 1280px. The shared breakpoint stays 1440px so Employers readiness is not reintroduced as a defect. Cards remain the usable layout below that width.

## Native zoom

Headed Chrome accepted zoom shortcuts, but `innerWidth` and `devicePixelRatio` did not change together. CSS zoom and viewport resizing were not treated as native zoom. Computer Use accessibility and screen-recording permissions were unavailable.

Manual checklist:

1. Open Chrome at 100% on `/dashboard`, `/employers`, `/messages`, `/settings`, a meeting dialog, and Employers readiness.
2. Use the browser zoom control, not CSS zoom, for 125%, 150%, and 200%.
3. Confirm `devicePixelRatio` and layout width change together.
4. Check overlap, clipping, sticky actions, dialog focus, and keyboard access at each level.
5. Repeat at a mobile-sized window only as a separate viewport check.

## Not-found page

Unmatched application routes render a branded page with heading, explanation, and a return action. Signed-out visitors go to `/login`. Signed-in users go to the role home. `/track` remains isolated and does not load LiveKit. Hosted GitHub Pages still uses `dist/404.html` as an SPA fallback. That hosted fallback was not deployed.

## Original R69 contract

`PHASE14P_MASTER_SPEC.md` requires active media revocation: future tokens fail, connected participants are removed, publication and subscription stop, reconnection is denied, and previously issued tokens must not permit indefinite unauthorized rejoining. Token expiry does not disconnect an already connected participant. Removing a participant does not by itself invalidate every previously issued self-hosted token. A residual-access bound must be defined and measured. If infrastructure cannot meet the contract, the result is a blocker.

Observed removal below the 60-second join TTL is not a guaranteed upper bound.

## Supported LiveKit mechanisms

Installed local server: `livekit/livekit-server:v1.14.1`. Installed browser client: `livekit-client` 2.26.3. Edge Functions mint tokens with `livekit-server-sdk` 2.21.0.

Official public documentation still describes token revocation as a Cloud feature. The installed 1.14.1 server and current LiveKit config sample support self-hosted revocation:

- `token_revocation.enabled` default false
- `token_revocation.ttl` default 11m10s
- `RemoveParticipant.revokeTokenTs` must be within 60 seconds of now
- Tokens whose `nbf` is before the cutoff are rejected
- JWT expiry does not end an established connection
- Local single-node revocation state is in memory and is lost on server restart

Local configuration now enables revocation. `RemoveParticipant` now sends an explicit cutoff. A local one-second reconciler retries pending media commands without a browser timer.

## Failure-condition measurements

Genuine two-session meetings with disposable fixtures. Publication and subscription were measured, not only participant metadata.

| Condition | Observed result |
| --- | --- |
| Participant removal | Disconnected in 399 ms; unexpired reconnect denied as revoked; no publish or subscribe |
| Account deactivation | Disconnected in 436 ms; reconnect revoked |
| Project relationship removal | Disconnected in 389 ms; reconnect revoked |
| Group membership removal | Disconnected in 625 ms; reconnect revoked |
| Meeting termination | Disconnected; reconnect failed because the room was gone |
| Near-expiration reuse | Denied as revoked with about 7.7 s TTL remaining |
| Repeated unexpired reuse | First attempt denied; no later reconnect |
| Missing webhook, functions stopped, worker running | Disconnected in 547 ms; reconnect revoked |
| Delayed webhook, worker stopped | After 5 s the guest remained connected with live video; one command pending. Explicit reconcile disconnected in 124 ms; reconnect revoked |
| Independent worker, browser reconcile skipped | Disconnected in 379 ms; reconnect revoked |
| Reconciler interruption, worker stopped | After 65 s the guest remained connected with live video; remaining TTL 0; one command pending. Token expiry did not end the established connection. Worker restore disconnected immediately |
| Temporary LiveKit outage | Media server unavailable; one command pending. After restart the worker confirmed the command in 175 ms; reconnect revoked |
| Media-server restart after removal | Reconnect failed because the room was gone |

## Unauthorized exposure and bounds

When reconciliation ran, unauthorized reconnect was denied and observed removal stayed under one second.

When reconciliation was interrupted, unauthorized established media continued after the join token expired. That is actual unauthorized exposure beyond token expiration. JWT expiry is not a disconnect control.

Observed local removal latency is not a guaranteed security bound. A bound exists only while LiveKit administration, token revocation, and an independent reconciler are all running.

## Remaining architecture limitation

The local worker is a development process. Production has no authorized durable scheduler. `pg_cron` and `pg_net` are not installed. LocalStore revocation does not survive LiveKit restart. Hosted TLS, TURN, and production media deployment remain inactive.

Safest practical next option, requiring separate authorization:

1. Keep self-hosted LiveKit at 1.14.1 or later with token revocation enabled and revocation TTL above the join TTL.
2. Run a supervised independent reconciler that retries pending commands and removes disallowed identities.
3. Add Redis only if rooms or revocation state must survive process restart.
4. Do not treat the 60-second TTL as established-connection termination.

This phase stops before that production scheduling or hosted-infrastructure change.

## Regression

- ESLint: pass
- Vitest: 36 files, 192 tests, pass
- Messaging runtime: 19 / 19
- Meeting media: 13 / 13
- Concurrency and security: 33 / 33
- Revocation acceptance: pass; unexpired reuse denied; removal 150 ms
- Revocation matrix: required scenarios passed; media-admin recovery remaining 0
- Browser regression: not-found direct and refresh passed; `/track` had no LiveKit and no CRM navigation; axe on not-found, dashboard, employers, messages, and settings: 0 violations
- Local production build: pass
- GitHub Pages production-base build: pass
- Push CI and PR CI on `07cc37ecad069950b3c718869f29f78e0486d6fd`: pass

## Original data

After cleanup: 8 users, 7 Google identities, 4 active, 4 pending approval, 2 leads, 2 projects, 2 conversations, 2 project messages, 6 notifications, 6 outbox rows, 1 assignment, original completed meeting `131c8ee7-11dd-4eda-9ef6-ff9c0c92d8d4`, later authorized waiting meeting preserved, 0 fixtures.

## Score

Advanced meeting implementation remains 78.5 / 80 because R69 is not a guaranteed bound. This is not merge readiness.
