-- Read-only readiness inspection for the working local atomic-save rollout.
-- Working database only: postgres.
-- This file does not install RPCs, change privileges, or modify application rows.
-- It returns catalog metadata and aggregate counts only.
-- Do not run it against freelance_crm_concurrency_test or a hosted project.
-- Execute only through supabase/local/inspect_working_local_rollout.py after approval.

BEGIN TRANSACTION ISOLATION LEVEL REPEATABLE READ READ ONLY;

SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

DO $guard$
BEGIN
  IF current_database() IS DISTINCT FROM 'postgres' THEN
    RAISE EXCEPTION
      'Inspection refused: expected database postgres. current_database=%',
      current_database();
  END IF;

  IF current_database() IS NOT DISTINCT FROM 'freelance_crm_concurrency_test' THEN
    RAISE EXCEPTION
      'Inspection refused: freelance_crm_concurrency_test is not the working database.';
  END IF;

  IF current_user IS DISTINCT FROM 'postgres'
    OR session_user IS DISTINCT FROM 'postgres'
  THEN
    RAISE EXCEPTION
      'Inspection refused: expected current_user and session_user postgres. current_user=%, session_user=%',
      current_user,
      session_user;
  END IF;

  IF current_setting('transaction_read_only') IS DISTINCT FROM 'on' THEN
    RAISE EXCEPTION
      'Inspection refused: expected transaction_read_only=on. transaction_read_only=%',
      current_setting('transaction_read_only');
  END IF;

  IF current_setting('transaction_isolation') IS DISTINCT FROM 'repeatable read' THEN
    RAISE EXCEPTION
      'Inspection refused: expected repeatable read isolation. transaction_isolation=%',
      current_setting('transaction_isolation');
  END IF;

  IF pg_catalog.inet_server_addr() IS NOT NULL
    OR pg_catalog.inet_client_addr() IS NOT NULL
  THEN
    RAISE EXCEPTION
      'Inspection refused: expected a local Unix-domain socket connection.';
  END IF;

  IF pg_catalog.pg_is_in_recovery() THEN
    RAISE EXCEPTION
      'Inspection refused: expected a writable primary database.';
  END IF;
END
$guard$;

SELECT pg_catalog.json_build_object(
  'checks_completed', pg_catalog.json_build_array(
    'identity',
    'catalog',
    'schema',
    'security',
    'data',
    'historical',
    'storage'
  ),
  'identity', pg_catalog.json_build_object(
    'database', current_database(),
    'current_user', current_user,
    'session_user', session_user,
    'transaction_read_only', current_setting('transaction_read_only'),
    'transaction_isolation', current_setting('transaction_isolation'),
    'unix_socket', pg_catalog.inet_server_addr() IS NULL AND pg_catalog.inet_client_addr() IS NULL,
    'in_recovery', pg_catalog.pg_is_in_recovery(),
    'writable_primary', NOT pg_catalog.pg_is_in_recovery(),
    'server_version', current_setting('server_version')
  ),
  'required_relations', (
    SELECT pg_catalog.json_object_agg(required.relname, pg_catalog.to_regclass(required.relname) IS NOT NULL)
    FROM (
      VALUES
        ('auth.users'),
        ('public.profiles'),
        ('public.projects'),
        ('public.access_grants'),
        ('public.project_assignments'),
        ('public.tasks'),
        ('public.clients'),
        ('public.employees'),
        ('public.employers'),
        ('public.leads'),
        ('public.project_milestones'),
        ('public.project_updates'),
        ('public.project_messages'),
        ('storage.buckets'),
        ('storage.objects')
    ) AS required(relname)
  ),
  'functions', (
    SELECT COALESCE(pg_catalog.json_agg(function_row.item ORDER BY function_row.item->>'name', function_row.item->>'signature'), '[]'::json)
    FROM (
      SELECT pg_catalog.json_build_object(
        'name', nsp.nspname || '.' || proc.proname,
        'signature', nsp.nspname || '.' || proc.proname || '(' || pg_catalog.pg_get_function_identity_arguments(proc.oid) || ')',
        'argument_names', pg_catalog.to_json(proc.proargnames),
        'return_type', pg_catalog.pg_get_function_result(proc.oid),
        'owner', pg_catalog.pg_get_userbyid(proc.proowner),
        'security_definer', proc.prosecdef,
        'volatility', proc.provolatile,
        'search_path', (
          SELECT pg_catalog.btrim(pg_catalog.split_part(config_item, '=', 2))
          FROM pg_catalog.unnest(proc.proconfig) AS config_item
          WHERE pg_catalog.split_part(config_item, '=', 1) = 'search_path'
          LIMIT 1
        ),
        'definition', pg_catalog.pg_get_functiondef(proc.oid),
        'execute', pg_catalog.json_build_object(
          'postgres', pg_catalog.has_function_privilege('postgres', proc.oid, 'EXECUTE'),
          'authenticated', pg_catalog.has_function_privilege('authenticated', proc.oid, 'EXECUTE'),
          'anon', pg_catalog.has_function_privilege('anon', proc.oid, 'EXECUTE'),
          'service_role', pg_catalog.has_function_privilege('service_role', proc.oid, 'EXECUTE'),
          'public', EXISTS (
            SELECT 1
            FROM pg_catalog.aclexplode(
              COALESCE(proc.proacl, pg_catalog.acldefault('f', proc.proowner))
            ) AS acl
            WHERE acl.grantee = 0
              AND acl.privilege_type = 'EXECUTE'
          )
        )
      ) AS item
      FROM pg_catalog.pg_proc AS proc
      JOIN pg_catalog.pg_namespace AS nsp
        ON nsp.oid = proc.pronamespace
      WHERE nsp.nspname = 'public'
        AND proc.proname IN (
          'reassign_project_client',
          'reassign_project_client_expected',
          'clear_project_client',
          'revoke_project_access',
          'projects_guard_client_eligibility',
          'save_project_atomic',
          'is_admin',
          'can_read_record',
          'app_role',
          'profile_status',
          'is_project_member',
          'access_grants_limit_recipient',
          'access_grants_require_project',
          'projects_guard_progress',
          'apply_project_progress',
          'tasks_sync_project_progress',
          'admin_read_projects'
        )
    ) AS function_row
  ),
  'project_columns', (
    SELECT COALESCE(pg_catalog.json_agg(pg_catalog.json_build_object(
      'column_name', att.attname,
      'data_type', pg_catalog.format_type(att.atttypid, att.atttypmod),
      'not_null', att.attnotnull
    ) ORDER BY att.attnum), '[]'::json)
    FROM pg_catalog.pg_attribute AS att
    WHERE att.attrelid = pg_catalog.to_regclass('public.projects')
      AND att.attnum > 0
      AND NOT att.attisdropped
  ),
  'lead_columns', (
    SELECT COALESCE(pg_catalog.json_agg(pg_catalog.json_build_object(
      'column_name', att.attname,
      'data_type', pg_catalog.format_type(att.atttypid, att.atttypmod),
      'not_null', att.attnotnull
    ) ORDER BY att.attnum), '[]'::json)
    FROM pg_catalog.pg_attribute AS att
    WHERE att.attrelid = pg_catalog.to_regclass('public.leads')
      AND att.attname IN ('id', 'client_user_id', 'converted_at')
      AND att.attnum > 0
      AND NOT att.attisdropped
  ),
  'constraints', (
    SELECT COALESCE(pg_catalog.json_agg(pg_catalog.json_build_object(
      'table_name', nsp.nspname || '.' || rel.relname,
      'constraint_name', con.conname,
      'constraint_type', con.contype,
      'validated', con.convalidated,
      'delete_action', con.confdeltype,
      'update_action', con.confupdtype,
      'definition', pg_catalog.pg_get_constraintdef(con.oid)
    ) ORDER BY nsp.nspname, rel.relname, con.conname), '[]'::json)
    FROM pg_catalog.pg_constraint AS con
    JOIN pg_catalog.pg_class AS rel
      ON rel.oid = con.conrelid
    JOIN pg_catalog.pg_namespace AS nsp
      ON nsp.oid = rel.relnamespace
    WHERE (
        nsp.nspname = 'public'
        AND rel.relname IN ('projects', 'profiles', 'access_grants', 'project_assignments', 'tasks', 'leads', 'clients', 'employees', 'employers')
      )
      OR (
        nsp.nspname = 'auth'
        AND rel.relname = 'users'
        AND con.contype = 'p'
      )
  ),
  'indexes', (
    SELECT COALESCE(pg_catalog.json_agg(pg_catalog.json_build_object(
      'table_name', nsp.nspname || '.' || rel.relname,
      'index_name', idx.relname,
      'is_unique', i.indisunique,
      'is_primary', i.indisprimary,
      'is_valid', i.indisvalid,
      'leading_column', (
        SELECT att.attname
        FROM pg_catalog.pg_attribute AS att
        WHERE att.attrelid = i.indrelid
          AND att.attnum = i.indkey[0]
      ),
      'definition', pg_catalog.pg_get_indexdef(i.indexrelid)
    ) ORDER BY rel.relname, idx.relname), '[]'::json)
    FROM pg_catalog.pg_index AS i
    JOIN pg_catalog.pg_class AS idx
      ON idx.oid = i.indexrelid
    JOIN pg_catalog.pg_class AS rel
      ON rel.oid = i.indrelid
    JOIN pg_catalog.pg_namespace AS nsp
      ON nsp.oid = rel.relnamespace
    WHERE nsp.nspname = 'public'
      AND rel.relname IN ('projects', 'profiles', 'access_grants', 'project_assignments', 'tasks', 'leads')
  ),
  'triggers', (
    SELECT COALESCE(pg_catalog.json_agg(pg_catalog.json_build_object(
      'schema', nsp.nspname,
      'table', rel.relname,
      'name', trg.tgname,
      'enabled', trg.tgenabled,
      'definition', pg_catalog.pg_get_triggerdef(trg.oid, true),
      'function', fn_nsp.nspname || '.' || fn.proname
    ) ORDER BY nsp.nspname, rel.relname, trg.tgname), '[]'::json)
    FROM pg_catalog.pg_trigger AS trg
    JOIN pg_catalog.pg_class AS rel
      ON rel.oid = trg.tgrelid
    JOIN pg_catalog.pg_namespace AS nsp
      ON nsp.oid = rel.relnamespace
    JOIN pg_catalog.pg_proc AS fn
      ON fn.oid = trg.tgfoid
    JOIN pg_catalog.pg_namespace AS fn_nsp
      ON fn_nsp.oid = fn.pronamespace
    WHERE NOT trg.tgisinternal
      AND (
        (nsp.nspname = 'public' AND rel.relname = 'projects' AND trg.tgname IN (
          'projects_guard_client_eligibility',
          'projects_guard_progress',
          'projects_delete_project_grants'
        ))
        OR (nsp.nspname = 'public' AND rel.relname = 'access_grants' AND trg.tgname IN (
          'access_grants_limit_recipient',
          'access_grants_require_project'
        ))
        OR (nsp.nspname = 'public' AND rel.relname = 'tasks' AND trg.tgname IN (
          'tasks_guard_developer_update',
          'tasks_sync_project_progress'
        ))
        OR (nsp.nspname = 'public' AND rel.relname = 'profiles' AND trg.tgname IN (
          'profiles_guard_account_access',
          'profiles_guard_role_satellites'
        ))
      )
  ),
  'rls', (
    SELECT COALESCE(pg_catalog.json_agg(pg_catalog.json_build_object(
      'schema', nsp.nspname,
      'table', rel.relname,
      'owner', pg_catalog.pg_get_userbyid(rel.relowner),
      'rls_enabled', rel.relrowsecurity,
      'rls_forced', rel.relforcerowsecurity
    ) ORDER BY nsp.nspname, rel.relname), '[]'::json)
    FROM pg_catalog.pg_class AS rel
    JOIN pg_catalog.pg_namespace AS nsp
      ON nsp.oid = rel.relnamespace
    WHERE nsp.nspname = 'public'
      AND rel.relname IN ('projects', 'profiles', 'access_grants', 'project_assignments', 'tasks', 'leads')
  ),
  'policies', (
    SELECT COALESCE(pg_catalog.json_agg(pg_catalog.json_build_object(
      'schema', policy_row.schemaname,
      'table', policy_row.tablename,
      'name', policy_row.policyname,
      'cmd', policy_row.cmd,
      'permissive', policy_row.permissive,
      'roles', pg_catalog.to_json(policy_row.roles),
      'qual', policy_row.qual,
      'with_check', policy_row.with_check
    ) ORDER BY policy_row.tablename, policy_row.policyname), '[]'::json)
    FROM pg_catalog.pg_policies AS policy_row
    WHERE policy_row.schemaname = 'public'
      AND policy_row.tablename IN ('projects', 'profiles', 'access_grants', 'project_assignments', 'tasks')
  ),
  'project_privileges', pg_catalog.json_build_object(
    'authenticated_table_select', pg_catalog.has_table_privilege('authenticated', 'public.projects', 'SELECT'),
    'authenticated_table_insert', pg_catalog.has_table_privilege('authenticated', 'public.projects', 'INSERT'),
    'authenticated_table_update', pg_catalog.has_table_privilege('authenticated', 'public.projects', 'UPDATE'),
    'authenticated_table_delete', pg_catalog.has_table_privilege('authenticated', 'public.projects', 'DELETE'),
    'authenticated_update_client_user_id', pg_catalog.has_column_privilege('authenticated', 'public.projects', 'client_user_id', 'UPDATE'),
    'authenticated_update_progress', pg_catalog.has_column_privilege('authenticated', 'public.projects', 'progress', 'UPDATE'),
    'authenticated_update_name', pg_catalog.has_column_privilege('authenticated', 'public.projects', 'name', 'UPDATE'),
    'authenticated_update_employer_user_id', pg_catalog.has_column_privilege('authenticated', 'public.projects', 'employer_user_id', 'UPDATE'),
    'authenticated_select_name', pg_catalog.has_column_privilege('authenticated', 'public.projects', 'name', 'SELECT'),
    'authenticated_select_client_user_id', pg_catalog.has_column_privilege('authenticated', 'public.projects', 'client_user_id', 'SELECT'),
    'authenticated_select_budget', pg_catalog.has_column_privilege('authenticated', 'public.projects', 'budget', 'SELECT'),
    'authenticated_select_lead_id', pg_catalog.has_column_privilege('authenticated', 'public.projects', 'lead_id', 'SELECT'),
    'anon_table_update', pg_catalog.has_table_privilege('anon', 'public.projects', 'UPDATE'),
    'service_role_table_update', pg_catalog.has_table_privilege('service_role', 'public.projects', 'UPDATE'),
    'postgres_table_update', pg_catalog.has_table_privilege('postgres', 'public.projects', 'UPDATE')
  ),
  'data', pg_catalog.json_build_object(
    'auth_users', (SELECT count(*) FROM auth.users),
    'profiles', (SELECT count(*) FROM public.profiles),
    'profiles_by_role_status', (
      SELECT COALESCE(pg_catalog.json_agg(pg_catalog.json_build_object(
        'role', grouped.role,
        'status', grouped.status,
        'count', grouped.row_count
      ) ORDER BY grouped.role, grouped.status), '[]'::json)
      FROM (
        SELECT profiles.role, profiles.status, count(*) AS row_count
        FROM public.profiles
        GROUP BY profiles.role, profiles.status
      ) AS grouped
    ),
    'active_administrators', (
      SELECT count(*)
      FROM public.profiles
      WHERE profiles.role = 'admin'
        AND profiles.status = 'active'
    ),
    'clients', (SELECT count(*) FROM public.clients),
    'employers', (SELECT count(*) FROM public.employers),
    'employees', (SELECT count(*) FROM public.employees),
    'leads', (SELECT count(*) FROM public.leads),
    'converted_leads', (
      SELECT count(*)
      FROM public.leads
      WHERE leads.converted_at IS NOT NULL
    ),
    'projects', (SELECT count(*) FROM public.projects),
    'access_grants', (SELECT count(*) FROM public.access_grants),
    'project_assignments', (SELECT count(*) FROM public.project_assignments),
    'tasks', (SELECT count(*) FROM public.tasks),
    'task_assignments', (
      SELECT count(*)
      FROM public.tasks
      WHERE tasks.assignee_user_id IS NOT NULL
    ),
    'project_milestones', (SELECT count(*) FROM public.project_milestones),
    'project_updates', (SELECT count(*) FROM public.project_updates),
    'project_messages', (SELECT count(*) FROM public.project_messages),
    'profiles_without_auth_users', (
      SELECT count(*)
      FROM public.profiles
      LEFT JOIN auth.users
        ON users.id = profiles.id
      WHERE users.id IS NULL
    ),
    'auth_users_without_profiles', (
      SELECT count(*)
      FROM auth.users
      LEFT JOIN public.profiles
        ON profiles.id = users.id
      WHERE profiles.id IS NULL
    ),
    'grants_without_auth_users', (
      SELECT count(*)
      FROM public.access_grants
      LEFT JOIN auth.users
        ON users.id = access_grants.user_id
      WHERE users.id IS NULL
    ),
    'grants_without_profiles', (
      SELECT count(*)
      FROM public.access_grants
      LEFT JOIN public.profiles
        ON profiles.id = access_grants.user_id
      WHERE profiles.id IS NULL
    ),
    'projects_invalid_client_reference', (
      SELECT count(*)
      FROM public.projects
      LEFT JOIN public.profiles
        ON profiles.id = projects.client_user_id
      WHERE projects.client_user_id IS NOT NULL
        AND profiles.id IS NULL
    ),
    'projects_invalid_employer_reference', (
      SELECT count(*)
      FROM public.projects
      LEFT JOIN public.profiles
        ON profiles.id = projects.employer_user_id
      WHERE projects.employer_user_id IS NOT NULL
        AND profiles.id IS NULL
    ),
    'projects_invalid_developer_reference', (
      SELECT count(*)
      FROM public.projects
      LEFT JOIN public.profiles
        ON profiles.id = projects.developer_user_id
      WHERE projects.developer_user_id IS NOT NULL
        AND profiles.id IS NULL
    ),
    'projects_invalid_lead_reference', (
      SELECT count(*)
      FROM public.projects
      LEFT JOIN public.leads
        ON leads.id = projects.lead_id
      WHERE projects.lead_id IS NOT NULL
        AND leads.id IS NULL
    ),
    'assignments_invalid_profile_reference', (
      SELECT count(*)
      FROM public.project_assignments
      LEFT JOIN public.profiles
        ON profiles.id = project_assignments.user_id
      WHERE project_assignments.user_id IS NOT NULL
        AND profiles.id IS NULL
    ),
    'assignments_invalid_project_reference', (
      SELECT count(*)
      FROM public.project_assignments
      LEFT JOIN public.projects
        ON projects.id = project_assignments.project_id
      WHERE projects.id IS NULL
    ),
    'tasks_invalid_assignee_reference', (
      SELECT count(*)
      FROM public.tasks
      LEFT JOIN public.profiles
        ON profiles.id = tasks.assignee_user_id
      WHERE tasks.assignee_user_id IS NOT NULL
        AND profiles.id IS NULL
    ),
    'tasks_invalid_project_reference', (
      SELECT count(*)
      FROM public.tasks
      LEFT JOIN public.projects
        ON projects.id = tasks.project_id
      WHERE tasks.project_id IS NOT NULL
        AND projects.id IS NULL
    ),
    'leads_invalid_client_link', (
      SELECT count(*)
      FROM public.leads
      LEFT JOIN public.clients
        ON clients.user_id = leads.client_user_id
      WHERE leads.client_user_id IS NOT NULL
        AND clients.user_id IS NULL
    ),
    'leads_partial_conversion_link', (
      SELECT count(*)
      FROM public.leads
      WHERE (leads.client_user_id IS NULL) IS DISTINCT FROM (leads.converted_at IS NULL)
    ),
    'projects_progress_out_of_range', (
      SELECT count(*)
      FROM public.projects
      WHERE projects.progress IS NOT NULL
        AND (projects.progress < 0 OR projects.progress > 100)
    )
  ),
  'historical', pg_catalog.json_build_object(
    'inactive_client_associations', (
      SELECT count(*)
      FROM public.projects
      JOIN public.profiles
        ON profiles.id = projects.client_user_id
      WHERE projects.client_user_id IS NOT NULL
        AND profiles.status IS DISTINCT FROM 'active'
    ),
    'client_associations_role_changed', (
      SELECT count(*)
      FROM public.projects
      JOIN public.profiles
        ON profiles.id = projects.client_user_id
      WHERE projects.client_user_id IS NOT NULL
        AND profiles.role IS DISTINCT FROM 'client'
    ),
    'employer_associations', (
      SELECT count(*)
      FROM public.projects
      WHERE projects.employer_user_id IS NOT NULL
    ),
    'legacy_employer_access_grants', (
      SELECT count(*)
      FROM public.access_grants
      JOIN public.profiles
        ON profiles.id = access_grants.user_id
      WHERE profiles.role = 'employer'
    ),
    'non_project_access_grants', (
      SELECT count(*)
      FROM public.access_grants
      WHERE access_grants.resource IS DISTINCT FROM 'projects'
    ),
    'project_lead_client_mismatches', (
      SELECT count(*)
      FROM public.projects
      JOIN public.leads
        ON leads.id = projects.lead_id
      WHERE leads.client_user_id IS NOT NULL
        AND projects.client_user_id IS DISTINCT FROM leads.client_user_id
    ),
    'converted_lead_unassigned_projects', (
      SELECT count(*)
      FROM public.projects
      JOIN public.leads
        ON leads.id = projects.lead_id
      WHERE leads.client_user_id IS NOT NULL
        AND projects.client_user_id IS NULL
    ),
    'converted_lead_different_client_projects', (
      SELECT count(*)
      FROM public.projects
      JOIN public.leads
        ON leads.id = projects.lead_id
      WHERE leads.client_user_id IS NOT NULL
        AND projects.client_user_id IS NOT NULL
        AND projects.client_user_id IS DISTINCT FROM leads.client_user_id
    )
  ),
  'storage', pg_catalog.json_build_object(
    'buckets_table_exists', pg_catalog.to_regclass('storage.buckets') IS NOT NULL,
    'objects_table_exists', pg_catalog.to_regclass('storage.objects') IS NOT NULL,
    'bucket_count', CASE
      WHEN pg_catalog.to_regclass('storage.buckets') IS NULL THEN NULL
      ELSE (SELECT count(*) FROM storage.buckets)
    END,
    'object_count', CASE
      WHEN pg_catalog.to_regclass('storage.objects') IS NULL THEN NULL
      ELSE (SELECT count(*) FROM storage.objects)
    END,
    'project_files_bucket', CASE
      WHEN pg_catalog.to_regclass('storage.buckets') IS NULL THEN NULL
      ELSE (
        SELECT pg_catalog.json_build_object(
          'exists', true,
          'public', buckets.public,
          'file_size_limit', buckets.file_size_limit,
          'allowed_mime_types', pg_catalog.to_json(buckets.allowed_mime_types)
        )
        FROM storage.buckets
        WHERE buckets.id = 'project-files'
      )
    END,
    'orphaned_object_bucket_references', CASE
      WHEN pg_catalog.to_regclass('storage.objects') IS NULL
        OR pg_catalog.to_regclass('storage.buckets') IS NULL THEN NULL
      ELSE (
        SELECT count(*)
        FROM storage.objects
        LEFT JOIN storage.buckets
          ON buckets.id = objects.bucket_id
        WHERE buckets.id IS NULL
      )
    END,
    'file_bytes_backed_up', false,
    'file_bytes_note', 'Storage metadata inspection does not prove that storage file bytes have been backed up.'
  )
)::text;

ROLLBACK;
