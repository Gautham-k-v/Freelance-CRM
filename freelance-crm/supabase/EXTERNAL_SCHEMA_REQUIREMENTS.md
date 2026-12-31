# External schema information request

This request is for schema-only catalog information. It does not ask for rows, sample records, credentials, passwords, tokens, keys, or any other production data.

`public.projects`, `public.leads`, and `public.payments` are not created by this repository. No `CREATE TABLE` for them exists in the current files or in the 28 commits on `main`. Do not reconstruct those tables by guessing types. The answers below have to come from the schema owner, from the catalog of the database that already has the tables.

Script checks listed here are requirements of SQL in this repository. They are not a claim that the live columns have those types.

## What to return for every column

For each column on each table, provide:

- Column name
- PostgreSQL data type, including the type modifier (`udt_name` and `format_type` are enough)
- Nullability
- Default expression, or an explicit statement that there is no default
- Character length, or numeric precision and scale, where the type has them
- Identity or generated status, including `GENERATED ALWAYS AS ... STORED`, or an explicit statement that the column is not generated

Also provide, for each table:

- Primary key
- Unique constraints
- Foreign keys, including the referenced table and column and the delete and update actions
- Check constraints, including the full expression
- Indexes, including the columns and whether each index is unique
- Triggers, including the timing, events, and function name
- Whether row level security is enabled or forced
- Existing policies, including the name, command, roles, and expressions
- Grants and column privileges for `anon`, `authenticated`, `service_role`, and any other role that can use the table

If the table has columns that are not named in this request, include those columns with the same fields. Do not omit them.

## A. `public.projects`

Columns this repository already names:

`id`, `name`, `description`, `status`, `start_date`, `deadline`, `scope`, `progress`, `client_user_id`, `employer_user_id`, `developer_user_id`, `created_at`, `budget`, `lead_id`.

Return the catalog fields above for every one of those columns, and for every other column on the table.

These script checks are not a substitute for the catalog:

- `github_integration.sql` stops unless `id` is `integer` (`int4`), `NOT NULL`, and a single-column primary or unique key.
- `employer_portal_security.sql` accepts `name` and `status` as `text` or `varchar`. `scope` must be `text`. It also requires `progress` `int4`, `start_date` `date`, `deadline` `date`, `employer_user_id` `uuid`, and `developer_user_id` `uuid`.
- `github_integration.sql`, `invoice_management.sql`, and `project_deadline_reminders.sql` require `client_user_id` to be `uuid`.
- `migrations/project_column_access.sql` checks that the fourteen names exist. It does not establish stored types for `description`, `created_at`, `budget`, or `lead_id`.

Please answer these relationship questions separately:

- Does `projects.lead_id` reference `public.leads.id`? If it references another column, name that column. If it has no foreign key, say so.
- Are there foreign keys on `client_user_id`, `employer_user_id`, or `developer_user_id`? Name the referenced table and column for each one that exists.
- Is there a check constraint on `status`? If so, include the expression. This repository does not define one.
- Which triggers already exist on `public.projects` before this repository's scripts run? `projects_guard_progress` and `projects_delete_project_grants` are installed by those scripts. They are not assumed to exist beforehand.
- Which policies already exist? `crm_member_select` and `crm_admin_write` are created or replaced by those scripts. They are not assumed to exist beforehand.

## B. `public.leads`

Columns the current application reads:

`id`, `name`, `company_name`, `email`.

Return the catalog fields above for those columns and for every other column on the table. The stored types, nullability, primary key, and constraints are not declared in this repository.

The current application only reads leads for the project form. It has no lead creation or update workflow. The schema request still needs the full catalog, because later SQL enables RLS when `id` exists and does not check the other columns.

Please state whether any foreign key points at `public.leads`, including a foreign key from `projects.lead_id`. Do not infer one. None is created here.

## C. `public.payments`

`public.payments` is not `public.invoice_payments` and not `public.salary_records`. This repository does not create or alter `public.payments`.

Columns read by the `invoice_payments.sql` fingerprint:

`id`, `project_id`, `amount`, `milestone`, `status`, `due_date`, `paid_at`, `payment_method`, `created_at`, `updated_at`.

Return the catalog fields above for those columns and for every other column on the table. The fingerprint casts some values to `text` and does not cast `milestone`, `status`, or `payment_method`. Those expressions do not establish stored types. Do not copy a type from `invoice_payments` or `salary_records`.

Please answer yes or no for each of these names, and include the catalog fields when the column exists:

- `employee_user_id`
- `developer_user_id`
- `employer_user_id`
- `employer_id`
- `client_user_id`
- `client_id`

Also state:

- Whether `project_id` has a foreign key, and the referenced table and column if it does.
- The primary key, if one exists.
- Every constraint, index, trigger, RLS setting, policy, and grant on `public.payments`.

## What not to send

Do not send table rows, exports, backups, screenshots of data, user identifiers, email addresses stored in the tables, passwords, API keys, tokens, connection strings, or the contents of `.env`.

Schema definitions, constraint definitions, and privilege lists are the requested material.
