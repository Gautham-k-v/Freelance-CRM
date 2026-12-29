# Phase 14P-R69 Option B authorization

Sanitized. Do not record credentials, tokens, original message bodies, original account emails, or private media.

## Authorization

Option B is authorized: a fail-closed watchdog with a defined and enforceable security bound.

Temporary disruption of legitimate meeting participants is accepted when necessary to prevent unauthorized media access.

## Requirements

- Prefer affected-room termination over whole-server termination where reliable enforcement is possible
- Establish and document the maximum enforced unauthorized media-access duration under the defined failure model
- Keep the watchdog independent of the existing reconciliation worker
- Verify worker crash, worker hang, database failure, media-administration failure, and watchdog failure behavior
- Verify actual media publication and subscription termination
- Prevent unsafe automatic recovery or admission before authorization health is restored
- Preserve durable revocation commands and original CRM data
- Document legitimate participant disruption and recovery behavior
- Do not introduce Redis unless demonstrated to be necessary
- Do not activate paid or hosted infrastructure
- Do not weaken R69
- Do not merge PR `#9`, modify `main`, deploy, or start Phase 15

## Starting HEAD

`b40d49ca490378f64abd2d980b6fdb7759ba420b`

## Defined bound

Maximum enforced unauthorized media-access duration: **8000 ms**.

Enforcement timers:

- Watchdog interval: 500 ms
- Worker heartbeat stale: 3000 ms
- Pending command overdue: 5000 ms
- Database and LiveKit admin HTTP timeout: 1500 ms
- Database fail-closed after 2 consecutive watchdog failures

Preferred enforcement is `DeleteRoom` for the affected meeting. If LiveKit administration fails, the local media server is stopped.

## Independence

The watchdog is a separate process from `scripts/start-meeting-media-reconciler.mjs`. The supervisor may restart a missing worker or watchdog and may replace a hung watchdog. The supervisor does not start LiveKit.
