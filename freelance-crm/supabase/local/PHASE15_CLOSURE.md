# Phase 15 closure

Sanitized. Do not record credentials, tokens, original message bodies, original account emails, or private media.

## Result

PHASE 15B COMPLETE — NOTIFICATION DELIVERY, EMAIL WORKERS, SCHEDULED REMINDERS AND RECEIPT-DELIVERY PREPARATION MERGED INTO DEVELOP — READY FOR PHASE 16A.

PR `#10` was merged into `develop` with a normal merge commit. `main` is unchanged. Production was not deployed. Paid services were not activated. Phase 16A was not started.

## Identities

- Accepted feature HEAD before Phase 15B install and media-timing corrections: `75de55674fcb0fda354fd1c82b096d0e99929418`
- Final accepted feature HEAD merged by PR `#10`: `c0c569dd71b7adb4b814f1762e3f03454b74bfe0`
- Merge commit: `3ffa17d7985eb7cae8e6c574ed1c46a190d81954`
- Merge parents: `3932cd6f2419ac77518076a9a0d628ad92b08e83` and `c0c569dd71b7adb4b814f1762e3f03454b74bfe0`
- Merge tree identity: `2cdb05077d21520834b8bd32c4195cb6917f7715`, equal to the accepted feature tree
- `origin/main`: `7ba4755bf6b86525986d235c5947d92098eca237`
- Feature branch `feature/notification-delivery-workers` was retained
- Feature commits were preserved. The merge was not squashed or rebased

The closure documentation commit that records this file advances `develop` after the merge commit.

## Retained feature commits

- `4686df53a7b27cefc9797d840cdce1c644a846e9` docs(notifications): persist Phase 15 specification and baseline audit
- `ce670b358b7cf0d03164f9c2ebc4803d02488921` feat(notifications): add preference-aware outbox, reminders, and receipt prep
- `bb9e066f8ed0f4cf2515f7176fa505bf97490eec` feat(notifications): deliver sanitized local Mailpit email from the worker
- `ba47296404aceff3d93143be1f6ad8a3ffe70682` feat(notifications): add preferences, employer inbox, and delivery monitoring
- `a6f802bc09bf534a8ef4378cd7b865cf61cb27e1` docs(notifications): record Phase 15 recovery and deferred production setup
- `78689d261831a15f5cad5e576494c5550940b569` docs(notifications): record Phase 15 pull request and reminder acceptance
- `342620f5c65534c83bd4fa121f632354d03b1181` docs(notifications): persist Phase 15A completion and acceptance specification
- `9a4aef23f622de9fb21829df6a15ce35f938a1b9` feat(notifications): produce project assignment events and harden receipt prep
- `7004ed598a744bc3672d64eef02d33d07fcc4e5e` fix(catalog): require Phase 14 meeting-revocation triggers
- `780ad7c12fc0fd8d8da3196f40db731fd2af9545` feat(notifications): add local provider fault injection and scheduler locking
- `75de55674fcb0fda354fd1c82b096d0e99929418` test(notifications): add Phase 15A worker, scheduler, and UI acceptance
- `024a452842f3c4af64d2e125256a52162058dd6b` docs(install): record Phase 14 meeting revocation install order
- `c0c569dd71b7adb4b814f1762e3f03454b74bfe0` test(meetings): verify connected-media revocation during notification processing

## Notification acceptance

Persisted Phase 15 and Phase 15A evidence, reused because notification source was unchanged after `75de556`, covers:

- Project creation and assignment notifications
- Client, developer, and employer notification producers
- Privacy-safe assignment removal
- Notification preferences
- Durable outbox processing
- Actual Mailpit delivery
- Actual provider failure and recovery
- Retry and backoff
- Concurrent worker claims
- Scheduler locking
- Automatic reminder execution
- Administrator monitoring
- Authorized manual retry
- Four-role notification interfaces
- Secure receipt-delivery preparation

No mandatory local notification implementation requirement remains unresolved. External email delivery is at-least-once. Exactly-once external email delivery is not claimed.

## Database installation consistency

`SQL_EXECUTION_ORDER.md` now lists the Phase 14 meeting sequence, including `meeting_platform_identity_reconcile.sql` and then `meeting_platform_active_revoke.sql`.

Disposable rollback of active revocation removed the four triggers. Reinstalling the authoritative `meeting_platform_active_revoke.sql` restored:

- `meeting_profiles_revoke_media`
- `meeting_assignment_revoke_media`
- `meeting_project_revoke_media`
- `meeting_membership_revoke_media`

Intended rerun of the revoke install succeeded. Working-local triggers remained intact during the disposable rollback. Catalog comparator `--messaging-installed` passed. Relationship audit reported zero confirmed invalid relationships.

## Phase 14 security preservation

The Phase 15 and Phase 15A source diff did not change meeting authorization, media revocation SQL, reconciler, watchdog, supervisor, client signaling gate, or restart admission hold. `ENFORCED_BOUND_MS` remains `8000`.

Phase 15A added AFTER notification triggers on `projects` and `project_assignments`. Those triggers fire after the meeting-revocation triggers and can delay commit. Targeted connected-media tests ran while notification workers were active:

| Scenario | Observed media end |
| --- | --- |
| Developer removal | 991 ms |
| Client reassignment | 833 ms |
| Developer removal with reconciler stopped | 947 ms |

Maximum observed exposure was 991 ms. The accepted conditional 8000 ms bound was not weakened. Comprehensive live-media regression remains reserved for Phase 17A and Phase 18.

## Completion scoring

Scoring rubric retained for Phase 18:

- Functional implementation
- Local runtime acceptance
- Manual verification
- Hosted production readiness

Phase 15 recorded **95%**. Remaining local gaps were unimplemented project creation and assignment producers, a failing catalog comparator, and live provider-failure testing that had only SQL coverage.

Phase 15A recorded **94%**. Those three functional and runtime gaps were closed. The score was lower because Phase 15A counted remaining manual screen-reader verification and the absence of a fresh live R69 browser measurement, which the Phase 15 95% figure had not isolated.

Phase 15B local completion remains **94%**. Targeted connected-media checks passed, but they are not a substitute for the comprehensive live-media regression retained for Phase 17A and Phase 18. Manual screen-reader verification remains outstanding. Hosted production readiness remains **not ready**.

## Regression

Verified against the accepted feature HEAD `c0c569dd71b7adb4b814f1762e3f03454b74bfe0` and reused where source was unchanged:

- ESLint passed
- Vitest 212/212
- Notification SQL passed
- Phase 15A project and receipt SQL passed
- Actual worker and scheduler acceptance reused from Phase 15A
- Catalog comparator passed
- Relationship audit: zero confirmed invalid relationships
- Messaging runtime 12/12
- Meeting runtime 14/14
- Comparator unit tests 30/30
- Both production builds passed
- Feature push CI passed
- PR CI passed
- Post-merge `develop` CI passed
- Post-merge lint, Vitest 212/212, and both builds passed

The merge tree equals the accepted feature tree, so post-merge targeted runtime was not required beyond service health and original-outbox isolation.

## Original data

After acceptance and merge: 8 Auth users, 7 Google identities, 4 active accounts, 4 pending approval, leads 2 and 3, projects 1 and 2, grant `ebee4b7c-bda6-465e-b878-e93a3bfe5555`, assignment `3b0b3a72-45f0-4cbd-a490-de60515f09fb`, 2 conversations, 2 project messages, 6 original notifications, 6 original pending outbox rows with attempt count 0, completed meeting `131c8ee7-11dd-4eda-9ef6-ff9c0c92d8d4`, waiting meeting `861ad771-e74e-404f-8f61-b68f0af4e86a`, 11 `rate_limit_counters` rows, 0 fixture profiles.

The six original outbox rows were not delivered. Unrelated untracked files were preserved.

## Local services

Vite, Supabase Auth, Supabase REST, Edge Functions, Mailpit, LiveKit, client signaling gate, media reconciler, watchdog, and supervisor were healthy. The notification scheduler and worker completed a local cycle in Mailpit mode, claimed 0 original rows, and remained isolated from the six original pending outbox records.

Local notification startup:

1. Keep Phase 14 meeting files installed, including `meeting_platform_active_revoke.sql`
2. Keep Phase 15 and Phase 15A notification SQL installed
3. Serve Edge Functions with local Mailpit delivery
4. Start `scripts/start-notification-workers.mjs`

The scheduler uses a lease lock and recovers after restart. It is independent of the meeting-media workers.

## Delivery guarantees and limitations

- Local Mailpit delivery is verified for disposable `example.invalid` recipients
- Claiming uses `FOR UPDATE SKIP LOCKED`
- Retry backoff is 5, 15, 30, then 60 minutes
- Stuck processing recovery occurs after 15 minutes
- External email is at-least-once
- A lost provider response can produce a duplicate on retry
- Reminder dates use the UTC calendar date
- User-timezone reminder handling remains a Phase 16A requirement
- Manual screen-reader verification remains outstanding
- Comprehensive live-media regression remains for Phase 17A and Phase 18

## Receipt-delivery preparation

Private `payment-receipts` storage, hashed receipt links, PDF-only paths under `receipts/{recipient}/file.pdf`, and a 5 MiB limit are prepared. Automatic PDF generation, client download, and receipt email remain Phase 16C.

## Production requirements

Hosted scheduling, Resend, sender verification, hosted worker secrets, Razorpay, automatic PDF receipts, public media infrastructure, TLS, and TURN remain deferred to later authorized phases. Details: `PHASE15_PRODUCTION_SETUP.md`.

## Updated mandatory roadmap

Phase 16A: Complete remaining CRM business modules. Review user-timezone handling for reminders and correct it where required.

Phase 16B: Razorpay payment integration. Admin payment requests, client checkout, server-side order creation, signature verification, authenticated webhooks, idempotent payment recording, invoice balance synchronization and payment failure/refund handling.

Phase 16C: Automatic server-generated payment receipt PDF, automatic client download after verified payment, private receipt storage, authorized downloads, email delivery and financial synchronization.

Phase 17: GitHub integration.

Phase 17A: Final messaging, video-call and meeting completion, including physical devices, real-device testing, network recovery, accessibility and fresh acceptance scoring.

Phase 18: Full CRM functional QA, end-to-end testing, security, UI, accessibility, error correction, regression testing and complete technical and user documentation.

Phase 19: Production readiness, hosted email, scheduling, Razorpay live activation subject to authorization, public media infrastructure, TLS, TURN, monitoring, recovery and hosted acceptance.

Phase 20: Final demo and portfolio preparation.
