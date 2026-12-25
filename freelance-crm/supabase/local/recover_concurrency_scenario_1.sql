BEGIN;

DO $recover_identity$
BEGIN
  IF current_database() IS DISTINCT FROM 'freelance_crm_concurrency_test' THEN
    RAISE EXCEPTION 'Recovery refused: current_database() is %', current_database();
  END IF;
  IF current_user IS DISTINCT FROM 'postgres' THEN
    RAISE EXCEPTION 'Recovery refused: current_user is %', current_user;
  END IF;
END
$recover_identity$;

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

LOCK TABLE
  auth.users,
  auth.identities,
  auth.mfa_amr_claims,
  auth.mfa_challenges,
  auth.mfa_factors,
  auth.mfa_recovery_code_sets,
  auth.mfa_recovery_codes,
  auth.oauth_authorizations,
  auth.oauth_consents,
  auth.one_time_tokens,
  auth.refresh_tokens,
  auth.scim_users,
  auth.sessions,
  auth.webauthn_challenges,
  auth.webauthn_credentials,
  public.profiles,
  public.projects,
  public.clients,
  public.employees,
  public.employers,
  public.leads,
  public.tasks,
  public.access_grants,
  public.project_assignments,
  public.project_messages,
  public.project_milestones,
  public.project_updates,
  public.email_outbox,
  public.expenses,
  public.invoice_items,
  public.invoice_payments,
  public.invoices,
  public.notification_email_status,
  public.notifications,
  public.payments,
  public.project_github_activity,
  public.project_github_connections,
  public.project_message_reads,
  public.salary_records,
  public.task_updates,
  storage.objects,
  storage.buckets
IN SHARE ROW EXCLUSIVE MODE;

RESET ROLE;
SELECT set_config('request.jwt.claims', '{}', false);
SELECT set_config('request.jwt.claim.sub', '', false);
SELECT set_config('request.jwt.claim.role', '', false);

DO $recover$
DECLARE
  admin_id uuid := 'a7350df5-094c-4f9e-ab43-350a1f58eb63';
  client_a uuid := 'fd9b2a31-da27-4eb5-b80b-840b5fe6141b';
  client_b uuid := '64144563-e1ed-4645-975c-5ac0ce182ea3';
  client_c uuid := 'df1199d8-f506-4d46-8562-08d6a59c4501';
  developer_id uuid := '22b5fb29-c0a4-4c1d-a45a-b4da21edea06';
  employer_id uuid := '3e238f11-1ceb-4f6e-ac06-688425eef966';
  task_id uuid := '3f30487d-5be7-4bc4-823c-2a3872fb94a5';
  unrelated_task_id uuid := '329c941a-d94e-43bd-805f-febd59839ab1';
  caller uuid;
BEGIN
  caller := auth.uid();
  IF caller IS NOT NULL THEN
    RAISE EXCEPTION 'Recovery refused: auth.uid() is not null.';
  END IF;

  IF admin_id IS NULL OR client_a IS NULL OR client_b IS NULL OR client_c IS NULL
    OR developer_id IS NULL OR employer_id IS NULL
    OR task_id IS NULL OR unrelated_task_id IS NULL
  THEN
    RAISE EXCEPTION 'Recovery refused: a fixture identifier is null.';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM pg_stat_activity
    WHERE datname = current_database()
      AND application_name LIKE 'crm_concurrency_%'
      AND pid <> pg_backend_pid()
  ) THEN
    RAISE EXCEPTION 'Recovery refused: a concurrency harness session is still active.';
  END IF;

  IF (SELECT count(*) FROM storage.objects) IS DISTINCT FROM 0 THEN
    RAISE EXCEPTION 'Recovery refused: storage.objects is not empty.';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM storage.buckets WHERE id = 'project-files' AND public IS FALSE
  ) THEN
    RAISE EXCEPTION 'Recovery refused: the private project-files bucket is missing.';
  END IF;

  IF (SELECT count(*) FROM auth.users) IS DISTINCT FROM 6
    OR (SELECT count(*) FROM public.profiles) IS DISTINCT FROM 6
    OR (SELECT count(*) FROM public.projects) IS DISTINCT FROM 2
    OR (SELECT count(*) FROM public.clients) IS DISTINCT FROM 3
    OR (SELECT count(*) FROM public.employees) IS DISTINCT FROM 1
    OR (SELECT count(*) FROM public.employers) IS DISTINCT FROM 1
    OR (SELECT count(*) FROM public.leads) IS DISTINCT FROM 1
    OR (SELECT count(*) FROM public.tasks) IS DISTINCT FROM 2
    OR (SELECT count(*) FROM public.access_grants) IS DISTINCT FROM 3
    OR (SELECT count(*) FROM public.project_assignments) IS DISTINCT FROM 2
    OR (SELECT count(*) FROM public.project_messages) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM public.project_milestones) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM public.project_updates) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM storage.objects) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM auth.identities) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM auth.mfa_amr_claims) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM auth.mfa_challenges) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM auth.mfa_factors) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM auth.mfa_recovery_code_sets) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM auth.mfa_recovery_codes) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM auth.oauth_authorizations) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM auth.oauth_consents) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM auth.one_time_tokens) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM auth.refresh_tokens) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM auth.scim_users) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM auth.sessions) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM auth.webauthn_challenges) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM auth.webauthn_credentials) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM public.email_outbox) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM public.expenses) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM public.invoice_items) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM public.invoice_payments) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM public.invoices) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM public.notification_email_status) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM public.notifications) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM public.payments) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM public.project_github_activity) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM public.project_github_connections) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM public.project_message_reads) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM public.salary_records) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM public.task_updates) IS DISTINCT FROM 0
  THEN
    RAISE EXCEPTION 'Recovery refused: one or more of the 41 inspected tables does not match the expected pre-delete counts.';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM auth.users
    WHERE id = admin_id AND email IS NOT DISTINCT FROM 'conc-f1167346a7ef-s1-admin@example.invalid'
  ) OR NOT EXISTS (
    SELECT 1 FROM auth.users
    WHERE id = client_a AND email IS NOT DISTINCT FROM 'conc-f1167346a7ef-s1-client-a@example.invalid'
  ) OR NOT EXISTS (
    SELECT 1 FROM auth.users
    WHERE id = client_b AND email IS NOT DISTINCT FROM 'conc-f1167346a7ef-s1-client-b@example.invalid'
  ) OR NOT EXISTS (
    SELECT 1 FROM auth.users
    WHERE id = client_c AND email IS NOT DISTINCT FROM 'conc-f1167346a7ef-s1-client-c@example.invalid'
  ) OR NOT EXISTS (
    SELECT 1 FROM auth.users
    WHERE id = developer_id AND email IS NOT DISTINCT FROM 'conc-f1167346a7ef-s1-developer@example.invalid'
  ) OR NOT EXISTS (
    SELECT 1 FROM auth.users
    WHERE id = employer_id AND email IS NOT DISTINCT FROM 'conc-f1167346a7ef-s1-employer@example.invalid'
  ) THEN
    RAISE EXCEPTION 'Recovery refused: synthetic auth users do not match the expected IDs and emails.';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.profiles
    WHERE id = admin_id
      AND email IS NOT DISTINCT FROM 'conc-f1167346a7ef-s1-admin@example.invalid'
      AND full_name IS NOT DISTINCT FROM 'Concurrency admin'
      AND role IS NOT DISTINCT FROM 'admin'
      AND status IS NOT DISTINCT FROM 'active'
  ) OR NOT EXISTS (
    SELECT 1 FROM public.profiles
    WHERE id = client_a
      AND email IS NOT DISTINCT FROM 'conc-f1167346a7ef-s1-client-a@example.invalid'
      AND full_name IS NOT DISTINCT FROM 'Concurrency client-a'
      AND role IS NOT DISTINCT FROM 'client'
      AND status IS NOT DISTINCT FROM 'active'
  ) OR NOT EXISTS (
    SELECT 1 FROM public.profiles
    WHERE id = client_b
      AND email IS NOT DISTINCT FROM 'conc-f1167346a7ef-s1-client-b@example.invalid'
      AND full_name IS NOT DISTINCT FROM 'Concurrency client-b'
      AND role IS NOT DISTINCT FROM 'client'
      AND status IS NOT DISTINCT FROM 'active'
  ) OR NOT EXISTS (
    SELECT 1 FROM public.profiles
    WHERE id = client_c
      AND email IS NOT DISTINCT FROM 'conc-f1167346a7ef-s1-client-c@example.invalid'
      AND full_name IS NOT DISTINCT FROM 'Concurrency client-c'
      AND role IS NOT DISTINCT FROM 'client'
      AND status IS NOT DISTINCT FROM 'active'
  ) OR NOT EXISTS (
    SELECT 1 FROM public.profiles
    WHERE id = developer_id
      AND email IS NOT DISTINCT FROM 'conc-f1167346a7ef-s1-developer@example.invalid'
      AND full_name IS NOT DISTINCT FROM 'Concurrency developer'
      AND role IS NOT DISTINCT FROM 'developer'
      AND status IS NOT DISTINCT FROM 'active'
  ) OR NOT EXISTS (
    SELECT 1 FROM public.profiles
    WHERE id = employer_id
      AND email IS NOT DISTINCT FROM 'conc-f1167346a7ef-s1-employer@example.invalid'
      AND full_name IS NOT DISTINCT FROM 'Concurrency employer'
      AND role IS NOT DISTINCT FROM 'employer'
      AND status IS NOT DISTINCT FROM 'active'
  ) THEN
    RAISE EXCEPTION 'Recovery refused: synthetic profiles do not match the expected fixture rows.';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.clients
    WHERE user_id = client_a AND company_name IS NOT DISTINCT FROM 'conc-f1167346a7ef-s1 A'
  ) OR NOT EXISTS (
    SELECT 1 FROM public.clients
    WHERE user_id = client_b AND company_name IS NOT DISTINCT FROM 'conc-f1167346a7ef-s1 B'
  ) OR NOT EXISTS (
    SELECT 1 FROM public.clients
    WHERE user_id = client_c AND company_name IS NOT DISTINCT FROM 'conc-f1167346a7ef-s1 C'
  ) OR NOT EXISTS (
    SELECT 1 FROM public.employees
    WHERE user_id = developer_id AND employee_code IS NOT DISTINCT FROM 'CD-f11673461'
  ) OR NOT EXISTS (
    SELECT 1 FROM public.employers
    WHERE user_id = employer_id AND company_name IS NOT DISTINCT FROM 'conc-f1167346a7ef-s1 employer'
  ) THEN
    RAISE EXCEPTION 'Recovery refused: satellite records do not match the expected fixture rows.';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.leads
    WHERE id = 7 AND name IS NOT DISTINCT FROM 'conc-f1167346a7ef-s1 lead'
  ) THEN
    RAISE EXCEPTION 'Recovery refused: lead 7 does not match the expected synthetic lead.';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.projects
    WHERE id = 61
      AND lead_id IS NOT DISTINCT FROM 7
      AND name IS NOT DISTINCT FROM 'conc-f1167346a7ef-s1 target'
      AND client_user_id IS NOT DISTINCT FROM client_b
      AND employer_user_id IS NOT DISTINCT FROM employer_id
      AND developer_user_id IS NOT DISTINCT FROM developer_id
  ) OR NOT EXISTS (
    SELECT 1 FROM public.projects
    WHERE id = 62
      AND lead_id IS NOT DISTINCT FROM 7
      AND name IS NOT DISTINCT FROM 'conc-f1167346a7ef-s1 unrelated'
      AND client_user_id IS NOT DISTINCT FROM client_c
      AND employer_user_id IS NOT DISTINCT FROM employer_id
      AND developer_user_id IS NOT DISTINCT FROM developer_id
  ) THEN
    RAISE EXCEPTION 'Recovery refused: projects 61 and 62 do not match the expected fixture rows.';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.tasks
    WHERE id = task_id
      AND title IS NOT DISTINCT FROM 'conc-f1167346a7ef-s1 task'
      AND project_id IS NOT DISTINCT FROM 61
      AND assignee_user_id IS NOT DISTINCT FROM developer_id
  ) OR NOT EXISTS (
    SELECT 1 FROM public.tasks
    WHERE id = unrelated_task_id
      AND title IS NOT DISTINCT FROM 'conc-f1167346a7ef-s1 unrelated task'
      AND project_id IS NOT DISTINCT FROM 62
      AND assignee_user_id IS NOT DISTINCT FROM client_c
  ) THEN
    RAISE EXCEPTION 'Recovery refused: task rows do not match the expected fixture IDs and names.';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.access_grants
    WHERE user_id = client_b AND resource IS NOT DISTINCT FROM 'projects' AND btrim(record_id) IS NOT DISTINCT FROM '61'
  ) OR NOT EXISTS (
    SELECT 1 FROM public.access_grants
    WHERE user_id = developer_id AND resource IS NOT DISTINCT FROM 'projects' AND btrim(record_id) IS NOT DISTINCT FROM '61'
  ) OR NOT EXISTS (
    SELECT 1 FROM public.access_grants
    WHERE user_id = client_c AND resource IS NOT DISTINCT FROM 'projects' AND btrim(record_id) IS NOT DISTINCT FROM '62'
  ) THEN
    RAISE EXCEPTION 'Recovery refused: access grants do not match the expected Scenario 1 remainder.';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.project_assignments
    WHERE project_id = 61 AND user_id = developer_id
  ) OR NOT EXISTS (
    SELECT 1 FROM public.project_assignments
    WHERE project_id = 62 AND user_id = client_c
  ) THEN
    RAISE EXCEPTION 'Recovery refused: project assignments do not match the expected Scenario 1 remainder.';
  END IF;
END
$recover$;

DELETE FROM public.tasks
WHERE id IN (
  '3f30487d-5be7-4bc4-823c-2a3872fb94a5',
  '329c941a-d94e-43bd-805f-febd59839ab1'
);
DELETE FROM public.access_grants
WHERE user_id IN (
  '64144563-e1ed-4645-975c-5ac0ce182ea3',
  '22b5fb29-c0a4-4c1d-a45a-b4da21edea06',
  'df1199d8-f506-4d46-8562-08d6a59c4501'
)
  AND resource = 'projects'
  AND btrim(record_id) IN ('61', '62');
DELETE FROM public.project_assignments
WHERE (project_id = 61 AND user_id = '22b5fb29-c0a4-4c1d-a45a-b4da21edea06')
   OR (project_id = 62 AND user_id = 'df1199d8-f506-4d46-8562-08d6a59c4501');
DELETE FROM public.projects WHERE id IN (61, 62);
DELETE FROM public.leads WHERE id = 7 AND name = 'conc-f1167346a7ef-s1 lead';
DELETE FROM public.clients
WHERE user_id IN (
  'fd9b2a31-da27-4eb5-b80b-840b5fe6141b',
  '64144563-e1ed-4645-975c-5ac0ce182ea3',
  'df1199d8-f506-4d46-8562-08d6a59c4501'
);
DELETE FROM public.employees WHERE user_id = '22b5fb29-c0a4-4c1d-a45a-b4da21edea06';
DELETE FROM public.employers WHERE user_id = '3e238f11-1ceb-4f6e-ac06-688425eef966';
DELETE FROM public.profiles
WHERE id IN (
  'a7350df5-094c-4f9e-ab43-350a1f58eb63',
  'fd9b2a31-da27-4eb5-b80b-840b5fe6141b',
  '64144563-e1ed-4645-975c-5ac0ce182ea3',
  'df1199d8-f506-4d46-8562-08d6a59c4501',
  '22b5fb29-c0a4-4c1d-a45a-b4da21edea06',
  '3e238f11-1ceb-4f6e-ac06-688425eef966'
);
DELETE FROM auth.users
WHERE (id = 'a7350df5-094c-4f9e-ab43-350a1f58eb63' AND email = 'conc-f1167346a7ef-s1-admin@example.invalid')
   OR (id = 'fd9b2a31-da27-4eb5-b80b-840b5fe6141b' AND email = 'conc-f1167346a7ef-s1-client-a@example.invalid')
   OR (id = '64144563-e1ed-4645-975c-5ac0ce182ea3' AND email = 'conc-f1167346a7ef-s1-client-b@example.invalid')
   OR (id = 'df1199d8-f506-4d46-8562-08d6a59c4501' AND email = 'conc-f1167346a7ef-s1-client-c@example.invalid')
   OR (id = '22b5fb29-c0a4-4c1d-a45a-b4da21edea06' AND email = 'conc-f1167346a7ef-s1-developer@example.invalid')
   OR (id = '3e238f11-1ceb-4f6e-ac06-688425eef966' AND email = 'conc-f1167346a7ef-s1-employer@example.invalid');

SET CONSTRAINTS ALL IMMEDIATE;

DO $verify$
BEGIN
  IF (SELECT count(*) FROM auth.users) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM public.profiles) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM public.projects) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM public.clients) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM public.employees) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM public.employers) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM public.leads) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM public.tasks) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM public.access_grants) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM public.project_assignments) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM public.project_messages) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM public.project_milestones) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM public.project_updates) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM storage.objects) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM auth.identities) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM auth.mfa_amr_claims) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM auth.mfa_challenges) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM auth.mfa_factors) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM auth.mfa_recovery_code_sets) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM auth.mfa_recovery_codes) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM auth.oauth_authorizations) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM auth.oauth_consents) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM auth.one_time_tokens) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM auth.refresh_tokens) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM auth.scim_users) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM auth.sessions) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM auth.webauthn_challenges) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM auth.webauthn_credentials) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM public.email_outbox) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM public.expenses) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM public.invoice_items) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM public.invoice_payments) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM public.invoices) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM public.notification_email_status) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM public.notifications) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM public.payments) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM public.project_github_activity) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM public.project_github_connections) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM public.project_message_reads) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM public.salary_records) IS DISTINCT FROM 0
    OR (SELECT count(*) FROM public.task_updates) IS DISTINCT FROM 0
  THEN
    RAISE EXCEPTION 'Recovery refused: one or more of the 41 inspected tables is not empty.';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM storage.buckets WHERE id = 'project-files' AND public IS FALSE
  ) THEN
    RAISE EXCEPTION 'Recovery refused: the private project-files bucket is missing.';
  END IF;
END
$verify$;

COMMIT;
