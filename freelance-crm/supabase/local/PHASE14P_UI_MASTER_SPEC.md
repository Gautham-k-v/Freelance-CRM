# Phase 14P-UI master specification

Sanitized. Do not record credentials, tokens, original message bodies, original account emails, or private media here.

## Objective

Refine the accepted Phase 14P meeting platform and the existing messaging workspace into a professional collaboration experience. Visual inspiration may come from common meeting and chat products. Do not copy their branding or replace the Freelance CRM identity.

This is a UI/UX refinement. Do not add unrelated business features. Do not weaken accepted security or media authorization.

## Starting baseline

- Repository: `Gautham-k-v/Freelance-CRM`
- Branch: `feature/advanced-meeting-platform`
- Pull request: `#9` against `develop`, unmerged
- Verified HEAD at UI-phase start: `6735370de9364dfff5d4766fb3d7396f0a739930`
- `origin/develop`: `2200ce2c0d8fa9930f973da749472285897c6dec`
- `origin/main`: `7ba4755bf6b86525986d235c5947d92098eca237`
- Phase 14P-N: no commits, documents, or recovery checkpoint exist on this branch. Continue from the latest synchronized feature HEAD.

## Design system

Retain the accepted Phase 14U tokens, Inter typography, Button, Modal, ToastProvider, and responsive shells. A dark media canvas is allowed. Surrounding chrome stays on the light CRM system. Do not add another theme or CSS framework.

## Subphases

- 14P-UI-A visual audit and before screenshots
- 14P-UI-B meeting workspace and participant grid
- 14P-UI-C meeting control bar
- 14P-UI-D pre-join and calling interfaces
- 14P-UI-E screen sharing and presenter layout
- 14P-UI-F messaging and chat refinement
- 14P-UI-G meeting chat and participant panel
- 14P-UI-H call history and invitation presentation
- 14P-UI-I scheduled meetings and waiting rooms
- 14P-UI-J responsive design, accessibility, media lifecycle, and regression

## Security invariants

- Account eligibility and conversation authorization remain authoritative.
- Waiting participants receive no remote meeting media before admission.
- Local preview must not publish media or request a meeting token.
- Camera and microphone access require explicit user interaction.
- Meeting participation does not grant new conversation access.
- Meeting chat reuses the existing conversation architecture.
- Public tracking does not load LiveKit.
- Opening panels, resizing, or switching layout must not recreate the media session.

## Git

Continue on `feature/advanced-meeting-platform`. Commit and push each verified improvement. Do not merge PR `#9`, modify `main`, deploy, or start Phase 15.

## Completion phrase

PHASE 14P-UI PROFESSIONAL MEETING AND CHAT EXPERIENCE COMPLETE — READY FOR FINAL VISUAL REVIEW AND MERGE AUTHORIZATION.
