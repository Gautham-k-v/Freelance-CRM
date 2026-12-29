# Phase 14P-R69-FIX acceptance evidence

Sanitized. Do not record credentials, tokens, original message bodies, original account emails, or private media.

## Result

Coordinated deadline enforcement and fail-closed admission were implemented on the authorized Option B architecture. Connected-media failures ended publication, subscription, and received frames within the authorized 8000 ms target. Observed maxima are reported separately from the conditional bound.

This is working-local evidence only. PR `#9` remains unmerged. `main` is unchanged. Phase 15 is not started.

## Previous worst-case budget

Independent timeouts could accumulate: three 1500 ms database RPCs, 1500 ms LiveKit health, 1500 ms DeleteRoom, 3000 ms worker stale, 500 ms watchdog interval, 5000 ms command overdue, default 10 s Docker stop, supervisor delays, 8000 ms Node reconciliation, and Edge heartbeat masking.

## New complete timing budget

See `PHASE14P_R69_FIX_TIMING.md`.

- Bound: 8000 ms
- Emergency reserve: 1500 ms
- Operation cap: 400 ms
- Watchdog interval: 250 ms
- Worker stale: 2000 ms
- Command overdue: 3500 ms
- Watchdog stale: 1500 ms
- Supervisor interval: 500 ms
- Emergency signal: `docker kill`, then verify container stopped and LiveKit HTTP down

Worst-case application paths under the protected failure model remain below 8000 ms when Docker kill and local scheduling succeed.

## Enforcement mechanism

The watchdog uses a monotonic clock, a durable command deadline, remaining-time operation caps, and an emergency reserve. Sequential operations cannot consume the reserve. Retries and watchdog restart do not reset the durable deadline. Database unavailability fail-closes without depending on a successful health read.

## Infrastructure assumptions

- Local Docker can SIGKILL `freelance-crm-livekit-local`
- A Docker command timeout is not treated as proof of termination
- On this host, `docker kill` left a probe container stopped; LiveKit `unless-stopped` did not restart after the measured kill
- Simultaneous loss of worker, watchdog, and supervisor is outside the model
- A hung Docker daemon or frozen host scheduler is outside the model
- This is not a hard real-time guarantee

## Protected failure model

The 8000 ms conditional bound applies when Postgres, LiveKit, and at least one of the watchdog or supervisor remain schedulable, and Docker kill is available.

## Emergency termination

Affected-room `DeleteRoom` is preferred while remaining time exceeds the reserve. If room administration fails or the reserve is reached, the watchdog SIGKILLs the local LiveKit container and verifies that the container is not running. LiveKit is not treated as recovered merely because a stop command returned.

## Heartbeats

Worker, Edge, watchdog, and supervisor heartbeats are separate. Last successful worker reconciliation is recorded only after a successful worker cycle. Edge activity does not refresh worker health. A heartbeat is not treated as proof that pending commands were processed.

## Admission, startup, and restart

Token issuance uses `meeting_media_admission_allowed()` before authentication work, before signing, and after signing. Missing, stale, startup-incomplete, recovery-incomplete, fail-closed, stopped LiveKit, and restart-hold states deny admission. Startup defaults to denied. After LiveKit restart, a 61 s hold covers the 60 s join TTL because in-memory revocation does not survive restart.

## Deterministic tests

`src/test/meetingMediaDeadline.test.js`: 15/15 passed.

## Connected-media measurements

Marker `phase14p-r69f-4a3dfffd`. Maximum observed unauthorized-media exposure: 2743 ms.

| Condition | Media ended | Frames stopped | Notes |
| --- | --- | --- | --- |
| Healthy removal | 814 ms | yes | Host remained connected |
| Worker hang | 2453 ms | yes | Admission 503 |
| Worker crash | 2051 ms | yes | Admission 503 |
| Database pause | 2050 ms | yes | Rooms failed closed |
| Slow successful database | 814 ms | yes | LiveKit remained up |
| Slow successful administration | 2736 ms | yes | LiveKit remained up |
| Failed room termination | 2712 ms | yes | LiveKit stopped; container not running |
| Emergency media-server termination | 2712 ms | yes | Same emergency path |
| Watchdog crash | 677 ms | yes | Worker processed the command |
| Combined hang | 2474 ms | yes | Supervisor replaced watchdog |
| Supervisor recovery | restored in 471 ms | n/a | Watchdog process restored |
| Missing webhooks | 815 ms | yes | Independent worker remained |
| Delayed webhooks | 419 ms | yes | Worker processed the command |
| Repeated token reuse | denied | n/a | Two reuse attempts failed |
| Near-expiration reuse | denied | n/a | |
| Startup stale-open | admission 503 | n/a | SQL admission false |
| Recovery with pending command | admission 503 | n/a | Pending cleared in 403 ms |
| Concurrent revocations | 958 ms | yes | |

Focused restart marker `phase14p-r69f-c4ef1c81`:

- Restart hold set in 62 ms
- Admission during hold: 503
- Revoked token reuse during hold: denied
- Recovery after hold: 61304 ms
- Revoked token reuse after hold: denied
- Removed participant replacement token after hold: 403

The earlier full-matrix restart admission sample raced the hold write and is superseded by this focused measurement.

## Supported conditional security bound

8000 ms under the protected failure model and infrastructure assumptions above. The maximum observed exposure was 2743 ms. That observation is not itself the enforced bound.

## Remaining limitations

- Simultaneous loss of worker, watchdog, and supervisor is unbounded by this design
- Docker daemon hang or host scheduler freeze is outside the model
- LiveKit token revocation remains process memory; restart uses a 61 s admission hold
- Production has no authorized watchdog, public media endpoint, TLS, or TURN
- Headless fake devices were used

## Regression

- ESLint: passed
- Vitest: 37 files, 207 tests passed
- Deterministic timing tests: 15/15
- Meeting SQL runtime on concurrency test database: 14/14
- Messaging runtime: 19/19
- Meeting runtime: 41/41
- Meeting media browser: 13/13
- Concurrency/security: 33/33
- Revocation matrix: passed
- Local Vite build: passed
- Pages-style Vite build: passed

## Original data

After cleanup: 8 users, 7 Google identities, 4 active, 4 pending approval, leads 2 and 3, projects 1 and 2, grant `ebee4b7c-bda6-465e-b878-e93a3bfe5555`, 1 assignment, 2 conversations, 2 project messages, 6 notifications, 6 outbox rows, completed meeting `131c8ee7-11dd-4eda-9ef6-ff9c0c92d8d4`, waiting meeting `861ad771-e74e-404f-8f61-b68f0af4e86a`, 0 pending media commands, 0 fixture profiles.
