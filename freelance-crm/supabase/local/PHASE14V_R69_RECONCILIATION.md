# Phase 14V R69 residual media-token reconciliation

Sanitized. Do not record credentials, tokens, original message bodies, original account emails, or private media here.

## Contract used

`PHASE14P_MASTER_SPEC.md` requires active media revocation: future tokens fail, connected participants are removed, publication and subscription stop, and previously issued tokens must not permit indefinite unauthorized rejoining. It also requires a measured residual-access bound.

`PHASE14P_ARCHITECTURE.md` records the self-hosted bound:

- Join TTL: 60 seconds
- Connected removal target: 5 seconds after confirmed `RemoveParticipant` or `DeleteRoom`
- A previously issued unexpired token may reconnect until remaining TTL, at most 60 seconds
- Token expiry does not disconnect an already connected participant
- Instantaneous JWT revocation is not claimed
- Sustained access beyond that bound is a mandatory blocker

JWT expiration is not treated as automatic termination of an established connection.

## Measurements

Genuine local two-session meetings with disposable fixtures. Original meeting `131c8ee7-11dd-4eda-9ef6-ff9c0c92d8d4` was preserved.

| Item | Observed |
| --- | --- |
| Connected removal after participant removal | 32–63 ms |
| Replacement token after removal | Denied |
| Immediate unexpired-token reconnect | Often failed with a connection error |
| Later unexpired-token reconnect | Succeeded in repeated runs while TTL remained |
| Unauthorized media during successful reconnect | Microphone publish and one remote participant were observed |
| Maximum observed unauthorized exposure | 280 ms in successful removal measurements; a diagnostic sample still found removal within 1500 ms |
| Reconnection removal latency | 134–280 ms after a successful unauthorized reconnect |
| Reconciliation triggers | LiveKit webhook, token issuance, explicit `reconcile-meeting-media`, and the local reconciler. No independent periodic browser timer. |
| Repeated reconnects within TTL | Three brief rejoins succeeded in one run; each was removed in 134–151 ms. Sustained access was not retained. |
| Reconnect near expiration | Succeeded in earlier runs with about 4.7–5.0 s TTL remaining and was removed in 267–280 ms. A later run failed to reconnect. |
| Reconnect after token expiration | Failed |
| Hold after unauthorized reconnect, no extra manual reconcile | Removed before token expiration. Access did not remain after TTL. |
| Legitimate host after 61 s | Still connected. JWT expiration did not terminate the established connection. |
| Temporary LiveKit administration failure | One command remained pending during the outage. Retry after restart confirmed it. Remaining pending commands: 0. |

## Reconciliation answers

- Maximum observed unauthorized media exposure: 280 ms in the successful removal measurements.
- Reconciliation frequency: event-driven, not a fixed background interval. Webhooks invoke reconciliation on room events. Removal and token issuance also invoke it.
- Reconnection removal latency: 134–280 ms when the unauthorized reconnect succeeded and webhook reconciliation ran.
- Temporary media-administration failure: removal is not marked confirmed while LiveKit administration is down. Retry after recovery confirmed the command.
- Reconnect immediately before token expiration: still possible while the JWT remains unexpired. Successful near-expiration reconnects were removed before TTL end in the measured runs.
- Unauthorized media access beyond token expiration: not observed. After expiration, reconnect failed. An already established connection is not ended by JWT expiry alone.
- Repeated reconnect attempts: can create repeated brief unauthorized rejoins during the remaining TTL. They did not sustain continuous unauthorized media access.
- Supported mitigation: revoke the connection session, deny replacement tokens, remove the LiveKit participant, reconcile disallowed identities, and keep the join TTL at 60 seconds.
- Remaining limitation: self-hosted LiveKit cannot revoke an already issued JWT. Reconnection is not instantaneously denied during the residual TTL. JWT expiration does not terminate an established connection. If webhook or media administration does not run, removal depends on a later reconciliation.

## Contract result

The measured residual window stayed inside the documented 60-second self-hosted bound. Unauthorized rejoining was not indefinite and was not sustained after reconciliation.

The master-spec sentence that reconnection is denied is not instantaneously true on self-hosted LiveKit. That residual reconnect window remains a documented limitation, not an unmeasured item.

R69 is reconciled as measured residual access within the documented bound. It is not instantaneous reconnection denial.

Phase 14P-CLOSURE later enabled self-hosted token revocation on LiveKit 1.14.1 and measured failure conditions. Successful removal now denies unexpired reconnect. Interrupting independent reconciliation left unauthorized established media connected after token expiration. See `PHASE14P_CLOSURE_ACCEPTANCE.md`. Observed latency is not a guaranteed bound.
