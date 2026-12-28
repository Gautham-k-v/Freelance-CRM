# Phase 14V R69 residual media-token reconciliation

Sanitized. Do not record credentials, tokens, original message bodies, original account emails, or private media here.

## Contract

From `PHASE14P_MASTER_SPEC.md` and `PHASE14P_ARCHITECTURE.md`:

- Previously issued tokens must not permit indefinite unauthorized rejoining.
- Self-hosted LiveKit cannot revoke an already issued JWT.
- Join TTL is 60 seconds.
- Connected media should be removed within 5 seconds of a confirmed local `RemoveParticipant` or `DeleteRoom`.
- A previously issued unexpired token may reconnect until its remaining TTL, at most 60 seconds.
- Token expiry does not disconnect an already connected participant.
- JWT expiration must not be claimed as automatic termination of an established connection.
- If measurement shows sustained access beyond the documented bound, that is a mandatory blocker.

## Status

Measurement pending. Do not treat R69 as satisfied from documentation alone.
