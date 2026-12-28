# Phase 14 recovery

Sanitized checkpoint log. Do not record credentials, tokens, or private message bodies here.

## Current checkpoint

- Subphase: 14O complete
- Branch: `develop`
- Accepted feature HEAD: `a2bbd5e47fc64fbf2afb7c753c5b870d90c6547d`
- Merge commit: `84e6385a12ed4c438c324c3b3fd891aa507e858f`
- Merge parents: `041ad48f6d2be465b6b2534b0877a675a6795817` and `a2bbd5e47fc64fbf2afb7c753c5b870d90c6547d`
- `origin/main`: `7ba4755bf6b86525986d235c5947d92098eca237`
- Option C acceptance: 100% (40.0 / 40)
- Working-local users: 8
- Working-local Google identities: 6
- Working-local projects: 2
- Working-local project messages: 0
- Working-local conversations: 2
- Working-local notifications: 2
- Working-local email outbox: 2
- Next operation: wait for Phase 15 authorization
- Pull request: https://github.com/Gautham-k-v/Freelance-CRM/pull/7 merged into `develop`
- Feature branch retained: `feature/full-messaging-platform`

## Completed

- Schema, access, queries, employer access, attachments, notifications
- Group membership lifecycle, disposable 9/9
- Attachment bind and verification, disposable 8/8
- Private realtime authorization, disposable 5/5
- Session-scoped presence and authorized typing events
- Direct-message access requires a current authorized relationship
- Multi-page missed-message recovery
- Complete disposable rollback files, including notifications, attachments, and employer access
- Genuine authenticated browser workspace checks for admin, developer, client, and employer at 1440, 768, and 375
- Two independent browser sessions covering live delivery, retry, reconnect, and revocation
- Live attachment prepare, upload, verify, bind, receive, download, integrity, and cancel
- Disposable SQL suites: 12/12, 9/9, 9/9, 8/8, 5/5
- Final HTTP security suite: 19/19
- Comparator unit tests: 28/28
- Live catalog comparator `--messaging-installed` passed
- Full disposable install, rollback, and reinstall preserved legacy message IDs, authors, timestamps, project associations, and receipts
- Lint clean, Vitest 165/165, local and GitHub Pages builds passed
- Phase 12C 23/23, 12C.1 18/18, tracking HTTP 21/21, disposable CRM regressions 307/307
- Fixture cleanup restored original counts
- Invitation, registration, and `rate_limit_counters` records were preserved
- Messaging limiter fixture rows were removed

## Install order

1. `messaging_platform_schema.sql`
2. `messaging_platform_access.sql`
3. `messaging_platform_queries.sql`
4. `messaging_employer_access.sql`
5. `messaging_attachments.sql`
6. `messaging_notifications.sql`
7. `messaging_group_management.sql`
8. `messaging_attachment_ops.sql`
9. `messaging_realtime.sql`

## Reverse rollback order

Disposable database only:

1. `messaging_realtime_rollback.sql`
2. `messaging_notifications_rollback.sql`
3. `messaging_attachment_ops_rollback.sql`
4. `messaging_attachments_rollback.sql`
5. `messaging_group_management_rollback.sql`
6. `messaging_employer_access_rollback.sql`
7. `messaging_platform_queries_rollback.sql`
8. `messaging_platform_access_rollback.sql`
9. `messaging_platform_schema_rollback.sql`

SQL rollback leaves the empty private `message-attachments` bucket in place. After confirming the bucket contains no objects, remove leftover objects and then the empty bucket through the Storage API. Do not delete storage rows directly.

## Remaining limitations

- Malware scanning is not implemented
- Signed attachment URLs remain valid for 60 seconds after issue
- Attachment rollback leaves the private bucket for Storage API cleanup
- Receipt `postgres_changes` subscriptions remain unfiltered; RLS still applies
- Hosted email workers remain disabled
- Hosted Supabase installation and production verification remain pending
- Malware scanning and messaging scalability remain production-readiness considerations
- Pull request merged into `develop` with a merge commit
- Feature branch retained
- Do not modify `main`
- Do not start Phase 15 automatically
