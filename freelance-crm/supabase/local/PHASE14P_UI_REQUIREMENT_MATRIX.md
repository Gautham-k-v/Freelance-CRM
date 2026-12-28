# Phase 14P-UI requirement-to-evidence matrix

Sanitized. Scores are evidence-based and are not forced to 100%.

Scoring: 1 complete, 0.5 partial, 0 missing.

## Before-state scores

| ID | Requirement | Before | Evidence |
| --- | --- | --- | --- |
| UI-01 | Meeting title, status, duration, participant count, quality | 0.5 | Title, status, and duration exist; count and compact quality hierarchy do not |
| UI-02 | Dark media canvas with light CRM chrome | 0.5 | Dark canvas exists; surrounding meeting chrome is sparse |
| UI-03 | Participant grid for 1–8 people | 0 | Raw video nodes, no tile grid |
| UI-04 | Aspect-ratio preserving video and camera-off placeholders | 0 | Cover-fit raw video; no avatar placeholder |
| UI-05 | Name, microphone, camera, host on tiles | 0 | Names only in a side list |
| UI-06 | Subtle active-speaker highlight | 0.5 | Outline class exists; tiles do not |
| UI-07 | Accessible meeting control bar | 0.5 | Named text buttons; native selects; wrapping layout |
| UI-08 | Leave versus end-for-everyone distinction and confirmation | 0.5 | Separate buttons exist; no confirmation |
| UI-09 | Mobile More menu for secondary controls | 0 | All controls remain in the wrapping row |
| UI-10 | Pre-join preview without publishing or token issue | 0 | Stage connects immediately after join or accept |
| UI-11 | Incoming call identity and accessible ringing state | 0.5 | Dialog exists; caller identity missing |
| UI-12 | Outgoing calling, ringing, cancel, and outcome feedback | 0.5 | Cancel exists; recipient and outcomes are incomplete |
| UI-13 | Presenter-focused screen share with thumbnail strip | 0.5 | Contain-fit share video exists; no presenter strip |
| UI-14 | Messaging sidebar, header, bubbles, composer | 0.5 | Functional workspace; detached composer and wrapping actions |
| UI-15 | Meeting chat reuses authorized conversation | 0.5 | Existing APIs used; panel layout and states are minimal |
| UI-16 | Participant panel with moderation overflow | 0.5 | Host actions exist as always-visible buttons |
| UI-17 | Call and meeting history distinctions | 0 | Plain status text |
| UI-18 | Invitation cards with authorized actions | 0.5 | Actions exist; presentation is a plain list |
| UI-19 | Schedule form, upcoming list, waiting room | 0.5 | Functions exist; waiting room is not a dedicated interface |
| UI-20 | Responsive 1920–320 and four roles | 0.5 | Prior 14P viewport checks passed functionally; current meeting overlay fails visual coverage |
| UI-21 | Keyboard, names, focus, reduced motion | 0.5 | CRM focus styles exist; meeting controls are incomplete |
| UI-22 | Panel open/close does not recreate media | 0.5 | Chat toggle is local state; tile remount risk remains until implementation |
| UI-23 | Original-data preservation and disposable fixtures | 1 | Before capture cleaned fixtures; original counts restored |
| UI-24 | Security and media authorization unchanged | 1 | Audit did not change authorization code |

Before-state total: 10.5 / 24 = 43.75%.

This is a visual baseline, not a functional regression of Phase 14P media or authorization.
