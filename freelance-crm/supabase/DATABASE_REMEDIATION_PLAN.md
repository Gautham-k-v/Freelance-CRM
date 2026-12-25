# Database remediation plan

Phase 3E plan for the gaps left by `supabase/EXTERNAL_SCHEMA_AUDIT_REPORT.md`.

Phase 3I adds the disposable local bootstrap and the disposable privilege script. It also puts `projects.created_at at time zone 'UTC'` into `migrations/project_column_access.sql`. Those files were not executed. The hosted project is unchanged.

`supabase/local/disposable_external_schema.sql` creates empty `public.users`, `public.leads`, `public.projects`, and `public.payments` from the catalog exports. Run it once on the empty local database before `auth_access.sql`.

`supabase/local/disposable_security_hardening.sql` revokes `TRUNCATE`, `TRIGGER`, `REFERENCES`, and `MAINTAIN` from `authenticated` and `service_role` on those four tables. It revokes table `SELECT` on `public.users` and grants `SELECT` on `id`, `name`, `email`, `role`, `created_at`, and `updated_at` only. Run it after `auth_access.sql`, because that script grants table `SELECT` on `public.users` to `authenticated`. Run it again after the last migration. The second run puts the column boundary back if the editor sequence grants table `SELECT` again. Neither local file is safe to run on the hosted project.

`password_hash` remains `NOT NULL` and has no default. The bootstrap inserts no rows. A later local insert uses a non-secret placeholder, never a production hash.

The first local test skips `migrations/email_worker_schedule.sql`, does not create `email_worker_url` or `email_worker_secret`, and leaves `resend_api_key` unset. The 37-script and 12-migration order in `SQL_EXECUTION_ORDER.md` is unchanged.

The supplemental exports now describe `public.users` and the installed `app_role()` and `is_admin()` bodies. `can_read_record(text, text)` and `admin_read_projects(integer)` were absent. User triggers, user column privileges, and extension versions were not in the saved results. Those missing files are still gaps. They are not empty results.

## Confirmed issues

These facts come from the catalog exports and the current repository files.

1. `projects.assigned_to` and `leads.assigned_to` are nullable `integer` columns. The exported foreign keys are `projects_assigned_to_fkey` and `leads_assigned_to_fkey`, both `FOREIGN KEY (assigned_to) REFERENCES users(id)` in schema `public`. The definitions include no `ON DELETE` or `ON UPDATE` action.
2. The CRM editor scripts do not create `public.users`, and the frontend does not query it. `project_management.sql` does not change `assigned_to`. `projectPayload()` does not write it. The empty local definition is now `supabase/local/disposable_external_schema.sql`.
3. `authenticated` holds `TRUNCATE`, `TRIGGER`, `REFERENCES`, and `MAINTAIN` on `public.projects`, `public.leads`, and `public.payments`. PostgreSQL policies cannot name `TRUNCATE`.
4. `authenticated` holds table-level `SELECT` on `public.projects`. Statement 10 of the catalog returned no column privileges, so that table grant covers `budget` and `lead_id`.
5. `projects.created_at` is `timestamp without time zone`. `admin_read_projects()` still declares `created_at timestamptz`. `migrations/project_column_access.sql` now selects `projects.created_at at time zone 'UTC'`. The stored column type is unchanged.
6. `task_deadline_reminders.sql`, `invoice_due_reminders.sql`, and `project_deadline_reminders.sql` raise and roll back when `pg_cron` or `cron.job` is absent. `migrations/email_worker_schedule.sql` raises and does not create its job when `pg_cron`, the required `net.http_post` signature, `vault.decrypted_secrets`, or either required secret name is absent.

## Unverified issues

1. `public.users` columns, the primary key, the email uniqueness, the indexes, the policies, and the table privileges are in the supplemental exports. Triggers on `public.users`, explicit column privileges, and extension versions were not saved. Those missing files are not empty results. `users.id` is an integer identity `BY DEFAULT` primary key.
2. The installed bodies of `app_role()`, `is_admin()`, `can_read_record(text, text)`, and `admin_read_projects(integer)` were not exported. The repository contains more than one body for the first three. The source database may still have an earlier body.
3. Whether `admin_read_projects()` is installed at all is unknown. The current project grants do not show the column lockdown that the same migration applies.
4. `public.users` may already have the `crm_member_select` and `crm_admin_write` policies, because `auth_access.sql` creates them when `public.users` and an `id` column exist. The supplemental query is the check.
5. Extension versions, the `net.http_post` signature, and the presence of the Vault secret names are not in the current exports.

## public.users

### What the repository establishes

`auth_access.sql` does not create `public.users`. If that table already exists and has a column named `id`, the script enables RLS, revokes all privileges from `anon`, and grants `SELECT`, `INSERT`, `UPDATE`, and `DELETE` to `authenticated`. It creates `crm_member_select` and `crm_admin_write` only when those policy names are absent. A table without `id` is skipped. A missing table is skipped. That is a conditional protection rule, not a column definition.

`access_grants.resource` may contain the text value `users`. That check constraint does not describe `public.users`.

`email_outbox.sql` checks `auth.users`, which is the Supabase Auth table. Its `id` is `uuid`. It is a different relation from `public.users`.

The CRM identity used by profiles, clients, employers, and developers is `uuid`. `projects.client_user_id`, `projects.employer_user_id`, and `projects.developer_user_id` reference `public.profiles(id)`. Those links are compatible with Auth. `assigned_to` is not one of those links.

`src/lib/developersApi.js` reads an `assigned_to` property from a task-shaped row while choosing a task assignee. It does not query `public.users`.

### What the exported foreign keys establish

PostgreSQL accepts `FOREIGN KEY (assigned_to) REFERENCES users(id)` only when `public.users.id` exists and is covered by a primary key or unique constraint, and when its type matches the `integer` source columns. The exported constraints therefore require:

- Relation: `public.users`.
- Column: `id`.
- Type: compatible with `integer` (`int4`).
- Key: `id` is a primary-key or unique-constraint column.
- Referencing columns: nullable `projects.assigned_to` and nullable `leads.assigned_to`.
- Delete and update actions: not named in the exported definitions.

No other `public.users` column, default, index, trigger, policy, or grant is established. This plan does not invent one. A local restore that includes those two foreign keys cannot succeed until the real `public.users` definition is known. Dropping `assigned_to` or pointing it at `profiles` would change the source schema and is not part of this plan.

### RLS expectation from the repository

The only repository expectation is the conditional block in `auth_access.sql`: when the table and `id` exist, RLS is enabled and the two CRM policies are added if missing. Member reads then depend on `can_read_record('users', id::text)`. Writes depend on `is_admin()`. Whether that block has already run is unverified.

## Helper functions

The bodies below are repository definitions. They are not a claim about the function currently installed in the source database.

### `app_role()`

Defined once, in `auth_access.sql`. Later files do not replace it. `account_status.sql` states that it does not replace `app_role()`.

- Signature: `app_role()`.
- Returns: `text`.
- Language: SQL. Volatility: `stable`.
- Security: `SECURITY DEFINER`.
- Search path: `public`.
- Body: `select role from public.profiles where id = auth.uid()`.
- Active-account check: none. A profile of any status still returns its role.
- Privileges in that file: `REVOKE ALL` from `PUBLIC` and `anon`; `GRANT EXECUTE` to `authenticated`.
- Dependency: `public.profiles.role` and `auth.uid()`.

### `is_admin()`

Two repository bodies exist.

`auth_access.sql` creates the earlier body:

- Signature: `is_admin()`.
- Returns: `boolean`.
- `SECURITY DEFINER`, `stable`, search path `public`.
- Body: `select public.app_role() = 'admin'`.
- An admin whose profile status is not `active` still passes this body.

`account_status.sql` is the later body. It refuses to replace the function unless the installed function is already a security-definer `boolean` function with no arguments. Its body is:

```sql
select exists (
  select 1
  from public.profiles
  where id = auth.uid()
    and role = 'admin'
    and status = 'active'
)
```

The later body depends directly on `public.profiles`, not on `app_role()`. It returns false when no profile row matches, when the role is not `admin`, or when the status is not `active`. The same file revokes and grants the earlier function before this replacement; `CREATE OR REPLACE` keeps the existing execute privileges. The intended execute grant remains `authenticated`, with `PUBLIC` and `anon` revoked.

### `can_read_record(text, text)`

The signature stays `can_read_record(resource text, record_id text) returns boolean` through every replacement. Every copy in the repository is `SECURITY DEFINER`, `stable`, and sets the search path to `public`.

The intended final body is the one in `account_status.sql`. It is the `developer_management.sql` body with a stricter status gate:

1. If `profile_status()` is distinct from `active`, return false. This applies before the admin check, so a profile that is not active does not read through this function.
2. If `is_admin()` is true, return true.
3. Return true when `access_grants` has a row for `auth.uid()`, the resource, and the record id.
4. For resource `projects`, return true when `is_project_member(record_id)` is true.
5. Otherwise, for `projects` only, return true when `projects.client_user_id` or `projects.developer_user_id` equals `auth.uid()`.
6. Any other resource, including `leads`, `payments`, and `users`, returns false unless an earlier step matched.

Dependencies of that final body:

- `profile_status()` from `developer_management.sql`, which reads `profiles.status` for `auth.uid()`.
- `is_admin()` as replaced by `account_status.sql`.
- `is_project_member(text)` from `developer_management.sql`, which reads `project_assignments`.
- `public.access_grants`.
- `public.projects.id`, `client_user_id`, and `developer_user_id`.
- `auth.uid()`.

Earlier bodies must not be mistaken for the final one:

- `auth_access.sql`: SQL function. True for `is_admin()` or a matching access grant. No status gate and no project-member or project-owner path.
- `client_portal.sql`: PL/pgSQL. Admin, access grant, or client/developer ownership. No status gate and no `is_project_member()`. It revokes `PUBLIC` and `anon`, then grants execute to `authenticated`.
- `developer_management.sql`: adds the project-member path. Its status gate returns false only when `app_role()` is `client`, `employer`, or `developer` and `profile_status()` is `inactive`. An admin is not rejected by that earlier gate.

`account_status.sql` does not issue a new grant after replacing `can_read_record()`. The `client_portal.sql` grant remains the repository's explicit execute grant.

None of these functions reads `public.users`. A `users` access grant is only a row in `access_grants`.

## created_at compatibility

### Mismatch

`02-column-definitions.csv` stores `projects.created_at` as `timestamp without time zone`, with default `CURRENT_TIMESTAMP`.

`migrations/project_column_access.sql` returns that column as `timestamptz` and selects `projects.created_at` with no cast. In PL/pgSQL, `RETURN QUERY` requires the query result types to match the declared return columns. The migration file can still be created. A later call can fail because `timestamp` and `timestamptz` are different result types.

### Safest correction

Keep the stored column and the declared return type. Change only the selected expression so the naive timestamp is interpreted as UTC. `AT TIME ZONE 'UTC'` applied to `timestamp without time zone` returns `timestamptz`, and it does not follow the caller's `TimeZone` setting. A plain `::timestamptz` cast would follow that setting.

Do not change this migration file until the supplemental results confirm the installed function and the correction is accepted. The proposed replacement, for a later disposable run, is:

```sql
create or replace function public.admin_read_projects(target_id integer default null)
returns table (
  id integer,
  name text,
  description text,
  status text,
  start_date date,
  deadline date,
  scope text,
  progress integer,
  client_user_id uuid,
  employer_user_id uuid,
  developer_user_id uuid,
  created_at timestamptz,
  budget numeric,
  lead_id integer
)
language plpgsql
stable
security definer
set search_path = public
as $function$
begin
  if not public.is_admin() then
    raise exception 'Only an active admin can read project administration fields.';
  end if;

  return query
  select
    projects.id::integer,
    projects.name::text,
    projects.description::text,
    projects.status::text,
    projects.start_date::date,
    projects.deadline::date,
    projects.scope::text,
    projects.progress::integer,
    projects.client_user_id,
    projects.employer_user_id,
    projects.developer_user_id,
    projects.created_at at time zone 'UTC',
    projects.budget::numeric,
    projects.lead_id::integer
  from public.projects
  where target_id is null or projects.id = target_id
  order by projects.id;
end;
$function$;
```

### Implications

- The table, its default, and existing timestamps stay unchanged.
- The function signature stays `admin_read_projects(integer)`, so `src/lib/projectsApi.js` does not need a new argument.
- Supabase writes `CURRENT_TIMESTAMP` into a `timestamp` column using the session clock. The hosted database uses UTC, so reading that stored clock value back as UTC matches the normal write path. A value written under a different session time zone would be interpreted as UTC and would shift by that offset. This correction does not try to repair historical values.
- Changing the column to `timestamptz` would rewrite the table and is not the safe fix.
- Changing the function result to `timestamp without time zone` would avoid a conversion, but it would change the API the migration already declares.
- The function remains `SECURITY DEFINER` and owned by `postgres`, so an active admin can read `budget` and `lead_id` through it after table-level `SELECT` is revoked. The `is_admin()` check inside the function is only as strict as the installed `is_admin()`.
- The same expression is now in `migrations/project_column_access.sql`. The stored column type is unchanged. Do not apply this migration to the hosted project from this phase.

## Privilege remediation

### Why RLS does not cover TRUNCATE

`CREATE POLICY` accepts `SELECT`, `INSERT`, `UPDATE`, `DELETE`, and `ALL`. It does not accept `TRUNCATE`. The exported `crm_admin_write` and `crm_member_select` policies can limit row reads and row writes. A role that also holds the table `TRUNCATE` privilege can empty the table without matching those policies. The audit did not execute `TRUNCATE`.

`TRIGGER`, `REFERENCES`, and `MAINTAIN` are also outside the row policies. They are not used by the frontend or the edge functions. Migration scripts run as the table owner, so revoking them from `authenticated` does not stop the owner from creating the project triggers.

### Why table SELECT exposes budget and lead_id

A table-level `SELECT` grant applies to every column. Column grants do not hide a column while the table grant remains. Statement 10 found no `attacl` entries, so there is no column exception. Any session that passes a project read policy can request `budget` and `lead_id`.

`migrations/project_column_access.sql` is the repository's intended boundary. It revokes table `SELECT` from `PUBLIC`, `anon`, and `authenticated`, revokes column `SELECT` on `budget` and `lead_id`, and grants `SELECT` on `id`, `name`, `description`, `status`, `start_date`, `deadline`, `scope`, `progress`, `client_user_id`, `employer_user_id`, `developer_user_id`, and `created_at`.

### Least-privilege grants to keep

Keep these `authenticated` privileges:

- `INSERT`, `UPDATE`, and `DELETE` on `projects`, `leads`, and `payments`. The policies still limit writes to a session for which `is_admin()` is true. Project create and update in `src/lib/projectsApi.js` need `INSERT` and `UPDATE`.
- `SELECT` on `leads` and `payments`. Lead choices in `projectsApi.js` read `id`, `name`, `company_name`, and `email`. Payment rows remain behind `can_read_record('payments', id::text)`.
- Column `SELECT` on the twelve project columns listed above, after the table-level project `SELECT` is revoked.

Keep the owner privileges of `postgres`. Do not grant `public.users` a guessed privilege set.

The disposable revoke, including `public.users` and the `password_hash` column boundary, is `supabase/local/disposable_security_hardening.sql`. Run that file on the local database only.

`auth_access.sql` does not grant `TRUNCATE`, `TRIGGER`, `REFERENCES`, or `MAINTAIN`, and it also does not revoke them. It grants table `SELECT` on `public.users`, `public.leads`, and `public.payments` to `authenticated`. The hardening script removes the `users` table `SELECT` after that grant and must run again at the end of the documented sequence.

The project column change should be the existing `project_column_access.sql` transaction, run after the `created_at` expression above is the body that gets installed. A separate manual revoke of project `SELECT`, done without that column grant and without a working `admin_read_projects()`, would block both portal reads and admin reads.

Do not revoke `INSERT`, `UPDATE`, `DELETE`, lead `SELECT`, or payment `SELECT` as a blanket cleanup.

### Application operations

These project reads request columns that remain in the column grant: portal lists, task project names, invoice project names, report status counts, notification project names, employer and client id lookups, and the `id` returned after insert or update.

Admin budget and lead display come from `admin_read_projects()`, not from a table select. That path keeps working for an active admin when the function is security definer and the `created_at` result type matches. It fails closed for anyone who does not pass `is_admin()`.

No current project query selects `assigned_to`, `updated_at`, or `*`. Those requests would receive a column permission error after the lockdown. That is the intended boundary.

`fetchSalaryPayments()` and `fetchEmployerPayments()` already query `public.payments` columns that the catalog says are absent. Leaving payment `SELECT` in place does not make those screens succeed. Revoking payment `SELECT` is not required to fix `TRUNCATE`, and it would only change an undefined-column error into a permission error. The screen fix belongs in the application, which should read `salary_records` and `invoice_payments` rather than add columns to `public.payments`.

Edge functions do not query these three tables. `service_role` currently has no `SELECT`, `INSERT`, `UPDATE`, or `DELETE` on them. This plan does not add that DML.

## Extensions and Vault

| Prerequisite | Where it is required | Safe stop |
| --- | --- | --- |
| `pg_cron` and `cron.job` | `task_deadline_reminders.sql`, `invoice_due_reminders.sql`, `project_deadline_reminders.sql`, `migrations/email_worker_schedule.sql` | Each file raises inside its opening transaction and does not leave its job behind. |
| `pg_net` function `net.http_post(text, jsonb, jsonb, jsonb, integer)` with identity arguments `url text, body jsonb, params jsonb, headers jsonb, timeout_milliseconds integer` | `migrations/email_worker_schedule.sql` | The file raises and does not schedule `notification-email-worker`. |
| `vault.decrypted_secrets` | Same schedule file | The file raises before `cron.schedule`. |
| Secret names `email_worker_url` and `email_worker_secret` | Same schedule file. The job reads the values at runtime. | The file raises when either name is absent. The SQL does not contain the values. |

The reminder files enqueue notifications. They do not themselves call Resend. Real delivery also requires the edge function environment and a Resend key. Local testing can exercise the CRM without real email by leaving that key unset and by not running `migrations/email_worker_schedule.sql`.

The full documented sequence cannot pass the three reminder files until `pg_cron` is available. Enabling `pg_cron` on the disposable database does not by itself send email. Do not create the two Vault secrets with production values for the first local test. If the schedule file must be proven later, use disposable local values and a function environment that still has no real Resend key.

`LOCAL_SUPABASE_SETUP.md` records the same local-only placement for the bootstrap and the hardening script. The first local test still leaves the Resend key unset and skips `migrations/email_worker_schedule.sql`.

## Local-only testing requirements

1. On the empty local database, run `supabase/local/disposable_external_schema.sql`. Do not load production rows or password hashes.
2. Run `auth_access.sql`, then `supabase/local/disposable_security_hardening.sql`, then the rest of `SQL_EXECUTION_ORDER.md` in its existing order.
3. Keep `account_status.sql` in that order so the local database receives the final `can_read_record(text, text)` body. Do not replace the hosted functions from this plan.
4. `migrations/project_column_access.sql` now returns `projects.created_at at time zone 'UTC'` as `timestamptz`.
5. After the last migration, run `supabase/local/disposable_security_hardening.sql` again.
6. Skip `migrations/email_worker_schedule.sql` for the first local test. Do not create the two Vault secret names.
7. Confirm portal project selects still return the twelve granted columns, an active admin can call `admin_read_projects()`, a non-admin call is rejected, and `authenticated` cannot select `public.users.password_hash`.
8. Do not point the local app at the source project. Do not copy the source service-role key into the frontend.

## Production changes that remain deferred

- Do not revoke or grant privileges on the source project.
- Do not replace `admin_read_projects()`, `is_admin()`, `app_role()`, or `can_read_record()` on the source project.
- Do not alter `projects.created_at`.
- Do not drop, recreate, or retype `public.users` or `assigned_to`.
- Do not enable extensions, create Vault secrets, or schedule the email worker on the source project.
- Do not run the 37 editor scripts or 12 migrations against the source project.
- Do not run `supabase/local/disposable_external_schema.sql` or `supabase/local/disposable_security_hardening.sql` on the hosted project.
- Do not start Docker or run the Supabase CLI as part of writing these files.

The supplemental query remains select-only catalog inspection. The local SQL files are for a later disposable database. They were not executed when they were added.
