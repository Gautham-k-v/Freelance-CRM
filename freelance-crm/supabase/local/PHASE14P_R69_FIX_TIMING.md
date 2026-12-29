# Phase 14P-R69-FIX timing model

Sanitized. Do not record credentials, tokens, original message bodies, original account emails, or private media.

## Previous worst-case budget

The previous implementation accumulated independent timeouts:

| Step | Budget |
| --- | --- |
| Three sequential database RPCs | 4500 ms |
| LiveKit health | 1500 ms |
| DeleteRoom | 1500 ms |
| Worker stale threshold | 3000 ms |
| Watchdog interval | 500 ms |
| Command overdue | 5000 ms |
| Docker stop default | 10000 ms |
| Supervisor stale plus interval | 3000 ms + 1000 ms |
| Node reconciler timeout | 8000 ms |

Worker hang worst case could exceed 11000 ms before room termination, and emergency stop could add the default 10 s Docker grace period. Observed 6336 ms was not an architectural upper bound.

## Protected failure model

The 8000 ms conditional bound applies only when all of the following hold:

- The local Docker daemon can SIGKILL the local LiveKit container
- The local Postgres, LiveKit, watchdog, and either the worker or the supervisor remain schedulable
- At least one of the independent watchdog or the supervisor is running
- Simultaneous loss of worker, watchdog, and supervisor is outside the model
- A completely hung Docker daemon or a frozen host scheduler is outside the model

This is a conditional local bound, not a hard real-time guarantee.

## New coordinated budget

Authorized bound: 8000 ms from authoritative revocation to media cessation.

Reserved emergency termination budget: 1500 ms.

Configured deadlines:

| Mechanism | Value |
| --- | --- |
| Bound | 8000 ms |
| Emergency reserve | 1500 ms |
| Room-termination window | remaining time above the reserve |
| Database or admin operation cap | 400 ms, never consuming the reserve |
| Watchdog interval | 250 ms |
| Worker interval | 500 ms |
| Worker cycle timeout | 1500 ms |
| Worker stale | 2000 ms |
| Command overdue | 3500 ms |
| Supervisor interval | 500 ms |
| Watchdog stale | 1500 ms |
| Docker emergency signal | `docker kill` |
| Docker kill command cap | remaining reserve |

Worst-case application path, assuming configured timeouts fire and Docker kill succeeds inside the reserve:

| Failure | Detection | Enforcement | Worst case |
| --- | --- | --- | --- |
| Worker hang or crash | 2000 ms stale + 250 ms interval + 400 ms snapshot | 400 ms DeleteRoom, or 1500 ms kill | 4550 ms |
| Command overdue | 3500 ms + 250 ms + 400 ms snapshot | 400 ms DeleteRoom, or 1500 ms kill | 6050 ms |
| Database unavailable | two failed snapshots, about 1300 ms | ListRooms or kill inside remaining budget | under 4000 ms |
| Media administration failure | same detection as hang or overdue | 400 ms failed DeleteRoom + 1500 ms kill | under 6500 ms |
| Watchdog hang | 1500 ms stale + 500 ms supervisor + 400 ms health | restarted watchdog enforces without resetting the durable deadline | under 7000 ms |
| Combined worker and watchdog hang | same as watchdog hang | restarted watchdog sees stale worker and pending commands | under 7000 ms |

Retries do not reset the original deadline. A restarted watchdog reads the durable deadline derived from the oldest pending command timestamp.

## Infrastructure assumptions

- Application timeouts are enforced with abort signals and process timeouts.
- Operating-system scheduling delay is represented by the configured intervals, not by a hard real-time kernel guarantee.
- `docker kill` is the emergency mechanism. A command timeout alone is not treated as proof that the container stopped. Cessation requires the container to be not running and LiveKit HTTP to fail.
- If Docker kill or host scheduling cannot complete inside the reserve, the bound is not claimed.

## Admission and recovery

Admission stays denied until startup initialization completes, worker and watchdog health are fresh, the last successful worker reconciliation is fresh, LiveKit is healthy, no pending revocation commands remain, and the fail-closed latch is clear. LiveKit is not restarted automatically while authorization health remains unsafe.
