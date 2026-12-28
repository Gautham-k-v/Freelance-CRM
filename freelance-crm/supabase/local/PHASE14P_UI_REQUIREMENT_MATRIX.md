# Phase 14P-UI requirement-to-evidence matrix

Sanitized. Scores are evidence-based and are not forced to 100%.

Scoring: 1 complete, 0.5 partial, 0 missing.

## Before-state scores

Before-state total: 10.5 / 24 = 43.75%. See the visual audit for the original findings.

## After-state scores

| ID | Requirement | After | Evidence |
| --- | --- | --- | --- |
| UI-01 | Meeting title, status, duration, participant count, quality | 1 | Connected screenshots show title, status, duration, and participant count |
| UI-02 | Dark media canvas with light CRM chrome | 1 | Meeting canvas is dark; controls and panels stay on the light CRM surface |
| UI-03 | Participant grid for 1–8 people | 1 | Genuine connected layouts captured for one through eight participants |
| UI-04 | Aspect-ratio preserving video and camera-off placeholders | 1 | Contain-fit tiles and initials placeholders captured |
| UI-05 | Name, microphone, camera, host on tiles | 1 | Two-tile video call shows names and media state |
| UI-06 | Subtle active-speaker highlight | 1 | Connected grid screenshots show the active-speaker outline |
| UI-07 | Accessible meeting control bar | 1 | Named icon controls; device selects moved into settings |
| UI-08 | Leave versus end-for-everyone distinction and confirmation | 1 | Leave and End meeting remain distinct; end uses confirmation |
| UI-09 | Mobile More menu for secondary controls | 1 | 375px meeting screenshot shows essential icon controls and More |
| UI-10 | Pre-join preview without publishing or token issue | 1 | Pre-join screenshot shows local preview and Join meeting |
| UI-11 | Incoming call identity and accessible ringing state | 1 | Incoming dialog shows caller name, avatar, and video designation |
| UI-12 | Outgoing calling, ringing, cancel, and outcome feedback | 1 | Outgoing and incoming voice and video dialogs captured; cancel, decline, miss, and complete outcomes recorded |
| UI-13 | Presenter-focused screen share with thumbnail strip | 1 | Presenter canvas, thumbnail strip, and headed remote frames captured |
| UI-14 | Messaging sidebar, header, bubbles, composer | 1 | Fixture empty, loading, error, edited, deleted, reply, received, typing, attachment, upload, failed-send, and retry states captured |
| UI-15 | Meeting chat reuses authorized conversation | 1 | Meeting chat still uses inbox and conversation message APIs |
| UI-16 | Participant panel with moderation overflow | 1 | Eight-person participant panel captured with names, roles, and moderation |
| UI-17 | Call and meeting history distinctions | 1 | Incoming and outgoing call outcomes plus scheduled, active, completed, and cancelled meeting cards captured |
| UI-18 | Invitation cards with authorized actions | 1 | Scheduled invitation cards show organizer, time, duration, status, and authorized actions |
| UI-19 | Schedule form, upcoming list, waiting room | 1 | Waiting-room screenshot shows admission status and cancel request |
| UI-20 | Responsive 1920–320 and four roles | 0.5 | Four-role entry and six viewports passed without document overflow; not every meeting surface was recaptured at every width |
| UI-21 | Keyboard, names, focus, reduced motion | 0.5 | axe-core reported no violations on representative surfaces; VoiceOver and NVDA remain deferred |
| UI-22 | Panel open/close does not recreate media | 1 | Media session stays in MeetingStage; two-session media acceptance passed after panel UI changes |
| UI-23 | Original-data preservation and disposable fixtures | 1 | After testing: 8 users, 1 preserved completed original meeting, 0 fixtures, original notifications retained, 2 conversations, 2 project messages |
| UI-24 | Security and media authorization unchanged | 1 | Label, runtime, revocation, and media suites rerun after the UI corrections |

After-state total after 14P-FINAL: 23 / 24 = 95.83%. Previous 14P-UI after-state was 18.5 / 24.

Source completion is higher than genuine browser evidence. Accessibility remains partial. Physical camera and microphone remain unverified.
