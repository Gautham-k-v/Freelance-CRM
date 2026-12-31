# Phase 17 acceptance

Sanitized checkpoint. This is not final Phase 17 acceptance.

## Stop gate

GitHub App credentials are not configured. Genuine installation authentication, repository reads, commits, pull requests, pagination, and revoked-access behavior are not accepted.

Do not paste a private key or installation token into chat. Store them only in `supabase/functions/.env.local` after explicit authorization to create and install the App. Follow `PHASE17_GITHUB_SETUP.md`.

## Verified in this checkpoint

- Working-local and remote `develop` remained `d3e8cb2c85b348f363139596e8211858f9667a5e` at the start.
- `origin/main` remained `7ba4755bf6b86525986d235c5947d92098eca237`.
- Feature branch `feature/github-project-integration` was created from that `develop` commit.
- `github_integration.sql` is the recovered foundation. Phase 17 adds sync jobs, publication summaries, and RPCs without branch columns or credential columns.
- Runtime SQL: 14/14 passed and rolled back.
- Security SQL: administrator, owning client, cross-client, developer, employer, pending, and anonymous checks passed and rolled back.
- Vitest GitHub identity and client tests passed.
- Administrator project page showed connection status, Sync now, disconnect confirmation, private commit text, and published pull request text.
- Sync now failed closed with `not_configured` and did not expose a token.
- An unsafe repository identity was rejected before a server request.
- Client project page showed only `Approved fixture progress`. The private commit and repository URL were not shown.
- Disposable UI fixtures and their two sent outbox rows were removed. Original counts returned to 8 users, projects 1 and 2, 6 notifications, and 6 pending outbox rows with attempt count 0. GitHub tables are empty again.

## Not accepted yet

- Genuine GitHub API reads.
- Hosted webhook delivery. Webhooks are not mandatory for the first implementation, and no public tunnel was opened.
- Full responsive matrix and automated accessibility sweep.
- Full regression. Disposable install, rollback, and reinstall were demonstrated on `freelance_crm_concurrency_test` after the rollback dropped the publication trigger before its function.
- Full regression.
- Pull request merge. Merge still requires explicit final authorization.
