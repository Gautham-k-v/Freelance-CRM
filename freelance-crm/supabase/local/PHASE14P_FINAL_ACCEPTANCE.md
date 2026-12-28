# Phase 14P-FINAL acceptance

Sanitized. Screenshots remain in the gitignored local directory `freelance-crm/supabase/local/phase14p-final-screens/`. Do not record credentials, tokens, original message bodies, original account emails, or private media here.

## Identities

- Branch: `feature/advanced-meeting-platform`
- Pull request: https://github.com/Gautham-k-v/Freelance-CRM/pull/9
- `origin/develop`: `2200ce2c0d8fa9930f973da749472285897c6dec`
- `origin/main`: `7ba4755bf6b86525986d235c5947d92098eca237`
- Starting feature HEAD: `a3b85beed20cc1e232fe9461f17f116aeca24042`
- Verify the current local and remote HEAD separately after the latest push.

## Previous scores retained as the starting point

- Implementation source: 78.5 / 80
- UI: 18.5 / 24

## Security reconciliation

### Original-data cleanup

Root cause: `run_phase14m_runtime_acceptance.py` deleted every notification and outbox row titled `New message` or `New project message`. That predicate was not fixture-scoped.

Correction: cleanup now deletes only captured fixture identifiers. A disposable-database regression restores the protected dump and proves legitimate notifications and outbox rows survive cleanup.

Restored notification IDs `15ac9924-0779-4c71-b8ed-95534c0cd8a1` and `3fb2a52d-7c58-4c40-a4dd-1d029a10344a` matched the protected backup field-for-field.

### Catalog comparator

The disposable eligibility-locking mismatch was unquoted keyword case from `pg_get_functiondef`. Semantic equivalence was proved before case-folding unquoted SQL. Live catalog comparison passed. Genuine mismatches are still reported.

### Participant-label RPC

`list_meeting_participant_labels` now requires an admitted caller on a waiting or active meeting. Waiting rows are visible only to the host or co-host. LiveKit identities are returned only for admitted participants. Emails and private profile fields are omitted. Targeted label checks passed 27/27. Runtime security checks passed 41/41.

### Active media revocation

Account deactivation previously left a guest admitted and connected. Relationship and account triggers now revoke open-meeting participation and media administration.

Measured connected removal: 176 ms. Replacement tokens were denied. Immediate reuse of the previous token failed.

Repeated unexpired-token reuse: a previously issued token can still reconnect later in the remaining 60-second lifetime. Durable reconciliation then removes that participant. Instantaneous JWT revocation is not claimed. Sustained unauthorized media access was not retained after reconciliation.

### Media-administration recovery

A temporary LiveKit administration failure left removal pending, retried, and later confirmed. The application does not treat pending removal as confirmed. Revoked participants cannot receive replacement tokens.

## Visual and accessibility evidence

Genuine connected layouts were captured for 1 through 8 participants, including desktop and mobile. Presenter layout, waiting room, pre-join, incoming and outgoing calls, voice call, meeting chat, invitation cards, history, and messaging were captured with fixture names.

Chat-state evidence includes empty, loading, error, edited, deleted, reply, received, unread, typing, upload progress, attachment download, failed send, and retry. Typing indicators previously failed because `publish_messaging_typing` was invoked without executing the lazy Supabase request. That publish now runs, and the received indicator was captured.

Call-history evidence includes incoming and outgoing voice and video, declined, cancelled, missed, and completed calls. Meeting cards include scheduled, active, completed, and cancelled meetings.

Pre-join privacy: `getUserMedia` count was 0 before Start preview and 1 after explicit preview.

axe-core reported no violations on messaging, pre-join, active meeting, waiting room, participant panel, and scheduling. VoiceOver and NVDA remain deferred.

Opening chat and participant panels left the meeting connected.

## Remaining limitations

- Physical camera, microphone, speaker, and screen capture are unverified.
- Residual media-token reuse remains bounded by the 60-second join TTL.
- Hosted production is not activated.
- PR `#9` remains unmerged pending separate authorization.

## Physical-device checklist

Use a physical camera, microphone, speaker, and screen. Do not record private media.

1. Confirm the browser asks for camera or microphone only after Start preview or Join.
2. Confirm local preview does not publish remote media.
3. Join a two-person video call and confirm bidirectional audio and video.
4. Mute, unmute, turn the camera off and on, and switch devices.
5. Share a physical screen or window, confirm the remote participant receives it, then stop sharing from the browser chrome.
6. Open and close chat and participants without dropping the call.
7. Remove a participant and confirm media ends.
8. Leave the call and confirm the camera and microphone indicators turn off.
