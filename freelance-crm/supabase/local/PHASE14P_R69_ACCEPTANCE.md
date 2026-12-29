# Phase 14P-R69 Option B acceptance evidence

Sanitized. Do not record credentials, tokens, original message bodies, original account emails, or private media.

## Result

Local Option B enforcement produced a measured unauthorized-media bound below 8000 ms for the required failure conditions. Publication and subscription ended. New admission stayed denied while fail-closed was set. Original CRM records were preserved.

This is working-local evidence only. Hosted production is not ready. PR `#9` remains unmerged. `main` is unchanged. Phase 15 is not started.

## Bound

Defined maximum: 8000 ms.

Latest connected-media measurements, marker `phase14p-r69-cbe4e7f6`:

| Condition | Unauthorized media ended | Host / room effect | Admission during failure | Recovery |
| --- | --- | --- | --- | --- |
| Healthy participant removal | 833 ms | Host remained connected | Not fail-closed | Not required |
| Worker hang (`SIGSTOP`) | 3208 ms | Affected room deleted; host disconnected | 503 | Fail-closed cleared in 447 ms |
| Worker crash | 3074 ms | Affected room deleted; host disconnected | 503 | Fail-closed cleared in 439 ms |
| Database pause | 2229 ms | Meeting rooms deleted; both participants disconnected | Denied | Fail-closed clear after database return |
| Media-administration failure | 6336 ms | LiveKit stopped; remote frames stopped advancing | 503 | LiveKit restored in 1024 ms |
| Watchdog crash, worker healthy | 679 ms | Guest removed; host remained connected | Worker processed the command | Supervisor restored watchdog in 689 ms |
| Watchdog hang and worker hang | 3688 ms | Supervisor replaced watchdog; affected room deleted | 503 | Combined enforcement |

Before each connected case, the guest had local publication video and remote subscription video. After enforcement, both were gone.

## Other revocation cases

Healthy-path matrix `run_phase14p_revocation_matrix.mjs` passed:

- Participant removal, account deactivation, project removal, group removal, direct-relationship revocation, meeting termination, and meeting cancellation
- Removed participants disconnected, replacement tokens denied, and revoked-token reuse denied
- Durable commands remained pending during a LiveKit stop and confirmed after restart

Missing webhook / Edge Function interruption:

- Functions serve stopped
- Guest disconnected in 262–395 ms with the independent worker still running
- Pending commands reached 0
- Revoked token reuse failed with `invalid token: revoked`

Media-administration outage recovery:

- One command remained pending while LiveKit was stopped
- After restart, remaining commands reached 0 in 75 ms

## Admission and recovery rules

`issue-meeting-token` returns 503 when authorization health is fail-closed, LiveKit is marked stopped, or the health check cannot be read.

Fail-closed clears only when the worker heartbeat is fresh, the database is reachable, LiveKit is up, and no pending media commands remain.

The watchdog may restart local LiveKit only after the worker and database are healthy. Admission stays closed until pending commands are gone.

## Legitimate participant disruption

- Healthy removal disconnects only the removed participant.
- Worker hang, worker crash, overdue commands, and combined watchdog/worker hang delete the affected room. Remaining legitimate participants in that meeting are disconnected.
- Database unavailability deletes current `mtg_*` rooms because the watchdog cannot identify the unauthorized participant.
- Media-administration failure stops the local LiveKit server. Every local meeting loses media until recovery.

After recovery, legitimate participants can obtain a new authorized token. Revoked participants cannot reuse the old token.

## Original data

After cleanup: 8 users, 7 Google identities, 4 active, 4 pending approval, 2 leads, 2 projects, grant `ebee4b7c-bda6-465e-b878-e93a3bfe5555`, 1 assignment, 2 conversations, 2 project messages, 6 notifications, 6 outbox rows, completed meeting `131c8ee7-11dd-4eda-9ef6-ff9c0c92d8d4`, waiting meeting `861ad771-e74e-404f-8f61-b68f0af4e86a`, fail-closed false, 0 pending media commands.

## Regression

- ESLint: passed
- Vitest: 36 files, 192 tests passed
- Messaging runtime: 19/19
- Meeting runtime: 41/41
- Meeting media browser: 13/13
- Concurrency/security: 33/33
- Local Vite build: passed
- Pages-style Vite build: passed

## Remaining limitations

- The 8000 ms bound assumes the independent watchdog or supervisor is running. If the worker, watchdog, and supervisor are all unavailable, established media is not bounded by this design.
- Local LiveKit revocation remains process memory and is lost on media-server restart. Durable commands are retried after restart.
- Redis was not introduced.
- Production has no authorized watchdog, public media endpoint, TLS, or TURN.
- Headless fake devices were used. Physical camera hardware was not part of this measurement.
