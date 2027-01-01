# External schema audit report

Catalog comparison of `public.projects`, `public.leads`, and `public.payments` against the Freelance CRM repository. Phase 3D.

This is a static audit of the exports in `supabase/external-schema-results/`. No SQL was executed, no database was contacted, and no runtime session was tested. Policy expressions and grant lists describe the catalog. They do not prove how a live role behaves until the helper-function bodies are confirmed and a disposable session is exercised.

`public.payments` is a separate table from `public.invoice_payments` and from `public.salary_records`. The repository creates those other two tables. It does not create or alter `public.payments`.

## 1. Executive summary

The 11 inspection results are complete enough to compare the three external tables with the repository. Eight CSV exports are readable and correctly named. Statements 3, 7, and 10 are successful zero-row results recorded by the schema owner in `EMPTY_RESULT_EVIDENCE.md`. Statement 9 is a real 60-row privilege export.

The stored shapes match the type checks in the SQL sequence. `projects.id` is a required integer primary key. The employer-portal, invoice, deadline, and GitHub checks on `projects` match the stored types. The payment fingerprint columns exist. The six payment lookup names are absent. `projects.lead_id` references `public.leads.id`.

Two privilege findings are critical. `authenticated` holds `TRUNCATE` on all three tables, and PostgreSQL row policies cannot cover `TRUNCATE`. `authenticated` also holds table-level `SELECT` on `public.projects`, and statement 10 found no column privileges, so `budget` and `lead_id` are not hidden from the Data API.

Disposable local testing is not ready to start. The external column shapes are known. A local copy still needs the unexported `public.users` table referenced by `assigned_to`, a decision on the `created_at` timestamp mismatch in `admin_read_projects()`, and a privilege set that does not copy `TRUNCATE` or table-level project `SELECT` into the local database. The documented 37-script and 12-migration order stays unchanged.

| Class | Count |
| --- | --- |
| PASS | 18 |
| FAIL | 2 |
| WARNING | 16 |
| UNKNOWN | 6 |

## 2. Evidence completeness

| File | Statement | Result |
| --- | --- | --- |
| `01-table-presence.csv` | 1. Table presence and RLS flags | 3 data rows |
| `02-column-definitions.csv` | 2. Column definitions | 38 data rows |
| `EMPTY_RESULT_EVIDENCE.md` | 3. Enum labels | User-reported success, zero rows. No CSV. |
| `04-constraints.csv` | 4. Constraints | 11 data rows |
| `05-project-lead-relationship.csv` | 5. `projects.lead_id` relationship | 1 data row, value `true` |
| `06-indexes.csv` | 6. Indexes | 6 data rows |
| `EMPTY_RESULT_EVIDENCE.md` | 7. User-defined triggers | User-reported success, zero rows. No CSV. |
| `08-rls-policies.csv` | 8. Policies | 6 data rows |
| `09-table-privileges.csv` | 9. Table privileges | 60 data rows |
| `EMPTY_RESULT_EVIDENCE.md` | 10. Explicit column privileges | User-reported success, zero rows. No CSV. |
| `11-column-existence.csv` | 11. Named-column check | 20 data rows |

Headers match `EXTERNAL_SCHEMA_CATALOG_QUERY.sql`. Statement 9 uses privilege columns (`grantee`, `privilege_type`, `is_grantable`). `08-rls-policies.csv` uses policy columns and is a different result. The zero-row statements are accepted because the owner recorded a successful execution. A missing file was not treated as an empty result.

| ID | Class | Finding | Evidence | Repository | Action |
| --- | --- | --- | --- | --- | --- |
| E-1 | PASS | All eight row-bearing exports are present, readable, and named for statements 1, 2, 4, 5, 6, 8, 9, and 11. Statement 9 has 60 privilege rows. | Directory listing and CSV headers. | `EXTERNAL_SCHEMA_CATALOG_QUERY.sql` | Use these files as the catalog source. |
| E-2 | PASS | Statements 3, 7, and 10 are documented successful zero-row executions. | `EMPTY_RESULT_EVIDENCE.md` | Catalog query comments for sections 3, 7, and 10 | Treat them as empty successful results. |
| E-3 | WARNING | Those three results have no raw CSV. The audit relies on the owner's written report. | Same note, which says no CSV was saved. | Same query | Keep the note with the exports. Do not invent CSV rows. |

Statement 3 means no existing column on these tables uses an enum. Statement 7 means there is no non-internal trigger. Internal foreign-key triggers can still exist and are not listed. Statement 10 means no column has an explicit column ACL. Access then comes from the table privileges in statement 9.

## 3. Actual projects schema

`public.projects` exists, `relkind` is `r`, RLS is enabled, and FORCE RLS is off. Sixteen columns are present. The fourteen names required by `migrations/project_column_access.sql` are all present, plus `assigned_to` and `updated_at`.

| Column | Stored type | Null | Default / generation |
| --- | --- | --- | --- |
| `id` | `integer` (`int4`) | NOT NULL | Identity `ALWAYS`. No ordinary default expression. |
| `lead_id` | `integer` (`int4`) | NOT NULL | None |
| `name` | `text` | NOT NULL | None |
| `description` | `text` | nullable | None |
| `budget` | `numeric` | NOT NULL | None. Precision and scale are unset, so the numeric is unconstrained. |
| `status` | `text` | NOT NULL | `'pending'::text` |
| `start_date` | `date` | nullable | None |
| `deadline` | `date` | nullable | None |
| `assigned_to` | `integer` (`int4`) | nullable | None |
| `created_at` | `timestamp` without time zone | NOT NULL | `CURRENT_TIMESTAMP` |
| `updated_at` | `timestamp` without time zone | NOT NULL | `CURRENT_TIMESTAMP` |
| `client_user_id` | `uuid` | nullable | None |
| `employer_user_id` | `uuid` | nullable | None |
| `developer_user_id` | `uuid` | nullable | None |
| `scope` | `text` | nullable | None |
| `progress` | `integer` (`int4`) | nullable | None |

No column is generated. `text` columns have no character-length limit.

| ID | Class | Finding | Evidence | Repository | Action |
| --- | --- | --- | --- | --- | --- |
| P-1 | PASS | The table exists as an ordinary relation. `id` is `int4`, NOT NULL, identity `ALWAYS`, and the single-column primary key `projects_pkey`. | `01-table-presence.csv`, `02-column-definitions.csv`, `04-constraints.csv` | `github_integration.sql` lines 39–80 | Keep `id` as the integer key. Inserts must omit `id` unless they use `OVERRIDING SYSTEM VALUE`. |
| P-2 | PASS | `name` and `status` are `text`. `scope` is `text`. `progress` is `int4`. `start_date` and `deadline` are `date`. `employer_user_id`, `developer_user_id`, and `client_user_id` are `uuid`. | `02-column-definitions.csv` | `employer_portal_security.sql`, `invoice_management.sql`, `project_deadline_reminders.sql`, `github_integration.sql` | No type change is required for those checks. |
| P-3 | PASS | `description` is nullable `text`. `budget` is required unconstrained `numeric`. `lead_id` is required `int4`. | `02-column-definitions.csv`, `11-column-existence.csv` | `migrations/project_column_access.sql`, `src/lib/projectValidation.js` | Preserve those nullability rules. The form already requires a lead and a budget. |
| P-4 | WARNING | `created_at` and `updated_at` are `timestamp without time zone`, not `timestamptz`. | `02-column-definitions.csv` | `migrations/project_column_access.sql` returns `created_at timestamptz` and selects `projects.created_at` without a cast. | Cast `created_at` to `timestamptz` in `admin_read_projects()`, or change the declared return type, before relying on that function. |
| P-5 | WARNING | `assigned_to` is a nullable integer and references `public.users(id)`. The CRM profile links are the three uuid columns. | `04-constraints.csv` constraint `projects_assigned_to_fkey` | `project_management.sql` says it does not change `assigned_to`. The application payload does not write it. | Leave the column in place. Do not treat it as `developer_user_id`. Obtain the `public.users` definition before a local restore. |

## 4. Actual leads schema

`public.leads` exists, `relkind` is `r`, RLS is enabled, and FORCE RLS is off. The application reads `id`, `name`, `company_name`, and `email`. All four exist. The application has no lead insert or update.

| Column | Stored type | Null | Default / generation |
| --- | --- | --- | --- |
| `id` | `integer` (`int4`) | NOT NULL | Identity `ALWAYS` |
| `name` | `text` | NOT NULL | None |
| `company_name` | `text` | nullable | None |
| `email` | `text` | nullable | None |
| `phone` | `text` | nullable | None |
| `source` | `text` | nullable | None |
| `service_required` | `text` | nullable | None |
| `budget` | `numeric` | nullable | Unconstrained numeric |
| `status` | `text` | NOT NULL | `'new'::text` |
| `assigned_to` | `integer` (`int4`) | nullable | None |
| `created_at` | `timestamp` without time zone | NOT NULL | `CURRENT_TIMESTAMP` |
| `updated_at` | `timestamp` without time zone | NOT NULL | `CURRENT_TIMESTAMP` |

| ID | Class | Finding | Evidence | Repository | Action |
| --- | --- | --- | --- | --- | --- |
| L-1 | PASS | Lead identity, name, company, and email match the columns `src/lib/projectsApi.js` selects. `id` is the primary key `leads_pkey`. | `02-column-definitions.csv`, `04-constraints.csv` | `src/lib/projectsApi.js` | Keep the read limited to those columns. |
| L-2 | WARNING | Eight further columns exist. `assigned_to` references `public.users(id)`. `status` defaults to `new` and has no check constraint. | `02-column-definitions.csv`, `04-constraints.csv` | `EXTERNAL_SCHEMA_REQUIREMENTS.md` section B. No repository writer. | Preserve the extra columns on a copy. Do not invent a lead-editor workflow from them. |

## 5. Actual payments schema

`public.payments` exists, `relkind` is `r`, RLS is enabled, and FORCE RLS is off. It has exactly ten columns. They are the fingerprint columns. It has no `employee_user_id`, `developer_user_id`, `employer_user_id`, `employer_id`, `client_user_id`, or `client_id`.

| Column | Stored type | Null | Default / generation |
| --- | --- | --- | --- |
| `id` | `integer` (`int4`) | NOT NULL | Identity `ALWAYS` |
| `project_id` | `integer` (`int4`) | NOT NULL | None |
| `amount` | `numeric` | NOT NULL | Unconstrained numeric |
| `milestone` | `text` | NOT NULL | None |
| `status` | `text` | NOT NULL | `'pending'::text` |
| `due_date` | `date` | nullable | None |
| `paid_at` | `timestamp` without time zone | nullable | None |
| `payment_method` | `text` | nullable | None |
| `created_at` | `timestamp` without time zone | NOT NULL | `CURRENT_TIMESTAMP` |
| `updated_at` | `timestamp` without time zone | NOT NULL | `CURRENT_TIMESTAMP` |

The fingerprint in `invoice_payments.sql` casts `id`, `project_id`, `amount`, `due_date`, `paid_at`, `created_at`, and `updated_at` to text and concatenates `milestone`, `status`, and `payment_method`. Those expressions accept the stored types above.

| ID | Class | Finding | Evidence | Repository | Action |
| --- | --- | --- | --- | --- | --- |
| Y-1 | PASS | The ten fingerprint columns exist with the types above. | `02-column-definitions.csv`, `11-column-existence.csv` | `invoice_payments.sql` lines 110–131 | Do not alter `public.payments` while installing invoice payments. |
| Y-2 | PASS | All six lookup names have `column_exists` false. | `11-column-existence.csv` | `src/lib/developersApi.js`, `src/lib/employersApi.js` | Do not add those columns to make the fallback queries succeed. |
| Y-3 | PASS | `project_id` is a required integer and the foreign key `payments_project_id_fkey` references `public.projects(id)`. | `04-constraints.csv` | `EXTERNAL_SCHEMA_REQUIREMENTS.md` section C | Keep the foreign key. |
| Y-4 | WARNING | `amount`, `milestone`, and `status` are NOT NULL. The table has no person or company owner column. | `02-column-definitions.csv` | Developer and employer screens probe owner columns that are absent. | Read salary from `salary_records` and invoice payments from `invoice_payments`. |

## 6. Constraints and relationships

| Constraint | Type | Definition in the export |
| --- | --- | --- |
| `leads_pkey` | PRIMARY KEY | `PRIMARY KEY (id)` |
| `leads_assigned_to_fkey` | FOREIGN KEY | `FOREIGN KEY (assigned_to) REFERENCES users(id)` in schema `public` |
| `payments_pkey` | PRIMARY KEY | `PRIMARY KEY (id)` |
| `payments_project_id_fkey` | FOREIGN KEY | `FOREIGN KEY (project_id) REFERENCES projects(id)` |
| `projects_pkey` | PRIMARY KEY | `PRIMARY KEY (id)` |
| `projects_lead_id_fkey` | FOREIGN KEY | `FOREIGN KEY (lead_id) REFERENCES leads(id)` |
| `projects_assigned_to_fkey` | FOREIGN KEY | `FOREIGN KEY (assigned_to) REFERENCES users(id)` in schema `public` |
| `projects_client_user_id_fkey` | FOREIGN KEY | `FOREIGN KEY (client_user_id) REFERENCES profiles(id) ON DELETE SET NULL` |
| `projects_employer_user_id_fkey` | FOREIGN KEY | `FOREIGN KEY (employer_user_id) REFERENCES profiles(id) ON DELETE SET NULL` |
| `projects_developer_user_id_fkey` | FOREIGN KEY | `FOREIGN KEY (developer_user_id) REFERENCES profiles(id) ON DELETE SET NULL` |
| `projects_progress_range` | CHECK | `CHECK (progress >= 0 AND progress <= 100)` |

Statement 5 is `true`: `projects.lead_id` references `public.leads.id`. There is no second unique constraint and no status check. The three profile foreign keys are the names and delete action installed by `project_management.sql`. The progress check is the same rule that script adds when `projects_progress_range` is absent. A null `progress` satisfies the check because a null comparison is not false.

The exported definitions include `ON DELETE SET NULL` only for the three profile keys. The lead, payment, and `assigned_to` definitions include no delete or update action.

| ID | Class | Finding | Evidence | Repository | Action |
| --- | --- | --- | --- | --- | --- |
| C-1 | PASS | Each table has a single-column primary key on `id`. The lead relationship asked for in the requirements is present. | `04-constraints.csv`, `05-project-lead-relationship.csv` | `github_integration.sql`, `EXTERNAL_SCHEMA_REQUIREMENTS.md` | Keep the keys. |
| C-2 | PASS | The profile foreign keys, their `ON DELETE SET NULL` actions, and `projects_progress_range` already match `project_management.sql`. | `04-constraints.csv` | `project_management.sql` lines 51–76 | The script skips these objects when the names already exist. |
| C-3 | WARNING | Deleting a lead that is still used, a `public.users` row that is still assigned, or a project that still has a payment is rejected by the foreign keys as exported. | Constraint definitions without a delete action. | `project_relationship_integrity.sql` removes access grants on project delete. It does not remove payments or rewrite `lead_id`. | Delete or reassign dependent payments and projects before deleting a parent. Do not weaken the lead foreign key to make deletes succeed. |
| C-4 | WARNING | Project, lead, and payment status values are unconstrained text. | No check row in `04-constraints.csv`. | `src/lib/projectValidation.js` allows `pending`, `in_progress`, `completed`, and `on_hold` in the form only. | Keep the form validation. A database status check would be a later product decision, not a local-install blocker. |

Inbound foreign keys owned by other tables, such as tasks or invoices pointing at `projects`, are outside this catalog.

## 7. Indexes and triggers

| Index | Table | Primary | Unique | Valid | Definition |
| --- | --- | --- | --- | --- | --- |
| `leads_pkey` | leads | yes | yes | yes | btree (`id`) |
| `payments_pkey` | payments | yes | yes | yes | btree (`id`) |
| `projects_pkey` | projects | yes | yes | yes | btree (`id`) |
| `projects_client_user_idx` | projects | no | no | yes | btree (`client_user_id`) |
| `projects_employer_user_idx` | projects | no | no | yes | btree (`employer_user_id`) |
| `projects_developer_user_idx` | projects | no | no | yes | btree (`developer_user_id`) |

| ID | Class | Finding | Evidence | Repository | Action |
| --- | --- | --- | --- | --- | --- |
| I-1 | PASS | The primary indexes and the three project user indexes exist and are valid. | `06-indexes.csv` | `project_management.sql` lines 78–80 | The script's `CREATE INDEX IF NOT EXISTS` is a no-op for those names. |
| I-2 | WARNING | `projects.lead_id`, `projects.assigned_to`, and `payments.project_id` have foreign keys and no exported secondary index. | `06-indexes.csv` has no such index. | No script requires those indexes. | Add them later only as a performance change. They do not block the SQL sequence. |
| I-3 | PASS | Statement 7 returned no non-internal triggers. `project_progress.sql` and `project_relationship_integrity.sql` can create `projects_guard_progress` and `projects_delete_project_grants`. | `EMPTY_RESULT_EVIDENCE.md` | Both scripts drop the trigger name first if it exists. | Run them only in the documented order, on a disposable database. |
| I-4 | WARNING | The current catalog does not have the progress guard or the grant-delete trigger. An admin who can update `projects` can write `progress` directly, still subject to the 0–100 check. Members do not receive an update policy. | Statement 7. `08-rls-policies.csv` has no member update policy. | `project_progress.sql` lines 124–127 | Install the guard with the documented sequence. This catalog does not prove the guard function is absent, only the trigger. |

## 8. RLS and security analysis

RLS is enabled on all three tables. FORCE RLS is off, so the table owner and any role with `BYPASSRLS` bypass these policies. The catalog does not say which roles have `BYPASSRLS`.

| Table | Policy | Command | Roles | Expression |
| --- | --- | --- | --- | --- |
| leads | `crm_admin_write` | ALL | `{authenticated}` | `USING is_admin()` and `WITH CHECK is_admin()` |
| leads | `crm_member_select` | SELECT | `{authenticated}` | `can_read_record('leads', id::text)` |
| payments | `crm_admin_write` | ALL | `{authenticated}` | `USING is_admin()` and `WITH CHECK is_admin()` |
| payments | `crm_member_select` | SELECT | `{authenticated}` | `can_read_record('payments', id::text)` |
| projects | `crm_admin_write` | ALL | `{authenticated}` | `USING is_admin()` and `WITH CHECK is_admin()` |
| projects | `crm_member_select` | SELECT | `{authenticated}` | `can_read_record('projects', id::text) AND app_role() IS DISTINCT FROM 'employer'` |

The projects select policy matches `employer_portal_security.sql` lines 554–560. The lead and payment policies match the shape `auth_access.sql` creates when those names are absent. There is one permissive pair per table. Writes from `authenticated` match a policy only when `is_admin()` is true. Employers are excluded from direct project reads by the member policy. An employer who is also an admin would still match `crm_admin_write` if `is_admin()` returns true. The latest repository `is_admin()` requires `role = 'admin'` and `status = 'active'`, so an employer profile does not satisfy it. The live function body was not exported.

`can_read_record` in `account_status.sql` also returns true for an active admin, an access grant, a project member, or a matching `client_user_id` or `developer_user_id`. Direct project reads by employers are intended to go through the security-definer employer functions in `employer_portal_security.sql`, which this catalog does not list.

| ID | Class | Finding | Evidence | Repository | Action |
| --- | --- | --- | --- | --- | --- |
| R-1 | PASS | RLS is enabled, and the exported policies match the repository's member-select and admin-write design, including the employer exclusion on projects. | `01-table-presence.csv`, `08-rls-policies.csv` | `auth_access.sql`, `employer_portal_security.sql`, `account_status.sql` | Keep these policies. Re-running `auth_access.sql` does not replace an existing `crm_member_select`, so the employer exclusion survives that file. |
| R-2 | WARNING | FORCE RLS is off on all three tables. | `rls_forced` is `false` in `01-table-presence.csv`. | The scripts enable RLS and do not force it. | Leave FORCE RLS off for the owner role during normal Supabase administration. Do not grant `BYPASSRLS` to application roles. |
| R-3 | UNKNOWN | `is_admin()`, `app_role()`, and `can_read_record(text, text)` are named by the policies. Their installed bodies are not in the export. | Policy expressions only. | Latest bodies are in `account_status.sql`. Earlier files install weaker copies and then stop once the later marker exists. | Confirm the function source on a disposable run. Do not treat the policy text as proof that the active-status gate is installed. |

## 9. Table and column privileges

Every privilege row has `table_exists` true, `uses_default_privileges` false, and `is_grantable` false. The grantor is `postgres`. There are 20 rows per table: eight for `authenticated`, eight for `postgres`, and four for `service_role`. No `anon` grantee appears.

`authenticated` holds `DELETE`, `INSERT`, `MAINTAIN`, `REFERENCES`, `SELECT`, `TRIGGER`, `TRUNCATE`, and `UPDATE` on all three tables.

`postgres` holds the same eight privileges.

`service_role` holds `MAINTAIN`, `REFERENCES`, `TRIGGER`, and `TRUNCATE` only. It has no `SELECT`, `INSERT`, `UPDATE`, or `DELETE` row.

Statement 10 returned no column privileges. Table-level `SELECT` therefore applies to every column, including `projects.budget` and `projects.lead_id`.

`auth_access.sql` grants `INSERT`, `UPDATE`, and `DELETE` on `projects`, and also `SELECT` on `leads` and `payments`. It does not grant `TRUNCATE`, `TRIGGER`, `REFERENCES`, or `MAINTAIN`. It also does not revoke a `SELECT` that is already present on `projects`. `migrations/project_column_access.sql` is the file that revokes table `SELECT` and grants the portal columns only. The current ACL shows that column lockdown is not in effect.

PostgreSQL policies can name `SELECT`, `INSERT`, `UPDATE`, `DELETE`, or `ALL`. They cannot name `TRUNCATE`. A role that holds `TRUNCATE` can empty the table without matching the delete policy. This audit did not execute `TRUNCATE`.

The repository edge functions do not query these three tables. `service_role` lacking DML still matters for any Data API call made with the service key.

| ID | Class | Finding | Evidence | Repository | Action |
| --- | --- | --- | --- | --- | --- |
| G-1 | FAIL | `authenticated` holds `TRUNCATE`, `TRIGGER`, `REFERENCES`, and `MAINTAIN` on projects, leads, and payments. `TRUNCATE` is outside row policies. | `09-table-privileges.csv` | `auth_access.sql` lines 240–246 grants only DML. | On the disposable database, revoke `TRUNCATE`, `TRIGGER`, `REFERENCES`, and `MAINTAIN` on these tables from `authenticated` and from `PUBLIC`. Review the same privileges for `service_role`. |
| G-2 | FAIL | `authenticated` has table-level `SELECT` on `projects`, and no column ACL exists. `budget` and `lead_id` are visible to any authenticated query that passes the project read policy. | `09-table-privileges.csv`, statement 10 | `migrations/project_column_access.sql` lines 55–77 | Run that migration only after the `created_at` return type is corrected. It is the repository's intended column boundary. |
| G-3 | WARNING | `service_role` has no `SELECT`, `INSERT`, `UPDATE`, or `DELETE` on these tables. | `09-table-privileges.csv` | Edge functions under `supabase/functions/` do not query them. Security-definer SQL runs as its owner. | Do not add broad service-role DML as a shortcut. Confirm any operational script that uses the service key before changing this grant. |
| G-4 | PASS | Privileges are explicit, `anon` has no exported grant, and ordinary defaults are not in force. | `uses_default_privileges` is `false`. No `anon` rows. | `auth_access.sql` revokes `anon`. | Keep `anon` revoked. |

`INSERT`, `UPDATE`, and `DELETE` for `authenticated` match the intended admin-write model only while the policies and `is_admin()` behave as written. Those DML grants are not themselves the failure. G-1 and G-2 are.

## 10. Frontend compatibility

`projectPayload()` writes `name`, `lead_id`, `budget`, `description`, `status`, `start_date`, `deadline`, `client_user_id`, `employer_user_id`, and `scope`. It omits `id`, so an identity-always insert can generate `id`. It omits `progress`, `developer_user_id`, `assigned_to`, `created_at`, and `updated_at`. The required payload fields match the NOT NULL columns. Empty description, scope, dates, and user ids become null, and those columns are nullable. The client and employer ids are uuid foreign keys to `profiles`; a stale id returns `23503`, which `saveProblem()` already explains.

`PROJECT_PORTAL_COLUMNS` is `id`, `name`, `description`, `status`, `start_date`, `deadline`, `scope`, `progress`, `client_user_id`, `employer_user_id`, `developer_user_id`, and `created_at`. All of those columns exist. That list is also the column grant in SEC-04. Portal reads do not ask for `budget` or `lead_id`.

Admin project reads call `admin_read_projects()`. That function is not visible in this catalog. The current grants show that its column lockdown has not been applied.

`fetchSalaryPayments()` queries `public.payments` by `employee_user_id` and then `developer_user_id`. Both columns are absent, so both requests error and the developer detail page receives no rows. Salary records belong in `salary_records`, which `src/lib/salaryApi.js` already uses.

`fetchEmployerPayments()` queries `public.payments` by `employer_user_id` and then `employer_id`. Both are absent. The employer detail total does not come from this table. Invoice payment writes in `src/lib/invoicesApi.js` use `invoice_payments`.

`fetchEmployerProjects()` reads `projects` directly. An admin matches `crm_admin_write`. A session whose `app_role()` is `employer` does not match `crm_member_select`. Employer portal lists are supposed to use the security-definer functions, which are outside this export.

| ID | Class | Finding | Evidence | Repository | Action |
| --- | --- | --- | --- | --- | --- |
| F-1 | PASS | The project form and the portal column list match stored names, types, and nullability. | `02-column-definitions.csv` | `src/lib/projectValidation.js`, `src/lib/projectColumns.js`, `src/lib/projectsApi.js` | No payload change is required for the external table. |
| F-2 | WARNING | Developer salary history reads `public.payments` through two absent columns. | `11-column-existence.csv` | `src/lib/developersApi.js` `fetchSalaryPayments()`, `src/pages/DeveloperDetailPage.jsx` | Point that screen at `salary_records`, or show an explicit empty state when the payments lookup columns are absent. |
| F-3 | WARNING | Employer payment totals read `public.payments` through two absent columns. | `11-column-existence.csv` | `src/lib/employersApi.js` `fetchEmployerPayments()` | Use invoice payments or another defined source. Do not add the columns to `public.payments`. |
| F-4 | UNKNOWN | The admin UI depends on `admin_read_projects()`. The export cannot show whether that function is installed. | No function catalog. Privilege state in section 9 shows the SEC-04 grant change is absent. | `src/lib/projectsApi.js`, `migrations/project_column_access.sql` | On the disposable database, install the corrected function and then call it once as an active admin. |
| F-5 | PASS | Invoice screens use `invoice_payments`. The salary module uses `salary_records`. | Source search. | `src/lib/invoicesApi.js`, `src/lib/salaryApi.js` | Keep those paths off `public.payments`. |

## 11. SQL script compatibility

The order in `SQL_EXECUTION_ORDER.md` is unchanged: 37 editor scripts, then 12 migrations in dependency order. Classification is against this external catalog for a first-time install on a database that already has these three tables. It is not a production re-run, and it is not a claim that the scripts were executed.

A script is **COMPATIBLE** when every check it makes against these three tables is satisfied and it does not alter them into a conflicting type. It can still stop if an earlier CRM table, extension, or fail-fast marker is missing. Those other prerequisites are the dependencies already written in `SQL_EXECUTION_ORDER.md`.

**POTENTIAL CONFLICT:** `migrations/project_column_access.sql`. Its preflight finds all fourteen project columns. The function it creates returns `created_at timestamptz` and selects `projects.created_at`, which is `timestamp without time zone`, without a cast. Creating the function can succeed. Calling it can fail with a returned-type mismatch. That call was not made here.

**BLOCKED:** none. No exported type, key, or missing column fails a preflight in the 49 files.

| # | Script | Class | External-schema reason |
| --- | --- | --- | --- |
| 1 | `auth_access.sql` | COMPATIBLE | Projects, leads, and payments exist and have `id`. Existing policies are left in place. |
| 2 | `client_management.sql` | COMPATIBLE | Reads projects through later-replaced helpers. No conflicting project type check. |
| 3 | `employer_management.sql` | COMPATIBLE | Same project dependency as the client script. |
| 4 | `developer_management.sql` | COMPATIBLE | Requires integer `projects.id`, which is present. Creates `touch_updated_at()` used later. |
| 5 | `client_schema_repair.sql` | COMPATIBLE | No external-schema conflict. |
| 6 | `project_management.sql` | COMPATIBLE | Added columns, profile foreign keys, progress check, and user indexes already match. The script skips existing names. |
| 7 | `client_portal.sql` | COMPATIBLE | `client_user_id` and `developer_user_id` already exist, so it does not add a second foreign key to `auth.users`. |
| 8 | `tasks_management.sql` | COMPATIBLE | Requires integer `projects.id`. |
| 9 | `tasks_select_policy.sql` | COMPATIBLE | Depends on tasks, not on an external type mismatch. |
| 10 | `project_progress.sql` | COMPATIBLE | `progress` exists. The guard trigger name is absent, and the script drops that name before creating it. |
| 11 | `client_project_team.sql` | COMPATIBLE | No external type conflict. |
| 12 | `invoice_management.sql` | COMPATIBLE | Requires integer `projects.id` and uuid `client_user_id`. |
| 13 | `invoice_payments.sql` | COMPATIBLE | Reads the ten payment columns and does not alter `public.payments`. The text fingerprint expressions accept the stored types. |
| 14 | `invoice_status_integrity.sql` | COMPATIBLE | Project link uses the integer project key. |
| 15 | `invoice_integrity.sql` | COMPATIBLE | Requires projects to exist. The client/project comparison uses `client_user_id`. |
| 16 | `invoice_numbering_integrity.sql` | COMPATIBLE | Reads `projects` for the client check. |
| 17 | `expense_management.sql` | COMPATIBLE | States that expenses are not `public.payments`. |
| 18 | `salary_management.sql` | COMPATIBLE | States that salary records are not `public.payments`. |
| 19 | `notifications_system.sql` | COMPATIBLE | Requires integer `projects.id`. |
| 20 | `account_status.sql` | COMPATIBLE | Project member check uses `id`, `client_user_id`, and `developer_user_id`. |
| 21 | `tax_settings.sql` | COMPATIBLE | No external-schema conflict. |
| 22 | `email_outbox.sql` | COMPATIBLE | No external-schema conflict. |
| 23 | `task_notifications.sql` | COMPATIBLE | `projects.name` is `text`. |
| 24 | `invoice_notifications.sql` | COMPATIBLE | No conflicting project or payment type check. |
| 25 | `task_assignment_email.sql` | COMPATIBLE | Uses existing `projects`. |
| 26 | `invoice_sent_email.sql` | COMPATIBLE | `projects.name` is `text`. |
| 27 | `payment_recorded_email.sql` | COMPATIBLE | `projects.name` is `text`. The payment columns it checks belong to `invoice_payments`, not `public.payments`. |
| 28 | `employer_portal_shares_project_prerequisite.sql` | COMPATIBLE | Requires projects to exist. |
| 29 | `employer_portal_security.sql` | COMPATIBLE | The project columns in its type preflight match. The projects select policy already has the employer exclusion. |
| 30 | `project_activity_email.sql` | COMPATIBLE | Project name is `text` or varchar, and both user ids are `uuid`. |
| 31 | `notification_email_links.sql` | COMPATIBLE | Reads existing project columns. |
| 32 | `document_uploaded_email.sql` | COMPATIBLE | Requires projects to exist. |
| 33 | `salary_paid_email.sql` | COMPATIBLE | Salary mail is not a `public.payments` change. |
| 34 | `task_deadline_reminders.sql` | COMPATIBLE | `projects.name` is `text`. |
| 35 | `invoice_due_reminders.sql` | COMPATIBLE | Requires projects to exist. |
| 36 | `project_deadline_reminders.sql` | COMPATIBLE | `deadline` is `date`, `name` is `text`, and both user ids are `uuid`. |
| 37 | `github_integration.sql` | COMPATIBLE | `id` is required `int4`, a single-column primary key, and `client_user_id` is `uuid`. |
| M1 | `migrations/task_updates_visibility.sql` | COMPATIBLE | No external type conflict. |
| M2 | `migrations/project_column_access.sql` | POTENTIAL CONFLICT | Fourteen names exist. `admin_read_projects()` returns `timestamptz` for a `timestamp` column without a cast. |
| M3 | `migrations/profile_peer_names.sql` | COMPATIBLE | No external type conflict. |
| M4 | `migrations/invite_activation.sql` | COMPATIBLE | No external type conflict. |
| M5 | `migrations/project_file_storage.sql` | COMPATIBLE | No external type conflict. |
| M6 | `migrations/email_delivery_reliability.sql` | COMPATIBLE | No external type conflict. |
| M7 | `migrations/email_worker_schedule.sql` | COMPATIBLE | No external type conflict. It still requires `pg_cron`, `pg_net`, and the two Vault secret names. |
| M8 | `migrations/project_access_revocation.sql` | COMPATIBLE | Project id and the two user columns exist. |
| M9 | `migrations/project_relationship_integrity.sql` | COMPATIBLE | `format_type` of `projects.id` is `integer`. The grant-delete trigger name is absent. |
| M10 | `migrations/profile_role_satellites.sql` | COMPATIBLE | No external type conflict. |
| M11 | `migrations/invoice_number_sequence.sql` | COMPATIBLE | No external type conflict. |
| M12 | `migrations/notification_delivery_visibility.sql` | COMPATIBLE | No external type conflict. |

| ID | Class | Finding | Evidence | Repository | Action |
| --- | --- | --- | --- | --- | --- |
| S-1 | PASS | Forty-eight scripts are compatible with this external shape on a first-time install. None is blocked by the exported columns, keys, or missing lookup columns. | Sections 3–7 and the script preflights cited above. | `SQL_EXECUTION_ORDER.md` | Keep that order. Do not sort the migrations by filename. |
| S-2 | WARNING | `admin_read_projects()` has a stored-type mismatch on `created_at`. | `02-column-definitions.csv` and the function return list. | `migrations/project_column_access.sql` lines 79–122 | Add an explicit `timestamptz` cast, or change the return column, before calling the function. |
| S-3 | WARNING | This database already has the profile foreign keys, progress check, user indexes, and employer project policy that later scripts install. Re-running the editor sequence on the source database can trip fail-fast guards that look at functions and policies outside this export. | `04-constraints.csv`, `06-indexes.csv`, `08-rls-policies.csv` | `SQL_EXECUTION_ORDER.md` section "Do not rerun after a later file" | Use a disposable database. Do not rerun the sequence against the source project. |
| S-4 | WARNING | `auth_access.sql` will not clear `TRUNCATE` or an existing table-level `SELECT` on projects. | `09-table-privileges.csv` and the grant statements. | `auth_access.sql` lines 240–246 | Apply the revokes in G-1 and G-2. Do not expect `auth_access.sql` to repair the current ACL. |

Script counts: 48 COMPATIBLE, 1 POTENTIAL CONFLICT, 0 BLOCKED.

## 12. Security findings

The critical results are G-1 and G-2.

G-1 means every `authenticated` user has a table privilege that row policies do not govern. The CRM write policies can restrict `INSERT`, `UPDATE`, and `DELETE` to `is_admin()`. They cannot restrict `TRUNCATE`. `TRIGGER` is also broader than any grant in `auth_access.sql`.

G-2 means the SEC-04 column boundary is not installed. A user who can read a project row can also read `budget` and `lead_id` through the Data API. Portal queries do not request those columns, but table `SELECT` still allows them.

R-1 is the matching policy design. R-3 keeps the helper-function bodies unknown, so this report does not say the live `is_admin()` includes the active-status gate. R-2 records that the owner bypasses RLS because FORCE RLS is off.

Project ownership in the catalog is consistent with the repository: nullable uuid links to `profiles` with `ON DELETE SET NULL`, plus a required `lead_id` pointing at `leads`. `assigned_to` is a second, integer relationship to `public.users` and is not the developer owner. Employer direct reads are excluded by the project select policy. Client and developer reads depend on `can_read_record()`, whose body was not exported.

No runtime login, role switch, or policy test was performed.

## 13. Missing information

| ID | Class | Finding | Evidence | Repository | Action |
| --- | --- | --- | --- | --- | --- |
| M-1 | UNKNOWN | `public.users`, the target of both `assigned_to` foreign keys, has no column, key, or privilege export. | `04-constraints.csv` names `public.users(id)` only. | The repository does not create `public.users`. | Ask for the same catalog fields for `public.users` before restoring the foreign keys locally. |
| M-2 | UNKNOWN | Foreign keys owned by other tables that point at these three tables were not part of the catalog query, apart from the specific `projects.lead_id` test. | `EXTERNAL_SCHEMA_CATALOG_QUERY.sql` sections 4 and 5. | Tasks, invoices, and GitHub tables add their own project keys when those scripts run. | Build those keys with the SQL sequence on the disposable database. Do not infer them from this export. |
| M-3 | UNKNOWN | Installed function bodies, view definitions, and role attributes such as `BYPASSRLS` are outside the 11 results. | No function rows were requested. | `account_status.sql`, `employer_portal_security.sql` | Compare function source during the disposable install. |
| M-4 | UNKNOWN | Row counts, sample values, and whether existing status strings match the form vocabulary were correctly excluded from the evidence. | Requirements document, "What not to send". | `src/lib/projectValidation.js` | Do not import production rows for this test. |

The three zero-row statements are known results, not missing files.

## 14. Required remediation

1. On the disposable database only, revoke `TRUNCATE`, `TRIGGER`, `REFERENCES`, and `MAINTAIN` on `public.projects`, `public.leads`, and `public.payments` from `authenticated`. Review the same four privileges held by `service_role`. Leave `anon` without grants.
2. Correct the `created_at` result type in `admin_read_projects()` before relying on admin project screens. Then apply `migrations/project_column_access.sql` so table-level `SELECT` on `projects` is revoked and `budget` and `lead_id` stay out of the authenticated column list.
3. Install `projects_guard_progress` and `projects_delete_project_grants` by running the documented sequence. Do not add those triggers by hand in a different order.
4. Change `fetchSalaryPayments()` and `fetchEmployerPayments()` so they stop querying absent `public.payments` owner columns. Keep salary on `salary_records` and invoice payments on `invoice_payments`.
5. Obtain the `public.users` catalog before a local restore of the `assigned_to` foreign keys.
6. Do not add the six missing payment lookup columns, a status check, or a new `CREATE TABLE` from this report.

These remediations are not applied by this audit.

## 15. Local database readiness assessment

The external schema is no longer the unknown. It is still not sufficient to start the local stack.

Ready:

- The three tables can be described without guessing types.
- The first-time SQL order is compatible with that shape except the `admin_read_projects()` timestamp mismatch.
- `client_portal.sql` will not attach `client_user_id` or `developer_user_id` to `auth.users`, because those columns already exist in this shape.
- `invoice_payments.sql` can fingerprint `public.payments` without changing it.

Not ready:

- `public.users` is an unexported foreign-key target.
- The privilege export must not be copied unchanged into a database anyone can sign in to.
- `admin_read_projects()` needs the timestamp correction before the admin project flow is trusted.
- `pg_cron`, `pg_net`, and the Vault secret names remain prerequisites for the later schedule script.
- `supabase db reset` and alphabetical migration order remain unsafe installers.
- No script in this audit was executed, so runtime success is still unproven.

Local testing is not ready to start.

## 16. Recommended next steps

1. Keep the exports and `EMPTY_RESULT_EVIDENCE.md` as the schema source. Do not rerun the catalog query unless the source schema changes.
2. Request a schema-only description of `public.users`. Do not request its rows.
3. Correct the `admin_read_projects()` `created_at` cast in a later change. Do not apply that change to the source project as part of this audit.
4. Create the disposable database later, with these three tables and `public.users` in place, then run the 37 editor scripts and 12 migrations in the documented order.
5. After that install, revoke the extra privileges in G-1 and confirm the SEC-04 column grants in G-2.
6. Call `admin_read_projects()` once as an active admin and once as a non-admin. Confirm an employer session cannot read `projects` directly and can read the employer portal functions.
7. Leave Docker, the Supabase CLI, `.env`, and `supabase/.temp/linked-project.json` untouched until that later phase is explicitly started.

## Finding index

PASS: E-1, E-2, P-1, P-2, P-3, L-1, Y-1, Y-2, Y-3, C-1, C-2, I-1, I-3, R-1, G-4, F-1, F-5, S-1.

FAIL: G-1, G-2.

WARNING: E-3, P-4, P-5, L-2, Y-4, C-3, C-4, I-2, I-4, R-2, G-3, F-2, F-3, S-2, S-3, S-4.

UNKNOWN: R-3, F-4, M-1, M-2, M-3, M-4.

The counts are 18 PASS, 2 FAIL, 16 WARNING, and 6 UNKNOWN.
