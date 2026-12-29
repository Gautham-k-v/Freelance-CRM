# Phase 15 recovery

Sanitized checkpoint log. Do not record credentials, tokens, original message bodies, original account emails, or private media.

## Current checkpoint

- Subphase: implementation committed, pull request pending
- Branch: `feature/notification-delivery-workers`
- Feature HEAD: `ba47296404aceff3d93143be1f6ad8a3ffe70682`
- Synchronized `develop`: `3932cd6f2419ac77518076a9a0d628ad92b08e83`
- `origin/main`: `7ba4755bf6b86525986d235c5947d92098eca237`
- Original completion score: 56%
- Production: unchanged
- Phase 16: not started

## Commits

- `4686df53a7b27cefc9797d840cdce1c644a846e9` docs(notifications): persist Phase 15 specification and baseline audit
- `ce670b358b7cf0d03164f9c2ebc4803d02488921` feat(notifications): add preference-aware outbox, reminders, and receipt prep
- `bb9e066f8ed0f4cf2515f7176fa505bf97490eec` feat(notifications): deliver sanitized local Mailpit email from the worker
- `ba47296404aceff3d93143be1f6ad8a3ffe70682` feat(notifications): add preferences, employer inbox, and delivery monitoring

## Verified locally

- Working database has Phase 15 SQL installed and rerun.
- Disposable database install, rerun, rollback, and reinstall succeeded.
- Original baseline restored: 8 Auth users, 7 Google identities, 4 active, 4 pending approval, 6 notifications, 6 pending outbox rows.
- Local Mailpit worker claimed and delivered one disposable fixture. HTML was escaped. Original outbox rows stayed pending.
- Concurrent fixture claims returned 1 and 0. Interrupted processing, rate-limit retry, and permanent failure passed in rolled-back SQL.
- Reminder create and dedupe passed. Completed tasks did not create reminders.
- Notification UI verified for administrator, developer, client, and employer, including mobile delivery monitoring and client preference persistence.
- ESLint passed. Vitest 39 files / 212 tests passed. Local and GitHub Pages builds passed.

## Next operation

Commit this recovery note, then open a pull request targeting `develop`.

Do not modify `main`. Do not deploy. Do not merge without explicit authorization. Do not deliver the six original outbox records during disposable testing.
