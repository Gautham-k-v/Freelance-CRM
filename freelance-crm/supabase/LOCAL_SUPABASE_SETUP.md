# Local Supabase setup

This file prepares an isolated local stack. It does not start Docker, start Supabase, execute SQL, or contact the linked project.

The production `.env` and `supabase/.temp/linked-project.json` stay as they are. Do not edit them. Do not delete the remote link. Do not copy production credentials into any local file.

## Prerequisites

- macOS on Apple Silicon
- Docker Desktop with Docker Engine 29.10.1
- Supabase CLI 3.4.0

Confirm Docker is running before a later start. This phase does not run Docker or the Supabase CLI.

## Local URLs and ports

| Service | URL |
| --- | --- |
| API | http://127.0.0.1:54321 |
| Database | `127.0.0.1:54322` |
| Studio | http://127.0.0.1:54323 |
| Local mailbox | http://127.0.0.1:54324 |
| Frontend | http://127.0.0.1:5173 |
| Shadow database | `127.0.0.1:54320` |

Auth site URL is `http://127.0.0.1:5173`. Allowed redirect URLs are:

- `http://127.0.0.1:5173/**`
- `http://127.0.0.1:5173/reset-password`
- `http://127.0.0.1:5173/accept-invite`

`project_id` in `config.toml` is `freelance-crm-local`. That name is only for the local CLI. It is not the linked project reference.

`[auth.email] enable_signup` stays `true` because that key enables the email provider, including existing password sign-in. Phase 10 sets `[auth] enable_signup = true` so Google can create Auth users. Native email `/signup` stays closed through `supabase/local/auth_phase10_google.sql` and `[auth.hook.before_user_created]`. Apply the SQL file before enabling the hook. If the hook function is missing, Auth refuses new user creation. Developer and employer email registration still uses the local `register-account` function. The registrant confirms a signup OTP, then chooses a password, then waits for administrator approval. Google registration verifies the Google credential on the trusted registration function, creates the Auth user only after the initiating intent is proven, and waits for approval without a fabricated password. Native magic-link authentication remains a GoTrue behavior and is not claimed disabled. Apply Auth settings with a normal local `supabase stop` and `supabase start`. Do not reset the database. Apply the Phase 9 and Phase 10 SQL files listed in `SQL_EXECUTION_ORDER.md` on working-local only. Do not install `auth_phase9_unconfirmed_password_guard.sql`.

Google provider secrets stay in gitignored local files:

- `VITE_GOOGLE_CLIENT_ID` in `.env` and `.env.local`
- `SUPABASE_AUTH_EXTERNAL_GOOGLE_SECRET` in `.env`

Do not commit those values. Keep `skip_nonce_check = false`.

The local database major version is 17, the CLI 3.4.0 default. It was not read from the linked project.

## How to start Supabase later

From `freelance-crm`, after this configuration has been accepted:

```sh
supabase start
python3 scripts/apply-local-kong-cors.py
```

`supabase start` regenerates the local Kong configuration. After a normal start or Kong restart, run `python3 scripts/apply-local-kong-cors.py` so invitation functions keep the local origin allowlist. `npm run dev:local` also reapplies that allowlist before starting Vite.

`supabase start` is not part of this phase. Do not run it until a later phase explicitly asks for it.

Stop the local stack later with `supabase stop`. That stops local containers only.

## Local API keys

Create `.env.local` only after `supabase start` is running and `supabase status` has printed the local keys. The example file still contains `LOCAL_ANON_KEY_HERE` until that output exists.

```sh
supabase status
```

`VITE_SUPABASE_ANON_KEY` must be the anon key from that local `supabase status` output. Never copy the anon key from the production `.env`. Never copy the production service-role key. The local API URL stays `http://127.0.0.1:54321`.

## Frontend environment

`.env` remains the production frontend file. Vite would otherwise load it. `npm run dev:local` does not.

1. Wait until the local stack is running and `supabase status` has printed the local anon key.
2. Copy the example:

```sh
cp .env.local.example .env.local
```

3. Set `VITE_SUPABASE_ANON_KEY` in `.env.local` to the anon key printed by that local `supabase status` output. Never copy it from production `.env`.
4. Leave `VITE_SUPABASE_URL` as `http://127.0.0.1:54321`.

`.env.local` is gitignored. `.env.local.example` is the only frontend local example that belongs in git.

Start the frontend with:

```sh
npm run dev:local
```

The launcher reads only `.env.local`. It refuses to start when that file is missing, when `VITE_SUPABASE_URL` is not exactly `http://127.0.0.1:54321`, or when the local anon key is missing or still `LOCAL_ANON_KEY_HERE`. It does not fall back to `.env`. It then starts Vite with those two local values set in the process environment. `src/lib/supabase.js` is unchanged.

`npm run dev` is the existing command. It still loads `.env`. Use `npm run dev:local` for the local stack.

## Edge Functions

Copy the function example after the local stack exists:

```sh
cp supabase/functions/.env.local.example supabase/functions/.env.local
```

Replace the placeholder anon key, service role key, and worker secret with local values from `supabase status`. Generate a new local worker secret for `email_worker_secret`. Keep `SUPABASE_URL` at `http://127.0.0.1:54321` and `INVITE_SETUP_URL` at `http://127.0.0.1:5173/accept-invite`. For local invitation tests, set `INVITE_DELIVERY=mailpit` and `MAILPIT_URL=http://host.docker.internal:54324`. Leave `resend_api_key` unset.

Serve functions locally:

```sh
supabase functions serve --env-file supabase/functions/.env.local
```

That command is local-only. Do not use `supabase functions deploy`.

`supabase/functions/.env.local` is gitignored. The example file is safe to commit because it contains placeholders only.

`[functions.send-notification-email]` keeps `verify_jwt = false`. The other functions keep the CLI default, which verifies JWTs.

## Resend stays unset

Do not add `resend_api_key` for the initial local test. Do not put a real Resend key in the example or in `.env.local`.

Invite functions send through Resend when `INVITE_DELIVERY` is unset and `resend_api_key` is present. Local invitation tests set `INVITE_DELIVERY=mailpit` so the existing generated invitation link is delivered to Mailpit at port 54324. Mailpit delivery is refused unless the API URL, invitation setup URL, and Mailpit URL are local. Production never falls back to Mailpit. `send-notification-email` still calls `https://api.resend.com/emails` and stays unused while `resend_api_key` is unset. With neither Mailpit nor Resend configured, invite functions reject delivery and remove the new login.

Do not create Vault secrets for the email worker during the initial test. An empty Vault makes the scheduled worker fail closed instead of calling a hosted endpoint.

## Extensions

CLI 3.4.0 accepts no `config.toml` keys that enable `pg_cron`, `pg_net`, or the Vault extension. `[db.extensions]` is not part of this CLI schema, so it is not in `config.toml`.

`[db.vault]` can store secret values, and it is intentionally absent. Adding it would put secrets in config and could point the worker at a real sender.

After a later local start, enable `pg_cron`, `pg_net`, and `supabase_vault` inside the local database only if a script in `SQL_EXECUTION_ORDER.md` requires them. Those scripts check for the extensions and raise when they are missing. They do not create them. Do not enable them by connecting to the linked project.

## External tables

`public.projects`, `public.leads`, and `public.payments` are not created by the CRM editor scripts. `public.users` is the integer table referenced by `assigned_to`. It is not `auth.users`.

The empty local definitions are in `supabase/local/disposable_external_schema.sql`. The catalog exports supply the columns, types, keys, and the progress check. That file creates no rows. `password_hash` stays `NOT NULL` and has no default. Do not insert a production password hash. A later local row, if one is needed, uses a non-secret placeholder such as `local-placeholder-not-a-secret`.

Run `supabase/local/disposable_external_schema.sql` once on the empty local database, before `auth_access.sql`. It fails if any of the four tables already exist. Do not run it on the hosted project.

`supabase/local/disposable_security_hardening.sql` revokes `TRUNCATE`, `TRIGGER`, `REFERENCES`, and `MAINTAIN` on those four tables from `authenticated` and `service_role`. It also removes table-level `SELECT` on `public.users` and grants `SELECT` only on `id`, `name`, `email`, `role`, `created_at`, and `updated_at`. `password_hash` is not in that grant. Existing RLS policies are left in place.

Run the hardening script after `auth_access.sql`, because that script grants table `SELECT` on `public.users` to `authenticated`. Run it again after the last migration in `SQL_EXECUTION_ORDER.md`. The second run restores the column boundary if a later pass grants table `SELECT` again. Both runs are idempotent. Do not run the hardening script on the hosted project. It is not a production privilege change.

The profile foreign keys on `projects.client_user_id`, `projects.employer_user_id`, and `projects.developer_user_id` are still added by `project_management.sql`. The bootstrap does not create them, does not create `public.notes`, and does not create triggers.

Requirements recorded in `SQL_EXECUTION_ORDER.md`:

- `public.projects` must already exist. `id` must be `integer`, `NOT NULL`, and a primary or unique key. `employer_portal_security.sql` accepts `name` and `status` as `text` or `varchar`. `scope` must be `text`. That script also requires `progress` `int4`, `start_date` `date`, `deadline` `date`, `employer_user_id` `uuid`, and `developer_user_id` `uuid`. `client_user_id` must be `uuid` for `github_integration.sql`, `invoice_management.sql`, and `project_deadline_reminders.sql`. SEC-04 requires the column names `id`, `name`, `description`, `status`, `start_date`, `deadline`, `scope`, `progress`, `client_user_id`, `employer_user_id`, `developer_user_id`, `created_at`, `budget`, and `lead_id`. SEC-04 checks those names. The catalog exports establish the stored types, and `supabase/local/disposable_external_schema.sql` uses those types.
- The SQL sequence installs `projects_guard_progress` and `projects_delete_project_grants` on `public.projects`. It also creates or replaces `crm_member_select` and `crm_admin_write`. Those objects come from the scripts. They are not an original schema.
- `public.leads` must be readable by the project form as `id`, `name`, `company_name`, and `email`. Active admins create, update, and delete leads at `/leads`. `auth_access.sql` only checks that the table and `id` exist before it installs `crm_admin_write` and `crm_member_select`. `migrations/lead_management.sql` is then run by hand in the local SQL Editor. Allowed statuses are `new`, `contacted`, `qualified`, `proposal`, `won`, and `lost`. Lead assignment is not implemented. `supabase/local/lead_client_conversion.sql` is a second manual SQL Editor step, immediately after `client_management.sql`. It adds the nullable client link and `converted_at`. The application does not write those columns yet.
- `public.payments` is separate from `public.invoice_payments` and `salary_records`. `invoice_payments.sql` reads `id`, `project_id`, `amount`, `milestone`, `status`, `due_date`, `paid_at`, `payment_method`, `created_at`, and `updated_at`. The fingerprint casts `id`, `project_id`, `amount`, `due_date`, `paid_at`, `created_at`, and `updated_at` to `text`. It does not cast `milestone`, `status`, or `payment_method`. Those expressions do not prove stored column types.

The stored types used by the bootstrap are the types in the catalog exports, including `timestamp without time zone` for the external `created_at` columns. `migrations/project_column_access.sql` reads `projects.created_at` with `at time zone 'UTC'` so `admin_read_projects()` can return `timestamptz` without changing the column.

## SQL sequence

`SQL_EXECUTION_ORDER.md` records 37 editor scripts, then 12 migrations, and separate local SQL Editor steps. `migrations/lead_management.sql` and `supabase/local/lead_client_conversion.sql` stay outside the 37 and the 12. `supabase/local/reassign_project_client.sql` is a third local SQL Editor step, run only after migration 12. `supabase/local/access_grants_recipient_limit.sql` is a fourth local SQL Editor step, run after that reassignment script. `supabase/local/tasks_select_fail_closed.sql` is a fifth local SQL Editor step, run after that grant script. The disposable local files are extra steps around that order. They do not replace it and they are not part of a production install.

The full documented order and the reduced first-test order are different. Use the reduced order for the first local test. The full order below is the complete sequence, including the email worker, and it is not the first test.

### Full documented order

This is the order in `SQL_EXECUTION_ORDER.md`, plus the local files around it.

1. On the empty local database, run `supabase/local/disposable_external_schema.sql`. That file creates `public.leads`.
2. Run `auth_access.sql`.
3. Immediately after `auth_access.sql`, run `supabase/local/disposable_security_hardening.sql`.
4. In the local Supabase SQL Editor, run `migrations/lead_management.sql`. `public.leads` must already exist from step 1, and `auth_access.sql` must already have installed the lead policies. This file is not one of the 12 migrations. Allowed statuses are `new`, `contacted`, `qualified`, `proposal`, `won`, and `lost`. Lead assignment is not implemented. After this step, an active admin manages leads at `/leads`.
5. Run editor script 2, `client_management.sql`.
6. In the local Supabase SQL Editor, run `supabase/local/lead_client_conversion.sql` immediately after `client_management.sql`. `public.clients` must already exist. This file is not one of the 37 editor scripts and not one of the 12 migrations. It adds nullable `leads.client_user_id` and `leads.converted_at`. It does not change projects, and the application does not write those columns yet.
7. Continue editor scripts 3–37, then all 12 migrations in the documented dependency order, including `migrations/email_worker_schedule.sql`.
8. Run `supabase/local/disposable_security_hardening.sql` once more after the last migration.
9. In the local Supabase SQL Editor, run `supabase/local/reassign_project_client.sql`. This file is not one of the 37 editor scripts and not one of the 12 migrations. It creates `reassign_project_client(text, uuid)` for Settings → Team Access. Run it only after migration 12.
10. In the local Supabase SQL Editor, run `supabase/local/access_grants_recipient_limit.sql`. This file is not one of the 37 editor scripts and not one of the 12 migrations. It limits new and updated `access_grants` rows to project grants for clients and developers, and it stops every other role from using an existing grant. Run it only after step 9. It does not delete existing grants. The separate read-only file `supabase/local/access_grants_non_project_audit.sql` lists non-project grants and is not part of this step.
11. In the local Supabase SQL Editor, run `supabase/local/tasks_select_fail_closed.sql`. This file is not one of the 37 editor scripts and not one of the 12 migrations. It replaces only `tasks_select` so a null or unknown role cannot read tasks. Run it only after step 10. It does not change task insert, update, or delete policies.

`migrations/email_worker_schedule.sql` must not be run unless the local Vault already contains secrets named `email_worker_url` and `email_worker_secret`. The script raises and does not schedule the worker when either name is absent. It also requires `pg_cron`, the `net.http_post` signature it checks, and `vault.decrypted_secrets`. Do not create those Vault names for the first local test, and leave `resend_api_key` unset.

The editor scripts stay in this order: `auth_access.sql`, `client_management.sql`, `employer_management.sql`, `developer_management.sql`, `client_schema_repair.sql`, `project_management.sql`, `client_portal.sql`, `tasks_management.sql`, `tasks_select_policy.sql`, `project_progress.sql`, `client_project_team.sql`, `invoice_management.sql`, `invoice_payments.sql`, `invoice_status_integrity.sql`, `invoice_integrity.sql`, `invoice_numbering_integrity.sql`, `expense_management.sql`, `salary_management.sql`, `notifications_system.sql`, `account_status.sql`, `tax_settings.sql`, `email_outbox.sql`, `task_notifications.sql`, `invoice_notifications.sql`, `task_assignment_email.sql`, `invoice_sent_email.sql`, `payment_recorded_email.sql`, `employer_portal_shares_project_prerequisite.sql`, `employer_portal_security.sql`, `project_activity_email.sql`, `notification_email_links.sql`, `document_uploaded_email.sql`, `salary_paid_email.sql`, `task_deadline_reminders.sql`, `invoice_due_reminders.sql`, `project_deadline_reminders.sql`, `github_integration.sql`.

Then the migrations, in this dependency order, not filename order:

1. `migrations/task_updates_visibility.sql`
2. `migrations/project_column_access.sql`
3. `migrations/profile_peer_names.sql`
4. `migrations/invite_activation.sql`
5. `migrations/project_file_storage.sql`
6. `migrations/email_delivery_reliability.sql`
7. `migrations/email_worker_schedule.sql`
8. `migrations/project_access_revocation.sql`
9. `migrations/project_relationship_integrity.sql`
10. `migrations/profile_role_satellites.sql`
11. `migrations/invoice_number_sequence.sql`
12. `migrations/notification_delivery_visibility.sql`

### Reduced first-test order

The first local test uses the same editor scripts and the same migration positions, with one migration skipped.

1. Run `supabase/local/disposable_external_schema.sql` on the empty local database. That file creates `public.leads`.
2. Run `auth_access.sql`, then `supabase/local/disposable_security_hardening.sql`.
3. In the local Supabase SQL Editor, run `migrations/lead_management.sql`. `public.leads` and the lead policies from the previous step must already exist. This file stays outside migrations 1–12. Allowed statuses are `new`, `contacted`, `qualified`, `proposal`, `won`, and `lost`. Lead assignment is not implemented.
4. Run editor script 2, `client_management.sql`.
5. In the local Supabase SQL Editor, run `supabase/local/lead_client_conversion.sql` immediately after `client_management.sql`. This file stays outside the 37 editor scripts and outside migrations 1–12.
6. Continue editor scripts 3–37 in the full order above.
7. Run migrations 1–6.
8. **SKIPPED:** `migrations/email_worker_schedule.sql`. Do not run it. The Vault names `email_worker_url` and `email_worker_secret` are absent on purpose, and this file must not be run without those names.
9. Run migrations 8–12: `project_access_revocation.sql`, `project_relationship_integrity.sql`, `profile_role_satellites.sql`, `invoice_number_sequence.sql`, and `notification_delivery_visibility.sql`.
10. Run `supabase/local/disposable_security_hardening.sql` again after migration 12.
11. In the local Supabase SQL Editor, run `supabase/local/reassign_project_client.sql` after step 10. This file stays outside the 37 editor scripts and outside migrations 1–12. Settings → Team Access calls `reassign_project_client(text, uuid)` only after this script has been applied.
12. In the local Supabase SQL Editor, run `supabase/local/access_grants_recipient_limit.sql` after step 11. This file stays outside the 37 editor scripts and outside migrations 1–12. New and updated grants are then limited to projects for clients and developers, and an existing grant no longer authorizes any other role. Existing grant rows are not deleted. `supabase/local/access_grants_non_project_audit.sql` is a separate read-only review and is not part of this step.
13. In the local Supabase SQL Editor, run `supabase/local/tasks_select_fail_closed.sql` after step 12. This file stays outside the 37 editor scripts and outside migrations 1–12. It replaces only `tasks_select`. A null or unknown role cannot read tasks. Task insert, update, and delete policies stay as they are.
14. In the local Supabase SQL Editor, run `supabase/local/auth_phase1_profile_privileges.sql` after step 13. This file stays outside the 37 editor scripts and outside migrations 1–12. It revokes `TRUNCATE`, `INSERT`, `DELETE`, `TRIGGER`, `REFERENCES`, and `MAINTAIN` on `public.profiles` from `PUBLIC`, `anon`, and `authenticated`. Authenticated `SELECT` and `UPDATE` stay in place. Rollback is `supabase/local/auth_phase1_profile_privileges_rollback.sql`.
15. If `freelance_crm_concurrency_test` was cloned before step 14, run `supabase/local/auth_phase1_profile_privileges_disposable.sql` against that database only. That file refuses every other database, including `postgres`. It applies the same profile privilege hardening. It does not restore the older grants and does not change rehearsal databases. Rollback for that database only is `supabase/local/auth_phase1_profile_privileges_disposable_rollback.sql`.

Leave `resend_api_key` unset. The three reminder scripts stay in the editor order when `pg_cron` is enabled locally. They do not call Resend. If `pg_cron` is absent, stop before `task_deadline_reminders.sql` rather than treating that abort as a finished install. Skipping the reminder scripts also skips `github_integration.sql` until `pg_cron` is available.

## `supabase db reset` is not safe

`supabase db reset` applies `supabase/migrations/` in filename order and skips the editor scripts. Filename order runs email and invoice migrations before their prerequisites. This repository has no seed file. Seeding is disabled in `config.toml`. Resetting would not build this CRM, and it can drop a local database that was loaded in the required order.

Apply the sequence in `SQL_EXECUTION_ORDER.md` with a local SQL client after `supabase start`. Do not use reset as the installer.

## Commands that must not be run

**Warning:** do not use `supabase link`, `supabase db push`, `supabase db reset`, `supabase migration up`, or `supabase functions deploy` in this workflow. `supabase link` can attach this directory to the hosted project. `supabase db push` and `supabase migration up` can apply files to the linked database. `supabase db reset` drops the local database and applies `supabase/migrations/` in filename order, skipping the editor scripts. `supabase functions deploy` publishes functions to the linked project.

These commands also stay out of this workflow:

- `supabase unlink`
- `supabase db pull`

Do not remove `supabase/.temp/linked-project.json`. Do not create a hosted project or a hosted branch from this setup.
