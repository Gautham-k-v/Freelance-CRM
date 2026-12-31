# Phase 17 acceptance

Sanitized. This records local genuine GitHub App acceptance and the final closure review. It is not production readiness and it is not a merge authorization.

## GitHub App

- App name: Freelance CRM Integration
- App ID: 6487731
- Installation ID: 199984163
- Installation account: Gautham-k-v
- Repository selection: selected
- Authorized repository: Gautham-k-v/Freelance-CRM
- Permissions: Contents read, Metadata read, Pull requests read
- Webhooks: disabled
- Private key stored only in the protected local secrets path and gitignored `supabase/functions/.env.local`

The installation listing returned exactly one repository, `Gautham-k-v/Freelance-CRM`. A GitHub installation token can still read some public repositories outside that selection. The CRM independently rejects repositories that are not in the installation listing.

## Genuine synchronization

Disposable CRM project 667 was connected to existing `Gautham-k-v/Freelance-CRM` activity. No GitHub commits or pull requests were manufactured.

- Verify, connect, manual sync, disconnect, and reconnect succeeded.
- First sync stored 41 rows: 28 commits and 13 pull requests.
- A second sync kept 41 rows.
- Concurrent sync returned 200 and 409.
- Pagination returned distinct commit pages and a next link.
- Token renewal produced a different short-lived installation token.
- Connecting `octocat/Hello-World` was rejected by the CRM installation boundary.

## Publication and privacy

Activity stayed private by default. An administrator published one sanitized summary. The owning client received only `client_summary`, activity type, and timestamp. Clients cannot select internal titles, URLs, author names, or GitHub identifiers from the activity table. Unpublish hid the row again.

Cross-client, developer, employer, pending, inactive, and anonymous access was denied in API and browser checks.

## Automatic synchronization

The independent worker uses a 15-minute interval. The first cycle claimed nothing because the job was not due. A later cycle claimed and synchronized the due disposable connection. Activity remained 41 rows. After fixture cleanup, a delayed worker cycle claimed 0 and did not recreate deleted rows.

## Failure and recovery

- Worker requests without the shared secret were rejected.
- A simulated `provider_unavailable` failure was recorded, then a later manual sync recovered.
- An expired lease was released, and a due worker cycle recovered synchronization.
- Simulated provider failure is distinct from genuine GitHub API reads.

## Browser, responsive, and accessibility

Administrator project 667 showed the connected repository, Sync now, publication controls, and genuine commit and pull request rows. The client page showed only the published summary. Required widths 1920, 1440, 1280, 1024, 768, 390, and 320 were checked. A narrow-screen filter clip was corrected. GitHub controls are labeled and keyboard-focusable. Disconnect confirmation closed with Escape. Manual screen-reader testing was not performed.

## Final closure review

R-17 was reclassified from a deferred hosted-webhook gap to a completed review of an optional architecture alternative. Scheduled polling remains the selected path.

R-22 used isolated CRM fixtures and simulated provider error codes. Temporary authorization failure did not notify. The third claimed authorization failure notified administrators only. Repeated failures were deduplicated. Client, developer, and employer accounts received no failure notice. Notice text contained no token, secret, or private repository detail. Recovery after a later successful synchronization reset the attempt count. Original pending outbox identifiers stayed unchanged. These checks are not genuine GitHub App uninstall or repository-removal evidence.

R-25 controlled SQL covered simulated rename, transfer, removal from the installation, revoked installation status, stable repository id, stale active connection, disconnect, reconnect, and recovery. Synchronization now resolves a stored repository by stable GitHub id and still requires installation membership. Genuine rename, transfer, removal, and App uninstall of `Gautham-k-v/Freelance-CRM` were not performed.

R-26 automated axe checks on the populated administrator GitHub page and the populated client project page reported 0 violations at 1280 and 320 CSS pixels. Disconnect confirmation used `role="dialog"`, `aria-modal="true"`, and `aria-labelledby`. Escape closed the dialog and restored focus to Disconnect. Search results moved with ArrowDown. Escape closed the result list. Manual screen-reader acceptance was not performed and remains a Phase 18 item.

The shared header search placeholder clipped at 320 CSS pixels. The defect affected the shared header. Empty placeholder padding was reduced, and the activity-alert chip is hidden below 360 CSS pixels so the bell remains the accessible notification control. Placeholder `Search CRM` was fully visible at 320, 375, 390, 768, 1024, 1280, 1440, and 1920 for the checked roles.

## Wrong-database regression execution

The first full Phase 17 regression command used working-local `postgres` for every SQL suite and did not stop on the first failure.

Disposable-only suites invoked against working-local:

- `save_project_atomic_runtime_test.sql`
- `messaging_platform_runtime_test.sql`
- `messaging_platform_queries_runtime_test.sql`
- `messaging_group_management_runtime_test.sql`
- `messaging_attachment_ops_runtime_test.sql`
- `messaging_realtime_runtime_test.sql`
- `meeting_platform_runtime_test.sql`
- `phase15a_project_notification_runtime_test.sql`

Those files already refused `postgres` before writes. Working-local counts stayed intact.

Working-local suites that ran while Phase 17 fixtures were present:

- `phase16a_final_timezone_scheduler_test.sql` failed `original_outbox_untouched` because pending outbox was not 6, then rolled back.
- `auth_phase11_admin_approval_runtime_test.sql` failed `existing_pending_developers_untouched` because pending developer count was 4, then rolled back.
- `phase16c_payment_receipts_concurrency_test.sql` failed `Choose an active client account` inside `BEGIN` and rolled back when the session closed.

`phase15a_receipt_runtime_test.sql` was already targeted at `freelance_crm_concurrency_test` and failed `A notification recipient is required` during that mixed run. Later isolated re-runs after fixture cleanup passed. Original baseline identifiers were restored before this closure review and re-verified after the closure fixtures were removed.

Root cause: the regression command hardcoded `-d postgres` and lacked fail-fast control, so disposable-only files were sent to the wrong database and working-local suites ran against a fixture-bearing baseline.

## Regression and database

Fresh closure results:

- ESLint passed.
- Vitest: 260/260.
- GitHub runtime SQL: 14/14.
- GitHub security SQL: 12/12.
- GitHub notification SQL: 16/16.
- GitHub lifecycle SQL: 9/9.
- Database identity guard test passed. Disposable-only files rejected working-local `postgres`. Working-local GitHub files rejected `freelance_crm_concurrency_test`. Working-local project and profile counts stayed unchanged.
- Phase 15 notification runtime passed on working-local.
- Phase 15A project notification and receipt suites passed on `freelance_crm_concurrency_test` after disposable-only prerequisites were seeded and then removed.
- Disposable concurrency: 307/307.
- Hardened catalog comparison passed.
- Relationship audit confirmed invalid relationships: 0.
- Both production builds passed.
- Bundle secret scan found no GitHub private key, installation token, or service-role key.
- Working-local rollback was refused.
- Original working-local baseline fingerprints matched after fixture cleanup and after the fresh regression.

## Remaining limitations

- Hosted webhook delivery remains an optional later alternative. No public tunnel was opened.
- Genuine repository rename, transfer, removal, or App uninstall was not performed.
- Manual screen-reader acceptance was not performed.
- Hosted Supabase was not deployed.
- Razorpay Live Mode remains disabled.
- Phase 19 payment and receipt blockers remain.
- Merge into `develop` still requires explicit approval.
