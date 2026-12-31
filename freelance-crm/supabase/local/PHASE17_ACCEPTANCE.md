# Phase 17 acceptance

Sanitized. This records local genuine GitHub App acceptance. It is not production readiness and it is not a merge authorization.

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

## Regression and database

- ESLint passed.
- Vitest: 257/257.
- GitHub runtime SQL: 14/14.
- GitHub security SQL: 12/12.
- Disposable concurrency: 307/307.
- Hardened catalog comparison passed.
- Relationship audit confirmed invalid relationships: 0.
- Both production builds passed.
- Bundle secret scan found no GitHub private key, installation token, or service-role key.
- Working-local rollback was refused.
- Disposable rollback and reinstall succeeded. A second Phase 17 install was refused.
- Original working-local baseline returned to 8 users, projects 1 and 2, empty GitHub tables, 6 notifications, and 6 pending outbox rows with attempt count 0.

## Remaining limitations

- Hosted webhook delivery remains deferred. No public tunnel was opened.
- Genuine repository rename or App uninstall was not performed.
- Manual screen-reader acceptance was not performed.
- Hosted Supabase was not deployed.
- Razorpay Live Mode remains disabled.
- Phase 19 payment and receipt blockers remain.
- Merge into `develop` still requires explicit approval.
