# SQL execution order

Do not execute any SQL in this repository on production before it has been applied and checked on a disposable database. None of the security migrations or database-integrity migrations have been executed from this repository. This document does not authorize a production run.

The scripts under `supabase/` are SQL-editor scripts. The scripts under `supabase/migrations/` are separate files. Supabase orders files in `migrations/` by filename. That lexical order is not a safe fresh install and is not the order below.

There is no migration-only path that builds the CRM. A new database still needs the SQL-editor scripts, and it still needs three tables this repository does not create.

## External schema

These objects are required and are not defined in this repository. Do not invent them here. Inspect the live external tables before the sequence below starts. No live database was inspected for this document, so none of these shapes is marked verified.

`auth.users` is supplied by Supabase Auth. `email_outbox.sql` reads `auth.users.email`.

### `public.projects`

`public.projects` must already exist. `project_management.sql` adds columns to that table and raises if the table is missing. It does not create `public.projects`.

`github_integration.sql` requires `id` to be `integer` (`int4`), `NOT NULL`, and a primary or unique key. `tasks_management.sql`, `invoice_management.sql`, `notifications_system.sql`, and `migrations/project_relationship_integrity.sql` also require integer `id` before they add foreign keys to it.

`employer_portal_security.sql` requires these existing catalog types:

- `name` `text` or `varchar`
- `status` `text` or `varchar`
- `progress` `int4`
- `start_date` `date`
- `deadline` `date`
- `scope` `text`
- `employer_user_id` `uuid`
- `developer_user_id` `uuid`

`projects.scope` must be `text`. A `varchar` scope does not pass that check. `projects.name` and `projects.status` pass when either is `text` or `varchar`. `project_deadline_reminders.sql` and `task_notifications.sql` also accept `text` or `varchar` for `projects.name`.

`migrations/project_column_access.sql` (SEC-04) requires these column names to exist: `id`, `name`, `description`, `status`, `start_date`, `deadline`, `scope`, `progress`, `client_user_id`, `employer_user_id`, `developer_user_id`, `created_at`, `budget`, and `lead_id`. SEC-04 checks names only. It does not establish stored types, nullability, or constraints. Other scripts establish types for some of those names. SEC-04 does not establish stored types for `description`, `created_at`, `budget`, or `lead_id`.

When `client_user_id`, `employer_user_id`, `developer_user_id`, `scope`, or `progress` is missing, `project_management.sql` adds them as `uuid`, `uuid`, `uuid`, `text`, and `integer`. It adds foreign keys from the three user columns to `profiles.id` on delete set null, the check `projects_progress_range` (`progress` from 0 through 100), and the indexes `projects_client_user_idx`, `projects_employer_user_idx`, and `projects_developer_user_idx`. Columns that already exist are left in place, including their existing types. `github_integration.sql`, `invoice_management.sql`, and `project_deadline_reminders.sql` require the existing `client_user_id` to be `uuid`.

SEC-04 revokes table-level `SELECT` on `public.projects` and grants `SELECT` on every listed column except `budget` and `lead_id`. Active admins read `budget` and `lead_id` through `admin_read_projects()`. That function casts `budget` to `numeric` and `lead_id` to `integer` in its result. Those casts do not prove the stored column types.

`auth_access.sql` creates `crm_member_select` and `crm_admin_write` on `public.projects` when the table has `id` and those policy names are absent. `crm_admin_write` is the admin write policy. `employer_portal_security.sql` replaces `crm_member_select` so an employer does not use that policy. These are policies the sequence installs. They are not a record of policies already present on the external table.

`project_progress.sql` installs `projects_guard_progress` before insert or update on `public.projects`. A normal insert stores null progress, and a normal update keeps the stored progress. Only `apply_project_progress()` writes the calculated value. `migrations/project_relationship_integrity.sql` installs `projects_delete_project_grants` before delete on `public.projects`. That trigger removes `access_grants` rows for the deleted project. Both triggers are created by this sequence. They are not evidence of triggers that already exist.

Project creation reads `public.leads` and writes `projects.lead_id`. `src/lib/projectsApi.js` selects `leads.id`, `leads.name`, `leads.company_name`, and `leads.email`. `src/lib/projectValidation.js` sends `lead_id` with the project insert and update. This repository does not create a foreign key from `projects.lead_id` to `public.leads`.

`client_portal.sql` adds `client_user_id` and `developer_user_id` only when those columns are absent, and then the foreign key targets `auth.users` instead of `profiles`. Keep it after `project_management.sql`, which is step 7 after step 6 below.

### `public.leads`

SQL prerequisite and application requirement are different.

`auth_access.sql` configures RLS for `public.leads` only when the table and an `id` column already exist. If either is missing, that file skips `leads` and continues. An `id`-only table can satisfy that script.

The project form needs the table. It reads `id`, `name`, `company_name`, and `email`. Active admins create, update, and delete leads at `/leads`. `migrations/lead_management.sql` is a separate local SQL Editor step after `auth_access.sql` and `supabase/local/disposable_security_hardening.sql`. It is not one of the 12 migrations below. On a local database, `supabase/local/disposable_external_schema.sql` must already have created `public.leads`. That step adds the status check and the `updated_at` trigger. It does not add a client link, and lead assignment is not implemented. `supabase/local/lead_client_conversion.sql` is a second manual SQL Editor step, immediately after `client_management.sql`. It adds nullable `client_user_id` and `converted_at` on `public.leads`. The application does not write those columns yet. The editor scripts do not declare the types or constraints of the lead columns, and they do not confirm a foreign key from `projects.lead_id`.

### `public.payments`

`public.payments` is separate from `public.invoice_payments`. `invoice_payments.sql` creates only `public.invoice_payments` and does not create or alter `public.payments`. Its own comment keeps milestone payments in `public.payments`. `salary_records` is employee salary history. `invoice_payments` is money recorded against an invoice. Neither table replaces `public.payments`.

`auth_access.sql` configures RLS for `public.payments` only when the table and an `id` column exist. That is not enough for the rest of the sequence.

`invoice_payments.sql` reads these existing columns and stops if that read fails:

`id`, `project_id`, `amount`, `milestone`, `status`, `due_date`, `paid_at`, `payment_method`, `created_at`, `updated_at`.

Inside that fingerprint, `id`, `project_id`, `amount`, `due_date`, `paid_at`, `created_at`, and `updated_at` are cast to `text`. `milestone` and `status` are concatenated with text and are not cast. `payment_method` is coalesced with an empty string and is not cast. None of these expressions establishes the stored column type. `due_date`, `paid_at`, and `payment_method` are coalesced, so the query allows those three to be null. No primary key, foreign key, or other constraint on `public.payments` is declared here.

Developer and employer screens also look up rows. `src/lib/developersApi.js` filters `payments` by `employee_user_id`, then by `developer_user_id` if the first filter errors. `src/lib/employersApi.js` filters by `employer_user_id`, then by `employer_id`. These are frontend lookup names. They are not confirmed database constraints, and a missing name is shown as an unavailable payment list.

### Execution warnings

1. `projects.name` and `projects.status` must be `text` or `varchar`, and `projects.scope` must be `text`, before `employer_portal_security.sql`.
2. `client_portal.sql` must run after `project_management.sql`.
3. `auth_access.sql` accepting an `id`-only `leads` or `payments` table does not mean the application or the later migrations will succeed.
4. Inspect `public.projects`, `public.leads`, and `public.payments` before this sequence begins.
5. Do not sort `supabase/migrations/` alphabetically. Filename order is not the order in the migration table below.
6. Do not execute this SQL on production. Use a disposable database first. This document does not authorize a production run.

## First-time SQL-editor sequence

Run each file once, in this order, on an empty disposable database after the external tables exist. A file whose opening check finds a newer installed definition stops and rolls back. That check is absent on a first install.

1. `auth_access.sql`
2. `client_management.sql`
3. `employer_management.sql`
4. `developer_management.sql`
5. `client_schema_repair.sql`
6. `project_management.sql`
7. `client_portal.sql`
8. `tasks_management.sql`
9. `tasks_select_policy.sql`
10. `project_progress.sql`
11. `client_project_team.sql`
12. `invoice_management.sql`
13. `invoice_payments.sql`
14. `invoice_status_integrity.sql`
15. `invoice_integrity.sql`
16. `invoice_numbering_integrity.sql`
17. `expense_management.sql`
18. `salary_management.sql`
19. `notifications_system.sql`
20. `account_status.sql`
21. `tax_settings.sql`
22. `email_outbox.sql`
23. `task_notifications.sql`
24. `invoice_notifications.sql`
25. `task_assignment_email.sql`
26. `invoice_sent_email.sql`
27. `payment_recorded_email.sql`
28. `employer_portal_shares_project_prerequisite.sql`
29. `employer_portal_security.sql`
30. `project_activity_email.sql`
31. `notification_email_links.sql`
32. `document_uploaded_email.sql`
33. `salary_paid_email.sql`
34. `task_deadline_reminders.sql`
35. `invoice_due_reminders.sql`
36. `project_deadline_reminders.sql`
37. `github_integration.sql`

## Local lead management step

This file is not one of the 37 editor scripts above, and it is not one of the 12 migrations below. Run `migrations/lead_management.sql` by hand in the local Supabase SQL Editor.

`supabase/local/disposable_external_schema.sql` must already have created `public.leads`. Run `auth_access.sql` next, so `crm_admin_write` and `crm_member_select` exist on that table. Run `supabase/local/disposable_security_hardening.sql` immediately after `auth_access.sql`. Run `migrations/lead_management.sql` immediately after that hardening script, before `client_management.sql`.

The lead file adds the status check and the `updated_at` trigger. It does not change the lead policies. Allowed statuses are `new`, `contacted`, `qualified`, `proposal`, `won`, and `lost`. Lead assignment is not part of this step. Do not sort `supabase/migrations/` by filename to reach this file.

## Local lead-to-client conversion step

This file is not one of the 37 editor scripts above, and it is not one of the 12 migrations below. Run `supabase/local/lead_client_conversion.sql` by hand in the local SQL Editor immediately after `client_management.sql`.

`public.leads` and `public.clients` must already exist. `clients.user_id` must be a unique `uuid`, `NOT NULL`, and reference `public.profiles(id)`. The script adds nullable `leads.client_user_id` and `leads.converted_at`. Both stay null, or both are set. `converted_at` is the current link time. The foreign key uses `ON DELETE SET NULL`. Clearing the link clears both fields and does not change any project. Several leads may reference one client. The script does not change RLS, grants, `assigned_to`, or lead status. Do not sort `supabase/migrations/` by filename, and do not use `supabase db reset` to reach this file.

Then run the migration files in the dependency order below. Do not sort that folder by filename and run it.

## Migration sequence

Run these only after the SQL-editor sequence. Each file states its prerequisite in its header.

| Order | File | Role |
| --- | --- | --- |
| 1 | `migrations/task_updates_visibility.sql` | SEC-03 |
| 2 | `migrations/project_column_access.sql` | SEC-04 |
| 3 | `migrations/profile_peer_names.sql` | SEC-05 |
| 4 | `migrations/invite_activation.sql` | SEC-06 |
| 5 | `migrations/project_file_storage.sql` | SEC-07 |
| 6 | `migrations/email_delivery_reliability.sql` | SEC-08 delivery and rate limits |
| 7 | `migrations/email_worker_schedule.sql` | SEC-08 schedule |
| 8 | `migrations/project_access_revocation.sql` | SEC-09 |
| 9 | `migrations/project_relationship_integrity.sql` | Integrity phase 1 |
| 10 | `migrations/profile_role_satellites.sql` | Integrity phase 2 |
| 11 | `migrations/invoice_number_sequence.sql` | Integrity phase 3 |
| 12 | `migrations/notification_delivery_visibility.sql` | Integrity phase 4 |

## Local project client reassignment

This file is not one of the 37 editor scripts above, and it is not one of the 12 migrations. After migration 12 has been applied, run `supabase/local/reassign_project_client.sql` by hand in the local Supabase SQL Editor.

The script creates `reassign_project_client(text, uuid)`. Settings uses it when an admin grants a project to a client. The function requires `public.is_admin()`, integer `projects.id`, uuid `projects.client_user_id`, uuid `projects.developer_user_id`, the `access_grants` unique key on `(user_id, resource, record_id)`, and the `project_assignments` unique key on `(project_id, user_id)`. When the client changes, `developer_user_id` is cleared only when it is the previous client. It does not change `can_read_record`, project policies, or `revoke_project_access()`. Re-run this file after that behavior is required. Do not add this file to the 12-migration list.

## Local project client removal

This file is not one of the 37 editor scripts above, and it is not one of the 12 migrations. After `supabase/local/reassign_project_client.sql` is installed, run `supabase/local/clear_project_client.sql` by hand in the local Supabase SQL Editor.

The script creates `clear_project_client(text, uuid)` and drops a one-argument `clear_project_client(text)` if one is present. The uuid is the client the caller expects. After the project row is locked, a null client returns without writing. A different or missing expected client raises before any grant, assignment, or project change. A match deletes that user's project grant, deletes the project assignment only when the current role is still client, and clears `developer_user_id` only when it is that client. Task assignees and `employer_user_id` stay. It does not change `reassign_project_client()`, `revoke_project_access()`, policies, or triggers. The project editor does not call this function yet. Do not add this file to the 12-migration list.

## Local guarded project client reassignment

This file is not one of the 37 editor scripts above, and it is not one of the 12 migrations. After `supabase/local/reassign_project_client.sql` is installed, run `supabase/local/reassign_project_client_expected.sql` by hand in the local Supabase SQL Editor.

The script creates `reassign_project_client_expected(text, uuid, uuid)`. The second uuid is the client the caller expects, and the third uuid is the new client. After the project row is locked, a different client raises before any change. A match calls `reassign_project_client(text, uuid)` in the same transaction. A null expected client assigns the first client only when the project is still unlinked. A null new client is rejected. It does not change `reassign_project_client()`, `clear_project_client()`, `revoke_project_access()`, policies, or triggers. The project editor does not call this function yet. Do not add this file to the 12-migration list.

## Local project client eligibility

This file is not one of the 37 editor scripts above, and it is not one of the 12 migrations. After migration 12 has been applied, run `supabase/local/project_client_eligibility.sql` by hand in the local Supabase SQL Editor.

The script creates `projects_guard_client_eligibility()` and the before-insert or update-of-`client_user_id` trigger `projects_guard_client_eligibility` on `public.projects`. A null client and an unchanged client are allowed. A different client must be a visible profile with role `client` and status `active`. The target profile is read with `SELECT FOR SHARE` and that lock is held until the transaction ends. It does not require a `public.clients` row, does not change existing associations, and does not change `reassign_project_client()`, `reassign_project_client_expected()`, `clear_project_client()`, or `revoke_project_access()`. A rejection rolls back the calling transaction, including cleanup already performed by reassignment. An older copy of this file restores the unlocked profile read. Do not add this file to the 12-migration list.

## Local access grant restriction

This file is not one of the 37 editor scripts above, and it is not one of the 12 migrations. After `supabase/local/reassign_project_client.sql`, run `supabase/local/access_grants_recipient_limit.sql` by hand in the local Supabase SQL Editor.

The script adds a before-insert and before-update trigger on `public.access_grants`. A new or changed grant must use the resource `projects`, and the recipient profile role must be `client` or `developer`. It also replaces `can_read_record(text, text)` so that, after the active-admin check, only an active client or developer continues, and `access_grants` is consulted only for `projects`. Project assignment, `client_user_id`, and `developer_user_id` stay available to those two roles. Grants for leads, payments, notes, and users are not used. Existing grant rows are not deleted. Policies, `reassign_project_client()`, and `revoke_project_access()` are unchanged. Review leftover non-project rows with the separate read-only file `supabase/local/access_grants_non_project_audit.sql`. Do not add either file to the 12-migration list.

## Local task read restriction

This file is not one of the 37 editor scripts above, and it is not one of the 12 migrations. After `supabase/local/access_grants_recipient_limit.sql`, run `supabase/local/tasks_select_fail_closed.sql` by hand in the local Supabase SQL Editor.

The script replaces only `tasks_select` on `public.tasks`. An active admin can read every task. An active developer can read an assigned task when `can_read_record('projects', …)` allows that project. Client, employer, null, and any other role are false. Insert, update, and delete policies are unchanged, as is `tasks_guard_developer_update`. Do not run `employer_portal_security.sql`, `tasks_management.sql`, or `tasks_select_policy.sql` after this file. Do not add this file to the 12-migration list.

## Local project client write security

This file is not one of the 37 editor scripts above, and it is not one of the 12 migrations. After `supabase/local/reassign_project_client.sql`, `supabase/local/clear_project_client.sql`, `supabase/local/reassign_project_client_expected.sql`, `supabase/local/project_client_eligibility.sql`, `supabase/local/access_grants_recipient_limit.sql`, and `supabase/local/tasks_select_fail_closed.sql` have been applied, `supabase/local/project_client_write_security.sql` may be run by hand as `postgres` only after a separate approval. The existing 37-script and 12-migration order stays unchanged.

Direct client-write hardening is independent of profile deletion cleanup. The hardening file converts `reassign_project_client(text, uuid)`, `reassign_project_client_expected(text, uuid, uuid)`, `clear_project_client(text, uuid)`, and `revoke_project_access(text, uuid, boolean)` to `SECURITY DEFINER` with `search_path = pg_catalog, public, pg_temp`. After the project lock, `reassign_project_client()` and `clear_project_client()` lock the involved profiles `FOR SHARE`. It revokes table-level `UPDATE` on `public.projects` from `PUBLIC`, `anon`, `authenticated`, and `service_role`, then grants `authenticated` `UPDATE` only on the ordinary project columns. `client_user_id` and `progress` stay outside that allowlist. It does not change RLS policies, project creation, `can_read_record`, or the existing profile and grant foreign keys. It does not install a profile-delete cleanup trigger. Do not add this file to the 12-migration list.

Direct client-write hardening does not itself remove grants when a profile is deleted. Until `supabase/local/profile_grant_referential_integrity.sql` is installed, `access_grants.user_id` still references `auth.users(id)` with `ON DELETE CASCADE` only. A missing profile currently fails `can_read_record` because `profile_status()` is not `active`, so a leftover grant is not immediately usable. Recreating a profile with the same Auth-user UUID can restore that leftover grant. Do not treat the direct client-column restriction as a complete profile-deletion fix.

The current project editor remains incompatible with the hardened privilege configuration. `updateProject` still sends `client_user_id` on every save. Ordinary project field editing will fail until the editor stops writing that column or a compatible `save_project` path is added. Team Access client grants already call `reassign_project_client`.

Disposable database testing may proceed only after separate approval. The script refuses every database except `freelance_crm_concurrency_test`, and it requires `current_user = postgres`. Working local installation requires successful hardened runtime testing and compatible frontend integration. Hosted installation is not approved.

Older SQL scripts can undo the hardening. Re-running `auth_access.sql` can restore broad table-level `UPDATE` on `public.projects`. Re-running `supabase/local/reassign_project_client.sql`, `supabase/local/clear_project_client.sql`, `supabase/local/reassign_project_client_expected.sql`, or `migrations/project_relationship_integrity.sql` can restore the earlier `SECURITY INVOKER` function definitions. An older copy of `supabase/local/project_client_eligibility.sql` can restore the unlocked eligibility read. `supabase/local/reassign_project_client_expected.sql` also refuses to install while `reassign_project_client` is already `SECURITY DEFINER`. After any of those files is re-run, reapply `supabase/local/project_client_write_security.sql` and, on the disposable database, `supabase/local/project_client_eligibility_concurrency.sql` only on an approved target database.

The existing runtime tests and concurrency harness still assume `SECURITY INVOKER` functions or broad table `UPDATE`. Update those tests before hardened runtime verification. Do not weaken the security assertions to keep the old direct-write cases passing.

## Local profile grant referential integrity

This file is not one of the 37 editor scripts above, and it is not one of the 12 migrations. After `supabase/local/project_client_write_security.sql` has been applied on the disposable database, run `supabase/local/profile_deletion_integrity_inspection.sql` and review the aggregate results. Then `supabase/local/profile_grant_referential_integrity.sql` may be run by hand as `postgres` only after a separate approval. The existing 37-script and 12-migration order stays unchanged.

The installation file adds exactly one validated foreign key: `public.access_grants(user_id)` references `public.profiles(id)` with `ON DELETE CASCADE`. The existing `access_grants` foreign key to `auth.users(id)` with `ON DELETE CASCADE` remains. No additional index is created, because the existing unique index already begins with `user_id`. `leads_client_user_id_fkey` continues to reference `public.clients(user_id)` with `ON DELETE SET NULL`. The script refuses every database except `freelance_crm_concurrency_test`, and it requires `current_user = postgres`.

The live inspection must be repeated if grants or profiles may have changed. If any grant lacks a matching profile or Auth user, installation stops and reports aggregate counts only. The script does not delete or repair orphaned grants. Cleanup of existing orphans, if any are found, needs a separate approval.

The foreign key prevents committed grants whose profile is missing. It does not automatically eliminate deadlocks between project-first relationship RPCs and profile-first deletion cascades. Concurrent grant insertion, profile deletion, Auth-user deletion, reassignment, revocation, and clearing still need later runtime and concurrency verification. Future runtime tests must also confirm that an unauthorized profile deletion affects zero rows or is rejected, and that the target profile remains intact. The live catalog shows that `authenticated` has table-level `DELETE` on `public.profiles`; row security is enabled and no `DELETE` or `ALL` policy exists.

The current project editor remains incompatible with the hardened privilege configuration. Working local installation of this foreign key is not approved. Hosted installation is not approved. Do not add this file to the 12-migration list.

## Local project client eligibility concurrency

This file is not one of the 37 editor scripts above, and it is not one of the 12 migrations. After `supabase/local/project_client_write_security.sql` and `supabase/local/profile_grant_referential_integrity.sql` have been applied on the disposable database, `supabase/local/project_client_eligibility_concurrency.sql` may be run by hand as `postgres` only after a separate approval. The existing 37-script and 12-migration order stays unchanged.

The installation file replaces `projects_guard_client_eligibility()`, `reassign_project_client(text, uuid)`, and `clear_project_client(text, uuid)`. It keeps project-first locking, then locks the involved profile rows with `FOR SHARE`. When reassignment involves two profiles, those locks are taken in ascending UUID order. Eligibility and previous-client role are evaluated from the locked row versions. A same-client request keeps a historical association and restores a missing grant only when the locked profile is an active client. The script refuses every database except `freelance_crm_concurrency_test`, and it requires `current_user = postgres`. It does not rerun the complete direct-write security installation. It does not change `reassign_project_client_expected()`, `revoke_project_access()`, `can_read_record()`, profile lifecycle functions, RLS policies, table privileges, or the profile-grant foreign key.

On the current disposable baseline, run this incremental file only. Do not rerun `supabase/local/project_client_write_security.sql` first. The incremental preflight refuses a mixed lock state. After this correction is installed, do not rerun an older copy of `supabase/local/project_client_eligibility.sql`, `supabase/local/reassign_project_client.sql`, or `supabase/local/clear_project_client.sql`. Those older files restore unlocked definitions. Working local installation is not approved. Hosted installation is not approved. Do not add this file to the 12-migration list.

## Local Phase 9 public registration

These files are local working-database steps. They are not one of the 37 editor scripts and not one of the 12 migrations. Apply them only on working-local and the approved comparator database. Do not run them on hosted Supabase from this phase.

1. `supabase/local/auth_phase9_registration.sql`
2. `supabase/local/auth_phase4_invite_password_ready.sql` if that invitation password-ready state is not already installed
3. `supabase/local/auth_phase9_remove_unconfirmed_password_guard.sql`
4. `supabase/local/auth_phase9_verified_email_first.sql`

Do not apply `supabase/local/auth_phase9_unconfirmed_password_guard.sql`. That trigger restored unconfirmed password hashes that GoTrue may intentionally remove. Public registration now confirms the email before the registrant chooses a password. `auth_phase9_architecture.md` records the lifecycle.

## Local Phase 10 Google authentication

These files are local working-database steps. Apply them only on working-local and the approved comparator database. Do not run them on hosted Supabase from this phase.

1. Keep the Phase 9 files already installed.
2. `supabase/local/auth_phase10_google.sql`

`auth_phase10_architecture.md` records Google OAuth PKCE, One-Tap, identity linking, credential-readiness rules, and Google registration refusal visibility. Native email signup and Google self-signup stay closed through the Phase 10 Auth insert guard and the before-user-created hook. Apply the SQL file before enabling that hook.

## Local Phase 11B administrative approval backend

These files are local working-database steps. Apply them only on working-local and the approved comparator database. Do not run them on hosted Supabase from this phase.

1. Keep the Phase 9 and Phase 10 files already installed.
2. `supabase/local/auth_phase11_admin_approval.sql`

The file adds the administrator readiness RPC, compare-and-swap status RPC, lifecycle audit table, in-app approval notifications, and a guard that refuses authenticated `profiles.status` writes outside that RPC. Rollback is `supabase/local/auth_phase11_admin_approval_rollback.sql`.

## Local Phase 12 lead-to-project client linking

These files are local working-database steps. Apply them only on working-local and the approved comparator database. Do not run them on hosted Supabase from this phase.

1. Keep the existing relationship RPCs, eligibility trigger, write-security hardening, and `save_project_atomic` installed.
2. `supabase/local/lead_project_client_linking.sql`
3. `supabase/local/create_project_atomic.sql`
4. After the project editor calls `create_project_atomic`, `supabase/local/project_create_client_insert_privilege.sql`

`review_converted_lead_projects(integer)` returns associated projects for a converted lead and does not grant access. `link_lead_unassigned_projects(integer, uuid, integer[])` links only selected unassigned projects in one transaction through `reassign_project_client_expected`. `create_project_atomic(...)` inserts a project with a null client, then assigns a supplied client through the same reassignment RPC so the access grant is created with the association. Lead conversion and lead unlinking stay unchanged. Existing project clients are never overwritten by these functions.

Rollback files, in reverse installation order:

1. `supabase/local/project_create_client_insert_privilege_rollback.sql`
2. `supabase/local/create_project_atomic_rollback.sql`
3. `supabase/local/lead_project_client_linking_rollback.sql`

Restore the previous project `INSERT` column list before dropping `create_project_atomic`. Dropping the creation RPC first would leave authenticated `INSERT` of `client_user_id` closed while the supported create path is gone. These rollback files drop only the Phase 12 functions and restore the previous insert allowlist. They do not delete leads, projects, grants, or assignments. Apply rollback only on a disposable database. Do not roll back working-local merely to demonstrate rollback.

The targeted runtime suite is `supabase/local/lead_project_client_linking_runtime_test.sql`. It ends with `ROLLBACK`. The read-only classification audit is `supabase/local/relationship_integrity_audit.sql`. After these files are installed, the catalog comparator mode is `--hardened --profile-grant-integrity --profile-eligibility-concurrency --atomic-project-save-installed --relationship-integrity-installed`. Do not add these files to the 12-migration list.

## Local Phase 13B public project tracking backend

These files are local working-database steps. Apply them only on working-local and the approved comparator database. Do not run them on hosted Supabase from this phase.

1. Keep the Phase 12 relationship integrity files installed.
2. `supabase/local/project_public_visibility.sql`
3. `supabase/local/project_tracking_links.sql`
4. `supabase/local/project_public_tracking_reader.sql`
5. `supabase/local/project_tracking_abuse.sql`
6. `supabase/local/project_public_tracking_admin_cas.sql`

`pgcrypto` must already be installed in the `extensions` schema. Token generation uses `extensions.gen_random_bytes(integer)` and `extensions.digest(bytea, text)`. Raw tokens are returned once to an active administrator and are never stored.

The public reader Edge Function is `supabase/functions/read-project-tracking/`. Working-local serves it with `supabase functions serve --env-file supabase/functions/.env.local`. `[functions.read-project-tracking] verify_jwt = false` applies only to this function. `ALLOWED_ORIGINS` must include `http://127.0.0.1:5173` and `http://localhost:5173`. Production CORS must allow only the deployed GitHub Pages origin. Do not add a persistent local rehearsal origin such as `http://127.0.0.1:4174` to the working-local allowlist. Production GitHub Pages origin configuration is deferred.

Anonymous abuse protection keys on the working-local Kong `X-Real-IP` value after hashing. That header is overwritten with the TCP peer. `X-Forwarded-For` is ignored. Limits are 120 reads and 40 malformed requests per network identity per 60 seconds, plus a 600-read global ceiling. Request bodies are capped at 1024 bytes before JSON parsing. Hosted IP-header provenance remains unverified until deployment.

Recommended tracking URL for later interface work: `/track#<token>`. The fragment stays in the browser and is sent only in the approved POST body. Path tokens remain a documented alternative. Fragments do not protect browser history, extensions, or malicious scripts.

Tracking-link lifecycle: sharing is disabled by default. Enabling sharing does not create a link. An active administrator generates a link, sees the raw URL once, and can later rotate or revoke it. Rotation and revocation require the confirmed link identity. Disabling sharing revokes usable links. Re-enabling sharing does not restore old links. Existing projects stay private until an administrator saves a public title and enables sharing.

The public page sets `noindex, nofollow`. That metadata is not an access-control mechanism. Possession of a valid tracking token is the public-read control.

The Phase 13C file replaces rotate, revoke, configuration save, and sharing with expected-state arguments, and adds `admin_read_project_public_content(integer)` so administrators can read public milestone and update fields without direct column grants. The targeted runtime suite is `supabase/local/project_public_tracking_admin_cas_runtime_test.sql`. It ends with `ROLLBACK`.

Rollback files, in reverse installation order:

1. `supabase/local/project_public_tracking_admin_cas_rollback.sql`. Re-apply the Phase 13B visibility and tracking-link files only when stopping at the Phase 13B signatures. A complete Phase 13 rollback continues with the remaining reverse files and does not re-apply Phase 13B.
2. `supabase/local/project_tracking_abuse_rollback.sql`
3. `supabase/local/project_public_tracking_reader_rollback.sql`
4. `supabase/local/project_tracking_links_rollback.sql`
5. `supabase/local/project_public_visibility_rollback.sql`

Rollback removes tracking configuration, public text, hashes, and limiter rows. It preserves internal projects, milestones, and updates. Apply rollback only on a disposable database. Do not roll back working-local merely to demonstrate rollback.

After these files are installed, the catalog comparator mode is `--hardened --profile-grant-integrity --profile-eligibility-concurrency --atomic-project-save-installed --relationship-integrity-installed --public-tracking-installed`. Older comparator modes fail closed when Phase 13 objects are present. The two-database comparator uses working-local as the source, so a Phase 12-only mode cannot pass while working-local still has Phase 13 installed. After a disposable-only rollback, verify the disposable catalog directly and keep working-local unchanged. Do not add these files to the 12-migration list. Hosted installation and production deployment remain deferred.

Local verification covers working-local Auth, REST, Edge Function, Vite, and the disposable comparator database. Hosted Supabase gateway behavior, hosted IP-header provenance, hosted platform logs, GitHub Pages cache headers, and production CORS remain unverified until an authorized deployment. Hosted logging must be inspected later without printing raw tracking tokens or token hashes. This document does not claim production readiness.

## Local Phase 14 messaging platform

These files are local working-database steps. Apply them only on working-local and the approved disposable database. Do not run them on hosted Supabase from this phase.

1. Keep the Phase 13 public tracking files installed.
2. `supabase/local/messaging_platform_schema.sql`
3. `supabase/local/messaging_platform_access.sql`
4. `supabase/local/messaging_platform_queries.sql`
5. `supabase/local/messaging_employer_access.sql`
6. `supabase/local/messaging_attachments.sql`
7. `supabase/local/messaging_notifications.sql`
8. `supabase/local/messaging_group_management.sql`
9. `supabase/local/messaging_attachment_ops.sql`
10. `supabase/local/messaging_realtime.sql`

Project conversations are created for existing projects and for later project inserts. Direct and group writes go through SECURITY DEFINER functions. Project chat still uses `project_messages`, with tighter grants and conversation binding. Employers may access only project conversations for projects they own. Direct and group membership never grants unrelated CRM records.

The private attachment bucket is `message-attachments`. Allowed types are JPEG, PNG, WebP, GIF, and PDF, with a 10 MiB limit. Malware scanning is not implemented. Signed URL expiry remains a documented revocation limit.

In-app message notifications use `create_notification` and do not include private message text. Email sending is not enabled. Phase 15 remains responsible for email-worker activation.

Rollback files, in reverse order, are allowed only on `freelance_crm_concurrency_test`:

1. `supabase/local/messaging_realtime_rollback.sql`
2. `supabase/local/messaging_notifications_rollback.sql`
3. `supabase/local/messaging_attachment_ops_rollback.sql`
4. `supabase/local/messaging_attachments_rollback.sql`
5. `supabase/local/messaging_group_management_rollback.sql`
6. `supabase/local/messaging_employer_access_rollback.sql`
7. `supabase/local/messaging_platform_queries_rollback.sql`
8. `supabase/local/messaging_platform_access_rollback.sql`
9. `supabase/local/messaging_platform_schema_rollback.sql`

Do not roll back working-local merely to demonstrate rollback. After these files are installed, the catalog comparator mode is `--hardened --profile-grant-integrity --profile-eligibility-concurrency --atomic-project-save-installed --relationship-integrity-installed --public-tracking-installed --messaging-installed`. Older comparator modes fail closed when Phase 14 objects are present. Hosted installation and production deployment remain deferred.

## Local Phase 14 meeting platform

These files are local working-database steps. Apply them only on working-local and the approved disposable database after the Phase 14 messaging files. Do not run them on hosted Supabase from this phase.

1. Keep the Phase 14 messaging files installed.
2. `supabase/local/meeting_platform_schema.sql`
3. `supabase/local/meeting_platform_access.sql`
4. `supabase/local/meeting_platform_media.sql`
5. `supabase/local/meeting_notifications.sql`
6. `supabase/local/meeting_platform_ui_labels.sql`
7. `supabase/local/meeting_platform_followup.sql`
8. `supabase/local/meeting_platform_session_revoke.sql`
9. `supabase/local/meeting_platform_identity_reconcile.sql`
10. `supabase/local/meeting_platform_active_revoke.sql`
11. `supabase/local/meeting_platform_failclosed.sql`
12. `supabase/local/meeting_platform_failclosed_deadline.sql`
13. `supabase/local/meeting_platform_restart_gate.sql`

`meeting_platform_active_revoke.sql` must run after `meeting_platform_identity_reconcile.sql`. It installs:

- `meeting_profiles_revoke_media` on `public.profiles`
- `meeting_assignment_revoke_media` on `public.project_assignments`
- `meeting_project_revoke_media` on `public.projects`
- `meeting_membership_revoke_media` on `public.conversation_members`

A fresh install that stops after messaging, or that applies identity reconcile without active revoke, is incomplete. The `--messaging-installed` catalog comparator requires the revoke triggers on `profiles`, `project_assignments`, and `projects`. Confirm `meeting_membership_revoke_media` separately because `conversation_members` is not a compared catalog table.

Rollback of active revocation is `supabase/local/meeting_platform_active_revoke_rollback.sql`. Demonstrate that rollback only on `freelance_crm_concurrency_test`. Do not roll back working-local merely to demonstrate rollback. Reinstall `meeting_platform_active_revoke.sql` after a disposable rollback before treating the disposable catalog as a Phase 14 baseline.

## Local Phase 15 notification delivery

These files are local working-database steps. Apply them only on working-local and the approved disposable database. Do not run them on hosted Supabase from this phase. Do not install `pg_cron` or `pg_net` as part of this step.

1. Keep the Phase 14 messaging files installed.
2. Keep the Phase 14 meeting files installed in the order above, including `supabase/local/meeting_platform_identity_reconcile.sql` and then `supabase/local/meeting_platform_active_revoke.sql`.
3. `supabase/local/phase15_notification_delivery.sql`
4. `supabase/local/phase15a_notification_corrections.sql`

The install adds preference-aware notification creation, employer notification reads, isolated local email claiming, reminder functions, administrator delivery monitoring, and receipt-attachment preparation. It does not send email and does not change meeting-media authorization.

Rollback is `supabase/local/phase15a_notification_corrections_rollback.sql`, then `supabase/local/phase15_notification_delivery_rollback.sql`. Demonstrate rollback only on `freelance_crm_concurrency_test`. The targeted suites are `supabase/local/phase15_notification_runtime_test.sql`, `supabase/local/phase15_concurrency_test.sql`, `supabase/local/phase15a_project_notification_runtime_test.sql`, and `supabase/local/phase15a_receipt_runtime_test.sql`. These SQL suites end with `ROLLBACK`. Hosted installation, production scheduling, and paid email remain deferred to Phase 19.

The `--messaging-installed` catalog comparator requires the Phase 14 meeting-revocation triggers on `profiles`, `project_assignments`, and `projects`. Confirm `meeting_membership_revoke_media` on `conversation_members` as well. A disposable database that skipped `meeting_platform_active_revoke.sql` is an incomplete baseline, not a reason to drop those triggers from working-local. Phase 15A notification triggers on `projects` and `project_assignments` do not replace the meeting-revocation triggers.

## Local Phase 16A client account readiness

These files are local working-database steps. Apply them only on working-local and the approved disposable database. Do not run them on hosted Supabase from this phase.

1. Keep the Phase 11B approval files installed.
2. `supabase/local/phase16a_client_account_readiness.sql`

The file includes client accounts in `admin_list_account_readiness` and applies the same credential checks used for developers and employers. Rollback is `supabase/local/phase16a_client_account_readiness_rollback.sql`. Demonstrate rollback only on `freelance_crm_concurrency_test`. The targeted suite is `supabase/local/phase16a_client_account_readiness_runtime_test.sql`. It ends with `ROLLBACK`.

## Local Phase 16A project file removal

These files are local working-database steps. Apply them only on working-local and the approved disposable database. Do not run them on hosted Supabase from this phase.

1. Keep the private `project-files` bucket and existing select/insert policies installed.
2. `supabase/local/phase16a_project_file_removal.sql`

The file adds an authenticated delete policy. Administrators can remove files on projects they can read. Other authorized users can remove only files in their own uploader folder. Employers stay excluded. Rollback is `supabase/local/phase16a_project_file_removal_rollback.sql`. Demonstrate rollback only on `freelance_crm_concurrency_test`. The targeted suite is `supabase/local/phase16a_project_file_removal_runtime_test.sql`. It ends with `ROLLBACK`. Signed download URLs remain valid until their 60-second expiry. MIME and size checks are not malware scanning.

## Local Phase 16A user-timezone reminders

These files are local working-database steps. Apply them only on working-local and the approved disposable database. Do not run them on hosted Supabase from this phase.

1. Keep the Phase 15 reminder functions installed.
2. `supabase/local/phase16a_user_timezone_reminders.sql`

The file adds `profiles.timezone` with IANA validation. Date-only project, task, and invoice reminders use the recipient local calendar date. Stored dates are not shifted. Meeting reminders keep their timestamps. Rollback is `supabase/local/phase16a_user_timezone_reminders_rollback.sql`. Demonstrate rollback only on `freelance_crm_concurrency_test`. The targeted suite is `supabase/local/phase16a_user_timezone_reminders_runtime_test.sql`. It ends with `ROLLBACK`.

## Local Phase 16A invoice payment idempotency

These files are local working-database steps. Apply them only on working-local and the approved disposable database. Do not run them on hosted Supabase from this phase.

1. Keep `public.invoice_payments` installed.
2. `supabase/local/phase16a_invoice_payment_idempotency.sql`

The file adds an optional idempotency key and a unique recorded reference per invoice. It does not change salary records or legacy `public.payments`. Rollback is `supabase/local/phase16a_invoice_payment_idempotency_rollback.sql`. Demonstrate rollback only on `freelance_crm_concurrency_test`. The targeted suite is `supabase/local/phase16a_security_runtime_test.sql`. It ends with `ROLLBACK`. If working-local has only one original client, the suite creates a disposable second client inside that transaction. Concurrent payment behavior is checked by `supabase/local/run_phase16a_payment_concurrency.py`, which removes its fixture invoice.

## Local Phase 16B payment-gateway foundation

These files are local working-database steps. Apply them only on working-local and the approved disposable database. Do not run them on hosted Supabase from this phase.

1. Keep `public.invoice_payments` and the Phase 16A payment idempotency file installed.
2. `supabase/local/phase16b_payment_gateway.sql`

The file creates normalized Razorpay gateway tables for payment requests, provider orders, attempts, captures, refunds, webhook events, reconciliation, verified-payment events and audit history. Client collections remain in `invoice_payments`. Rollback is `supabase/local/phase16b_payment_gateway_rollback.sql`. That rollback drops later Phase 16B functions, including recovery jobs, and restores the accepted Phase 16A invoice settlement functions. Demonstrate rollback only on `freelance_crm_concurrency_test`. The targeted suite is `supabase/local/phase16b_payment_gateway_runtime_test.sql`. It ends with `ROLLBACK`. Do not use destructive rollback on a database that contains legitimate payment records. If payment records must be retained, keep the Phase 16B schema installed and recover forward.
3. `supabase/local/phase16b_payment_requests.sql`

The file adds administrator create and cancel RPCs. Requested amounts cannot exceed the remaining reservable invoice balance. The targeted suite is `supabase/local/phase16b_payment_requests_runtime_test.sql`. It ends with `ROLLBACK`.
4. `supabase/local/phase16b_payment_orders.sql`

The file lets an active client begin a durable local order before the Edge Function calls Razorpay. The targeted suite is `supabase/local/phase16b_payment_orders_runtime_test.sql`. It ends with `ROLLBACK`.
5. `supabase/local/phase16b_payment_recording.sql`

The file records a verified captured Razorpay payment once into `invoice_payments` and stores webhook event identifiers. The targeted suite is `supabase/local/phase16b_payment_recording_runtime_test.sql`. It ends with `ROLLBACK`. Simulated provider identifiers in that suite are not genuine Razorpay evidence.
6. `supabase/local/phase16b_refunds_notifications.sql`

The file records refund adjustments, updates invoice net balances, and adds administrator refund RPCs. The targeted suite is `supabase/local/phase16b_refunds_runtime_test.sql`. It ends with `ROLLBACK`.
7. `supabase/local/phase16b_payment_recovery.sql`

The file stores failed, created and authorized attempts without creating collections, keeps a failed request retryable, and adds durable recovery jobs with bounded backoff. The targeted suite is `supabase/local/phase16b_payment_recovery_runtime_test.sql`. It ends with `ROLLBACK`. Simulated provider identifiers in that suite are not genuine Razorpay evidence.

Local Edge Functions must serve `razorpay-webhook` with `[functions.razorpay-webhook] verify_jwt = false` because Razorpay cannot send a Supabase JWT. Signature verification remains mandatory inside the function. If Checkout verification is lost after a genuine capture, `razorpay-create-order` recovers the paid provider order and records the captured payment.

## Local Phase 16C payment receipts

These files are local working-database steps. Apply them only on working-local and the approved disposable database. Do not run them on hosted Supabase from this phase.

1. Keep Phase 16B gateway, recording, refund, notification, and recovery files installed.
2. `supabase/local/phase16c_payment_receipts.sql`
3. `supabase/local/phase16c_receipt_email_delivery.sql`
4. `supabase/local/phase16c_receipt_retry_repair.sql` on databases that already installed the first receipt file before exhausted-job retry was repaired.

The first file adds receipt identity, numbering, immutable snapshots, generation jobs, claim leases, and authorized RPCs. The second file lets the trusted email worker read a prepared receipt attachment. It extends `payment_verified_events.receipt_status` without creating a second financial ledger. The retry repair replaces eligibility and retry so an exhausted or failed job can be retried without creating a second open job. It is safe to rerun. Rollback is `supabase/local/phase16c_payment_receipts_rollback.sql`. Demonstrate rollback only on `freelance_crm_concurrency_test`. The targeted suites are `supabase/local/phase16c_payment_receipts_runtime_test.sql`, `supabase/local/phase16c_payment_receipts_security_test.sql`, `supabase/local/phase16c_payment_receipts_concurrency_test.sql`, and `supabase/local/phase16c_receipt_refund_snapshot_test.sql`. Each ends with `ROLLBACK`. `phase16c_payment_receipts.sql` is run-once and refuses a second install. Do not roll back working-local. If generated receipts must be retained, keep the Phase 16C schema installed and recover forward.

## Local Phase 17 GitHub integration

These files are local working-database steps. Apply them only on working-local and the approved disposable database. Do not run them on hosted Supabase from this phase.

1. Keep `supabase/github_integration.sql` installed. It creates one repository connection per project and sanitized commit and pull request activity. It is run-once and refuses a second install.
2. `supabase/local/phase17_github_sync.sql`
3. `supabase/local/phase17_github_client_privacy.sql`
4. `supabase/local/phase17_github_notification_persistence.sql` on databases that already installed the first Phase 17 sync file before persistent authorization-failure notification was repaired.

The Phase 17 file adds synchronization health, durable jobs, publication summaries, publication audit, and administrator RPCs. It does not add branch columns, tokens, raw payloads, or developer or employer access. The client privacy file removes direct client table reads and exposes only the approved summary through `client_read_published_github_activity`. The notification persistence file replaces the connect, finish, and fail functions so temporary authorization failures do not notify, persistent failures notify administrators only after three claimed attempts, and a successful synchronization or reconnect resets the attempt count. It is safe to rerun. Rollback is `supabase/local/phase17_github_client_privacy_rollback.sql` followed by `supabase/local/phase17_github_sync_rollback.sql`. Demonstrate rollback only on `freelance_crm_concurrency_test`. The targeted suites are `supabase/local/phase17_github_sync_runtime_test.sql`, `supabase/local/phase17_github_sync_security_test.sql`, `supabase/local/phase17_github_notification_test.sql`, and `supabase/local/phase17_github_lifecycle_test.sql`. Each ends with `ROLLBACK` and refuses every database except working-local `postgres`. Do not roll back working-local.

Database identity safeguards: disposable-only suites and rollback files must refuse working-local `postgres` before any write. Working-local GitHub suites must refuse `freelance_crm_concurrency_test`. `supabase/local/run_phase17_database_guard_test.py` proves those refusals and confirms project and profile counts stay unchanged. A previous Phase 17 regression command invoked disposable-only suites against working-local `postgres` and also ran working-local suites while Phase 17 fixtures were present. The disposable-only files failed closed before writes. The working-local timezone and Phase 11 suites rolled back after fixture-sensitive assertions failed. Do not repeat that mixed execution.

Local Edge Functions serve `github-project` with the normal JWT check and `github-sync-worker` with `verify_jwt = false`. The worker still requires `github_sync_secret`. GitHub App credentials stay in `supabase/functions/.env.local`. Genuine local API acceptance used the authorized `Gautham-k-v/Freelance-CRM` installation.

## Local Phase 16A portal authorization checks

These checks do not install schema. Run `supabase/local/phase16a_portal_authorization_runtime_test.sql` on working-local after the Phase 16A timezone files. The suite ends with `ROLLBACK`. It verifies that anonymous, pending, client, developer, and employer accounts cannot read unauthorized invoices, salary, expenses, or projects.

## Local atomic project save


This file is not one of the 37 editor scripts above, and it is not one of the 12 migrations. After `supabase/local/project_client_eligibility_concurrency.sql` has been applied on the disposable database, `supabase/local/save_project_atomic.sql` may be run by hand as `postgres` only after a separate approval. The existing 37-script and 12-migration order stays unchanged.

The installation file creates `public.save_project_atomic(...)`. The function is `SECURITY DEFINER`, owned by `postgres`, and executable by `authenticated` only among API roles. Unchanged client or employer intents keep the locked database association. Intentional client changes compare the expected client, then call `reassign_project_client_expected` or `clear_project_client`. A stale clear is rejected even when the current client is already null. Intentional employer changes compare the expected employer. A new employer must be an active employer account. Ordinary fields are allowlisted. The function does not write `client_user_id`, `progress`, `developer_user_id`, `assigned_to`, `id`, or `created_at`. It does not call `revoke_project_access`. It does not delete leftover employer grants. The script refuses every database except `freelance_crm_concurrency_test`, and it requires `current_user = postgres`. It does not change relationship RPCs, RLS policies, or the hardened project `UPDATE` privileges.

The dedicated runtime suite is `supabase/local/save_project_atomic_runtime_test.sql`. It uses `BEGIN` and `ROLLBACK` and does not commit fixtures. The current project editor remains incompatible with the hardened privilege configuration until a later frontend change calls this RPC and stops sending `client_user_id` through ordinary `UPDATE`. Working local installation is not approved. Hosted installation is not approved. Do not add this file to the 12-migration list. The existing catalog comparator does not yet list this function, so a later comparator extension is required before treating catalog comparison as covering the new RPC.

Filename order would run `email_delivery_reliability.sql` and `email_worker_schedule.sql` first, before `email_outbox.sql` has created the queue, and would run `invoice_number_sequence.sql` before `invoice_numbering_integrity.sql`. Those files are written to stop when their prerequisites are missing. Stopping is safer than applying them early, and it is not a successful install.

## Do not rerun after a later file

The historical function and policy text stays in the older file so a first install can create it. The opening check runs before that text and raises when the newer marker is already installed. `email_outbox.sql` already raises when `public.email_outbox` or a queue function exists. `account_status.sql` also raises when `profiles_status_check` already allows `pending_approval`. No event trigger was added, so a later migration can still replace a function on purpose.

| Older file | Stop after |
| --- | --- |
| `auth_access.sql` | `account_status.sql` replaces `is_admin()`, SEC-03 or `employer_portal_security.sql` tightens `task_updates_select`, or SEC-04 creates `admin_read_projects()` |
| `client_management.sql`, `employer_management.sql`, `developer_management.sql`, `client_portal.sql` | `account_status.sql` adds the active-status gate to `can_read_record()` |
| `employer_management.sql` | `employer_portal_security.sql` limits `employers_select` to admins |
| `developer_management.sql` | `client_project_team.sql` adds the client team view to `project_assignments_select` |
| `project_management.sql`, `client_portal.sql` | `employer_portal_security.sql` excludes employers from `project_updates_select` |
| `tasks_management.sql`, `tasks_select_policy.sql` | `employer_portal_security.sql` excludes employers from `tasks_select` |
| `invoice_management.sql` | `invoice_integrity.sql` or `invoice_numbering_integrity.sql` |
| `invoice_status_integrity.sql` | `invoice_integrity.sql` or `invoice_numbering_integrity.sql` |
| `invoice_integrity.sql` | `invoice_numbering_integrity.sql` |
| `notifications_system.sql` | `email_outbox.sql` or phase 4 |
| `email_outbox.sql` | Its own queue objects exist, including after SEC-08 |
| `project_activity_email.sql` | `migrations/notification_delivery_visibility.sql` |
| `task_notifications.sql` | `task_assignment_email.sql` |
| `task_assignment_email.sql` | `notification_email_links.sql` |
| `invoice_notifications.sql` | `invoice_sent_email.sql` or `payment_recorded_email.sql` |
| `invoice_sent_email.sql`, `payment_recorded_email.sql` | `notification_email_links.sql` |
| `account_status.sql` | `migrations/invite_activation.sql` |
| `migrations/project_access_revocation.sql` | `migrations/project_relationship_integrity.sql` |

`migrations/invite_activation.sql` ends with a commented rollback that contains the older `profiles_guard_account_access()`. Leave that comment closed.

These files are the latest copy of the objects they replace. Re-running one of them keeps that later behavior when its own checks pass: `employer_portal_security.sql`, `invoice_numbering_integrity.sql`, `notification_email_links.sql`, and the phase 1–4 migrations. `github_integration.sql`, `expense_management.sql`, and `salary_management.sql` already stop when their tables exist.

## SEC-03 through SEC-09

| Change | File | Depends on | Protects |
| --- | --- | --- | --- |
| SEC-03 task-note visibility | `migrations/task_updates_visibility.sql` | `auth_access.sql`, then `employer_portal_security.sql`. The portal script already installs the same author-only `task_updates_select`. | A developer reads only their own task notes. Employers and project grants do not. |
| SEC-04 project columns | `migrations/project_column_access.sql` | `account_status.sql`, `employer_portal_security.sql`, and existing `public.projects` | Table-level `SELECT` on `projects` is revoked. `budget` and `lead_id` stay off the authenticated column list. Active admins use `admin_read_projects()`. |
| SEC-05 peer names | `migrations/profile_peer_names.sql` | `client_portal.sql`, `employer_portal_security.sql` | Drops `profiles_select_peers`. No script creates that policy. |
| SEC-06 invite activation | `migrations/invite_activation.sql` | `account_status.sql` must already allow `pending_approval` | Replaces `profiles_guard_account_access()` with the password and `crm.invite_activation` checks. |
| SEC-07 file storage | `migrations/project_file_storage.sql` | `employer_portal_security.sql` and the `project-files` bucket from `auth_access.sql` | Insert policy requires size and MIME metadata. `auth_access.sql` creates its older insert policy only when the policy name is absent, and its opening check stops the file after the later task policy or column access exists. |
| SEC-08 email delivery | `migrations/email_delivery_reliability.sql`, then `migrations/email_worker_schedule.sql` | `email_outbox.sql` and `project_activity_email.sql` | Backoff on `claim_email_outbox()` and `complete_email_outbox()`, admin failed-email RPCs, and rate limits. The schedule is a separate file. |
| SEC-09 project revocation | `migrations/project_access_revocation.sql` | `account_status.sql`, `developer_management.sql`, `employer_portal_security.sql` | `revoke_project_access()` removes one user's grant and assignment. Phase 1 is the later body. |

## Integrity phases 1–4

| Phase | File | Depends on | What a later rerun of an older file must not remove |
| --- | --- | --- | --- |
| 1 | `migrations/project_relationship_integrity.sql` | SEC-09, integer `projects.id`, and the project history tables | Companion `project_id` foreign keys, grant checks, and the `tasks.assignee_user_id` cleanup inside `revoke_project_access()` |
| 2 | `migrations/profile_role_satellites.sql` | SEC-06 and the client, developer, and employer scripts | Role and satellite checks. It does not replace `profiles_guard_account_access()`. |
| 3 | `migrations/invoice_number_sequence.sql` | `invoice_numbering_integrity.sql` | Nothing in the older invoice files. This phase does not replace `invoices_before_save()`. |
| 4 | `migrations/notification_delivery_visibility.sql` | `project_activity_email.sql` and SEC-08 | `create_notification()` records `notification_email_status` and still accepts an employer recipient. |

## Extensions and Vault

`email_worker_schedule.sql` requires `pg_cron`, `pg_net` with `net.http_post(text, jsonb, jsonb, jsonb, integer)`, and `vault.decrypted_secrets`. If one is missing, that file raises and does not create a job.

Create these Vault secret names before that schedule file. Do not store the values in SQL or in a Vite variable:

- `email_worker_url`
- `email_worker_secret`

The function environment name `email_worker_secret` must be the same value as the Vault secret of that name. The deadline and invoice reminder scripts use `pg_cron` for their own SQL functions. They do not call the email worker.

`gen_random_uuid()` is used by the SQL-editor scripts and is built into current Postgres.

## Changes that remain untested on a database

Every file in the migration sequence, every fail-fast check added to an older script, and the first-time sequence above are untested at runtime. The shape of the external `projects`, `leads`, and `payments` tables is untested from this repository. The cron jobs, Vault lookup, and Resend idempotency behavior are untested. Password reset remains a direct Auth request and is not rate limited here.

## External schema readiness

No item below is verified against a live database.

| Item | State |
| --- | --- |
| `public.projects` must already exist | Confirmed from repository |
| `projects.id` is `int4`, `NOT NULL`, and a primary or unique key | Confirmed from repository as a requirement of `github_integration.sql` |
| Employer-portal column names and types listed above, including `text` or `varchar` for `name` and `status`, and `text` for `scope` | Confirmed from repository as requirements of `employer_portal_security.sql` |
| SEC-04 column names, including `description`, `client_user_id`, `created_at`, `budget`, and `lead_id` | Confirmed from repository as names that must exist. SEC-04 does not establish their stored types |
| `projects.client_user_id` is `uuid` | Confirmed from `github_integration.sql`, `invoice_management.sql`, and `project_deadline_reminders.sql` |
| `project_management.sql` adds the three user ids, `scope`, `progress`, their profile foreign keys, the progress check, and the three indexes only when missing | Confirmed from repository |
| `projects_guard_progress` and `projects_delete_project_grants` | Confirmed as triggers the sequence installs. Not confirmed as triggers that already exist |
| `crm_member_select` and `crm_admin_write` on `public.projects` | Confirmed as policies the sequence creates or replaces. Not confirmed as policies that already exist |
| Project creation reads `leads.id`, `name`, `company_name`, and `email`, and writes `projects.lead_id`. Active admins create and update leads at `/leads` after the local lead step. `supabase/local/lead_client_conversion.sql` adds the client link columns after `client_management.sql` and does not change the application | Confirmed from repository |
| `invoice_payments.sql` reads the nine `public.payments` columns listed above | Confirmed from repository |
| `public.payments` is not `public.invoice_payments` or `public.salary_records` | Confirmed from repository |
| The actual external tables contain those columns and types | Must be verified against the actual external database |
| Stored types and nullability of `projects.description`, `projects.created_at`, `projects.budget`, and `projects.lead_id` | Unknown / requires schema-owner confirmation |
| Stored types, nullability, primary key, and constraints of `public.leads` | Unknown / requires schema-owner confirmation |
| A foreign key from `projects.lead_id` to `public.leads` | Unknown / requires schema-owner confirmation |
| Stored types and constraints of the nine `public.payments` columns | Unknown / requires schema-owner confirmation |
| Whether `employee_user_id`, `developer_user_id`, `employer_user_id`, `employer_id`, `client_user_id`, or `client_id` exists on `public.payments` | Unknown / requires schema-owner confirmation |

The catalog questions for the schema owner are in `EXTERNAL_SCHEMA_REQUIREMENTS.md`. That request does not supply the missing types.
