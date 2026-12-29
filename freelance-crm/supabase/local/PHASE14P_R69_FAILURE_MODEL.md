# Phase 14P-R69 failure model

Sanitized. Do not record credentials, tokens, original message bodies, original account emails, or private media.

## Contract

Active media revocation requires future tokens to fail, connected participants to be removed, publication and subscription to stop, reconnection to be denied, and previously issued tokens not to permit indefinite unauthorized rejoining. JWT expiration does not terminate an established media connection. The 60-second join TTL is not a guaranteed maximum media-access duration.

## Single-component failures the architecture must tolerate

| Failure | Required outcome |
| --- | --- |
| Webhook interruption | Authoritative CRM revocation still removes media and denies revoked-token reuse |
| Reconciliation worker crash | Unauthorized established media ends within a defined bound |
| Reconciliation worker hang | Unauthorized established media ends within a defined bound |
| Temporary database unavailability | New authorization fails closed; existing unauthorized media does not continue indefinitely |
| Temporary Edge Function unavailability | Same as worker interruption if functions are a reconciliation trigger |
| Temporary media-administration API failure | Established unauthorized media ends within a defined bound, or the media plane fails closed |
| Media-server restart | Rooms and revocation state recover without restoring unauthorized access |
| Delayed revocation command processing | Delay stays inside the defined bound |
| Duplicate revocation commands | Processing remains idempotent |
| Network interruption between services | Same as the affected component failure |
| Multiple simultaneous revocations | Each unauthorized participant loses media |
| Revoked-token reuse | Admission denied while revocation remains in effect |
| Existing unauthorized media sessions | Publication and subscription stop |

## Multiple simultaneous failures

If the worker is unavailable and webhooks or Edge Functions are also unavailable, LiveKit currently continues established media. That combination is in scope. A guaranteed bound must still hold, or the media plane must fail closed.

## Complete infrastructure outages

If LiveKit itself is down, media stops because the media plane is gone. That is an outage, not authorization enforcement. After recovery, revoked participants must not regain media with an old token.

If the CRM database, functions, and worker are all down while LiveKit remains up, the independent watchdog must still fail closed within the defined bound. Database unavailability is enforced by deleting current meeting rooms, or by stopping LiveKit if room administration also fails.

## Recovery conditions

After the failed component recovers, pending commands must be retried, disallowed identities removed, revoked tokens rejected, and legitimate participants able to obtain new authorized tokens. Recovery measurements are not a substitute for a bound during the failure.

## Option B bound

Authorized local enforcement uses an independent watchdog. The defined maximum unauthorized media-access duration is 8000 ms. Affected-room `DeleteRoom` is preferred. LiveKit stop is reserved for media-administration failure.

Working-local database unavailability was measured by pausing Postgres. Original CRM records were preserved. Hosted production failure modes remain out of scope.
