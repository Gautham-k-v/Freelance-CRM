-- Read-only inspection of leftover relationship-harness scenario 11 fixtures.
-- Interrupted run: freelance-crm-concurrency-harness-dk2g_6kr
-- Run this by hand against freelance_crm_concurrency_test as postgres.
-- It does not insert, update, delete, truncate, grant, revoke, or alter any object.
-- It does not authorize or execute recovery.
-- Do not run it against the working postgres database or a hosted project.
--
-- Expected committed state is the interrupted scenario 11 state after guarded
-- A-to-B reassignment, not the initial fixture-creation state.
-- Surrogate ids for public.clients, public.employees, public.employers,
-- public.access_grants, and public.project_assignments were never logged.
-- Those rows are identified by the logged user_id / project keys. This script
-- reports the live surrogate ids without inventing expected values.

BEGIN READ ONLY;

DO $guard$
DECLARE
  missing_object text := '';
BEGIN
  IF current_database() IS DISTINCT FROM 'freelance_crm_concurrency_test' THEN
    RAISE EXCEPTION
      'Inspection refused: expected current_database() freelance_crm_concurrency_test. current_database=%',
      current_database();
  END IF;

  IF current_user IS DISTINCT FROM 'postgres' THEN
    RAISE EXCEPTION
      'Inspection refused: expected current_user postgres. current_user=%',
      current_user;
  END IF;

  IF current_setting('transaction_read_only') IS DISTINCT FROM 'on' THEN
    RAISE EXCEPTION
      'Inspection refused: expected transaction_read_only=on. transaction_read_only=%',
      current_setting('transaction_read_only');
  END IF;

  IF pg_catalog.to_regclass('auth.users') IS NULL THEN
    missing_object := missing_object || ' auth.users';
  END IF;
  IF pg_catalog.to_regclass('public.profiles') IS NULL THEN
    missing_object := missing_object || ' public.profiles';
  END IF;
  IF pg_catalog.to_regclass('public.clients') IS NULL THEN
    missing_object := missing_object || ' public.clients';
  END IF;
  IF pg_catalog.to_regclass('public.employees') IS NULL THEN
    missing_object := missing_object || ' public.employees';
  END IF;
  IF pg_catalog.to_regclass('public.employers') IS NULL THEN
    missing_object := missing_object || ' public.employers';
  END IF;
  IF pg_catalog.to_regclass('public.leads') IS NULL THEN
    missing_object := missing_object || ' public.leads';
  END IF;
  IF pg_catalog.to_regclass('public.projects') IS NULL THEN
    missing_object := missing_object || ' public.projects';
  END IF;
  IF pg_catalog.to_regclass('public.tasks') IS NULL THEN
    missing_object := missing_object || ' public.tasks';
  END IF;
  IF pg_catalog.to_regclass('public.access_grants') IS NULL THEN
    missing_object := missing_object || ' public.access_grants';
  END IF;
  IF pg_catalog.to_regclass('public.project_assignments') IS NULL THEN
    missing_object := missing_object || ' public.project_assignments';
  END IF;
  IF pg_catalog.to_regclass('public.project_messages') IS NULL THEN
    missing_object := missing_object || ' public.project_messages';
  END IF;
  IF pg_catalog.to_regclass('public.project_milestones') IS NULL THEN
    missing_object := missing_object || ' public.project_milestones';
  END IF;
  IF pg_catalog.to_regclass('public.project_updates') IS NULL THEN
    missing_object := missing_object || ' public.project_updates';
  END IF;
  IF pg_catalog.to_regclass('storage.objects') IS NULL THEN
    missing_object := missing_object || ' storage.objects';
  END IF;
  IF pg_catalog.to_regclass('storage.buckets') IS NULL THEN
    missing_object := missing_object || ' storage.buckets';
  END IF;
  IF pg_catalog.to_regclass('auth.identities') IS NULL THEN
    missing_object := missing_object || ' auth.identities';
  END IF;
  IF pg_catalog.to_regclass('auth.mfa_amr_claims') IS NULL THEN
    missing_object := missing_object || ' auth.mfa_amr_claims';
  END IF;
  IF pg_catalog.to_regclass('auth.mfa_challenges') IS NULL THEN
    missing_object := missing_object || ' auth.mfa_challenges';
  END IF;
  IF pg_catalog.to_regclass('auth.mfa_factors') IS NULL THEN
    missing_object := missing_object || ' auth.mfa_factors';
  END IF;
  IF pg_catalog.to_regclass('auth.mfa_recovery_code_sets') IS NULL THEN
    missing_object := missing_object || ' auth.mfa_recovery_code_sets';
  END IF;
  IF pg_catalog.to_regclass('auth.mfa_recovery_codes') IS NULL THEN
    missing_object := missing_object || ' auth.mfa_recovery_codes';
  END IF;
  IF pg_catalog.to_regclass('auth.oauth_authorizations') IS NULL THEN
    missing_object := missing_object || ' auth.oauth_authorizations';
  END IF;
  IF pg_catalog.to_regclass('auth.oauth_consents') IS NULL THEN
    missing_object := missing_object || ' auth.oauth_consents';
  END IF;
  IF pg_catalog.to_regclass('auth.one_time_tokens') IS NULL THEN
    missing_object := missing_object || ' auth.one_time_tokens';
  END IF;
  IF pg_catalog.to_regclass('auth.refresh_tokens') IS NULL THEN
    missing_object := missing_object || ' auth.refresh_tokens';
  END IF;
  IF pg_catalog.to_regclass('auth.scim_users') IS NULL THEN
    missing_object := missing_object || ' auth.scim_users';
  END IF;
  IF pg_catalog.to_regclass('auth.sessions') IS NULL THEN
    missing_object := missing_object || ' auth.sessions';
  END IF;
  IF pg_catalog.to_regclass('auth.webauthn_challenges') IS NULL THEN
    missing_object := missing_object || ' auth.webauthn_challenges';
  END IF;
  IF pg_catalog.to_regclass('auth.webauthn_credentials') IS NULL THEN
    missing_object := missing_object || ' auth.webauthn_credentials';
  END IF;
  IF pg_catalog.to_regclass('public.email_outbox') IS NULL THEN
    missing_object := missing_object || ' public.email_outbox';
  END IF;
  IF pg_catalog.to_regclass('public.expenses') IS NULL THEN
    missing_object := missing_object || ' public.expenses';
  END IF;
  IF pg_catalog.to_regclass('public.invoice_items') IS NULL THEN
    missing_object := missing_object || ' public.invoice_items';
  END IF;
  IF pg_catalog.to_regclass('public.invoice_payments') IS NULL THEN
    missing_object := missing_object || ' public.invoice_payments';
  END IF;
  IF pg_catalog.to_regclass('public.invoices') IS NULL THEN
    missing_object := missing_object || ' public.invoices';
  END IF;
  IF pg_catalog.to_regclass('public.notification_email_status') IS NULL THEN
    missing_object := missing_object || ' public.notification_email_status';
  END IF;
  IF pg_catalog.to_regclass('public.notifications') IS NULL THEN
    missing_object := missing_object || ' public.notifications';
  END IF;
  IF pg_catalog.to_regclass('public.payments') IS NULL THEN
    missing_object := missing_object || ' public.payments';
  END IF;
  IF pg_catalog.to_regclass('public.project_github_activity') IS NULL THEN
    missing_object := missing_object || ' public.project_github_activity';
  END IF;
  IF pg_catalog.to_regclass('public.project_github_connections') IS NULL THEN
    missing_object := missing_object || ' public.project_github_connections';
  END IF;
  IF pg_catalog.to_regclass('public.project_message_reads') IS NULL THEN
    missing_object := missing_object || ' public.project_message_reads';
  END IF;
  IF pg_catalog.to_regclass('public.salary_records') IS NULL THEN
    missing_object := missing_object || ' public.salary_records';
  END IF;
  IF pg_catalog.to_regclass('public.task_updates') IS NULL THEN
    missing_object := missing_object || ' public.task_updates';
  END IF;

  IF missing_object <> '' THEN
    RAISE EXCEPTION
      'Inspection refused: required relations are missing:%',
      missing_object;
  END IF;
END
$guard$;

-- 1. Database identity and read-only status.
SELECT
  '01_database_identity'::text AS inspection_section,
  current_database() AS database_name,
  current_user AS db_user,
  session_user AS session_user_name,
  current_setting('transaction_read_only') AS transaction_read_only,
  current_setting('transaction_isolation') AS transaction_isolation,
  pg_catalog.pg_backend_pid() AS inspection_pid;

-- 2. Expected fixture manifest recovered from the interrupted run logs.
SELECT
  '02_expected_users'::text AS inspection_section,
  expected.user_id,
  expected.email,
  expected.full_name,
  expected.role,
  expected.status
FROM (
  VALUES
    ('4f429163-4616-43fa-ab92-80f7fe2807db'::uuid, 'conc-bd875a51b2af-s11-admin@example.invalid', 'Concurrency admin', 'admin', 'active'),
    ('76552fd9-3514-4c6b-8d49-9e6cd365a6d2'::uuid, 'conc-bd875a51b2af-s11-client-a@example.invalid', 'Concurrency client-a', 'client', 'active'),
    ('05656ac1-e0ef-4e59-a6a7-0f4df245d74f'::uuid, 'conc-bd875a51b2af-s11-client-b@example.invalid', 'Concurrency client-b', 'client', 'active'),
    ('eac94265-3e0c-43ea-95e3-af7a5ffffcb2'::uuid, 'conc-bd875a51b2af-s11-client-c@example.invalid', 'Concurrency client-c', 'client', 'active'),
    ('00c13d74-30b6-4380-86f3-e2317e2848c7'::uuid, 'conc-bd875a51b2af-s11-developer@example.invalid', 'Concurrency developer', 'developer', 'active'),
    ('92bd21f5-b26c-490d-9d37-460512ec3d8d'::uuid, 'conc-bd875a51b2af-s11-employer@example.invalid', 'Concurrency employer', 'employer', 'active')
) AS expected(user_id, email, full_name, role, status)
ORDER BY expected.email;

SELECT
  '02_expected_relationships'::text AS inspection_section,
  66 AS lead_id,
  'conc-bd875a51b2af-s11 lead'::text AS lead_name,
  'new'::text AS lead_status,
  300 AS target_project_id,
  'conc-bd875a51b2af-s11 target'::text AS target_project_name,
  '05656ac1-e0ef-4e59-a6a7-0f4df245d74f'::uuid AS target_client_user_id,
  '00c13d74-30b6-4380-86f3-e2317e2848c7'::uuid AS target_developer_user_id,
  '92bd21f5-b26c-490d-9d37-460512ec3d8d'::uuid AS target_employer_user_id,
  301 AS unrelated_project_id,
  'conc-bd875a51b2af-s11 unrelated'::text AS unrelated_project_name,
  'eac94265-3e0c-43ea-95e3-af7a5ffffcb2'::uuid AS unrelated_client_user_id,
  '00c13d74-30b6-4380-86f3-e2317e2848c7'::uuid AS unrelated_developer_user_id,
  '92bd21f5-b26c-490d-9d37-460512ec3d8d'::uuid AS unrelated_employer_user_id,
  '7409890a-9ebb-4914-963f-605763401d6f'::uuid AS target_task_id,
  '00c13d74-30b6-4380-86f3-e2317e2848c7'::uuid AS target_task_assignee,
  '2704c7c8-f080-42b3-a41b-cc7aaf58e558'::uuid AS unrelated_task_id,
  'eac94265-3e0c-43ea-95e3-af7a5ffffcb2'::uuid AS unrelated_task_assignee;

SELECT
  '02_expected_grants'::text AS inspection_section,
  expected.user_id,
  expected.resource,
  expected.record_id
FROM (
  VALUES
    ('00c13d74-30b6-4380-86f3-e2317e2848c7'::uuid, 'projects', '300'),
    ('05656ac1-e0ef-4e59-a6a7-0f4df245d74f'::uuid, 'projects', '300'),
    ('eac94265-3e0c-43ea-95e3-af7a5ffffcb2'::uuid, 'projects', '301')
) AS expected(user_id, resource, record_id)
ORDER BY expected.record_id, expected.user_id;

SELECT
  '02_expected_assignments'::text AS inspection_section,
  expected.project_id,
  expected.user_id
FROM (
  VALUES
    (300, '00c13d74-30b6-4380-86f3-e2317e2848c7'::uuid),
    (301, 'eac94265-3e0c-43ea-95e3-af7a5ffffcb2'::uuid)
) AS expected(project_id, user_id)
ORDER BY expected.project_id, expected.user_id;

-- 3. Actual Auth users. Password and token columns are omitted.
SELECT
  '03_actual_auth_users'::text AS inspection_section,
  users.id,
  users.email,
  users.aud,
  users.role
FROM auth.users AS users
ORDER BY users.email, users.id;

SELECT
  '03_auth_user_match'::text AS inspection_section,
  expected.user_id,
  expected.email,
  users.id IS NOT NULL AS id_present,
  users.email IS NOT DISTINCT FROM expected.email AS email_matches,
  users.id IS NOT NULL
    AND users.email IS NOT DISTINCT FROM expected.email AS identity_matches
FROM (
  VALUES
    ('4f429163-4616-43fa-ab92-80f7fe2807db'::uuid, 'conc-bd875a51b2af-s11-admin@example.invalid'),
    ('76552fd9-3514-4c6b-8d49-9e6cd365a6d2'::uuid, 'conc-bd875a51b2af-s11-client-a@example.invalid'),
    ('05656ac1-e0ef-4e59-a6a7-0f4df245d74f'::uuid, 'conc-bd875a51b2af-s11-client-b@example.invalid'),
    ('eac94265-3e0c-43ea-95e3-af7a5ffffcb2'::uuid, 'conc-bd875a51b2af-s11-client-c@example.invalid'),
    ('00c13d74-30b6-4380-86f3-e2317e2848c7'::uuid, 'conc-bd875a51b2af-s11-developer@example.invalid'),
    ('92bd21f5-b26c-490d-9d37-460512ec3d8d'::uuid, 'conc-bd875a51b2af-s11-employer@example.invalid')
) AS expected(user_id, email)
LEFT JOIN auth.users AS users
  ON users.id = expected.user_id
ORDER BY expected.email;

-- 4. Actual profiles and identity match.
SELECT
  '04_actual_profiles'::text AS inspection_section,
  profiles.id,
  profiles.email,
  profiles.full_name,
  profiles.role,
  profiles.status
FROM public.profiles AS profiles
ORDER BY profiles.email, profiles.id;

SELECT
  '04_profile_match'::text AS inspection_section,
  expected.user_id,
  expected.email,
  expected.full_name,
  expected.role,
  expected.status,
  profiles.id IS NOT NULL AS id_present,
  profiles.email IS NOT DISTINCT FROM expected.email AS email_matches,
  profiles.full_name IS NOT DISTINCT FROM expected.full_name AS full_name_matches,
  profiles.role IS NOT DISTINCT FROM expected.role AS role_matches,
  profiles.status IS NOT DISTINCT FROM expected.status AS status_matches,
  profiles.id IS NOT NULL
    AND profiles.email IS NOT DISTINCT FROM expected.email
    AND profiles.full_name IS NOT DISTINCT FROM expected.full_name
    AND profiles.role IS NOT DISTINCT FROM expected.role
    AND profiles.status IS NOT DISTINCT FROM expected.status AS identity_matches
FROM (
  VALUES
    ('4f429163-4616-43fa-ab92-80f7fe2807db'::uuid, 'conc-bd875a51b2af-s11-admin@example.invalid', 'Concurrency admin', 'admin', 'active'),
    ('76552fd9-3514-4c6b-8d49-9e6cd365a6d2'::uuid, 'conc-bd875a51b2af-s11-client-a@example.invalid', 'Concurrency client-a', 'client', 'active'),
    ('05656ac1-e0ef-4e59-a6a7-0f4df245d74f'::uuid, 'conc-bd875a51b2af-s11-client-b@example.invalid', 'Concurrency client-b', 'client', 'active'),
    ('eac94265-3e0c-43ea-95e3-af7a5ffffcb2'::uuid, 'conc-bd875a51b2af-s11-client-c@example.invalid', 'Concurrency client-c', 'client', 'active'),
    ('00c13d74-30b6-4380-86f3-e2317e2848c7'::uuid, 'conc-bd875a51b2af-s11-developer@example.invalid', 'Concurrency developer', 'developer', 'active'),
    ('92bd21f5-b26c-490d-9d37-460512ec3d8d'::uuid, 'conc-bd875a51b2af-s11-employer@example.invalid', 'Concurrency employer', 'employer', 'active')
) AS expected(user_id, email, full_name, role, status)
LEFT JOIN public.profiles AS profiles
  ON profiles.id = expected.user_id
ORDER BY expected.email;

-- 5. Clients, employee, and employer. Live surrogate ids are reported.
SELECT
  '05_actual_clients'::text AS inspection_section,
  clients.id AS client_id,
  clients.user_id,
  clients.company_name
FROM public.clients AS clients
ORDER BY clients.company_name, clients.user_id;

SELECT
  '05_client_match'::text AS inspection_section,
  expected.user_id,
  expected.company_name,
  clients.id AS live_client_id,
  clients.user_id IS NOT NULL AS user_present,
  clients.company_name IS NOT DISTINCT FROM expected.company_name AS company_matches,
  clients.user_id IS NOT NULL
    AND clients.company_name IS NOT DISTINCT FROM expected.company_name AS identity_matches
FROM (
  VALUES
    ('76552fd9-3514-4c6b-8d49-9e6cd365a6d2'::uuid, 'conc-bd875a51b2af-s11 A'),
    ('05656ac1-e0ef-4e59-a6a7-0f4df245d74f'::uuid, 'conc-bd875a51b2af-s11 B'),
    ('eac94265-3e0c-43ea-95e3-af7a5ffffcb2'::uuid, 'conc-bd875a51b2af-s11 C')
) AS expected(user_id, company_name)
LEFT JOIN public.clients AS clients
  ON clients.user_id = expected.user_id
ORDER BY expected.company_name;

SELECT
  '05_actual_employees'::text AS inspection_section,
  employees.id AS employee_id,
  employees.user_id,
  employees.employee_code
FROM public.employees AS employees
ORDER BY employees.employee_code, employees.user_id;

SELECT
  '05_employee_match'::text AS inspection_section,
  '00c13d74-30b6-4380-86f3-e2317e2848c7'::uuid AS expected_user_id,
  'CD-bd875a5111'::text AS expected_employee_code,
  employees.id AS live_employee_id,
  employees.user_id IS NOT NULL AS user_present,
  employees.employee_code IS NOT DISTINCT FROM 'CD-bd875a5111' AS employee_code_matches,
  employees.user_id IS NOT NULL
    AND employees.employee_code IS NOT DISTINCT FROM 'CD-bd875a5111' AS identity_matches
FROM public.employees AS employees
WHERE employees.user_id = '00c13d74-30b6-4380-86f3-e2317e2848c7'::uuid
UNION ALL
SELECT
  '05_employee_match'::text,
  '00c13d74-30b6-4380-86f3-e2317e2848c7'::uuid,
  'CD-bd875a5111'::text,
  NULL::uuid,
  false,
  false,
  false
WHERE NOT EXISTS (
  SELECT 1
  FROM public.employees AS employees
  WHERE employees.user_id = '00c13d74-30b6-4380-86f3-e2317e2848c7'::uuid
);

SELECT
  '05_actual_employers'::text AS inspection_section,
  employers.id AS employer_id,
  employers.user_id,
  employers.company_name
FROM public.employers AS employers
ORDER BY employers.company_name, employers.user_id;

SELECT
  '05_employer_match'::text AS inspection_section,
  '92bd21f5-b26c-490d-9d37-460512ec3d8d'::uuid AS expected_user_id,
  'conc-bd875a51b2af-s11 employer'::text AS expected_company_name,
  employers.id AS live_employer_id,
  employers.user_id IS NOT NULL AS user_present,
  employers.company_name IS NOT DISTINCT FROM 'conc-bd875a51b2af-s11 employer' AS company_matches,
  employers.user_id IS NOT NULL
    AND employers.company_name IS NOT DISTINCT FROM 'conc-bd875a51b2af-s11 employer' AS identity_matches
FROM public.employers AS employers
WHERE employers.user_id = '92bd21f5-b26c-490d-9d37-460512ec3d8d'::uuid
UNION ALL
SELECT
  '05_employer_match'::text,
  '92bd21f5-b26c-490d-9d37-460512ec3d8d'::uuid,
  'conc-bd875a51b2af-s11 employer'::text,
  NULL::uuid,
  false,
  false,
  false
WHERE NOT EXISTS (
  SELECT 1
  FROM public.employers AS employers
  WHERE employers.user_id = '92bd21f5-b26c-490d-9d37-460512ec3d8d'::uuid
);

-- 6. Lead, projects, and tasks in the final committed scenario 11 state.
SELECT
  '06_actual_leads'::text AS inspection_section,
  leads.id,
  leads.name,
  leads.status
FROM public.leads AS leads
ORDER BY leads.id;

SELECT
  '06_lead_match'::text AS inspection_section,
  leads.id IS NOT NULL AS id_present,
  leads.name IS NOT DISTINCT FROM 'conc-bd875a51b2af-s11 lead' AS name_matches,
  leads.status IS NOT DISTINCT FROM 'new' AS status_matches,
  leads.id IS NOT NULL
    AND leads.name IS NOT DISTINCT FROM 'conc-bd875a51b2af-s11 lead'
    AND leads.status IS NOT DISTINCT FROM 'new' AS identity_matches
FROM public.leads AS leads
WHERE leads.id = 66
UNION ALL
SELECT
  '06_lead_match'::text,
  false,
  false,
  false,
  false
WHERE NOT EXISTS (
  SELECT 1 FROM public.leads AS leads WHERE leads.id = 66
);

SELECT
  '06_actual_projects'::text AS inspection_section,
  projects.id,
  projects.lead_id,
  projects.name,
  projects.budget,
  projects.status,
  projects.client_user_id,
  projects.developer_user_id,
  projects.employer_user_id
FROM public.projects AS projects
ORDER BY projects.id;

SELECT
  '06_project_match'::text AS inspection_section,
  expected.project_id,
  expected.name,
  projects.id IS NOT NULL AS id_present,
  projects.lead_id IS NOT DISTINCT FROM 66 AS lead_matches,
  projects.name IS NOT DISTINCT FROM expected.name AS name_matches,
  projects.budget IS NOT DISTINCT FROM 1 AS budget_matches,
  projects.status IS NOT DISTINCT FROM 'pending' AS status_matches,
  projects.client_user_id IS NOT DISTINCT FROM expected.client_user_id AS client_matches,
  projects.developer_user_id IS NOT DISTINCT FROM expected.developer_user_id AS developer_matches,
  projects.employer_user_id IS NOT DISTINCT FROM expected.employer_user_id AS employer_matches,
  projects.id IS NOT NULL
    AND projects.lead_id IS NOT DISTINCT FROM 66
    AND projects.name IS NOT DISTINCT FROM expected.name
    AND projects.budget IS NOT DISTINCT FROM 1
    AND projects.status IS NOT DISTINCT FROM 'pending'
    AND projects.client_user_id IS NOT DISTINCT FROM expected.client_user_id
    AND projects.developer_user_id IS NOT DISTINCT FROM expected.developer_user_id
    AND projects.employer_user_id IS NOT DISTINCT FROM expected.employer_user_id AS identity_matches
FROM (
  VALUES
    (300, 'conc-bd875a51b2af-s11 target', '05656ac1-e0ef-4e59-a6a7-0f4df245d74f'::uuid, '00c13d74-30b6-4380-86f3-e2317e2848c7'::uuid, '92bd21f5-b26c-490d-9d37-460512ec3d8d'::uuid),
    (301, 'conc-bd875a51b2af-s11 unrelated', 'eac94265-3e0c-43ea-95e3-af7a5ffffcb2'::uuid, '00c13d74-30b6-4380-86f3-e2317e2848c7'::uuid, '92bd21f5-b26c-490d-9d37-460512ec3d8d'::uuid)
) AS expected(project_id, name, client_user_id, developer_user_id, employer_user_id)
LEFT JOIN public.projects AS projects
  ON projects.id = expected.project_id
ORDER BY expected.project_id;

SELECT
  '06_actual_tasks'::text AS inspection_section,
  tasks.id,
  tasks.title,
  tasks.project_id,
  tasks.assignee_user_id
FROM public.tasks AS tasks
ORDER BY tasks.project_id, tasks.id;

SELECT
  '06_task_match'::text AS inspection_section,
  expected.task_id,
  expected.title,
  expected.project_id,
  expected.assignee_user_id,
  tasks.id IS NOT NULL AS id_present,
  tasks.title IS NOT DISTINCT FROM expected.title AS title_matches,
  tasks.project_id IS NOT DISTINCT FROM expected.project_id AS project_matches,
  tasks.assignee_user_id IS NOT DISTINCT FROM expected.assignee_user_id AS assignee_matches,
  tasks.id IS NOT NULL
    AND tasks.title IS NOT DISTINCT FROM expected.title
    AND tasks.project_id IS NOT DISTINCT FROM expected.project_id
    AND tasks.assignee_user_id IS NOT DISTINCT FROM expected.assignee_user_id AS identity_matches
FROM (
  VALUES
    ('7409890a-9ebb-4914-963f-605763401d6f'::uuid, 'conc-bd875a51b2af-s11 task', 300, '00c13d74-30b6-4380-86f3-e2317e2848c7'::uuid),
    ('2704c7c8-f080-42b3-a41b-cc7aaf58e558'::uuid, 'conc-bd875a51b2af-s11 unrelated task', 301, 'eac94265-3e0c-43ea-95e3-af7a5ffffcb2'::uuid)
) AS expected(task_id, title, project_id, assignee_user_id)
LEFT JOIN public.tasks AS tasks
  ON tasks.id = expected.task_id
ORDER BY expected.project_id;

-- 7. Grants and assignments in the final committed scenario 11 state.
SELECT
  '07_actual_grants'::text AS inspection_section,
  access_grants.id AS grant_id,
  access_grants.user_id,
  access_grants.resource,
  access_grants.record_id
FROM public.access_grants AS access_grants
ORDER BY access_grants.record_id, access_grants.user_id, access_grants.id;

SELECT
  '07_grant_match'::text AS inspection_section,
  expected.user_id,
  expected.resource,
  expected.record_id,
  access_grants.id AS live_grant_id,
  access_grants.id IS NOT NULL AS identity_matches
FROM (
  VALUES
    ('00c13d74-30b6-4380-86f3-e2317e2848c7'::uuid, 'projects', '300'),
    ('05656ac1-e0ef-4e59-a6a7-0f4df245d74f'::uuid, 'projects', '300'),
    ('eac94265-3e0c-43ea-95e3-af7a5ffffcb2'::uuid, 'projects', '301')
) AS expected(user_id, resource, record_id)
LEFT JOIN public.access_grants AS access_grants
  ON access_grants.user_id = expected.user_id
 AND access_grants.resource = expected.resource
 AND btrim(access_grants.record_id) = expected.record_id
ORDER BY expected.record_id, expected.user_id;

SELECT
  '07_actual_assignments'::text AS inspection_section,
  project_assignments.id AS assignment_id,
  project_assignments.project_id,
  project_assignments.user_id,
  project_assignments.project_role
FROM public.project_assignments AS project_assignments
ORDER BY project_assignments.project_id, project_assignments.user_id, project_assignments.id;

SELECT
  '07_assignment_match'::text AS inspection_section,
  expected.project_id,
  expected.user_id,
  project_assignments.id AS live_assignment_id,
  project_assignments.id IS NOT NULL AS identity_matches
FROM (
  VALUES
    (300, '00c13d74-30b6-4380-86f3-e2317e2848c7'::uuid),
    (301, 'eac94265-3e0c-43ea-95e3-af7a5ffffcb2'::uuid)
) AS expected(project_id, user_id)
LEFT JOIN public.project_assignments AS project_assignments
  ON project_assignments.project_id = expected.project_id
 AND project_assignments.user_id = expected.user_id
ORDER BY expected.project_id, expected.user_id;

-- 8. Unexpected application records, identified row by row.
SELECT
  '08_unexpected_auth_users'::text AS inspection_section,
  users.id,
  users.email
FROM auth.users AS users
WHERE users.id NOT IN (
  '4f429163-4616-43fa-ab92-80f7fe2807db'::uuid,
  '76552fd9-3514-4c6b-8d49-9e6cd365a6d2'::uuid,
  '05656ac1-e0ef-4e59-a6a7-0f4df245d74f'::uuid,
  'eac94265-3e0c-43ea-95e3-af7a5ffffcb2'::uuid,
  '00c13d74-30b6-4380-86f3-e2317e2848c7'::uuid,
  '92bd21f5-b26c-490d-9d37-460512ec3d8d'::uuid
)
ORDER BY users.id;

SELECT
  '08_unexpected_profiles'::text AS inspection_section,
  profiles.id,
  profiles.email,
  profiles.role,
  profiles.status
FROM public.profiles AS profiles
WHERE profiles.id NOT IN (
  '4f429163-4616-43fa-ab92-80f7fe2807db'::uuid,
  '76552fd9-3514-4c6b-8d49-9e6cd365a6d2'::uuid,
  '05656ac1-e0ef-4e59-a6a7-0f4df245d74f'::uuid,
  'eac94265-3e0c-43ea-95e3-af7a5ffffcb2'::uuid,
  '00c13d74-30b6-4380-86f3-e2317e2848c7'::uuid,
  '92bd21f5-b26c-490d-9d37-460512ec3d8d'::uuid
)
ORDER BY profiles.id;

SELECT
  '08_unexpected_clients'::text AS inspection_section,
  clients.id,
  clients.user_id,
  clients.company_name
FROM public.clients AS clients
WHERE clients.user_id NOT IN (
  '76552fd9-3514-4c6b-8d49-9e6cd365a6d2'::uuid,
  '05656ac1-e0ef-4e59-a6a7-0f4df245d74f'::uuid,
  'eac94265-3e0c-43ea-95e3-af7a5ffffcb2'::uuid
)
ORDER BY clients.user_id;

SELECT
  '08_unexpected_employees'::text AS inspection_section,
  employees.id,
  employees.user_id,
  employees.employee_code
FROM public.employees AS employees
WHERE employees.user_id IS DISTINCT FROM '00c13d74-30b6-4380-86f3-e2317e2848c7'::uuid
ORDER BY employees.user_id;

SELECT
  '08_unexpected_employers'::text AS inspection_section,
  employers.id,
  employers.user_id,
  employers.company_name
FROM public.employers AS employers
WHERE employers.user_id IS DISTINCT FROM '92bd21f5-b26c-490d-9d37-460512ec3d8d'::uuid
ORDER BY employers.user_id;

SELECT
  '08_unexpected_leads'::text AS inspection_section,
  leads.id,
  leads.name,
  leads.status
FROM public.leads AS leads
WHERE leads.id IS DISTINCT FROM 66
ORDER BY leads.id;

SELECT
  '08_unexpected_projects'::text AS inspection_section,
  projects.id,
  projects.name,
  projects.client_user_id
FROM public.projects AS projects
WHERE projects.id NOT IN (300, 301)
ORDER BY projects.id;

SELECT
  '08_unexpected_tasks'::text AS inspection_section,
  tasks.id,
  tasks.title,
  tasks.project_id,
  tasks.assignee_user_id
FROM public.tasks AS tasks
WHERE tasks.id NOT IN (
  '7409890a-9ebb-4914-963f-605763401d6f'::uuid,
  '2704c7c8-f080-42b3-a41b-cc7aaf58e558'::uuid
)
ORDER BY tasks.id;

SELECT
  '08_unexpected_grants'::text AS inspection_section,
  access_grants.id,
  access_grants.user_id,
  access_grants.resource,
  access_grants.record_id
FROM public.access_grants AS access_grants
WHERE NOT EXISTS (
  SELECT 1
  FROM (
    VALUES
      ('00c13d74-30b6-4380-86f3-e2317e2848c7'::uuid, 'projects', '300'),
      ('05656ac1-e0ef-4e59-a6a7-0f4df245d74f'::uuid, 'projects', '300'),
      ('eac94265-3e0c-43ea-95e3-af7a5ffffcb2'::uuid, 'projects', '301')
  ) AS expected(user_id, resource, record_id)
  WHERE expected.user_id = access_grants.user_id
    AND expected.resource = access_grants.resource
    AND expected.record_id = btrim(access_grants.record_id)
)
ORDER BY access_grants.record_id, access_grants.user_id;

SELECT
  '08_unexpected_assignments'::text AS inspection_section,
  project_assignments.id,
  project_assignments.project_id,
  project_assignments.user_id
FROM public.project_assignments AS project_assignments
WHERE NOT EXISTS (
  SELECT 1
  FROM (
    VALUES
      (300, '00c13d74-30b6-4380-86f3-e2317e2848c7'::uuid),
      (301, 'eac94265-3e0c-43ea-95e3-af7a5ffffcb2'::uuid)
  ) AS expected(project_id, user_id)
  WHERE expected.project_id = project_assignments.project_id
    AND expected.user_id = project_assignments.user_id
)
ORDER BY project_assignments.project_id, project_assignments.user_id;

SELECT
  '08_unexpected_project_messages'::text AS inspection_section,
  count(*) AS row_count
FROM public.project_messages;

SELECT
  '08_unexpected_project_milestones'::text AS inspection_section,
  count(*) AS row_count
FROM public.project_milestones;

SELECT
  '08_unexpected_project_updates'::text AS inspection_section,
  count(*) AS row_count
FROM public.project_updates;

SELECT
  '08_unexpected_storage_objects'::text AS inspection_section,
  count(*) AS row_count
FROM storage.objects;

-- 9. Dependent tables used by the relationship harness cleanup safeguards.
SELECT
  '09_dependent_table_counts'::text AS inspection_section,
  dependent.table_name,
  dependent.row_count
FROM (
  SELECT 'auth.identities'::text AS table_name, (SELECT count(*) FROM auth.identities) AS row_count
  UNION ALL SELECT 'auth.mfa_amr_claims', (SELECT count(*) FROM auth.mfa_amr_claims)
  UNION ALL SELECT 'auth.mfa_challenges', (SELECT count(*) FROM auth.mfa_challenges)
  UNION ALL SELECT 'auth.mfa_factors', (SELECT count(*) FROM auth.mfa_factors)
  UNION ALL SELECT 'auth.mfa_recovery_code_sets', (SELECT count(*) FROM auth.mfa_recovery_code_sets)
  UNION ALL SELECT 'auth.mfa_recovery_codes', (SELECT count(*) FROM auth.mfa_recovery_codes)
  UNION ALL SELECT 'auth.oauth_authorizations', (SELECT count(*) FROM auth.oauth_authorizations)
  UNION ALL SELECT 'auth.oauth_consents', (SELECT count(*) FROM auth.oauth_consents)
  UNION ALL SELECT 'auth.one_time_tokens', (SELECT count(*) FROM auth.one_time_tokens)
  UNION ALL SELECT 'auth.refresh_tokens', (SELECT count(*) FROM auth.refresh_tokens)
  UNION ALL SELECT 'auth.scim_users', (SELECT count(*) FROM auth.scim_users)
  UNION ALL SELECT 'auth.sessions', (SELECT count(*) FROM auth.sessions)
  UNION ALL SELECT 'auth.webauthn_challenges', (SELECT count(*) FROM auth.webauthn_challenges)
  UNION ALL SELECT 'auth.webauthn_credentials', (SELECT count(*) FROM auth.webauthn_credentials)
  UNION ALL SELECT 'public.email_outbox', (SELECT count(*) FROM public.email_outbox)
  UNION ALL SELECT 'public.expenses', (SELECT count(*) FROM public.expenses)
  UNION ALL SELECT 'public.invoice_items', (SELECT count(*) FROM public.invoice_items)
  UNION ALL SELECT 'public.invoice_payments', (SELECT count(*) FROM public.invoice_payments)
  UNION ALL SELECT 'public.invoices', (SELECT count(*) FROM public.invoices)
  UNION ALL SELECT 'public.notification_email_status', (SELECT count(*) FROM public.notification_email_status)
  UNION ALL SELECT 'public.notifications', (SELECT count(*) FROM public.notifications)
  UNION ALL SELECT 'public.payments', (SELECT count(*) FROM public.payments)
  UNION ALL SELECT 'public.project_github_activity', (SELECT count(*) FROM public.project_github_activity)
  UNION ALL SELECT 'public.project_github_connections', (SELECT count(*) FROM public.project_github_connections)
  UNION ALL SELECT 'public.project_message_reads', (SELECT count(*) FROM public.project_message_reads)
  UNION ALL SELECT 'public.salary_records', (SELECT count(*) FROM public.salary_records)
  UNION ALL SELECT 'public.task_updates', (SELECT count(*) FROM public.task_updates)
) AS dependent
ORDER BY dependent.table_name;

-- 10. Orphan grants and assignments.
SELECT
  '10_orphan_grants'::text AS inspection_section,
  access_grants.id,
  access_grants.user_id,
  access_grants.resource,
  access_grants.record_id,
  NOT EXISTS (
    SELECT 1 FROM auth.users AS users WHERE users.id = access_grants.user_id
  ) AS missing_auth_user,
  NOT EXISTS (
    SELECT 1 FROM public.profiles AS profiles WHERE profiles.id = access_grants.user_id
  ) AS missing_profile,
  access_grants.resource = 'projects'
    AND NOT EXISTS (
      SELECT 1
      FROM public.projects AS projects
      WHERE projects.id::text = btrim(access_grants.record_id)
    ) AS missing_project
FROM public.access_grants AS access_grants
WHERE NOT EXISTS (
    SELECT 1 FROM auth.users AS users WHERE users.id = access_grants.user_id
  )
  OR NOT EXISTS (
    SELECT 1 FROM public.profiles AS profiles WHERE profiles.id = access_grants.user_id
  )
  OR (
    access_grants.resource = 'projects'
    AND NOT EXISTS (
      SELECT 1
      FROM public.projects AS projects
      WHERE projects.id::text = btrim(access_grants.record_id)
    )
  )
ORDER BY access_grants.record_id, access_grants.user_id;

SELECT
  '10_orphan_assignments'::text AS inspection_section,
  project_assignments.id,
  project_assignments.project_id,
  project_assignments.user_id,
  NOT EXISTS (
    SELECT 1 FROM public.projects AS projects WHERE projects.id = project_assignments.project_id
  ) AS missing_project,
  NOT EXISTS (
    SELECT 1 FROM public.profiles AS profiles WHERE profiles.id = project_assignments.user_id
  ) AS missing_profile
FROM public.project_assignments AS project_assignments
WHERE NOT EXISTS (
    SELECT 1 FROM public.projects AS projects WHERE projects.id = project_assignments.project_id
  )
  OR NOT EXISTS (
    SELECT 1 FROM public.profiles AS profiles WHERE profiles.id = project_assignments.user_id
  )
ORDER BY project_assignments.project_id, project_assignments.user_id;

-- 11. Private project-files bucket.
SELECT
  '11_project_files_bucket'::text AS inspection_section,
  buckets.id,
  buckets.name,
  buckets.public,
  buckets.id = 'project-files' AND buckets.public IS FALSE AS private_project_files_intact
FROM storage.buckets AS buckets
WHERE buckets.id = 'project-files';

SELECT
  '11_project_files_bucket_present'::text AS inspection_section,
  EXISTS (
    SELECT 1
    FROM storage.buckets AS buckets
    WHERE buckets.id = 'project-files'
      AND buckets.public IS FALSE
  ) AS private_project_files_intact;

-- 12. Unexpected active transactions and leftover harness sessions.
SELECT
  '12_active_transactions'::text AS inspection_section,
  activity.pid,
  activity.usename,
  activity.application_name,
  activity.state,
  activity.xact_start IS NOT NULL AS has_open_transaction
FROM pg_catalog.pg_stat_activity AS activity
WHERE activity.datname = current_database()
  AND activity.pid <> pg_catalog.pg_backend_pid()
  AND activity.xact_start IS NOT NULL
ORDER BY activity.pid;

SELECT
  '12_harness_sessions'::text AS inspection_section,
  activity.pid,
  activity.usename,
  activity.application_name,
  activity.state,
  activity.xact_start IS NOT NULL AS has_open_transaction
FROM pg_catalog.pg_stat_activity AS activity
WHERE activity.datname = current_database()
  AND activity.pid <> pg_catalog.pg_backend_pid()
  AND (
    activity.application_name LIKE 'crm_concurrency_%'
    OR activity.application_name LIKE 'crm_profile_grant_%'
  )
ORDER BY activity.pid;

-- 13. Final readiness classification. This does not authorize deletion.
SELECT
  '13_readiness_classification'::text AS inspection_section,
  classified.readiness,
  classified.evidence_complete,
  classified.fixture_mismatch,
  classified.unexpected_records,
  classified.active_transactions,
  classified.recovery_authorized
FROM (
  SELECT
    evidence.evidence_complete,
    mismatch.fixture_mismatch,
    unexpected.unexpected_records,
    active.active_transactions,
    false AS recovery_authorized,
    CASE
      WHEN evidence.evidence_complete IS NOT TRUE THEN 'BLOCKED_BY_INCOMPLETE_EVIDENCE'
      WHEN active.active_transactions THEN 'BLOCKED_BY_ACTIVE_TRANSACTIONS'
      WHEN unexpected.unexpected_records THEN 'BLOCKED_BY_UNEXPECTED_RECORDS'
      WHEN mismatch.fixture_mismatch THEN 'BLOCKED_BY_FIXTURE_MISMATCH'
      ELSE 'READY_FOR_SCOPED_RECOVERY'
    END AS readiness
  FROM (
    SELECT
      (
        SELECT count(*) = 6
        FROM (
          VALUES
            ('4f429163-4616-43fa-ab92-80f7fe2807db'::uuid),
            ('76552fd9-3514-4c6b-8d49-9e6cd365a6d2'::uuid),
            ('05656ac1-e0ef-4e59-a6a7-0f4df245d74f'::uuid),
            ('eac94265-3e0c-43ea-95e3-af7a5ffffcb2'::uuid),
            ('00c13d74-30b6-4380-86f3-e2317e2848c7'::uuid),
            ('92bd21f5-b26c-490d-9d37-460512ec3d8d'::uuid)
        ) AS expected(user_id)
      )
      AND 66 IS NOT NULL
      AND 300 IS NOT NULL
      AND 301 IS NOT NULL
      AND '7409890a-9ebb-4914-963f-605763401d6f'::uuid IS NOT NULL
      AND '2704c7c8-f080-42b3-a41b-cc7aaf58e558'::uuid IS NOT NULL
      AS evidence_complete
  ) AS evidence
  CROSS JOIN (
    SELECT
      EXISTS (
        SELECT 1
        FROM pg_catalog.pg_stat_activity AS activity
        WHERE activity.datname = current_database()
          AND activity.pid <> pg_catalog.pg_backend_pid()
          AND activity.xact_start IS NOT NULL
      )
      OR EXISTS (
        SELECT 1
        FROM pg_catalog.pg_stat_activity AS activity
        WHERE activity.datname = current_database()
          AND activity.pid <> pg_catalog.pg_backend_pid()
          AND (
            activity.application_name LIKE 'crm_concurrency_%'
            OR activity.application_name LIKE 'crm_profile_grant_%'
          )
      ) AS active_transactions
  ) AS active
  CROSS JOIN (
    SELECT
      EXISTS (
        SELECT 1
        FROM auth.users AS users
        WHERE users.id NOT IN (
          '4f429163-4616-43fa-ab92-80f7fe2807db'::uuid,
          '76552fd9-3514-4c6b-8d49-9e6cd365a6d2'::uuid,
          '05656ac1-e0ef-4e59-a6a7-0f4df245d74f'::uuid,
          'eac94265-3e0c-43ea-95e3-af7a5ffffcb2'::uuid,
          '00c13d74-30b6-4380-86f3-e2317e2848c7'::uuid,
          '92bd21f5-b26c-490d-9d37-460512ec3d8d'::uuid
        )
      )
      OR EXISTS (
        SELECT 1
        FROM public.profiles AS profiles
        WHERE profiles.id NOT IN (
          '4f429163-4616-43fa-ab92-80f7fe2807db'::uuid,
          '76552fd9-3514-4c6b-8d49-9e6cd365a6d2'::uuid,
          '05656ac1-e0ef-4e59-a6a7-0f4df245d74f'::uuid,
          'eac94265-3e0c-43ea-95e3-af7a5ffffcb2'::uuid,
          '00c13d74-30b6-4380-86f3-e2317e2848c7'::uuid,
          '92bd21f5-b26c-490d-9d37-460512ec3d8d'::uuid
        )
      )
      OR EXISTS (
        SELECT 1
        FROM public.clients AS clients
        WHERE clients.user_id NOT IN (
          '76552fd9-3514-4c6b-8d49-9e6cd365a6d2'::uuid,
          '05656ac1-e0ef-4e59-a6a7-0f4df245d74f'::uuid,
          'eac94265-3e0c-43ea-95e3-af7a5ffffcb2'::uuid
        )
      )
      OR EXISTS (
        SELECT 1
        FROM public.employees AS employees
        WHERE employees.user_id IS DISTINCT FROM '00c13d74-30b6-4380-86f3-e2317e2848c7'::uuid
      )
      OR EXISTS (
        SELECT 1
        FROM public.employers AS employers
        WHERE employers.user_id IS DISTINCT FROM '92bd21f5-b26c-490d-9d37-460512ec3d8d'::uuid
      )
      OR EXISTS (
        SELECT 1 FROM public.leads AS leads WHERE leads.id IS DISTINCT FROM 66
      )
      OR EXISTS (
        SELECT 1 FROM public.projects AS projects WHERE projects.id NOT IN (300, 301)
      )
      OR EXISTS (
        SELECT 1
        FROM public.tasks AS tasks
        WHERE tasks.id NOT IN (
          '7409890a-9ebb-4914-963f-605763401d6f'::uuid,
          '2704c7c8-f080-42b3-a41b-cc7aaf58e558'::uuid
        )
      )
      OR EXISTS (
        SELECT 1
        FROM public.access_grants AS access_grants
        WHERE NOT EXISTS (
          SELECT 1
          FROM (
            VALUES
              ('00c13d74-30b6-4380-86f3-e2317e2848c7'::uuid, 'projects', '300'),
              ('05656ac1-e0ef-4e59-a6a7-0f4df245d74f'::uuid, 'projects', '300'),
              ('eac94265-3e0c-43ea-95e3-af7a5ffffcb2'::uuid, 'projects', '301')
          ) AS expected(user_id, resource, record_id)
          WHERE expected.user_id = access_grants.user_id
            AND expected.resource = access_grants.resource
            AND expected.record_id = btrim(access_grants.record_id)
        )
      )
      OR EXISTS (
        SELECT 1
        FROM public.project_assignments AS project_assignments
        WHERE NOT EXISTS (
          SELECT 1
          FROM (
            VALUES
              (300, '00c13d74-30b6-4380-86f3-e2317e2848c7'::uuid),
              (301, 'eac94265-3e0c-43ea-95e3-af7a5ffffcb2'::uuid)
          ) AS expected(project_id, user_id)
          WHERE expected.project_id = project_assignments.project_id
            AND expected.user_id = project_assignments.user_id
        )
      )
      OR EXISTS (SELECT 1 FROM public.project_messages)
      OR EXISTS (SELECT 1 FROM public.project_milestones)
      OR EXISTS (SELECT 1 FROM public.project_updates)
      OR EXISTS (SELECT 1 FROM storage.objects)
      OR EXISTS (SELECT 1 FROM auth.identities)
      OR EXISTS (SELECT 1 FROM auth.mfa_amr_claims)
      OR EXISTS (SELECT 1 FROM auth.mfa_challenges)
      OR EXISTS (SELECT 1 FROM auth.mfa_factors)
      OR EXISTS (SELECT 1 FROM auth.mfa_recovery_code_sets)
      OR EXISTS (SELECT 1 FROM auth.mfa_recovery_codes)
      OR EXISTS (SELECT 1 FROM auth.oauth_authorizations)
      OR EXISTS (SELECT 1 FROM auth.oauth_consents)
      OR EXISTS (SELECT 1 FROM auth.one_time_tokens)
      OR EXISTS (SELECT 1 FROM auth.refresh_tokens)
      OR EXISTS (SELECT 1 FROM auth.scim_users)
      OR EXISTS (SELECT 1 FROM auth.sessions)
      OR EXISTS (SELECT 1 FROM auth.webauthn_challenges)
      OR EXISTS (SELECT 1 FROM auth.webauthn_credentials)
      OR EXISTS (SELECT 1 FROM public.email_outbox)
      OR EXISTS (SELECT 1 FROM public.expenses)
      OR EXISTS (SELECT 1 FROM public.invoice_items)
      OR EXISTS (SELECT 1 FROM public.invoice_payments)
      OR EXISTS (SELECT 1 FROM public.invoices)
      OR EXISTS (SELECT 1 FROM public.notification_email_status)
      OR EXISTS (SELECT 1 FROM public.notifications)
      OR EXISTS (SELECT 1 FROM public.payments)
      OR EXISTS (SELECT 1 FROM public.project_github_activity)
      OR EXISTS (SELECT 1 FROM public.project_github_connections)
      OR EXISTS (SELECT 1 FROM public.project_message_reads)
      OR EXISTS (SELECT 1 FROM public.salary_records)
      OR EXISTS (SELECT 1 FROM public.task_updates)
      OR EXISTS (
        SELECT 1
        FROM public.access_grants AS access_grants
        WHERE NOT EXISTS (
            SELECT 1 FROM auth.users AS users WHERE users.id = access_grants.user_id
          )
          OR NOT EXISTS (
            SELECT 1 FROM public.profiles AS profiles WHERE profiles.id = access_grants.user_id
          )
          OR (
            access_grants.resource = 'projects'
            AND NOT EXISTS (
              SELECT 1
              FROM public.projects AS projects
              WHERE projects.id::text = btrim(access_grants.record_id)
            )
          )
      )
      OR EXISTS (
        SELECT 1
        FROM public.project_assignments AS project_assignments
        WHERE NOT EXISTS (
            SELECT 1 FROM public.projects AS projects WHERE projects.id = project_assignments.project_id
          )
          OR NOT EXISTS (
            SELECT 1 FROM public.profiles AS profiles WHERE profiles.id = project_assignments.user_id
          )
      )
      OR NOT EXISTS (
        SELECT 1
        FROM storage.buckets AS buckets
        WHERE buckets.id = 'project-files'
          AND buckets.public IS FALSE
      ) AS unexpected_records
  ) AS unexpected
  CROSS JOIN (
    SELECT
      (SELECT count(*) FROM auth.users) IS DISTINCT FROM 6
      OR (SELECT count(*) FROM public.profiles) IS DISTINCT FROM 6
      OR (SELECT count(*) FROM public.clients) IS DISTINCT FROM 3
      OR (SELECT count(*) FROM public.employees) IS DISTINCT FROM 1
      OR (SELECT count(*) FROM public.employers) IS DISTINCT FROM 1
      OR (SELECT count(*) FROM public.leads) IS DISTINCT FROM 1
      OR (SELECT count(*) FROM public.projects) IS DISTINCT FROM 2
      OR (SELECT count(*) FROM public.tasks) IS DISTINCT FROM 2
      OR (SELECT count(*) FROM public.access_grants) IS DISTINCT FROM 3
      OR (SELECT count(*) FROM public.project_assignments) IS DISTINCT FROM 2
      OR EXISTS (
        SELECT 1
        FROM (
          VALUES
            ('4f429163-4616-43fa-ab92-80f7fe2807db'::uuid, 'conc-bd875a51b2af-s11-admin@example.invalid'),
            ('76552fd9-3514-4c6b-8d49-9e6cd365a6d2'::uuid, 'conc-bd875a51b2af-s11-client-a@example.invalid'),
            ('05656ac1-e0ef-4e59-a6a7-0f4df245d74f'::uuid, 'conc-bd875a51b2af-s11-client-b@example.invalid'),
            ('eac94265-3e0c-43ea-95e3-af7a5ffffcb2'::uuid, 'conc-bd875a51b2af-s11-client-c@example.invalid'),
            ('00c13d74-30b6-4380-86f3-e2317e2848c7'::uuid, 'conc-bd875a51b2af-s11-developer@example.invalid'),
            ('92bd21f5-b26c-490d-9d37-460512ec3d8d'::uuid, 'conc-bd875a51b2af-s11-employer@example.invalid')
        ) AS expected(user_id, email)
        WHERE NOT EXISTS (
          SELECT 1
          FROM auth.users AS users
          WHERE users.id = expected.user_id
            AND users.email IS NOT DISTINCT FROM expected.email
        )
      )
      OR EXISTS (
        SELECT 1
        FROM (
          VALUES
            ('4f429163-4616-43fa-ab92-80f7fe2807db'::uuid, 'conc-bd875a51b2af-s11-admin@example.invalid', 'Concurrency admin', 'admin', 'active'),
            ('76552fd9-3514-4c6b-8d49-9e6cd365a6d2'::uuid, 'conc-bd875a51b2af-s11-client-a@example.invalid', 'Concurrency client-a', 'client', 'active'),
            ('05656ac1-e0ef-4e59-a6a7-0f4df245d74f'::uuid, 'conc-bd875a51b2af-s11-client-b@example.invalid', 'Concurrency client-b', 'client', 'active'),
            ('eac94265-3e0c-43ea-95e3-af7a5ffffcb2'::uuid, 'conc-bd875a51b2af-s11-client-c@example.invalid', 'Concurrency client-c', 'client', 'active'),
            ('00c13d74-30b6-4380-86f3-e2317e2848c7'::uuid, 'conc-bd875a51b2af-s11-developer@example.invalid', 'Concurrency developer', 'developer', 'active'),
            ('92bd21f5-b26c-490d-9d37-460512ec3d8d'::uuid, 'conc-bd875a51b2af-s11-employer@example.invalid', 'Concurrency employer', 'employer', 'active')
        ) AS expected(user_id, email, full_name, role, status)
        WHERE NOT EXISTS (
          SELECT 1
          FROM public.profiles AS profiles
          WHERE profiles.id = expected.user_id
            AND profiles.email IS NOT DISTINCT FROM expected.email
            AND profiles.full_name IS NOT DISTINCT FROM expected.full_name
            AND profiles.role IS NOT DISTINCT FROM expected.role
            AND profiles.status IS NOT DISTINCT FROM expected.status
        )
      )
      OR EXISTS (
        SELECT 1
        FROM (
          VALUES
            ('76552fd9-3514-4c6b-8d49-9e6cd365a6d2'::uuid, 'conc-bd875a51b2af-s11 A'),
            ('05656ac1-e0ef-4e59-a6a7-0f4df245d74f'::uuid, 'conc-bd875a51b2af-s11 B'),
            ('eac94265-3e0c-43ea-95e3-af7a5ffffcb2'::uuid, 'conc-bd875a51b2af-s11 C')
        ) AS expected(user_id, company_name)
        WHERE NOT EXISTS (
          SELECT 1
          FROM public.clients AS clients
          WHERE clients.user_id = expected.user_id
            AND clients.company_name IS NOT DISTINCT FROM expected.company_name
        )
      )
      OR NOT EXISTS (
        SELECT 1
        FROM public.employees AS employees
        WHERE employees.user_id = '00c13d74-30b6-4380-86f3-e2317e2848c7'::uuid
          AND employees.employee_code IS NOT DISTINCT FROM 'CD-bd875a5111'
      )
      OR NOT EXISTS (
        SELECT 1
        FROM public.employers AS employers
        WHERE employers.user_id = '92bd21f5-b26c-490d-9d37-460512ec3d8d'::uuid
          AND employers.company_name IS NOT DISTINCT FROM 'conc-bd875a51b2af-s11 employer'
      )
      OR NOT EXISTS (
        SELECT 1
        FROM public.leads AS leads
        WHERE leads.id = 66
          AND leads.name IS NOT DISTINCT FROM 'conc-bd875a51b2af-s11 lead'
          AND leads.status IS NOT DISTINCT FROM 'new'
      )
      OR EXISTS (
        SELECT 1
        FROM (
          VALUES
            (300, 'conc-bd875a51b2af-s11 target', '05656ac1-e0ef-4e59-a6a7-0f4df245d74f'::uuid, '00c13d74-30b6-4380-86f3-e2317e2848c7'::uuid, '92bd21f5-b26c-490d-9d37-460512ec3d8d'::uuid),
            (301, 'conc-bd875a51b2af-s11 unrelated', 'eac94265-3e0c-43ea-95e3-af7a5ffffcb2'::uuid, '00c13d74-30b6-4380-86f3-e2317e2848c7'::uuid, '92bd21f5-b26c-490d-9d37-460512ec3d8d'::uuid)
        ) AS expected(project_id, name, client_user_id, developer_user_id, employer_user_id)
        WHERE NOT EXISTS (
          SELECT 1
          FROM public.projects AS projects
          WHERE projects.id = expected.project_id
            AND projects.lead_id IS NOT DISTINCT FROM 66
            AND projects.name IS NOT DISTINCT FROM expected.name
            AND projects.budget IS NOT DISTINCT FROM 1
            AND projects.status IS NOT DISTINCT FROM 'pending'
            AND projects.client_user_id IS NOT DISTINCT FROM expected.client_user_id
            AND projects.developer_user_id IS NOT DISTINCT FROM expected.developer_user_id
            AND projects.employer_user_id IS NOT DISTINCT FROM expected.employer_user_id
        )
      )
      OR EXISTS (
        SELECT 1
        FROM (
          VALUES
            ('7409890a-9ebb-4914-963f-605763401d6f'::uuid, 'conc-bd875a51b2af-s11 task', 300, '00c13d74-30b6-4380-86f3-e2317e2848c7'::uuid),
            ('2704c7c8-f080-42b3-a41b-cc7aaf58e558'::uuid, 'conc-bd875a51b2af-s11 unrelated task', 301, 'eac94265-3e0c-43ea-95e3-af7a5ffffcb2'::uuid)
        ) AS expected(task_id, title, project_id, assignee_user_id)
        WHERE NOT EXISTS (
          SELECT 1
          FROM public.tasks AS tasks
          WHERE tasks.id = expected.task_id
            AND tasks.title IS NOT DISTINCT FROM expected.title
            AND tasks.project_id IS NOT DISTINCT FROM expected.project_id
            AND tasks.assignee_user_id IS NOT DISTINCT FROM expected.assignee_user_id
        )
      )
      OR EXISTS (
        SELECT 1
        FROM (
          VALUES
            ('00c13d74-30b6-4380-86f3-e2317e2848c7'::uuid, 'projects', '300'),
            ('05656ac1-e0ef-4e59-a6a7-0f4df245d74f'::uuid, 'projects', '300'),
            ('eac94265-3e0c-43ea-95e3-af7a5ffffcb2'::uuid, 'projects', '301')
        ) AS expected(user_id, resource, record_id)
        WHERE NOT EXISTS (
          SELECT 1
          FROM public.access_grants AS access_grants
          WHERE access_grants.user_id = expected.user_id
            AND access_grants.resource = expected.resource
            AND btrim(access_grants.record_id) = expected.record_id
        )
      )
      OR EXISTS (
        SELECT 1
        FROM (
          VALUES
            (300, '00c13d74-30b6-4380-86f3-e2317e2848c7'::uuid),
            (301, 'eac94265-3e0c-43ea-95e3-af7a5ffffcb2'::uuid)
        ) AS expected(project_id, user_id)
        WHERE NOT EXISTS (
          SELECT 1
          FROM public.project_assignments AS project_assignments
          WHERE project_assignments.project_id = expected.project_id
            AND project_assignments.user_id = expected.user_id
        )
      )
      OR EXISTS (
        SELECT 1
        FROM auth.users AS users
        WHERE users.email IS NULL
          OR users.email NOT LIKE 'conc-bd875a51b2af-s11-%@example.invalid'
      )
      OR EXISTS (
        SELECT 1
        FROM public.profiles AS profiles
        WHERE profiles.email IS NULL
          OR profiles.email NOT LIKE 'conc-bd875a51b2af-s11-%@example.invalid'
      ) AS fixture_mismatch
  ) AS mismatch
) AS classified;

ROLLBACK;
