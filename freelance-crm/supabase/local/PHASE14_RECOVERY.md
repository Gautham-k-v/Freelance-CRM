# Phase 14 recovery

Sanitized checkpoint log. Do not record credentials, tokens, or private message bodies here.

## Current checkpoint

- Subphase: 14M acceptance
- Branch: `feature/full-messaging-platform`
- Base: `develop` `041ad48f6d2be465b6b2534b0877a675a6795817`
- Fresh Option C baseline: 30.00% (12.0 / 40)
- Working-local users: 8
- Working-local Google identities: 6
- Working-local projects: 2
- Working-local project messages: 0
- Working-local conversations: 2
- Working-local notifications: 2
- Working-local email outbox: 2
- Next operation: open pull request against `develop` and wait for merge authorization

## Completed

- Schema, access, queries, employer access, attachments, notifications
- Group membership lifecycle, disposable 9/9
- Attachment bind and verification, disposable 8/8
- Private realtime authorization, disposable 5/5
- Messaging workspace with attachments, receipts, presence, and group controls
- Messaging comparator mode; older modes fail closed
- Working-local HTTP acceptance 19/19
- Two authenticated realtime clients: authorized delivery succeeded; unrelated private subscribe failed
- Disposable SQL suites: 12/12, 9/9, 9/9, 8/8, 5/5
- Lint clean, Vitest 164/164, local and GitHub Pages builds passed
- Phase 12C 23/23 and 12C.1 18/18
- Fixture cleanup restored original counts

## Remaining

- Genuine browser workspace verification at 1440, 768, and 375
- Pull request against `develop`
- Do not merge without explicit authorization
- Do not modify `main`
- Do not start Phase 15
