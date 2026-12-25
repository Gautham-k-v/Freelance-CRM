-- Scoped recovery of leftover relationship-harness scenario 11 fixtures.
-- Interrupted run: freelance-crm-concurrency-harness-dk2g_6kr
-- Fixture marker: conc-bd875a51b2af-s11
-- Run this by hand against freelance_crm_concurrency_test as postgres.
-- The earlier inspection result is not deletion authorization. This script
-- revalidates the complete manifest after locking, then deletes only the
-- verified synthetic rows.
-- It does not reset sequences, disable triggers, change session_replication_role,
-- delete storage.objects, or alter schema, constraints, RPCs, policies, or privileges.
-- Do not run it against the working postgres database or a hosted project.

BEGIN;

DO $recover_identity$
BEGIN
  IF current_database() IS DISTINCT FROM 'freelance_crm_concurrency_test' THEN
    RAISE EXCEPTION
      'Recovery refused: expected current_database() freelance_crm_concurrency_test. current_database=%',
      current_database();
  END IF;
  IF current_user IS DISTINCT FROM 'postgres' THEN
    RAISE EXCEPTION
      'Recovery refused: expected current_user postgres. current_user=%',
      current_user;
  END IF;
  IF current_setting('transaction_read_only') IS DISTINCT FROM 'off' THEN
    RAISE EXCEPTION
      'Recovery refused: expected a writable transaction. transaction_read_only=%',
      current_setting('transaction_read_only');
  END IF;
END
$recover_identity$;

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

-- Lock order matches the relationship harness cleanup LOCKED_TABLES list:
-- APPLICATION_TABLES, then DEPENDENT_TABLES, then storage.buckets.
LOCK TABLE
  auth.users,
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
  storage.objects,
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
  storage.buckets
IN SHARE ROW EXCLUSIVE MODE;

RESET ROLE;
SELECT set_config('request.jwt.claims', '{}', false);
SELECT set_config('request.jwt.claim.sub', '', false);
SELECT set_config('request.jwt.claim.role', '', false);

DO $recover_guard$
DECLARE
  admin_id uuid := '4f429163-4616-43fa-ab92-80f7fe2807db';
  client_a uuid := '76552fd9-3514-4c6b-8d49-9e6cd365a6d2';
  client_b uuid := '05656ac1-e0ef-4e59-a6a7-0f4df245d74f';
  client_c uuid := 'eac94265-3e0c-43ea-95e3-af7a5ffffcb2';
  developer_id uuid := '00c13d74-30b6-4380-86f3-e2317e2848c7';
  employer_id uuid := '92bd21f5-b26c-490d-9d37-460512ec3d8d';
  task_id uuid := '7409890a-9ebb-4914-963f-605763401d6f';
  unrelated_task_id uuid := '2704c7c8-f080-42b3-a41b-cc7aaf58e558';
  client_a_row uuid := 'c37bd4b3-7206-4ffd-8e50-7f61aa79f23e';
  client_b_row uuid := '54e11097-f047-477e-8584-dfa8b1fa0936';
  client_c_row uuid := 'bf2277c6-8b70-43b7-8522-2142a4fc80eb';
  employee_row uuid := '335ee4e8-ab5b-4a40-afa6-063fcbacd2fd';
  employer_row uuid := '31e67e30-e642-42a2-af28-23e0ff51cdf6';
  grant_developer_300 uuid := '77ecd333-36cf-449d-b70b-7cccf81d99ff';
  grant_client_b_300 uuid := '2e4583f2-c062-4da4-b52c-410bcac8f073';
  grant_client_c_301 uuid := 'd2ec9db0-a60e-42d1-b8f0-5a857eaa6237';
  assignment_developer_300 uuid := '7fb34275-a15b-4431-a77d-616910a4021e';
  assignment_client_c_301 uuid := '5d3f7038-f83f-499d-b926-df1746821c70';
  caller uuid;
BEGIN
  caller := auth.uid();
  IF caller IS NOT NULL THEN
    RAISE EXCEPTION 'Recovery refused: auth.uid() is not null.';
  END IF;

  IF admin_id IS NULL OR client_a IS NULL OR client_b IS NULL OR client_c IS NULL
    OR developer_id IS NULL OR employer_id IS NULL
    OR task_id IS NULL OR unrelated_task_id IS NULL
    OR client_a_row IS NULL OR client_b_row IS NULL OR client_c_row IS NULL
    OR employee_row IS NULL OR employer_row IS NULL
    OR grant_developer_300 IS NULL OR grant_client_b_300 IS NULL OR grant_client_c_301 IS NULL
    OR assignment_developer_300 IS NULL OR assignment_client_c_301 IS NULL
  THEN
    RAISE EXCEPTION 'Recovery refused: a fixture identifier is null.';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM pg_catalog.pg_stat_activity AS activity
    WHERE activity.datname = current_database()
      AND activity.pid <> pg_catalog.pg_backend_pid()
      AND activity.xact_start IS NOT NULL
  ) THEN
    RAISE EXCEPTION 'Recovery refused: an unexpected active transaction is open.';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM pg_catalog.pg_stat_activity AS activity
    WHERE activity.datname = current_database()
      AND activity.pid <> pg_catalog.pg_backend_pid()
      AND (
        activity.application_name LIKE 'crm_concurrency_%'
        OR activity.application_name LIKE 'crm_profile_grant_%'
      )
  ) THEN
    RAISE EXCEPTION 'Recovery refused: a concurrency harness session is still active.';
  END IF;

  IF (SELECT count(*) FROM storage.objects) IS DISTINCT FROM 0 THEN
    RAISE EXCEPTION 'Recovery refused: storage.objects is not empty.';
  END IF;
  IF NOT EXISTS (
    SELECT 1
    FROM storage.buckets
    WHERE id = 'project-files'
      AND public IS FALSE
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
    WHERE id = admin_id AND email IS NOT DISTINCT FROM 'conc-bd875a51b2af-s11-admin@example.invalid'
  ) OR NOT EXISTS (
    SELECT 1 FROM auth.users
    WHERE id = client_a AND email IS NOT DISTINCT FROM 'conc-bd875a51b2af-s11-client-a@example.invalid'
  ) OR NOT EXISTS (
    SELECT 1 FROM auth.users
    WHERE id = client_b AND email IS NOT DISTINCT FROM 'conc-bd875a51b2af-s11-client-b@example.invalid'
  ) OR NOT EXISTS (
    SELECT 1 FROM auth.users
    WHERE id = client_c AND email IS NOT DISTINCT FROM 'conc-bd875a51b2af-s11-client-c@example.invalid'
  ) OR NOT EXISTS (
    SELECT 1 FROM auth.users
    WHERE id = developer_id AND email IS NOT DISTINCT FROM 'conc-bd875a51b2af-s11-developer@example.invalid'
  ) OR NOT EXISTS (
    SELECT 1 FROM auth.users
    WHERE id = employer_id AND email IS NOT DISTINCT FROM 'conc-bd875a51b2af-s11-employer@example.invalid'
  ) THEN
    RAISE EXCEPTION 'Recovery refused: synthetic auth users do not match the expected IDs and emails.';
  END IF;

  IF EXISTS (
    SELECT 1 FROM auth.users
    WHERE id NOT IN (admin_id, client_a, client_b, client_c, developer_id, employer_id)
  ) THEN
    RAISE EXCEPTION 'Recovery refused: unexpected auth users exist.';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.profiles
    WHERE id = admin_id
      AND email IS NOT DISTINCT FROM 'conc-bd875a51b2af-s11-admin@example.invalid'
      AND full_name IS NOT DISTINCT FROM 'Concurrency admin'
      AND role IS NOT DISTINCT FROM 'admin'
      AND status IS NOT DISTINCT FROM 'active'
  ) OR NOT EXISTS (
    SELECT 1 FROM public.profiles
    WHERE id = client_a
      AND email IS NOT DISTINCT FROM 'conc-bd875a51b2af-s11-client-a@example.invalid'
      AND full_name IS NOT DISTINCT FROM 'Concurrency client-a'
      AND role IS NOT DISTINCT FROM 'client'
      AND status IS NOT DISTINCT FROM 'active'
  ) OR NOT EXISTS (
    SELECT 1 FROM public.profiles
    WHERE id = client_b
      AND email IS NOT DISTINCT FROM 'conc-bd875a51b2af-s11-client-b@example.invalid'
      AND full_name IS NOT DISTINCT FROM 'Concurrency client-b'
      AND role IS NOT DISTINCT FROM 'client'
      AND status IS NOT DISTINCT FROM 'active'
  ) OR NOT EXISTS (
    SELECT 1 FROM public.profiles
    WHERE id = client_c
      AND email IS NOT DISTINCT FROM 'conc-bd875a51b2af-s11-client-c@example.invalid'
      AND full_name IS NOT DISTINCT FROM 'Concurrency client-c'
      AND role IS NOT DISTINCT FROM 'client'
      AND status IS NOT DISTINCT FROM 'active'
  ) OR NOT EXISTS (
    SELECT 1 FROM public.profiles
    WHERE id = developer_id
      AND email IS NOT DISTINCT FROM 'conc-bd875a51b2af-s11-developer@example.invalid'
      AND full_name IS NOT DISTINCT FROM 'Concurrency developer'
      AND role IS NOT DISTINCT FROM 'developer'
      AND status IS NOT DISTINCT FROM 'active'
  ) OR NOT EXISTS (
    SELECT 1 FROM public.profiles
    WHERE id = employer_id
      AND email IS NOT DISTINCT FROM 'conc-bd875a51b2af-s11-employer@example.invalid'
      AND full_name IS NOT DISTINCT FROM 'Concurrency employer'
      AND role IS NOT DISTINCT FROM 'employer'
      AND status IS NOT DISTINCT FROM 'active'
  ) THEN
    RAISE EXCEPTION 'Recovery refused: synthetic profiles do not match the expected fixture rows.';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.profiles
    WHERE id NOT IN (admin_id, client_a, client_b, client_c, developer_id, employer_id)
  ) THEN
    RAISE EXCEPTION 'Recovery refused: unexpected profiles exist.';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.clients
    WHERE id = client_a_row
      AND user_id = client_a
      AND company_name IS NOT DISTINCT FROM 'conc-bd875a51b2af-s11 A'
  ) OR NOT EXISTS (
    SELECT 1 FROM public.clients
    WHERE id = client_b_row
      AND user_id = client_b
      AND company_name IS NOT DISTINCT FROM 'conc-bd875a51b2af-s11 B'
  ) OR NOT EXISTS (
    SELECT 1 FROM public.clients
    WHERE id = client_c_row
      AND user_id = client_c
      AND company_name IS NOT DISTINCT FROM 'conc-bd875a51b2af-s11 C'
  ) OR NOT EXISTS (
    SELECT 1 FROM public.employees
    WHERE id = employee_row
      AND user_id = developer_id
      AND employee_code IS NOT DISTINCT FROM 'CD-bd875a5111'
  ) OR NOT EXISTS (
    SELECT 1 FROM public.employers
    WHERE id = employer_row
      AND user_id = employer_id
      AND company_name IS NOT DISTINCT FROM 'conc-bd875a51b2af-s11 employer'
  ) THEN
    RAISE EXCEPTION 'Recovery refused: satellite records do not match the expected fixture rows.';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.clients
    WHERE id NOT IN (client_a_row, client_b_row, client_c_row)
  ) OR EXISTS (
    SELECT 1 FROM public.employees
    WHERE id IS DISTINCT FROM employee_row
  ) OR EXISTS (
    SELECT 1 FROM public.employers
    WHERE id IS DISTINCT FROM employer_row
  ) THEN
    RAISE EXCEPTION 'Recovery refused: unexpected satellite records exist.';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.leads
    WHERE id = 66
      AND name IS NOT DISTINCT FROM 'conc-bd875a51b2af-s11 lead'
      AND status IS NOT DISTINCT FROM 'new'
  ) THEN
    RAISE EXCEPTION 'Recovery refused: lead 66 does not match the expected synthetic lead.';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.leads WHERE id IS DISTINCT FROM 66
  ) THEN
    RAISE EXCEPTION 'Recovery refused: unexpected leads exist.';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.projects
    WHERE id = 300
      AND lead_id IS NOT DISTINCT FROM 66
      AND name IS NOT DISTINCT FROM 'conc-bd875a51b2af-s11 target'
      AND budget IS NOT DISTINCT FROM 1
      AND status IS NOT DISTINCT FROM 'pending'
      AND client_user_id IS NOT DISTINCT FROM client_b
      AND employer_user_id IS NOT DISTINCT FROM employer_id
      AND developer_user_id IS NOT DISTINCT FROM developer_id
  ) OR NOT EXISTS (
    SELECT 1 FROM public.projects
    WHERE id = 301
      AND lead_id IS NOT DISTINCT FROM 66
      AND name IS NOT DISTINCT FROM 'conc-bd875a51b2af-s11 unrelated'
      AND budget IS NOT DISTINCT FROM 1
      AND status IS NOT DISTINCT FROM 'pending'
      AND client_user_id IS NOT DISTINCT FROM client_c
      AND employer_user_id IS NOT DISTINCT FROM employer_id
      AND developer_user_id IS NOT DISTINCT FROM developer_id
  ) THEN
    RAISE EXCEPTION 'Recovery refused: projects 300 and 301 do not match the expected fixture rows.';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.projects WHERE id NOT IN (300, 301)
  ) THEN
    RAISE EXCEPTION 'Recovery refused: unexpected projects exist.';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.tasks
    WHERE id = task_id
      AND title IS NOT DISTINCT FROM 'conc-bd875a51b2af-s11 task'
      AND project_id IS NOT DISTINCT FROM 300
      AND assignee_user_id IS NOT DISTINCT FROM developer_id
  ) OR NOT EXISTS (
    SELECT 1 FROM public.tasks
    WHERE id = unrelated_task_id
      AND title IS NOT DISTINCT FROM 'conc-bd875a51b2af-s11 unrelated task'
      AND project_id IS NOT DISTINCT FROM 301
      AND assignee_user_id IS NOT DISTINCT FROM client_c
  ) THEN
    RAISE EXCEPTION 'Recovery refused: task rows do not match the expected fixture IDs and names.';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.tasks
    WHERE id NOT IN (task_id, unrelated_task_id)
  ) THEN
    RAISE EXCEPTION 'Recovery refused: unexpected tasks exist.';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.access_grants
    WHERE id = grant_developer_300
      AND user_id = developer_id
      AND resource IS NOT DISTINCT FROM 'projects'
      AND btrim(record_id) IS NOT DISTINCT FROM '300'
  ) OR NOT EXISTS (
    SELECT 1 FROM public.access_grants
    WHERE id = grant_client_b_300
      AND user_id = client_b
      AND resource IS NOT DISTINCT FROM 'projects'
      AND btrim(record_id) IS NOT DISTINCT FROM '300'
  ) OR NOT EXISTS (
    SELECT 1 FROM public.access_grants
    WHERE id = grant_client_c_301
      AND user_id = client_c
      AND resource IS NOT DISTINCT FROM 'projects'
      AND btrim(record_id) IS NOT DISTINCT FROM '301'
  ) THEN
    RAISE EXCEPTION 'Recovery refused: access grants do not match the expected scenario 11 remainder.';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.access_grants
    WHERE id NOT IN (grant_developer_300, grant_client_b_300, grant_client_c_301)
  ) THEN
    RAISE EXCEPTION 'Recovery refused: unexpected access grants exist.';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.project_assignments
    WHERE id = assignment_developer_300
      AND project_id = 300
      AND user_id = developer_id
  ) OR NOT EXISTS (
    SELECT 1 FROM public.project_assignments
    WHERE id = assignment_client_c_301
      AND project_id = 301
      AND user_id = client_c
  ) THEN
    RAISE EXCEPTION 'Recovery refused: project assignments do not match the expected scenario 11 remainder.';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.project_assignments
    WHERE id NOT IN (assignment_developer_300, assignment_client_c_301)
  ) THEN
    RAISE EXCEPTION 'Recovery refused: unexpected project assignments exist.';
  END IF;

  IF EXISTS (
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
  ) THEN
    RAISE EXCEPTION 'Recovery refused: orphan grants exist.';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM public.project_assignments AS project_assignments
    WHERE NOT EXISTS (
        SELECT 1 FROM public.projects AS projects WHERE projects.id = project_assignments.project_id
      )
      OR NOT EXISTS (
        SELECT 1 FROM public.profiles AS profiles WHERE profiles.id = project_assignments.user_id
      )
  ) THEN
    RAISE EXCEPTION 'Recovery refused: orphan assignments exist.';
  END IF;
END
$recover_guard$;

DELETE FROM public.project_messages
WHERE project_id IN (300, 301);

DELETE FROM public.project_milestones
WHERE project_id IN (300, 301);

DELETE FROM public.project_updates
WHERE project_id IN (300, 301);

DELETE FROM public.tasks
WHERE id IN (
  '7409890a-9ebb-4914-963f-605763401d6f',
  '2704c7c8-f080-42b3-a41b-cc7aaf58e558'
)
  AND (
    (id = '7409890a-9ebb-4914-963f-605763401d6f' AND project_id = 300 AND title = 'conc-bd875a51b2af-s11 task')
    OR (id = '2704c7c8-f080-42b3-a41b-cc7aaf58e558' AND project_id = 301 AND title = 'conc-bd875a51b2af-s11 unrelated task')
  );

DELETE FROM public.access_grants
WHERE (id = '77ecd333-36cf-449d-b70b-7cccf81d99ff' AND user_id = '00c13d74-30b6-4380-86f3-e2317e2848c7' AND resource = 'projects' AND btrim(record_id) = '300')
   OR (id = '2e4583f2-c062-4da4-b52c-410bcac8f073' AND user_id = '05656ac1-e0ef-4e59-a6a7-0f4df245d74f' AND resource = 'projects' AND btrim(record_id) = '300')
   OR (id = 'd2ec9db0-a60e-42d1-b8f0-5a857eaa6237' AND user_id = 'eac94265-3e0c-43ea-95e3-af7a5ffffcb2' AND resource = 'projects' AND btrim(record_id) = '301');

DELETE FROM public.project_assignments
WHERE (id = '7fb34275-a15b-4431-a77d-616910a4021e' AND project_id = 300 AND user_id = '00c13d74-30b6-4380-86f3-e2317e2848c7')
   OR (id = '5d3f7038-f83f-499d-b926-df1746821c70' AND project_id = 301 AND user_id = 'eac94265-3e0c-43ea-95e3-af7a5ffffcb2');

DELETE FROM public.projects
WHERE (id = 300 AND name = 'conc-bd875a51b2af-s11 target' AND lead_id = 66)
   OR (id = 301 AND name = 'conc-bd875a51b2af-s11 unrelated' AND lead_id = 66);

DELETE FROM public.leads
WHERE id = 66
  AND name = 'conc-bd875a51b2af-s11 lead';

DELETE FROM public.clients
WHERE (id = 'c37bd4b3-7206-4ffd-8e50-7f61aa79f23e' AND user_id = '76552fd9-3514-4c6b-8d49-9e6cd365a6d2' AND company_name = 'conc-bd875a51b2af-s11 A')
   OR (id = '54e11097-f047-477e-8584-dfa8b1fa0936' AND user_id = '05656ac1-e0ef-4e59-a6a7-0f4df245d74f' AND company_name = 'conc-bd875a51b2af-s11 B')
   OR (id = 'bf2277c6-8b70-43b7-8522-2142a4fc80eb' AND user_id = 'eac94265-3e0c-43ea-95e3-af7a5ffffcb2' AND company_name = 'conc-bd875a51b2af-s11 C');

DELETE FROM public.employees
WHERE id = '335ee4e8-ab5b-4a40-afa6-063fcbacd2fd'
  AND user_id = '00c13d74-30b6-4380-86f3-e2317e2848c7'
  AND employee_code = 'CD-bd875a5111';

DELETE FROM public.employers
WHERE id = '31e67e30-e642-42a2-af28-23e0ff51cdf6'
  AND user_id = '92bd21f5-b26c-490d-9d37-460512ec3d8d'
  AND company_name = 'conc-bd875a51b2af-s11 employer';

DELETE FROM public.profiles
WHERE (id = '4f429163-4616-43fa-ab92-80f7fe2807db' AND email = 'conc-bd875a51b2af-s11-admin@example.invalid')
   OR (id = '76552fd9-3514-4c6b-8d49-9e6cd365a6d2' AND email = 'conc-bd875a51b2af-s11-client-a@example.invalid')
   OR (id = '05656ac1-e0ef-4e59-a6a7-0f4df245d74f' AND email = 'conc-bd875a51b2af-s11-client-b@example.invalid')
   OR (id = 'eac94265-3e0c-43ea-95e3-af7a5ffffcb2' AND email = 'conc-bd875a51b2af-s11-client-c@example.invalid')
   OR (id = '00c13d74-30b6-4380-86f3-e2317e2848c7' AND email = 'conc-bd875a51b2af-s11-developer@example.invalid')
   OR (id = '92bd21f5-b26c-490d-9d37-460512ec3d8d' AND email = 'conc-bd875a51b2af-s11-employer@example.invalid');

DELETE FROM auth.users
WHERE (id = '4f429163-4616-43fa-ab92-80f7fe2807db' AND email = 'conc-bd875a51b2af-s11-admin@example.invalid')
   OR (id = '76552fd9-3514-4c6b-8d49-9e6cd365a6d2' AND email = 'conc-bd875a51b2af-s11-client-a@example.invalid')
   OR (id = '05656ac1-e0ef-4e59-a6a7-0f4df245d74f' AND email = 'conc-bd875a51b2af-s11-client-b@example.invalid')
   OR (id = 'eac94265-3e0c-43ea-95e3-af7a5ffffcb2' AND email = 'conc-bd875a51b2af-s11-client-c@example.invalid')
   OR (id = '00c13d74-30b6-4380-86f3-e2317e2848c7' AND email = 'conc-bd875a51b2af-s11-developer@example.invalid')
   OR (id = '92bd21f5-b26c-490d-9d37-460512ec3d8d' AND email = 'conc-bd875a51b2af-s11-employer@example.invalid');

SET CONSTRAINTS ALL IMMEDIATE;

DO $recover_verify$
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

  IF EXISTS (
    SELECT 1 FROM auth.users
    WHERE id IN (
      '4f429163-4616-43fa-ab92-80f7fe2807db',
      '76552fd9-3514-4c6b-8d49-9e6cd365a6d2',
      '05656ac1-e0ef-4e59-a6a7-0f4df245d74f',
      'eac94265-3e0c-43ea-95e3-af7a5ffffcb2',
      '00c13d74-30b6-4380-86f3-e2317e2848c7',
      '92bd21f5-b26c-490d-9d37-460512ec3d8d'
    )
  ) OR EXISTS (
    SELECT 1 FROM public.profiles
    WHERE id IN (
      '4f429163-4616-43fa-ab92-80f7fe2807db',
      '76552fd9-3514-4c6b-8d49-9e6cd365a6d2',
      '05656ac1-e0ef-4e59-a6a7-0f4df245d74f',
      'eac94265-3e0c-43ea-95e3-af7a5ffffcb2',
      '00c13d74-30b6-4380-86f3-e2317e2848c7',
      '92bd21f5-b26c-490d-9d37-460512ec3d8d'
    )
  ) THEN
    RAISE EXCEPTION 'Recovery refused: a synthetic Auth user or profile is still present.';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.projects WHERE id IN (300, 301)
  ) OR EXISTS (
    SELECT 1 FROM public.tasks
    WHERE id IN (
      '7409890a-9ebb-4914-963f-605763401d6f',
      '2704c7c8-f080-42b3-a41b-cc7aaf58e558'
    )
  ) OR EXISTS (
    SELECT 1 FROM public.leads WHERE id = 66
  ) THEN
    RAISE EXCEPTION 'Recovery refused: a synthetic lead, project, or task is still present.';
  END IF;

  IF EXISTS (SELECT 1 FROM public.access_grants)
    OR EXISTS (SELECT 1 FROM public.project_assignments)
  THEN
    RAISE EXCEPTION 'Recovery refused: grants or assignments remain after deletion.';
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM storage.buckets
    WHERE id = 'project-files'
      AND public IS FALSE
  ) THEN
    RAISE EXCEPTION 'Recovery refused: the private project-files bucket is missing.';
  END IF;

  RAISE NOTICE 'Recovery succeeded: interrupted relationship scenario 11 fixtures were removed.';
END
$recover_verify$;

COMMIT;
