# Phase 15A acceptance

Sanitized. No credentials, original emails, original message bodies, or tokens.

## Identities

- Feature branch: `feature/notification-delivery-workers`
- Starting HEAD: `78689d261831a15f5cad5e576494c5550940b569`
- Spec commit: `342620f5c65534c83bd4fa121f632354d03b1181`
- `origin/develop`: `3932cd6f2419ac77518076a9a0d628ad92b08e83`
- `origin/main`: `7ba4755bf6b86525986d235c5947d92098eca237`
- PR `#10` remains open against `develop`

## Comparator root cause

The `--messaging-installed` comparator failed because `freelance_crm_concurrency_test` never received `meeting_platform_active_revoke.sql`. Working-local already had:

| Trigger | Table | Function |
| --- | --- | --- |
| `meeting_profiles_revoke_media` | `public.profiles` | `meeting_profiles_revoke_media()` |
| `meeting_assignment_revoke_media` | `public.project_assignments` | `meeting_assignment_revoke_media()` |
| `meeting_project_revoke_media` | `public.projects` | `meeting_project_revoke_media()` |
| `meeting_membership_revoke_media` | `public.conversation_members` | `meeting_membership_revoke_media()` |

Install order: after `meeting_platform_identity_reconcile.sql`. The correction applied the authoritative revoke install to the disposable database and required the three compared-table revoke triggers. Meeting revocation was not weakened. The 8000 ms bound remains `ENFORCED_BOUND_MS = 8000`.

## Verification

- Project notification SQL checks passed and rolled back.
- Receipt preparation SQL checks passed and rolled back.
- Phase 15A rollback and reinstall on the disposable database passed.
- Live worker, scheduler, reminder, and receipt fixture checks passed.
- Four-role desktop and mobile notification UI checks passed.
- Manual screen-reader testing was not run.
- External email delivery is at-least-once. If a provider accepts a message and the worker loses the response, a retry can send a duplicate.

## Residual production work

Hosted scheduling, Resend, Razorpay, and automatic PDF receipts remain deferred. PR `#10` merge and Phase 15 closure are recorded in `PHASE15_CLOSURE.md`.
