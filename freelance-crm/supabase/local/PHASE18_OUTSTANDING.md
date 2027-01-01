# Phase 18 outstanding items

Sanitized. These items remain open after Phase 17 and Phase 17A local acceptance. They are not counted as passed.

## Accessibility

- Manual screen-reader acceptance (VoiceOver, NVDA, or equivalent) of the populated administrator GitHub project page was not performed.
- Manual screen-reader acceptance of the populated client development-activity page was not performed.
- Manual screen-reader acceptance of populated communication surfaces (conversation list, direct/project/group chat, attachment preview, incoming/active voice call, pre-join, waiting room, active video meeting, participant panel, meeting chat, and scheduled meeting dialog) was not performed.
- Native browser 200% zoom reflow inspection across populated communication surfaces was not performed manually (automated 10-width `1920–320` CSS pixel geometry checks, `axe-core` `0`-violation checks, and physical keyboard/Escape checks passed in Phase 17A, but automated and basic keyboard checks do not replace manual VoiceOver/NVDA or native 200% zoom acceptance).

## Communication attendance-reporting hygiene (`DEF-17A-08`)

- `public.end_meeting_for_everyone(uuid)` completes the meeting, revokes all `meeting_connection_sessions`, and deletes the LiveKit room via R69, but leaves `meeting_participants.left_at = NULL` for participants still present at bulk room end (low-severity attendance/reporting hygiene item; zero security/R69 impact; see `PHASE17A_DEFECT_REGISTER.md` and `PHASE17A_PHASE18_OUTSTANDING.md`).

## Comprehensive CRM audit

- Comprehensive cross-module CRM completion scoring belongs to Phase 18. Do not derive an overall CRM percentage by averaging historical phase scores.

Phase 18 should complete these manual accessibility checks, lifecycle hygiene cleanup, and the comprehensive cross-module audit on genuine populated surfaces without claiming them earlier.
