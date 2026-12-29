# Phase 14P-R69 architecture decision

Sanitized. Do not record credentials, tokens, original message bodies, original account emails, or private media.

## Result

R69 is not satisfied. No narrowly scoped local change can make LiveKit enforce CRM authorization after a participant is already connected. Material fail-closed or infrastructure changes were not implemented. PR `#9` remains open. `main` is unchanged. Production was not deployed. Phase 15 was not started.

## Exact requirement

`PHASE14P_MASTER_SPEC.md` requires active media revocation: future tokens, metadata, and operations fail; connected participants are removed; publication and subscription stop; reconnection is denied; previously issued tokens must not permit indefinite unauthorized rejoining. A residual-access bound must be defined and measured. If infrastructure cannot meet the contract, the result is a blocker.

## Confirmed root cause

LiveKit authorizes a participant at admission with a join JWT and, when enabled, a revocation list. After admission, LiveKit does not consult CRM authorization. Established publication and subscription continue until `RemoveParticipant`, `DeleteRoom`, client disconnect, or media-server stop.

CRM revocation writes durable commands and revoked session state. Those commands become LiveKit administration only when a reconciler, webhook, token issuance path, or the local worker runs. JWT expiry does not close the media session. If reconciliation is interrupted, LiveKit keeps forwarding media.

Current hang and crash measurements on HEAD `8c43409`:

- Worker hang (`SIGSTOP`): after 8 seconds the removed guest remained connected with live video; one command pending. Resume disconnected in 126 ms.
- Worker crash (`SIGKILL`): after 8 seconds the removed guest remained connected with live video; one command pending. Restart disconnected in 249 ms.
- Earlier closure measurement: worker interruption left unauthorized live video connected for 65 seconds, including after JWT expiration.

## Supported LiveKit mechanisms

Installed server: `livekit/livekit-server:v1.14.1`. Browser client: `livekit-client` 2.26.3. Token minting: `livekit-server-sdk` 2.21.0.

Supported and verified or inspected:

- Token revocation on `RemoveParticipant` and permission updates when `token_revocation.enabled` is true
- Explicit `revokeTokenTs` cutoff
- LocalStore in-memory revocation on the current single-node deployment
- RedisStore revocation persistence when Redis is configured
- Admission rejection of tokens whose `nbf` is before the revocation cutoff
- `UpdateParticipant` permission changes
- `MutePublishedTrack` and `UpdateSubscriptions`
- `RemoveParticipant` forced disconnect
- `DeleteRoom` forced disconnect of every participant in that room
- Room `empty_timeout` and `departure_timeout`
- Webhooks after room events

Not supported by the installed server or official API:

- CRM authorization leases
- Continuous server-side re-authorization of an established session
- Connection-lifetime enforcement tied to CRM state
- An API gateway control that can terminate an established LiveKit media session
- Redis as a terminator of already established connections

Official public docs still describe token revocation as Cloud-only. The installed 1.14.1 binary and source support self-hosted revocation. Public RoomService docs still label `revoke_token_ts` as Cloud-only; the installed server accepts the field.

## Options evaluated

### Option A — Supervised independent reconciliation

Automatic restart, durable commands, retries, heartbeat, and idempotent command processing can shorten recovery after a crash. Current measurements show recovery in 126–249 ms after the worker resumes.

This approach alone does not satisfy R69. During hang or crash, unauthorized live video continued. Supervision does not create a media-plane bound. Multiple workers still depend on LiveKit administration succeeding. Remaining exposure is unbounded while every reconciler is unavailable.

### Option B — Fail-closed media service enforcement

Supported enforcement points are LiveKit admin calls or stopping LiveKit. An independent watchdog could `DeleteRoom` for meetings with overdue pending revocations, or stop LiveKit if administration itself is unavailable.

`DeleteRoom` disconnects remaining legitimate participants in that meeting. Stopping LiveKit disconnects every meeting. Database unavailability prevents the watchdog from knowing who is unauthorized, so fail-closed behavior would have to drop legitimate media as well.

This can create a defined bound, but it is materially disruptive fail-closed behavior and a new production service architecture. It was not implemented.

### Option C — Persistent revocation and distributed infrastructure

Redis is required for multi-node LiveKit and for revocation persistence across restart. Current local deployment has no Redis. LocalStore revocation is process memory and is lost on restart. In the measured restart case, reconnect failed because the room was gone, which is not the same as persisted revocation.

Redis does not terminate an established unauthorized connection. It does not resolve the confirmed R69 defect.

### Option D — Alternative supported architecture

LiveKit Cloud provides managed media, TLS, and Cloud token revocation. Public pricing currently lists a free Build plan with 5,000 WebRTC minutes, Ship from $50/month, and Scale from $500/month. Cloud still requires the application backend to call `RemoveParticipant`. It does not continuously enforce CRM authorization on an established session. Switching providers is a material architecture change and was not activated.

A custom media server or LiveKit fork would also be a material change.

## Failure model

See `PHASE14P_R69_FAILURE_MODEL.md`. Current architecture tolerates webhook delay when the independent worker is healthy. It does not tolerate worker hang, worker crash, or combined reconciliation outage while LiveKit remains up.

## Selected decision

Stop before implementation. The user must choose one of:

1. Authorize Option B: a fail-closed watchdog with a defined bound, accepting legitimate-participant disruption in the affected room or on the media server.
2. Authorize Option C plus B: Redis-backed LiveKit and a production fail-closed reconciler or watchdog.
3. Authorize Option D: LiveKit Cloud or another provider, with a new revocation and fail-closed design.
4. Explicitly weaken R69 to a supervised-reconciliation residual window. This phase does not do that.

Recommended safest practical option: authorize Option B for local acceptance, with `DeleteRoom` limited to meetings that have overdue pending revocations, and a separate decision before any production scheduler, Redis, or hosted media service.

## Implementation changes

None to meeting runtime, LiveKit configuration, or the reconciler. Documentation and hang/crash measurements only.

## Remaining limitations

- No architecturally enforced upper bound on unauthorized established media
- JWT expiry does not disconnect media
- Local revocation is not persistent across LiveKit restart
- Production has no authorized durable reconciler or watchdog
- Database-unavailability was not tested against the original working-local database
- Hosted production is not ready

## Production requirements for Phase 19

Do not activate these now:

- Public LiveKit endpoint with trusted TLS
- TURN/TLS and TURN/UDP
- Redis if more than one media node or restart-persistent revocation is required
- Supervised reconciler and fail-closed watchdog
- Secret management outside Git
- Capacity planning from CPU and bandwidth

## Cost notes

Local continuation of the current architecture has no new hosting cost and does not satisfy R69. Self-hosted Redis and a watchdog add operational cost on existing or new compute. LiveKit Cloud cost depends on participant minutes, transfer, and plan. No paid service was purchased.
