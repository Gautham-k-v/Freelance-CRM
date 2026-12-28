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
| UI-03 | Participant grid for 1–8 people | 0.5 | One- and two-tile layouts verified in browser; 3–8 layouts are CSS-only |
| UI-04 | Aspect-ratio preserving video and camera-off placeholders | 1 | Contain-fit tiles and initials placeholders captured |
| UI-05 | Name, microphone, camera, host on tiles | 1 | Two-tile video call shows names and media state |
| UI-06 | Subtle active-speaker highlight | 0.5 | Tile outline class exists; two-speaker highlight was not separately captured |
| UI-07 | Accessible meeting control bar | 1 | Named icon controls; device selects moved into settings |
| UI-08 | Leave versus end-for-everyone distinction and confirmation | 1 | Leave and End meeting remain distinct; end uses confirmation |
| UI-09 | Mobile More menu for secondary controls | 1 | 375px meeting screenshot shows essential icon controls and More |
| UI-10 | Pre-join preview without publishing or token issue | 1 | Pre-join screenshot shows local preview and Join meeting |
| UI-11 | Incoming call identity and accessible ringing state | 1 | Incoming dialog shows caller name, avatar, and video designation |
| UI-12 | Outgoing calling, ringing, cancel, and outcome feedback | 0.5 | Outgoing dialog shows recipient and ringing; not every outcome was recaptured |
| UI-13 | Presenter-focused screen share with thumbnail strip | 0.5 | Headed screen-share transport passed; presenter layout was not recaptured after the UI change |
| UI-14 | Messaging sidebar, header, bubbles, composer | 0.5 | Header, schedule collapse, and composer placement improved; message-bubble states were not recaptured with live messages |
| UI-15 | Meeting chat reuses authorized conversation | 1 | Meeting chat still uses inbox and conversation message APIs |
| UI-16 | Participant panel with moderation overflow | 0.5 | Participant panel and Admit/Reject captured; moderation menu density remains tight |
| UI-17 | Call and meeting history distinctions | 0.5 | History cards implemented; empty history captured |
| UI-18 | Invitation cards with authorized actions | 0.5 | Invitation cards implemented; no scheduled invitation screenshot |
| UI-19 | Schedule form, upcoming list, waiting room | 1 | Waiting-room screenshot shows admission status and cancel request |
| UI-20 | Responsive 1920–320 and four roles | 0.5 | Four-role entry and six viewports passed without document overflow; not every meeting surface was recaptured at every width |
| UI-21 | Keyboard, names, focus, reduced motion | 0.5 | Control names and reduced-motion rules exist; axe and VoiceOver/NVDA were not run |
| UI-22 | Panel open/close does not recreate media | 1 | Media session stays in MeetingStage; two-session media acceptance passed after panel UI changes |
| UI-23 | Original-data preservation and disposable fixtures | 1 | After testing: 8 users, 0 meetings, 0 fixtures, 4 notifications, 2 conversations, 2 project messages |
| UI-24 | Security and media authorization unchanged | 0.5 | Token grants unchanged; admitted-only label RPC added locally; full security suite was not fully rerun |

After-state total: 18.5 / 24 = 77.08%.

Source completion is higher than genuine browser evidence. Accessibility remains partial. Physical camera and microphone remain unverified.
