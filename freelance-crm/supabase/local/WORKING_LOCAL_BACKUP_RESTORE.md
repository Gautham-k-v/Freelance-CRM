# Working-local backup, isolated restore, and rehearsal handoff

This document describes the working-local backup, isolated restore, and
installer rehearsal tooling for the atomic-save rollout. It does not
authorize backup execution, restore execution, rehearsal execution, cleanup,
or installation.

Approved installer SHA-256:

`c43e3b4957e53f97cc7314c25c11bfe32c33e5736ee71627498071ff53fdd558`

Candidate installer revision SHA-256, not approved:

`03077bec155d9b5ec75ef5ea0d5189f6d79f62c7aa4033a8a6ea06067954e683`

The candidate revision only renames ambiguous `$postflight$` PL/pgSQL
variables. Installation, restore, rehearsal, and verification tooling
continue to require the original approved checksum until a later explicit
revision approval. Historical backup evidence remains bound to the original
checksum.

Authoritative final evidence schema:

`working-local-backup-evidence/v2`

Pending capture schema:

`working-local-backup-pending/v2`

Incomplete older evidence schemas are rejected. Version 2 adds a private
database-metadata artifact and a complete extension inventory.

## Current status

- Backup tooling source is prepared.
- Isolated restore tooling source is prepared.
- Isolated installer rehearsal tooling source is prepared.
- No actual backup exists.
- No isolated restore environment has been created.
- Installation remains unauthorized.
- A captured backup is not restore-verified.
- Successful backup capture is not installation authorization.
- Final backup evidence is not installation authorization.
- Successful isolated rehearsal is not working-local installation
  authorization.

Wait for approval before live validation, backup capture, restore, or
rehearsal.

## Fixed local target

Working-local source identity:

- Database container: `supabase_db_freelance-crm-local`
- Database: `postgres`
- Database user: `postgres`
- Unix socket: `/var/run/postgresql`
- Local project id: `freelance-crm-local`

The tools refuse hosted Supabase, remote Docker endpoints, connection
overrides, and `freelance_crm_concurrency_test`.

Restore and rehearsal never target:

- `supabase_db_freelance-crm-local`
- `freelance_crm_concurrency_test`
- Any hosted database

Storage container and volume names are discovered at runtime from the local
Docker stack. They are not assumed in advance.

## Default behavior

```text
python3 supabase/local/backup_working_local_atomic_save.py
python3 supabase/local/backup_working_local_atomic_save.py --validate
python3 supabase/local/restore_working_local_backup.py
python3 supabase/local/restore_working_local_backup.py --validate
python3 supabase/local/rehearse_working_local_atomic_save.py
python3 supabase/local/rehearse_working_local_atomic_save.py --validate
```

Validation-only mode verifies the approved installer checksum and local
Docker identity. It does not create backup artifacts, restore environments,
final evidence, or installation authorization.

## Required operator approvals

Each mutating action requires a separate authorization file. One phrase
does not authorize another action.

| Action | Header | Phrase |
| --- | --- | --- |
| Backup capture | `WORKING-LOCAL-BACKUP-AUTHORIZATION` | `AUTHORIZE WORKING LOCAL ATOMIC SAVE BACKUP` |
| Isolated restore | `WORKING-LOCAL-RESTORE-AUTHORIZATION` | `AUTHORIZE WORKING LOCAL ISOLATED RESTORE` |
| Isolated MAINTAIN grant | `WORKING-LOCAL-ISOLATED-PRIVILEGE-GRANT-AUTHORIZATION` | `AUTHORIZE WORKING LOCAL ISOLATED STORAGE MIGRATIONS MAINTAIN GRANT` |
| Isolated MAINTAIN revoke | `WORKING-LOCAL-ISOLATED-PRIVILEGE-REVOKE-AUTHORIZATION` | `AUTHORIZE WORKING LOCAL ISOLATED STORAGE MIGRATIONS MAINTAIN REVOKE` |
| Successful rehearsal | `WORKING-LOCAL-REHEARSAL-SUCCESS-AUTHORIZATION` | `AUTHORIZE WORKING LOCAL SUCCESSFUL INSTALL REHEARSAL` |
| Failure rollback rehearsal | `WORKING-LOCAL-REHEARSAL-FAILURE-AUTHORIZATION` | `AUTHORIZE WORKING LOCAL FAILURE ROLLBACK REHEARSAL` |
| Rehearsal cleanup | `WORKING-LOCAL-REHEARSAL-CLEANUP-AUTHORIZATION` | `AUTHORIZE WORKING LOCAL REHEARSAL CLEANUP` |
| Working-local installation | `WORKING-LOCAL-INSTALL-AUTHORIZATION` | `AUTHORIZE WORKING LOCAL ATOMIC SAVE INSTALL` |

Restore authorization does not authorize installation against the working
database. Rehearsal authorization does not authorize working-local
installation. Do not create these authorization files until a later approved
live phase.

## Backup authorization

Actual capture requires all of the following:

```text
python3 supabase/local/backup_working_local_atomic_save.py \
  --backup \
  --authorization-file /absolute/path/to/backup-authorization.txt \
  --freeze-evidence /absolute/path/to/write-freeze.txt \
  --maintenance-window-id WINDOW_ID \
  --backup-dir /absolute/path/outside/the/repository
```

Backup authorization file:

```text
WORKING-LOCAL-BACKUP-AUTHORIZATION
container=supabase_db_freelance-crm-local
database=postgres
db_user=postgres
installer_sha256=c43e3b4957e53f97cc7314c25c11bfe32c33e5736ee71627498071ff53fdd558
maintenance_window_id=WINDOW_ID
authorization_phrase=AUTHORIZE WORKING LOCAL ATOMIC SAVE BACKUP
```

This phrase authorizes backup capture only.

## Backup destination and privacy

Documented destination:

`~/FreelanceCRM-working-local-backups`

The destination must be an absolute path outside the tracked repository.
Directories are created with mode `0700`. Artifacts are created with mode
`0600`. Symbolic links, repository paths, and overwrite attempts are
rejected.

These backups contain Auth records, password hashes, refresh tokens, role
credentials, application records, and storage contents. Keep them in
protected local storage. Do not upload them. Filesystem permissions are not
encryption.

Do not print:

- Auth row contents
- Password hashes
- Role credentials
- Refresh tokens
- JWT secrets
- Backup contents
- Storage file contents

## Required maintenance-window actions

The write freeze must cover:

- Frontend and API operations
- Auth operations
- Edge Functions
- Background jobs
- Email processing
- Storage writes
- Sequence-consuming operations
- Concurrent schema changes

Manual freeze actions:

1. Stop application writes from the frontend and APIs.
2. Stop Auth sign-in, invite, password, and session-changing operations.
3. Stop Edge Function invocations that write data or storage.
4. Pause background jobs, email processing, and reminder workers.
5. Stop storage uploads and deletions.
6. Stop sequence-consuming inserts.
7. Stop concurrent schema changes.
8. Keep the freeze active through backup capture, isolated restore
   verification, successful rehearsal, failure rollback rehearsal,
   working-local installation, and independent post-installation
   verification, unless the operator explicitly abandons the window.

`pg_stat_activity` is not proof of a complete write freeze. The tools check
for unexpected active transactions and do not terminate working-local
sessions. They do not start or stop application services.

Write-freeze evidence uses header `WORKING-LOCAL-WRITE-FREEZE` and phrase
`WRITE FREEZE ACTIVE FOR WORKING LOCAL INSTALL`. Installation freeze
evidence must later bind the backup `evidence_id`. Backup-time freeze
evidence must include the maintenance-window identifier and every coverage
key set to `frozen`.

## Backup capture sequence

1. Confirm the approved installer checksum.
2. Confirm the local Docker endpoint and working-container identity.
3. Confirm write-freeze evidence and maintenance-window identity.
4. Capture the independent baseline snapshot, including database metadata
   and the complete extension inventory.
5. Dump the complete working-local database with owners and ACLs.
6. Capture the role and ownership artifact.
7. Write the private database-metadata artifact.
8. Capture storage file bytes, or record verified absence of stored files.
9. Recheck the baseline snapshot.
10. Write `pending-manifest.json` with restore status `PENDING`.

The backup tool does not write final evidence.

## Baseline snapshot

The backup tool reuses the independent verifier snapshot collector. Required
and optional relations are discovered first with `to_regclass`. Fingerprint
SQL is generated only for relations that exist. An absent optional relation
is recorded as absent and is never referenced in parsed `FROM` SQL. A
missing required relation fails closed.

Discovery, catalog inspection, sequence inspection, and relation
fingerprints run in one `REPEATABLE READ READ ONLY` transaction that ends
with `ROLLBACK`.

It captures:

- required and optional table manifest
- relation row counts and fingerprints
- application, Auth, storage, and complete data fingerprints
- semantic catalog snapshot and catalog fingerprint
- sequence definitions and `last_value` / `is_called`
- database owner, encoding, collation, character classification, locale
  provider, PostgreSQL 17 `datlocale`, ICU rules where applicable,
  privileges, database-level settings, and role-in-database settings
- complete extension inventory: name, version, schema, and owner
- source identity, maintenance-window identity, and installer checksum

The baseline is captured before dump creation and rechecked afterward. A
catalog, data, manifest, sequence, database-metadata, or extension change
rejects the candidate.

The known project-client / converted-lead mismatch is preserved. Backup,
restore, and rehearsal tooling do not repair application data.

## Database dump

The dump uses `pg_dump` from the verified local PostgreSQL container:

- custom format (`-Fc`) suitable for `pg_restore`
- complete database, including Auth, application, and storage metadata
- owners and ACLs retained
- no `--no-owner` or `--no-acl`
- streamed to disk with incremental SHA-256

`pg_restore -l` confirms archive readability. Archive readability is not
proof of successful restoration.

Later restoration must use a compatible PostgreSQL/Supabase image, currently
aligned with local `major_version = 17`.

## Role and ownership artifact

Roles are captured with `pg_dumpall --roles-only` as `postgres` over the
local Unix socket. The artifact can contain role credentials and must remain
private.

Isolated restore does not blindly replay a globals dump into a running
Supabase instance. It:

- restores into a disposable isolated instance
- accepts PostgreSQL 17.12 `\restrict` / `\unrestrict` directives only when
  the keys match the supported format and form one correctly placed pair
- accepts role artifacts that contain no restrict directives
- rejects mismatched, duplicate, nested, or misplaced restrict directives
- rejects every other psql meta-command
- distinguishes directives from SQL string literals, quoted identifiers,
  and comments
- reconciles pre-existing bootstrap roles by skipping `CREATE ROLE` only
  when a later `ALTER ROLE` can apply the dumped attributes
- preserves required memberships, ownership, and role attributes
- fails closed if a role conflict cannot be reconciled
- never prints role SQL or credential material

Isolated restoration uses a separately guarded administrative executor.
The isolated `postgres` role is not a superuser and cannot modify reserved
roles such as `anon`. Privileged restore operations therefore connect as
`supabase_admin` only after verifying the local Docker endpoint, exact
isolated container and resource identities, ownership labels, pinned image,
internal network, unpublished ports, forbidden mounts, Unix socket, and
`supabase_admin` superuser identity. The executor is not a generic
connection override. Working-local connections, baseline verification,
installer rehearsal, and working-local installation remain pinned to
`postgres`. `--no-owner` and `--no-acl` are not used as restore
workarounds.

Working-local installation verification remains the strict raw catalog and
database-metadata comparison. Isolated restore verification uses a separate
restore-semantic comparison for proven restoration-generated differences:
database and table ACL entry ordering, NULL table ACLs that expand to the
owner default ACL, compacted dropped-column ordinals when visible column
order is unchanged, and PostgreSQL-generated internal constraint-trigger
identifiers. Original raw fingerprints remain the captured evidence values.
A raw fingerprint mismatch is not reported as an exact raw match.

## Storage file-byte backup

Zero rows in `storage.objects` does not prove that no physical files exist.

Verified absence requires both:

- zero relevant object metadata
- independent inspection of the configured storage backend confirming no
  stored object bytes

If stored bytes exist, the tool creates `storage-files.tar` and a per-file
integrity manifest. Archive members with absolute paths, `..`, or links are
rejected. Live storage files are not modified. Mutation-capable storage APIs
are not used.

If the storage container, backend, or file path cannot be identified, the
tool fails closed.

## Artifact integrity and incomplete captures

Each completed backup directory contains:

- `database.dump`
- `roles.sql`
- `database-metadata.json`
- `storage-files.tar` when stored bytes exist
- `pending-manifest.json`

Capture writes into `.incomplete-<backup_id>/` and publishes the final
directory only after integrity checks and the post-backup baseline recheck
succeed.

Incomplete directories remain identifiable by the `.incomplete-` prefix.
They must not be treated as completed backups. Existing valid backups are
not deleted automatically.

## Pending manifest

The pending manifest header is `WORKING-LOCAL-BACKUP-PENDING`.
The schema is `working-local-backup-pending/v2`.

It records:

- backup captured: true
- backup integrity checked: true
- backup restore verified: false
- final installation evidence: false
- `restore_verification_status`: `PENDING`
- approved installer checksum
- exact source database identity
- maintenance-window identity
- complete baseline snapshot
- complete relation manifest and fingerprints
- sequence state
- database-metadata artifact path, size, SHA-256, and fingerprint
- complete extension inventory and fingerprint
- artifact paths, sizes, and SHA-256 values

The restore tool validates the actual artifact bytes. Boolean claims such as
`backup_verified=true` are not accepted as proof of integrity.

The execution wrapper requires `WORKING-LOCAL-BACKUP-EVIDENCE` and
`restore_verification_status=PASS`. The pending manifest cannot satisfy
installation prerequisites.

## Isolated environment architecture

Isolated restore provisions a separate disposable local PostgreSQL instance:

- compatible image identity pinned from the running source container
- locally available image only; arbitrary images are not pulled
- database named `postgres`
- unique rehearsal identifier `wlr_<timestamp>_<token>`
- container `freelance-crm-rehearsal-db-<id>`
- volume `freelance-crm-rehearsal-pgdata-<id>`
- internal network `freelance-crm-rehearsal-net-<id>`
- ownership labels `freelance.crm.rehearsal=owned` and
  `freelance.crm.rehearsal.id=<id>`
- no published database ports
- no working-container filesystem mounts
- no working database volume mounts
- no Docker socket mount
- no application services that can send email or contact external systems
- separate restored object storage under the private workspace

The environment is not created during source implementation.

## Isolated restore sequence

Future command, not executed in this phase:

```text
python3 supabase/local/restore_working_local_backup.py \
  --restore \
  --authorization-file /absolute/path/to/restore-authorization.txt \
  --pending-manifest /absolute/path/to/pending-manifest.json \
  --maintenance-window-id WINDOW_ID \
  --workspace-dir /absolute/path/outside/the/repository
```

Restore authorization file:

```text
WORKING-LOCAL-RESTORE-AUTHORIZATION
installer_sha256=c43e3b4957e53f97cc7314c25c11bfe32c33e5736ee71627498071ff53fdd558
maintenance_window_id=WINDOW_ID
authorization_phrase=AUTHORIZE WORKING LOCAL ISOLATED RESTORE
```

Restore sequence:

1. Validate restore authorization, pending manifest, and artifact hashes.
2. Verify the local Docker endpoint.
3. Pin the source container image identity and confirm the image is local.
4. Refuse existing container or volume collisions.
5. Create uniquely identified rehearsal resources with `--pull never`.
6. Write and verify the rehearsal resource manifest.
7. Confirm the isolated image supports every captured extension.
8. Restore or reconcile roles, memberships, and attributes.
9. Recreate the isolated `postgres` database with the captured owner,
   encoding, collation, character classification, and locale metadata.
   libc databases use `LC_COLLATE` and `LC_CTYPE`. ICU databases also use
   `ICU_LOCALE` from captured `datlocale`. Builtin databases use
   `BUILTIN_LOCALE`. Incompatible locale options are not combined.
10. Restore the complete archive with `pg_restore --exit-on-error`, owners,
    and ACLs, over the isolated Unix socket.
11. Restore database privileges, database-level settings, and
    role-in-database settings into the isolated database only.
12. Restore storage bytes into a separate isolated destination, or confirm
    verified absence.
13. Independently verify the restored baseline, including database metadata
    and the complete extension inventory, on a new connection.
14. Write final evidence only after genuine restore verification succeeds.

The isolated database recreation is an explicit restore transformation. It
is reported and is limited to the disposable instance.

## Independent verification requirements

The working-local verifier remains hardcoded to
`supabase_db_freelance-crm-local`. Restore and rehearsal reuse its pure
snapshot collection and comparison helpers through a separately guarded
rehearsal connection layer. Production target constants are not
monkeypatched.

Restored-baseline verification requires:

- all five original baseline functions
- exact function metadata and privileges
- eligibility trigger configuration
- no `save_project_atomic` overloads
- original project UPDATE privileges
- original Auth foreign key
- absence of the profile-grant foreign key
- complete semantic catalog snapshot, using restore-semantic comparison for
  isolated restoration only
- application fingerprints
- Auth fingerprints
- storage metadata fingerprints
- table manifest
- sequence state
- database metadata and settings, compared without displaying values, using
  restore-semantic ACL comparison for isolated restoration only
- complete extension inventory, including version, schema, and owner
- required roles and memberships
- restored storage file integrity

Raw OIDs are not used as cross-instance identity.

File-byte restoration is distinct from full storage API functionality
testing. A network-accessible storage service is not launched merely to
verify restored bytes.

## Final backup evidence generation

Only after genuine isolated restore verification succeeds, the restore tool
may write:

- Header: `WORKING-LOCAL-BACKUP-EVIDENCE`
- Schema: `working-local-backup-evidence/v2`

The document copies the pending baseline and artifact fields and adds:

- `restore_verification_status`: `PASS`
- `restore_verification_isolated`: true
- `restore_completed_at`
- `restore_verification` object with status, isolated flag, completed_at,
  restored container, restored database, database backup SHA-256, baseline
  catalog fingerprint, baseline data fingerprint, role/ownership SHA-256,
  database-metadata SHA-256, and pending-manifest SHA-256
- restored raw catalog and metadata fingerprints, recorded separately from
  the original working-local fingerprints
- a required separately versioned semantic evidence component:
  `working-local-restore-semantic-evidence/v1`

Existing v2 baseline fingerprint fields remain the original working-local
raw fingerprints. A restored raw mismatch is recorded as
`raw_catalog_fingerprint_match=false` or
`raw_database_metadata_fingerprint_match=false` and is never reported as an
exact raw match. Validators reject evidence that omits or tampers with the
semantic component.

Evidence finalization for an already restored environment requires:

```text
WORKING-LOCAL-EVIDENCE-FINALIZATION-AUTHORIZATION
authorization_phrase=AUTHORIZE WORKING LOCAL BACKUP EVIDENCE FINALIZATION
```

Finalization re-runs isolated semantic verification. It does not restore
the database again.

Isolated rehearsal first verifies the restored instance semantically
against the captured working-local baseline, then captures that instance's
own raw baseline and uses strict within-instance comparison for installer
success or rollback. Working-local installation verification remains bound
to the original working-local raw baseline.

The restored database must not be the working-local `postgres` database in
`supabase_db_freelance-crm-local`.

The completed evidence is validated with the existing shared verifier
helpers. The pending manifest is not overwritten. Final evidence is written
atomically with mode `0600`.

A checksum alone does not prove restorability. Final backup evidence is not
installation authorization.

## Successful rehearsal sequence

Successful rehearsal starts only from a verified restored baseline and a
separate disposable instance.

Isolated privilege correction uses a dedicated helper. The only authorized
grant is `GRANT MAINTAIN ON TABLE storage.migrations TO postgres`. The only
authorized cleanup is `REVOKE MAINTAIN ON TABLE storage.migrations FROM postgres`.
Both operations refuse the working-local container and
`freelance_crm_concurrency_test`.

```text
python3 supabase/local/correct_isolated_storage_migrations_privilege.py \
  --grant \
  --authorization-file /absolute/path/to/grant-authorization.txt \
  --final-evidence /absolute/path/to/final-backup-evidence.json \
  --resource-manifest /absolute/path/to/rehearsal-resources.json \
  --maintenance-window-id WINDOW_ID \
  --workspace-dir /absolute/path/outside/the/repository
```

If an isolated grant has been independently verified, rehearsal may accept
`--privilege-correction-evidence`. That path requires the original isolated
baseline to have been verified before the grant, binds the evidence to the
same isolated instance, and accepts only the exact authorized ACL delta.
The original semantic restore verifier is unchanged. Working-local
verification remains bound to the original working-local raw baseline.

If a previous rehearsal result already exists beside the resource manifest,
the tool writes a unique new result file and does not overwrite the earlier
artifact.

Future command, not executed in this phase:

```text
python3 supabase/local/rehearse_working_local_atomic_save.py \
  --rehearse-success \
  --authorization-file /absolute/path/to/success-rehearsal-authorization.txt \
  --final-evidence /absolute/path/to/backup-evidence.json \
  --resource-manifest /absolute/path/to/rehearsal-resources.json \
  --maintenance-window-id WINDOW_ID \
  --privilege-correction-evidence /absolute/path/to/privilege-correction-evidence.json
```

Success authorization file:

```text
WORKING-LOCAL-REHEARSAL-SUCCESS-AUTHORIZATION
installer_sha256=c43e3b4957e53f97cc7314c25c11bfe32c33e5736ee71627498071ff53fdd558
maintenance_window_id=WINDOW_ID
authorization_phrase=AUTHORIZE WORKING LOCAL SUCCESSFUL INSTALL REHEARSAL
```

Successful rehearsal requirements:

- verified rehearsal resource identity
- database `postgres`
- user `postgres`
- Unix socket
- unchanged approved installer bytes
- checksum verified immediately before execution
- `psql -X`
- `ON_ERROR_STOP=1`
- bounded execution timeout
- unique installation `application_name`
- no external connection
- no automatic retry

The working-local execution wrapper is not used against the rehearsal
container. The installer identity guard is not modified.

After acknowledged `COMMIT`, a new read-only connection verifies the
complete approved final state:

- six approved final functions
- exact bodies and literals
- exact function metadata and arguments
- exact project UPDATE allowlist
- validated profile-grant foreign key
- preserved Auth foreign key
- preserved eligibility trigger
- expected internal FK triggers
- approved catalog differences only
- preserved application data
- preserved Auth data
- preserved storage metadata
- preserved sequence state
- preserved database metadata and settings
- preserved extension inventory
- preserved restored storage bytes

A successful SQL process alone is not classified as successful rehearsal.

If the installer fails before `COMMIT`, the rehearsal tool persists the
actual `psql` return code and independently verifies the isolated raw
baseline. Confirmed rollback requires a settled installer session and
`BASELINE PRESERVED`. An `ERROR` line or a missing `COMMIT` is not rollback
proof. A confirmed pre-commit rollback is reported as rehearsal execution
failure, not as an ambiguous outcome.

If `COMMIT` is acknowledged and independent final-state verification fails,
the outcome is classified as post-commit verification failure.

## Failure rollback rehearsal sequence

Failure rehearsal starts from another verified restored baseline. It must
not run against an already-hardened successful rehearsal database. Use a
separate disposable instance or a separately authorized fresh restore.

Future command, not executed in this phase:

```text
python3 supabase/local/rehearse_working_local_atomic_save.py \
  --rehearse-failure \
  --authorization-file /absolute/path/to/failure-rehearsal-authorization.txt \
  --final-evidence /absolute/path/to/backup-evidence.json \
  --resource-manifest /absolute/path/to/fresh-rehearsal-resources.json \
  --maintenance-window-id WINDOW_ID
```

Failure authorization file:

```text
WORKING-LOCAL-REHEARSAL-FAILURE-AUTHORIZATION
installer_sha256=c43e3b4957e53f97cc7314c25c11bfe32c33e5736ee71627498071ff53fdd558
maintenance_window_id=WINDOW_ID
authorization_phrase=AUTHORIZE WORKING LOCAL FAILURE ROLLBACK REHEARSAL
```

The original approved installer remains unchanged. The rehearsal tool
constructs a clearly identified derivative that injects exactly one
deterministic assertion failure after the installation changes and before
the original `COMMIT`. The derived bytes have their own recorded checksum.
The injected marker is `WORKING_LOCAL_REHEARSAL_INJECTED_FAILURE`. The
expected SQLSTATE is `P0001`. The derivative contains no `COMMIT` after the
injected failure.

After the failure, independent verification must confirm the complete
original baseline:

- all five original function definitions
- no atomic-save function
- original project privileges
- no profile-grant foreign key
- original catalog state
- unchanged application, Auth, and storage fingerprints
- unchanged sequence state
- unchanged database metadata and settings
- unchanged extension inventory
- original session settled

An expected error alone does not prove rollback.

## Ambiguous outcome handling

Both rehearsal execution paths treat the following as ambiguous:

- timeout
- Docker connection failure
- unexpected process termination
- missing `COMMIT` acknowledgement
- unsettled original PostgreSQL session
- pre-commit failure whose independent baseline verification does not
  confirm the original isolated baseline

The tools do not automatically retry. They do not automatically recreate or
delete the environment. Diagnostic evidence is preserved. Independent
classification is required before a settled outcome is reported.

## Resource cleanup

Cleanup is separately authorized and operates only on exact resource IDs
recorded in the rehearsal resource manifest.

Future command, not executed in this phase:

```text
python3 supabase/local/restore_working_local_backup.py \
  --cleanup \
  --authorization-file /absolute/path/to/cleanup-authorization.txt \
  --resource-manifest /absolute/path/to/rehearsal-resources.json \
  --maintenance-window-id WINDOW_ID
```

The rehearsal tool accepts the same cleanup authorization and resource
manifest.

Cleanup authorization file:

```text
WORKING-LOCAL-REHEARSAL-CLEANUP-AUTHORIZATION
installer_sha256=c43e3b4957e53f97cc7314c25c11bfe32c33e5736ee71627498071ff53fdd558
maintenance_window_id=WINDOW_ID
authorization_phrase=AUTHORIZE WORKING LOCAL REHEARSAL CLEANUP
```

Cleanup refuses to proceed if:

- identity differs
- the resource belongs to the working stack
- resource ownership cannot be established
- an unexpected resource would be affected

Do not use `docker system prune`. Do not use broad container or volume
deletion. Do not delete original backup artifacts or verified evidence. Do
not delete working database volumes.

Incomplete or failed rehearsal environments remain identifiable by the
resource manifest and ownership labels. Inspect those exact IDs. Do not
guess names. After inspection, cleanup only with a separate cleanup
authorization.

## Recovery limitations

Isolated restore proves that a captured backup can be restored into a
disposable environment. It does not restore the working-local database.

This document does not provide a destructive working-local restore command
as an automatic recovery action. Working-local recovery, if ever required,
needs a separate approved plan, a verified backup, and explicit operator
authorization.

A failed or ambiguous rehearsal leaves the disposable environment in place
until an operator inspects it. Automatic recreation is not a recovery
action.

## Logging and exit codes

Logs and evidence are stored in the private backup workspace with mode
`0600`. Raw subprocess errors that may contain sensitive data are not
printed.

Backup tool:

- `0` validation-only success
- `10` authorization or prerequisite failure
- `20` backup capture failure
- `30` backup integrity failure
- `40` baseline changed during capture
- `50` backup candidate captured, pending isolated restore verification

Restore tool:

- `0` validation-only success
- `10` authorization or prerequisite failure
- `20` restore environment or capture failure
- `30` restore integrity or baseline verification failure
- `40` ambiguous restore outcome
- `50` isolated restore verified and final evidence written

Rehearsal tool:

- `0` validation-only success
- `10` authorization or prerequisite failure
- `20` rehearsal execution failure with independently confirmed rollback
- `30` rehearsal verification failure, including COMMIT followed by failed verification
- `40` ambiguous rehearsal outcome
- `50` successful rehearsal independently verified
- `60` controlled failure rollback independently verified

An unrestored backup must not be described as verified recoverable.

## Approved installer revision for isolated rehearsal

Historical installer checksum R1, still bound to original backup evidence:

`c43e3b4957e53f97cc7314c25c11bfe32c33e5736ee71627498071ff53fdd558`

Approved revision checksum R2:

`03077bec155d9b5ec75ef5ea0d5189f6d79f62c7aa4033a8a6ea06067954e683`

The isolated revision contract is `working-local-installer-revision/v1`. Historical
backup, restore, and privilege-correction evidence continue to identify R1.
Isolated rehearsal of R2 requires a separately validated revision evidence
file and the phrase `AUTHORIZE EXACT INSTALLER REVISION FOR ISOLATED REHEARSAL`.
Working-local R2 execution requires a separate working-local revision
approval. Historical backup evidence remains bound to R1. Preparation
evidence is not installation authorization.

## Profile-grant foreign key verification

Independent post-install verification resolves
`access_grants_profile_user_id_fkey` from `pg_constraint`, `pg_class`,
`pg_namespace`, and `pg_attribute`. The expected constraint is a validated,
non-deferrable, single-column foreign key from `public.access_grants.user_id`
to `public.profiles.id`, with `MATCH SIMPLE`, `ON DELETE CASCADE`, and
`ON UPDATE NO ACTION`.

`pg_get_constraintdef(..., true)` may omit the `public` schema qualification.
That formatted definition is retained for diagnostics. Acceptance depends on
the structured catalog identities, so a foreign key that references another
schema's `profiles` table is rejected.

Historical catalog fingerprint serialization is unchanged. Constraint snapshot
rows still store the original formatted definition fields.

Read-only verification of an already committed isolated R2 installation uses:

```text
python3 supabase/local/verify_isolated_committed_r2.py
```

That entry point cannot execute installer SQL.

## Fresh-instance R2 controlled rollback

A controlled rollback rehearsal of R2 requires a newly restored isolated
database. The successfully installed isolated instance remains protected
and must not be reused.

The rollback revision contract is
`working-local-installer-rollback-revision/v1`. It binds the approved R2
bytes to the new isolated identity, new restoration evidence, and new
privilege-correction evidence. Existing successful-instance revision
evidence cannot authorize this rehearsal.

The failure derivative is generated from the exact R2 installer bytes by
injecting `WORKING_LOCAL_REHEARSAL_INJECTED_FAILURE` immediately before the
outer `COMMIT`. The working-local installation wrapper requires exact R2
bytes and must not accept the derivative.

## Working-local R2 rollout preparation

Working-local installation of R2 is a later, separately authorized sequence.
Preparation binds the original backup, successful isolated installation,
controlled rollback, and original working-local State A. It does not grant
privileges, execute the installer, or resume services.

The working-local revision contract is
`working-local-r2-rollout-revision/v1`. Isolated revision authorization
cannot authorize working-local rollout.

Temporary privilege lifecycle:

- State A: original `storage.migrations` ACL `NULL`; `postgres` lacks `MAINTAIN`.
- State B: exact authorized ACL
  `{supabase_storage_admin=arwdDxtm/supabase_storage_admin,postgres=m/supabase_storage_admin}`.
- State C: installed catalog after revoke. The observed cleanup candidate is
  explicit owner-default ACL
  `{supabase_storage_admin=arwdDxtm/supabase_storage_admin}`.
  State C is not claimed to have the same raw ACL representation as State A.

The only permitted administrative SQL is:

```text
GRANT MAINTAIN ON TABLE storage.migrations TO postgres;
REVOKE MAINTAIN ON TABLE storage.migrations FROM postgres;
```

Installer execution remains `postgres`. Privilege mutation uses
`supabase_admin` only for those exact statements.

Read-only preparation:

```text
python3 supabase/local/prepare_working_local_r2_rollout.py --prepare \
  --workspace-dir /absolute/private/path \
  --maintenance-window-id wlmw_20261223T173608Z_86e8890d454d316c
```

## Next action

Wait for explicit operator approval before any working-local privilege
grant, installer execution, privilege cleanup, or service resumption.
