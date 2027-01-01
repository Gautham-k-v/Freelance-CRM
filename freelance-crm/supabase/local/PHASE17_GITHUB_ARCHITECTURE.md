# Phase 17 GitHub architecture

Sanitized. Do not record private keys, installation tokens, webhook secrets, raw GitHub payloads, or authorization headers.

## Decision

Use a GitHub App with read-only installation permissions, short-lived installation access tokens, and server-side authentication.

This choice does not conflict with recovered requirements. The 30 November 2026 foundation requires administrator-controlled repository connections, server-side GitHub API requests, and no tokens in frontend-accessible tables. A GitHub App satisfies those constraints more tightly than a personal access token or user OAuth token.

The operator created and installed the App on the authorized repository. Credentials remain only in protected local environment files. They must never be pasted into chat.

## Comparison

| Criterion | A. GitHub App installation | B. Fine-grained personal access token | C. GitHub OAuth user authorization |
| --- | --- | --- | --- |
| Security | App private key stays server-side. Installation tokens expire after about one hour. | Long-lived user token. Compromise grants every selected repository until revoked. | User token tied to one person's GitHub account and session lifecycle. |
| Repository access isolation | Installation is limited to selected repositories. The CRM still verifies that a requested repository belongs to the configured installation. | Token can be scoped, but it remains a user credential. | Access follows the authorizing user's GitHub permissions, which can exceed CRM intent. |
| Credential lifecycle | JWT signed with the App private key, then a short-lived installation token. | Manual rotation. Easy to forget. | Refresh and re-authorization depend on the user remaining authorized. |
| Revocation | Uninstalling the App or removing a repository immediately removes access. | Revoke the token in GitHub settings. | User can revoke the OAuth grant; CRM access then fails closed. |
| Private repository support | Yes, after the App is installed on that repository. | Yes, if the token includes the repository. | Yes, if the user can see the repository. |
| Installation complexity | Manual App creation and selected-repository installation. | Lowest setup effort. | Requires OAuth callback, state, and user consent screens. |
| Rate limits | Installation rate limit is higher and isolated from a personal user quota. | Uses the token owner's rate limit. | Uses the authorizing user's rate limit. |
| Local development | App ID, installation ID, and private key in gitignored function env. | Token in gitignored function env. | Client ID and secret plus callback handling. |
| Hosted deployment | Same secrets in hosted function environment. Webhooks optional later. | Same token placement, weaker lifecycle. | Hosted callback URL and secret rotation. |
| Operational maintenance | Rotate the private key; reinstall or update repository selection. | Rotate the PAT. | Re-authorize when the user leaves or loses access. |

A personal access token is rejected as the primary architecture because it is a long-lived user credential and is easier to over-scope. OAuth user authorization is rejected as the primary architecture because repository access would follow one GitHub user rather than an administrator-controlled App installation.

## Selected authentication flow

1. The Edge Function reads `GITHUB_APP_ID`, `GITHUB_APP_INSTALLATION_ID`, and `GITHUB_APP_PRIVATE_KEY` from the server environment.
2. The function signs a short-lived App JWT.
3. The function exchanges that JWT for an installation access token from the fixed GitHub API origin `https://api.github.com`.
4. The function uses the installation token only in memory for GitHub reads.
5. The frontend never receives the private key, JWT, or installation token.

The frontend may submit a project id and a canonical repository identity. It must not submit an installation id, API host, or arbitrary URL for server-side fetches. The server uses the configured installation id only.

## Permissions

Minimum read-only repository permissions:

- Metadata: read
- Contents: read, only because private commit listing requires it
- Pull requests: read

Do not request Issues permission. Issues are outside the recovered activity schema.

Do not request repository administration, write, deployment, organization-wide, or unnecessary user permissions.

Install the App on selected repositories only.

## Trusted API boundary

All GitHub requests use `https://api.github.com`. Redirects to other hosts are rejected. Repository owner and name are validated against the installed connection row and GitHub's returned repository id. The CRM does not download source archives, diffs, or file contents to populate activity.

## Data contract

Reuse `project_github_connections` and `project_github_activity`.

Connection rows remain administrator-only. Activity rows remain private until an administrator publishes them. Refresh must not change `client_visible`. Disconnecting preserves activity.

New synchronization tables may store job leases, sanitized status, and last successful synchronization. They must not store tokens, raw payloads, emails, diffs, file lists, branch names, or review text.

## Branch activity

Recovered requirements asked for commits and pull requests. The installed schema forbids branch names. Branch activity is not mandatory. Phase 17 will not add branch columns or expose branch names. A later privacy-preserving branch summary would need separate authorization.

## Synchronization

Manual Sync now and a durable local worker will claim one connection at a time, fetch approved metadata, sanitize it, and upsert by `(project_id, activity_type, github_id)`. Newer provider timestamps win. Older events must not overwrite newer stored state.

Default automatic interval: 15 minutes. This is intentionally slower than media, payment, receipt, and notification workers.

## Webhooks

Recovered requirements listed future webhooks. They do not mandate webhook ingestion for the first implementation. Manual and scheduled synchronization can satisfy local acceptance.

R-17 classification:

- Previous genuine-acceptance classification: hosted webhook delivery treated as an unmet Phase 17 gap, scored 0.7.
- Corrected classification: optional architecture alternative. Scheduled polling is the selected synchronization path and is the polling-equivalent acceptance path.
- R-17 is a review requirement, not a mandatory functional webhook requirement and not a hosted production requirement for this phase.
- Hosted webhook delivery, if later implemented, belongs with Phase 19 and must verify signatures on exact raw bytes.

If a webhook receiver is added later, it must verify `X-Hub-Signature-256` against exact raw bytes, reject unsigned or modified requests, and store no unnecessary raw payload. This phase will not reopen a temporary public tunnel.

## Publication

Synchronized titles are untrusted text. Clients see only published rows. Publication must not automatically expose private repository URLs. Client UI will render sanitized summaries and timestamps. Administrator UI may show canonical GitHub links for connected repositories.

## Role boundary

Developers and employers remain denied. No recovered requirement explicitly grants them GitHub access. Expanding that boundary needs separate authorization.

## Notifications

Notify administrators only for persistent synchronization or authorization failure. Temporary authorization failures do not notify. Persistent failure is three claimed synchronization attempts. Authorization-class codes `authorization_required`, `revoked`, and `not_found` notify `github.authorization_revoked`. Other repeated failures notify `github.sync_failed`. Notices are administrator-only, generic, and deduplicated. A later successful synchronization resets the attempt count. Notify clients only after explicit publication, and only through existing preference-aware notification contracts. Do not notify on every commit or every successful poll. Preserve the original six pending outbox rows. Simulated provider error codes are not genuine GitHub revocation.

## Secret handling

Local secrets belong in `supabase/functions/.env.local`. Hosted secrets belong in the hosted function environment. No `VITE_` GitHub secret is permitted. Logs may record sanitized status codes and connection ids, never keys, tokens, or raw payloads.

## Stop gate

Do not create or install a GitHub App without operator authorization. After the App exists, the operator stores credentials in the protected local environment file. Genuine API acceptance uses an explicitly authorized read-only repository and must not modify the Freelance CRM repository solely to create test activity.
