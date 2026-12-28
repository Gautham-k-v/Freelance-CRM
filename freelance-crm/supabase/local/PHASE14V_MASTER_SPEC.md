# Phase 14V master specification

Sanitized. Do not record credentials, tokens, original message bodies, original account emails, or private media here.

## Objective

Perform a comprehensive visual and source-code audit of the entire Freelance CRM application. Identify and correct every confirmed visual inconsistency, unstyled component, raw control, unfinished layout, and design element that does not match the accepted Phase 14U design system.

This is a global design-quality refinement phase, not a new feature-development phase. Do not redesign already polished components unnecessarily.

## Prerequisites

- Complete Phase 14P-FINAL before starting.
- Continue on `feature/advanced-meeting-platform`.
- Use the actual latest synchronized feature HEAD after Phase 14P-FINAL.
- Keep PR `#9` open against `develop`.
- Do not reset to an older commit, merge PR `#9`, modify `main`, deploy, or start Phase 15.

## Design system

Use Phase 14U tokens as the single source of truth:

- Primary `#4f46e5`, hover `#4338ca`, active `#3730a3`
- Page `#f5f6fa`, surface `#ffffff`
- Text `#111827`, muted `#5b6472`, faint `#616b78`
- Danger `#b91c1c`, success `#047857`, warning `#b45309`, information `#0369a1`

Preserve Inter, spacing, radius, shadows, hierarchy, icons, control heights, breakpoints, and the indigo identity. Preserve the dark meeting media canvas. Do not introduce another global theme.

## Subphases

- 14V-A Complete application inventory
- 14V-B Raw and unstyled component detection
- 14V-C Global button standardization
- 14V-D Forms and input standardization
- 14V-E Layout and typography consistency
- 14V-F Tables, lists, and data presentation
- 14V-G Cards, badges, and dashboard consistency
- 14V-H Dialogs, dropdowns, drawers, and overlays
- 14V-I Feedback and interaction states
- 14V-J Navigation and global shell consistency
- 14V-K Messaging and meeting design integration
- 14V-L Responsive design audit
- 14V-M Accessibility and interaction quality
- 14V-N Design-system enforcement

## Preservation

Do not modify schemas, RLS, authentication, authorization, media tokens, account lifecycle, project relationships, meeting lifecycle, notification delivery, or financial calculations. Preserve public tracking isolation. Preserve original data. Use disposable fixtures and fixture-specific cleanup.

## Git

Commit and push each verified improvement. Do not squash, rebase, or force-push. Do not commit private screenshots, credentials, tokens, media, or raw backups.

## Completion

The phase is complete only when every implemented route is inventoried and reviewed, confirmed unstyled controls are corrected or documented as intentional exceptions, regression and CI pass, original data is preserved, and durable design rules are documented.

Do not claim that zero raw HTML elements remain. The requirement is zero confirmed unintended unstyled controls.

## Updated execution authorization

The listed starting feature HEAD for the updated authorization was `21632aafea919b3560ad9bdf2724fe89e083c3a2`. Later verified Phase 14V commits already exist on `feature/advanced-meeting-platform`. Do not reset to the older commit. Preserve every accepted feature commit.

R69 remains an unresolved security acceptance item until it is reconciled against `PHASE14P_MASTER_SPEC.md`. Do not claim that JWT expiration automatically terminates an established connection. Before reporting final merge readiness, measure and document:

- Maximum observed unauthorized media exposure
- Reconciliation frequency
- Reconnection removal latency
- Behavior during temporary media-administration failure
- Behavior when reconnection occurs immediately before token expiration
- Whether unauthorized media access can persist beyond token expiration
- Whether repeated reconnect attempts can sustain unauthorized media access
- Supported mitigation and remaining limitations

If the mandatory security contract is not satisfied, report a merge blocker. Do not silently accept or downgrade a mandatory security requirement.
