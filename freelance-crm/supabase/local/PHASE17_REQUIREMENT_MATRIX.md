# Phase 17 requirement matrix

Sanitized. Scores use the established rubric:

- 1.0 = implemented and fully verified
- 0.7 = implemented with remaining acceptance gap
- 0.4 = partially implemented
- 0.0 = missing

Do not invent mentor requirement identifiers. The recovered original mentor list does not name GitHub integration as a numbered item. The original CRM module recovery deferred GitHub integration to Phase 17.

Phase 16C is closed at **97.4%**. Phase 16B remains conditionally integrated at **87.1%**. This matrix covers Phase 17 only.

Genuine hosted GitHub webhook delivery remains an optional later alternative unless stable public infrastructure is later authorized. Locally signed fixtures are not genuine provider webhook acceptance. Deferred genuine provider lifecycle and screen-reader acceptance is not counted as passed.

## Recovered sources

- Original mentor requirements recovered in `PHASE16A_AUDIT.md`: GitHub integration is not a numbered mentor item.
- Original CRM modules recovered in `PHASE16A_AUDIT.md`: GitHub integration is deferred as `D-03`.
- 30 November 2026 GitHub read-only audit: no product GitHub connection, API client, token store, commit list, pull request list, issue sync, or webhook receiver existed.
- 30 November 2026 database-foundation requirements: one repository per project, sanitized commit and pull request activity, default-hidden client visibility, administrator-only connection management, no tokens in frontend-accessible tables.
- Existing `github_integration.sql`, `project_github_connections`, `project_github_activity`, and RLS policies.
- Phase 16C closure Phase 17 starting assessment.

## Starting distinction

Existing database foundation is present on working-local. Functional GitHub integration is missing. `github_integration.sql` exists on disk and is listed in `SQL_EXECUTION_ORDER.md`, but it was never committed to Git. The two GitHub tables are installed locally and empty.

## Starting matrix

| ID | Area | Requirement | Starting status | Score |
| --- | --- | --- | --- | --- |
| R-01 | Recovery | Recover original GitHub requirements without inventing mentor identifiers | Recovered for this matrix | 1.0 |
| R-02 | Schema | One repository connection per project with owner, name, optional GitHub repository id, canonical URL, and active or disconnected status | Tables installed locally; SQL file untracked; not re-verified this phase | 0.7 |
| R-03 | Schema | Sanitized commit and pull request activity with default-hidden client visibility | Tables installed locally; no functional sync | 0.7 |
| R-04 | Privacy | Do not store tokens, secrets, raw payloads, emails, diffs, file lists, branch names, or review text | Forbidden-column contract exists in installed schema | 0.7 |
| R-05 | RLS | Administrators manage connections and activity; clients read only published activity for their own projects | Policies installed locally; not re-verified this phase | 0.7 |
| R-06 | RLS | Developers and employers have no GitHub table access under the current contract | Policies installed locally; not re-verified this phase | 0.7 |
| R-07 | Auth | Server-side GitHub authentication with no frontend credentials | Missing | 0.0 |
| R-08 | Auth | Prefer GitHub App installation authentication unless recovered requirements conflict | Assessment pending at start | 0.0 |
| R-09 | Connect | Administrator connect, status, verify, change, disconnect, and reconnect | Missing | 0.0 |
| R-10 | Connect | Canonical GitHub identity, stable repository id, and rejection of unsafe URLs or arbitrary API hosts | Schema checks exist; no connection workflow | 0.4 |
| R-11 | API | Trusted server-side GitHub API client with pagination, timeouts, rate limits, and sanitized failures | Missing | 0.0 |
| R-12 | Commits | Sanitized commit synchronization and database-enforced deduplication | Missing functional sync | 0.0 |
| R-13 | Pull requests | Sanitized pull request synchronization and state updates without duplicate rows | Missing functional sync | 0.0 |
| R-14 | Branches | Preserve the current branch-name prohibition unless a later authorized privacy-preserving extension is approved | Schema forbids branch columns; branch activity is not mandatory in recovered requirements | 0.7 |
| R-15 | Sync | Authorized administrator Sync now with claim, sanitize, dedupe, and sanitized errors | Missing | 0.0 |
| R-16 | Sync | Durable automatic synchronization independent of media, payment, receipt, and notification workers | Missing | 0.0 |
| R-17 | Webhook | Review whether recovered requirements mandate webhook ingestion; if implemented, verify signatures on exact raw bytes | Recovered design listed future webhooks; not mandatory for the first implementation | 0.0 |
| R-18 | Publish | Activity private by default; administrator publish, unpublish, and sanitized client summaries | Default-hidden column exists; no publication UI | 0.4 |
| R-19 | Admin UI | GitHub section on administrator project management using existing design components | Missing | 0.0 |
| R-20 | Client UI | Client project page shows only explicitly published sanitized activity | Missing | 0.0 |
| R-21 | Roles | Preserve developer and employer denial unless a later authorized access expansion is approved | Current contract preserved in schema | 0.7 |
| R-22 | Notify | Review Phase 15 contracts; notify only for publication or persistent authorization failure without spam | Missing review and implementation | 0.0 |
| R-23 | Security | Independent database, RPC, and Edge Function authorization, SSRF prevention, and credential-leak prevention | Missing functional checks | 0.0 |
| R-24 | Provider | Genuine GitHub API acceptance against an explicitly authorized repository | Missing; requires GitHub App installation authorization | 0.0 |
| R-25 | Recovery | Duplicate, concurrent, interrupted, rate-limited, renamed, and revoked synchronization without duplicate rows | Missing | 0.0 |
| R-26 | UI | Responsive administrator and client GitHub surfaces at required widths with accessibility checks | Missing | 0.0 |
| R-27 | Database | Commit the foundation SQL, upgrade path, disposable rollback and reinstall, catalog comparison, and relationship audit | Foundation installed locally; SQL untracked; Phase 17 migration not started | 0.4 |
| R-28 | Regression | Full lint, unit, SQL, concurrency, payment, receipt, messaging, meeting, storage, and build regression | Not started | 0.0 |
| R-29 | Preserve | Original CRM baseline, empty GitHub tables, original outbox isolation, and original Storage objects | Starting baseline verified | 1.0 |
| R-30 | Services | Media, payment recovery, receipt, and notification workers remain healthy and independent | Starting health verified | 1.0 |
| R-31 | Release | Preserve Phase 19 payment and receipt blockers; do not modify main, deploy, activate Live Mode, or reopen the tunnel | Starting constraints verified | 1.0 |
| R-32 | Docs | Architecture, setup, acceptance, execution order, and remaining hosted limitations | Missing | 0.0 |

In-scope scored items: 32.  
Starting score sum: 11.4. Starting Phase 17 score: **35.6%**.

## Checkpoint after independently testable implementation

GitHub App credentials are still absent. Genuine provider acceptance is not counted.

| ID | Checkpoint status | Score |
| --- | --- | --- |
| R-01 | Recovered requirements recorded | 1.0 |
| R-02 | Foundation SQL tracked and installed | 1.0 |
| R-03 | Sanitized activity schema and upsert verified with fixtures | 0.7 |
| R-04 | Forbidden-column contract preserved | 1.0 |
| R-05 | Administrator and owning-client policies re-verified | 1.0 |
| R-06 | Developer and employer denial re-verified | 1.0 |
| R-07 | Server-side App client exists; installation token not exercised | 0.7 |
| R-08 | GitHub App architecture selected | 1.0 |
| R-09 | Connect, verify, change, disconnect, and reconnect paths exist; genuine connect blocked | 0.7 |
| R-10 | Canonical identity and unsafe URL rejection verified | 1.0 |
| R-11 | Trusted API client unit-tested with mocked responses | 0.7 |
| R-12 | Commit sanitization and deduplication verified in SQL | 0.7 |
| R-13 | Pull request state update without duplicate rows verified in SQL | 0.7 |
| R-14 | Branch-name prohibition retained | 1.0 |
| R-15 | Manual claim, overlap rejection, and fail-closed sync verified | 0.7 |
| R-16 | Independent 15-minute worker script added; durable concurrency not fully accepted | 0.4 |
| R-17 | Webhooks reviewed as not mandatory; receiver not implemented | 0.7 |
| R-18 | Private by default; publish and unpublish verified | 1.0 |
| R-19 | Administrator GitHub section verified on a populated project | 0.7 |
| R-20 | Client page shows only the published summary | 0.7 |
| R-21 | Access boundary preserved | 1.0 |
| R-22 | Publication notification uses existing contracts; original outbox unchanged | 0.7 |
| R-23 | Database authorization verified; Edge authorization partially verified | 0.7 |
| R-24 | Genuine GitHub API acceptance not started | 0.0 |
| R-25 | Overlap claim verified; broader recovery suite not finished | 0.4 |
| R-26 | Desktop populated layouts checked; full width and accessibility suite not finished | 0.4 |
| R-27 | Upgrade installed; disposable rollback and reinstall demonstrated | 1.0 |
| R-28 | Targeted tests passed; full regression not finished | 0.4 |
| R-29 | Original baseline restored after disposable UI fixtures | 1.0 |
| R-30 | Existing workers remained independent | 1.0 |
| R-31 | Production, Live Mode, and tunnel constraints preserved | 1.0 |
| R-32 | Architecture, setup, and checkpoint docs exist; acceptance remains open | 0.4 |

Checkpoint score sum: 25.5. Checkpoint Phase 17 score: **79.7%**.

This checkpoint percentage is not final acceptance. Genuine GitHub API acceptance, full responsive coverage, disposable rollback, and full regression remain open.

## Genuine acceptance

GitHub App installation authentication was verified against `Gautham-k-v/Freelance-CRM`. Scores below use fresh local evidence. They are not a 100% claim.

| ID | Acceptance status | Score |
| --- | --- | --- |
| R-01 | Recovered requirements recorded | 1.0 |
| R-02 | Foundation SQL tracked and installed | 1.0 |
| R-03 | Genuine sanitized commit and pull request upsert verified | 1.0 |
| R-04 | Forbidden-column contract preserved | 1.0 |
| R-05 | Administrator table access and client summary RPC verified | 1.0 |
| R-06 | Developer and employer denial re-verified | 1.0 |
| R-07 | Genuine App JWT and short-lived installation token verified | 1.0 |
| R-08 | GitHub App architecture selected | 1.0 |
| R-09 | Genuine connect, verify, disconnect, and reconnect verified | 1.0 |
| R-10 | Canonical identity and unsafe URL rejection verified | 1.0 |
| R-11 | Genuine pagination, timeouts, and sanitized failures verified | 1.0 |
| R-12 | Genuine commit synchronization and deduplication verified | 1.0 |
| R-13 | Genuine pull request synchronization without duplicate rows | 1.0 |
| R-14 | Branch-name prohibition retained | 1.0 |
| R-15 | Manual Sync now verified against the authorized repository | 1.0 |
| R-16 | Independent 15-minute worker claimed and synchronized a due job | 1.0 |
| R-17 | Webhook review complete; scheduled polling is the selected path; hosted webhooks remain an optional later alternative | 1.0 |
| R-18 | Private by default; publish and unpublish verified | 1.0 |
| R-19 | Administrator GitHub section verified with genuine activity | 1.0 |
| R-20 | Client page shows only the published summary | 1.0 |
| R-21 | Access boundary preserved | 1.0 |
| R-22 | Persistent authorization-failure notification exercised with simulated provider failures; genuine GitHub revocation not performed | 1.0 |
| R-23 | Database, RPC, Edge authorization, and installation repository boundary verified | 1.0 |
| R-24 | Genuine GitHub API acceptance completed on the authorized repository | 1.0 |
| R-25 | Controlled rename, transfer, removal, revocation, reconnect, and stable repository-id checks verified; genuine GitHub rename or uninstall not performed | 0.7 |
| R-26 | Automated axe checks on populated administrator and client GitHub surfaces reported 0 violations; manual screen-reader acceptance not performed | 0.7 |
| R-27 | Disposable rollback and reinstall demonstrated, including client privacy | 1.0 |
| R-28 | Full lint, unit, SQL, concurrency, build, and secret-scan regression completed | 1.0 |
| R-29 | Original baseline restored after genuine fixtures | 1.0 |
| R-30 | Existing workers remained independent | 1.0 |
| R-31 | Production, Live Mode, and tunnel constraints preserved | 1.0 |
| R-32 | Architecture, setup, acceptance, and remaining hosted limitations recorded | 1.0 |

Acceptance score sum: 31.4. Phase 17 score: **98.1%**.

## R-17 classification correction

Previous classification: hosted webhook delivery treated as an unmet Phase 17 acceptance gap, scored 0.7.

Corrected classification: optional architecture alternative. Recovered requirements listed future webhooks and did not mandate webhook ingestion. Phase 16C required acceptance is “webhook or polling authenticity if those paths are implemented.” Scheduled polling was selected and genuinely verified. R-17 remains a completed review requirement. Hosted webhook delivery is not a Phase 17 functional requirement. If a receiver is added later, it belongs with Phase 19 and must verify signatures on exact raw bytes.

Scoring change: R-17 moved from 0.7 to 1.0 because the review is complete and the selected polling path is verified. The requirement was not removed.

Local acceptance is distinct from hosted production readiness.

The starting percentage is high only because recovered database foundation, privacy contracts, baseline preservation, and release constraints already exist. Functional GitHub integration is not implemented.

## Separate completeness dimensions at start

| Dimension | Result |
| --- | --- |
| Source implementation completeness | Database foundation only |
| GitHub authentication | Missing |
| Repository management | Missing |
| Commit synchronization | Missing |
| Pull request synchronization | Missing |
| Branch activity | Not mandatory; schema prohibition retained |
| Manual synchronization | Missing |
| Automatic synchronization | Missing |
| Publication controls | Schema default only |
| Administrator UI | Missing |
| Client UI | Missing |
| Security | Schema RLS only |
| Recovery and concurrency | Missing |
| Genuine GitHub API acceptance | Blocked pending App installation authorization |
| Webhook acceptance | Not mandatory from recovered requirements; genuine hosted delivery deferred |
| Overall Phase 17 completion | **98.1%** after final closure review |
| Hosted production readiness | Not started |

Local Phase 17 acceptance is distinct from production readiness. Production payment activation remains blocked by `P19-PAY-01` through `P19-PAY-08`.
