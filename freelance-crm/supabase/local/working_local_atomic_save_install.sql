-- Working-local atomic project-save installation artifact.
-- Working database only: postgres.
-- This file is source preparation only. It does not authorize installation.
-- Historical eligibility baseline comparison completed successfully.
-- Working-local readiness inspection completed successfully.
-- Installer runtime verification remains pending.
-- Verified backup authorization and isolated rehearsal are required.
-- Application write freeze is mandatory, including Auth, background jobs,
-- storage operations, and sequence-consuming operations.
-- Successful source validation does not authorize execution.
--
-- SQL identity checks cannot prove that the server is the intended local
-- Docker instance. A caller-supplied custom GUC is not a security boundary
-- and is not accepted as proof of local identity.
--
-- The future wrapper must pin the local Docker context, refuse hosted
-- connections, enforce ON_ERROR_STOP, and require verified backup
-- authorization before this transaction is allowed to run.
--
-- This installer is all-or-nothing. It preserves existing application rows,
-- including the known project-client / converted-lead mismatch.
-- It does not repair, rewrite, or delete application records.
-- It does not run synthetic mutation tests.
-- Existing disposable installers remain unchanged and still refuse postgres.
--
-- Isolation is READ COMMITTED so readiness checks and fingerprints observe
-- the latest committed rows after table locks are held. REPEATABLE READ is
-- not used, because a snapshot taken before locks can miss commits that
-- occur between snapshot acquisition and lock acquisition.
-- Table locks do not freeze sequence state or unlocked catalog objects.
-- Complete application write freeze remains required.

BEGIN TRANSACTION ISOLATION LEVEL READ COMMITTED;

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '180s';
SET LOCAL idle_in_transaction_session_timeout = '180s';
SET LOCAL search_path = pg_catalog, public, pg_temp;

DO $identity$
BEGIN
  IF current_database() IS DISTINCT FROM 'postgres' THEN
    RAISE EXCEPTION
      'Installation refused: expected database postgres. current_database=%',
      current_database();
  END IF;

  IF current_database() IS NOT DISTINCT FROM 'freelance_crm_concurrency_test' THEN
    RAISE EXCEPTION
      'Installation refused: freelance_crm_concurrency_test is not the working database.';
  END IF;

  IF current_user IS DISTINCT FROM 'postgres'
    OR session_user IS DISTINCT FROM 'postgres'
  THEN
    RAISE EXCEPTION
      'Installation refused: expected current_user and session_user postgres. current_user=%, session_user=%',
      current_user,
      session_user;
  END IF;

  IF current_setting('transaction_read_only') IS DISTINCT FROM 'off' THEN
    RAISE EXCEPTION
      'Installation refused: expected a read-write installation transaction. transaction_read_only=%',
      current_setting('transaction_read_only');
  END IF;

  IF pg_catalog.inet_server_addr() IS NOT NULL
    OR pg_catalog.inet_client_addr() IS NOT NULL
  THEN
    RAISE EXCEPTION
      'Installation refused: expected a local Unix-domain socket connection.';
  END IF;

  IF pg_catalog.pg_is_in_recovery() THEN
    RAISE EXCEPTION
      'Installation refused: expected a writable primary database.';
  END IF;
END
$identity$;

-- Lock acquisition order.
-- Identity is verified before any application lock is taken.
-- The approved profile-grant order begins with auth.users, then public.profiles.
-- Required Auth metadata tables are locked immediately after auth.users.
-- This installer then locks the remaining application tables, takes ACCESS
-- EXCLUSIVE on public.projects for the privilege rewrite, and takes ACCESS
-- EXCLUSIVE on public.access_grants for the profile-grant foreign key.
-- public.access_grants is locked after public.projects so the privilege rewrite
-- and foreign-key install share one documented order.
-- Optional Auth and storage metadata tables are locked only when present.
-- This order does not eliminate the existing profile-deletion deadlock risk
-- between project-first relationship RPCs and profile-first deletion cascades.
-- If a required lock cannot be obtained within lock_timeout, the transaction
-- aborts. Unrelated infrastructure schemas are not locked.
-- Additional Auth and storage locks extend the maintenance window slightly.
-- Application write freeze remains mandatory for the whole window.
LOCK TABLE auth.users IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE auth.identities IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE auth.sessions IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE auth.refresh_tokens IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE public.profiles IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE public.users IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE public.clients IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE public.employees IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE public.employers IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE public.leads IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE public.projects IN ACCESS EXCLUSIVE MODE;
LOCK TABLE public.access_grants IN ACCESS EXCLUSIVE MODE;
LOCK TABLE public.project_assignments IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE public.tasks IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE public.task_updates IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE public.project_messages IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE public.project_message_reads IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE public.project_updates IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE public.project_milestones IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE public.invoices IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE public.invoice_items IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE public.invoice_payments IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE public.expenses IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE public.salary_records IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE public.payments IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE public.notifications IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE public.notification_email_status IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE public.email_outbox IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE public.workspace_settings IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE public.rate_limit_counters IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE public.project_github_connections IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE public.project_github_activity IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE storage.buckets IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE storage.objects IN SHARE ROW EXCLUSIVE MODE;

DO $lock_optional_metadata$
DECLARE
  relation_name text;
  optional_relations text[] := ARRAY[
    'auth.mfa_amr_claims',
    'auth.mfa_challenges',
    'auth.mfa_factors',
    'auth.mfa_recovery_code_sets',
    'auth.mfa_recovery_codes',
    'auth.oauth_authorizations',
    'auth.oauth_consents',
    'auth.one_time_tokens',
    'auth.audit_log_entries',
    'auth.webauthn_challenges',
    'auth.webauthn_credentials',
    'auth.scim_users',
    'auth.flow_state',
    'storage.s3_multipart_uploads',
    'storage.s3_multipart_uploads_parts',
    'storage.prefixes',
    'storage.migrations'
  ];
BEGIN
  FOREACH relation_name IN ARRAY optional_relations
  LOOP
    IF pg_catalog.to_regclass(relation_name) IS NOT NULL THEN
      EXECUTE pg_catalog.format(
        'LOCK TABLE %s IN SHARE ROW EXCLUSIVE MODE',
        pg_catalog.to_regclass(relation_name)
      );
    END IF;
  END LOOP;
END
$lock_optional_metadata$;

CREATE FUNCTION pg_temp.working_local_collapse_ws(body text)
RETURNS text
LANGUAGE sql
IMMUTABLE
AS $helper$
  SELECT pg_catalog.btrim(
    pg_catalog.regexp_replace(pg_catalog.btrim(COALESCE(body, '')), '[[:space:]]+', ' ', 'g')
  );
$helper$;

CREATE FUNCTION pg_temp.working_local_extract_literals(body text)
RETURNS text[]
LANGUAGE plpgsql
IMMUTABLE
AS $helper$
DECLARE
  result text[] := ARRAY[]::text[];
  idx integer := 1;
  body_length integer;
  literal text;
  current_char text;
BEGIN
  body_length := pg_catalog.length(COALESCE(body, ''));
  WHILE idx <= body_length LOOP
    current_char := pg_catalog.substr(body, idx, 1);
    IF current_char = '''' THEN
      idx := idx + 1;
      literal := '';
      WHILE idx <= body_length LOOP
        IF pg_catalog.substr(body, idx, 1) = ''''
          AND idx < body_length
          AND pg_catalog.substr(body, idx + 1, 1) = ''''
        THEN
          literal := literal || '''';
          idx := idx + 2;
        ELSIF pg_catalog.substr(body, idx, 1) = '''' THEN
          idx := idx + 1;
          EXIT;
        ELSE
          literal := literal || pg_catalog.substr(body, idx, 1);
          idx := idx + 1;
        END IF;
      END LOOP;
      result := result || literal;
    ELSE
      idx := idx + 1;
    END IF;
  END LOOP;
  RETURN result;
END;
$helper$;

CREATE FUNCTION pg_temp.working_local_extract_quoted_idents(body text)
RETURNS text[]
LANGUAGE plpgsql
IMMUTABLE
AS $helper$
DECLARE
  result text[] := ARRAY[]::text[];
  idx integer := 1;
  body_length integer;
  ident text;
  current_char text;
BEGIN
  body_length := pg_catalog.length(COALESCE(body, ''));
  WHILE idx <= body_length LOOP
    current_char := pg_catalog.substr(body, idx, 1);
    IF current_char = '"' THEN
      idx := idx + 1;
      ident := '';
      WHILE idx <= body_length LOOP
        IF pg_catalog.substr(body, idx, 1) = '"'
          AND idx < body_length
          AND pg_catalog.substr(body, idx + 1, 1) = '"'
        THEN
          ident := ident || '"';
          idx := idx + 2;
        ELSIF pg_catalog.substr(body, idx, 1) = '"' THEN
          idx := idx + 1;
          EXIT;
        ELSE
          ident := ident || pg_catalog.substr(body, idx, 1);
          idx := idx + 1;
        END IF;
      END LOOP;
      result := result || ident;
    ELSE
      idx := idx + 1;
    END IF;
  END LOOP;
  RETURN result;
END;
$helper$;

CREATE FUNCTION pg_temp.working_local_bodies_match(live_body text, expected_body text)
RETURNS boolean
LANGUAGE plpgsql
IMMUTABLE
AS $helper$
BEGIN
  IF live_body IS NULL
    OR expected_body IS NULL
    OR pg_catalog.btrim(live_body) = ''
    OR pg_catalog.btrim(expected_body) = ''
  THEN
    RETURN FALSE;
  END IF;

  IF pg_catalog.btrim(live_body) IS NOT DISTINCT FROM pg_catalog.btrim(expected_body) THEN
    RETURN TRUE;
  END IF;

  -- The only accepted nonsemantic difference is whitespace outside a change to
  -- string literals or quoted identifiers. Case is preserved.
  IF pg_temp.working_local_collapse_ws(live_body)
    IS DISTINCT FROM pg_temp.working_local_collapse_ws(expected_body)
  THEN
    RETURN FALSE;
  END IF;
  IF pg_temp.working_local_extract_literals(live_body)
    IS DISTINCT FROM pg_temp.working_local_extract_literals(expected_body)
  THEN
    RETURN FALSE;
  END IF;
  IF pg_temp.working_local_extract_quoted_idents(live_body)
    IS DISTINCT FROM pg_temp.working_local_extract_quoted_idents(expected_body)
  THEN
    RETURN FALSE;
  END IF;
  RETURN TRUE;
END;
$helper$;

CREATE TEMP TABLE working_local_expected_body (
  phase text NOT NULL,
  signature text NOT NULL,
  exact_body text NOT NULL,
  PRIMARY KEY (phase, signature)
) ON COMMIT DROP;

INSERT INTO working_local_expected_body (phase, signature, exact_body) VALUES ('baseline', 'public.reassign_project_client(text,uuid)', $expected_body$
declare
  locked_id integer;
  previous_client uuid;
  previous_developer uuid;
  previous_role text;
  client_role text;
  client_status text;
  canonical_id text;
begin
  if auth.uid() is null or auth.role() is distinct from 'authenticated' then
    raise exception 'Sign in before reassigning a project client.';
  end if;

  if not public.is_admin() then
    raise exception 'An active admin is required to reassign a project client.';
  end if;

  if target_client_id is null
    or target_project_id is null
    or btrim(target_project_id) !~ '^[0-9]{1,10}$'
    or btrim(target_project_id)::numeric > 2147483647
    or btrim(target_project_id)::integer::text is distinct from btrim(target_project_id)
  then
    raise exception 'That project was not found.';
  end if;

  select projects.id, projects.client_user_id, projects.developer_user_id
    into locked_id, previous_client, previous_developer
  from public.projects
  where projects.id = btrim(target_project_id)::integer
  for update;

  if locked_id is null then
    raise exception 'That project was not found.';
  end if;

  canonical_id := locked_id::text;

  select profiles.role, profiles.status
    into client_role, client_status
  from public.profiles
  where profiles.id = target_client_id;

  if client_role is distinct from 'client'
    or client_status is null
    or client_status not in (
      'pending_verification',
      'pending_approval',
      'active',
      'rejected',
      'inactive'
    )
  then
    raise exception 'Choose a client account.';
  end if;

  if previous_client is not null and previous_client is distinct from target_client_id then
    delete from public.access_grants
    where access_grants.user_id = previous_client
      and access_grants.resource = 'projects'
      and btrim(access_grants.record_id) = canonical_id;

    select profiles.role
      into previous_role
    from public.profiles
    where profiles.id = previous_client;

    if previous_role = 'client' then
      delete from public.project_assignments
      where project_assignments.user_id = previous_client
        and project_assignments.project_id = locked_id;
    end if;
  end if;

  insert into public.access_grants (user_id, resource, record_id)
  select target_client_id, 'projects', canonical_id
  where not exists (
    select 1
    from public.access_grants
    where access_grants.user_id = target_client_id
      and access_grants.resource = 'projects'
      and btrim(access_grants.record_id) = canonical_id
  );

  update public.projects
  set
    client_user_id = target_client_id,
    developer_user_id = case
      when previous_client is not null
        and previous_client is distinct from target_client_id
        and previous_developer is not distinct from previous_client
      then null
      else previous_developer
    end
  where projects.id = locked_id;

  if not found then
    raise exception 'The project client could not be saved.';
  end if;
end;
$expected_body$);
INSERT INTO working_local_expected_body (phase, signature, exact_body) VALUES ('baseline', 'public.reassign_project_client_expected(text,uuid,uuid)', $expected_body$
declare
  locked_id integer;
  locked_client uuid;
begin
  if auth.uid() is null or auth.role() is distinct from 'authenticated' then
    raise exception 'Sign in before reassigning a project client.';
  end if;

  if not public.is_admin() then
    raise exception 'An active admin is required to reassign a project client.';
  end if;

  if target_client_id is null then
    raise exception 'A client is required to reassign a project. Use clear_project_client to remove the association.';
  end if;

  if target_project_id is null
    or btrim(target_project_id) !~ '^[0-9]{1,10}$'
    or btrim(target_project_id)::numeric > 2147483647
    or btrim(target_project_id)::integer::text is distinct from btrim(target_project_id)
  then
    raise exception 'That project was not found.';
  end if;

  select projects.id, projects.client_user_id
    into locked_id, locked_client
  from public.projects
  where projects.id = btrim(target_project_id)::integer
  for update;

  if locked_id is null then
    raise exception 'That project was not found.';
  end if;

  if locked_client is distinct from expected_client_id then
    raise exception 'The project''s client association has changed. Refresh the project and try again.';
  end if;

  perform public.reassign_project_client(locked_id::text, target_client_id);
end;
$expected_body$);
INSERT INTO working_local_expected_body (phase, signature, exact_body) VALUES ('baseline', 'public.clear_project_client(text,uuid)', $expected_body$
declare
  locked_id integer;
  previous_client uuid;
  previous_developer uuid;
  previous_role text;
  canonical_id text;
begin
  if auth.uid() is null or auth.role() is distinct from 'authenticated' then
    raise exception 'Sign in before clearing a project client.';
  end if;

  if not public.is_admin() then
    raise exception 'An active admin is required to clear a project client.';
  end if;

  if target_project_id is null
    or btrim(target_project_id) !~ '^[0-9]{1,10}$'
    or btrim(target_project_id)::numeric > 2147483647
    or btrim(target_project_id)::integer::text is distinct from btrim(target_project_id)
  then
    raise exception 'That project was not found.';
  end if;

  select projects.id, projects.client_user_id, projects.developer_user_id
    into locked_id, previous_client, previous_developer
  from public.projects
  where projects.id = btrim(target_project_id)::integer
  for update;

  if locked_id is null then
    raise exception 'That project was not found.';
  end if;

  if previous_client is null then
    return;
  end if;

  if expected_client_id is distinct from previous_client then
    raise exception 'The project''s client association has changed. Refresh the project and try again.';
  end if;

  canonical_id := locked_id::text;

  delete from public.access_grants
  where access_grants.user_id = previous_client
    and access_grants.resource = 'projects'
    and btrim(access_grants.record_id) = canonical_id;

  select profiles.role
    into previous_role
  from public.profiles
  where profiles.id = previous_client;

  if previous_role = 'client' then
    delete from public.project_assignments
    where project_assignments.user_id = previous_client
      and project_assignments.project_id = locked_id;
  end if;

  update public.projects
  set
    client_user_id = null,
    developer_user_id = case
      when previous_developer is not distinct from previous_client then null
      else previous_developer
    end
  where projects.id = locked_id;

  if not found then
    raise exception 'The project client could not be cleared.';
  end if;
end;
$expected_body$);
INSERT INTO working_local_expected_body (phase, signature, exact_body) VALUES ('baseline', 'public.revoke_project_access(text,uuid,boolean)', $expected_body$
declare
  canonical_id text;
begin
  if auth.uid() is null or auth.role() is distinct from 'authenticated' then
    raise exception 'Sign in before revoking project access.';
  end if;

  if target_user_id is null or target_project_id is null or btrim(target_project_id) = '' then
    raise exception 'A project and a user are required to revoke project access.';
  end if;

  if not exists (
    select 1
    from public.profiles
    where profiles.id = auth.uid()
      and profiles.role = 'admin'
      and profiles.status = 'active'
  ) then
    raise exception 'An active admin is required to revoke project access.';
  end if;

  select projects.id::text
    into canonical_id
  from public.projects
  where projects.id::text = btrim(target_project_id)
  for update;

  if canonical_id is null then
    raise exception 'That project was not found.';
  end if;

  delete from public.access_grants
  where access_grants.user_id = target_user_id
    and access_grants.resource = 'projects'
    and btrim(access_grants.record_id) = canonical_id;

  update public.projects
  set
    client_user_id = case
      when projects.client_user_id = target_user_id then null
      else projects.client_user_id
    end,
    developer_user_id = case
      when projects.developer_user_id = target_user_id then null
      else projects.developer_user_id
    end
  where projects.id::text = canonical_id
    and (
      projects.client_user_id = target_user_id
      or projects.developer_user_id = target_user_id
    );

  if coalesce(remove_assignment, false) then
    delete from public.project_assignments
    where project_assignments.user_id = target_user_id
      and project_assignments.project_id::text = canonical_id;

    update public.tasks
    set assignee_user_id = null
    where tasks.assignee_user_id = target_user_id
      and tasks.project_id::text = canonical_id;
  end if;
end;
$expected_body$);
INSERT INTO working_local_expected_body (phase, signature, exact_body) VALUES ('baseline', 'public.projects_guard_client_eligibility()', $expected_body$declare
  client_role text;
  client_status text;
begin
  if tg_op = 'UPDATE'
    and new.client_user_id is not distinct from old.client_user_id
  then
    return new;
  end if;

  if new.client_user_id is null then
    return new;
  end if;

  -- Ordinary read. No profile lock. The status can change before commit.
  select profiles.role, profiles.status
    into client_role, client_status
  from public.profiles
  where profiles.id = new.client_user_id;

  if client_role is distinct from 'client'
    or client_status is distinct from 'active'
  then
    raise exception 'Choose a client account. Only active clients can be newly assigned to projects.';
  end if;

  return new;
end;$expected_body$);
INSERT INTO working_local_expected_body (phase, signature, exact_body) VALUES ('final', 'public.projects_guard_client_eligibility()', $expected_body$
declare
  client_role text;
  client_status text;
begin
  if tg_op = 'UPDATE'
    and new.client_user_id is not distinct from old.client_user_id
  then
    return new;
  end if;

  if new.client_user_id is null then
    return new;
  end if;

  -- Lock the target profile until this transaction ends. After a wait,
  -- READ COMMITTED returns the latest committed role and status.
  select profiles.role, profiles.status
    into client_role, client_status
  from public.profiles
  where profiles.id = new.client_user_id
  for share;

  if client_role is distinct from 'client'
    or client_status is distinct from 'active'
  then
    raise exception 'Choose a client account. Only active clients can be newly assigned to projects.';
  end if;

  return new;
end;
$expected_body$);
INSERT INTO working_local_expected_body (phase, signature, exact_body) VALUES ('final', 'public.reassign_project_client(text,uuid)', $expected_body$
DECLARE
  locked_id integer;
  previous_client uuid;
  previous_developer uuid;
  previous_role text;
  client_role text;
  client_status text;
  canonical_id text;
  grant_exists boolean;
BEGIN
  IF auth.uid() IS NULL OR auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'Sign in before reassigning a project client.';
  END IF;

  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'An active admin is required to reassign a project client.';
  END IF;

  IF target_client_id IS NULL
    OR target_project_id IS NULL
    OR pg_catalog.btrim(target_project_id) !~ '^[0-9]{1,10}$'
    OR pg_catalog.btrim(target_project_id)::numeric > 2147483647
    OR pg_catalog.btrim(target_project_id)::integer::text IS DISTINCT FROM pg_catalog.btrim(target_project_id)
  THEN
    RAISE EXCEPTION 'That project was not found.';
  END IF;

  SELECT projects.id, projects.client_user_id, projects.developer_user_id
    INTO locked_id, previous_client, previous_developer
  FROM public.projects
  WHERE projects.id = pg_catalog.btrim(target_project_id)::integer
  FOR UPDATE;

  IF locked_id IS NULL THEN
    RAISE EXCEPTION 'That project was not found.';
  END IF;

  canonical_id := locked_id::text;

  IF previous_client IS NOT NULL
    AND previous_client IS DISTINCT FROM target_client_id
    AND previous_client < target_client_id
  THEN
    PERFORM 1
    FROM public.profiles
    WHERE profiles.id = previous_client
    FOR SHARE;

    PERFORM 1
    FROM public.profiles
    WHERE profiles.id = target_client_id
    FOR SHARE;
  ELSIF previous_client IS NOT NULL
    AND previous_client IS DISTINCT FROM target_client_id
  THEN
    PERFORM 1
    FROM public.profiles
    WHERE profiles.id = target_client_id
    FOR SHARE;

    PERFORM 1
    FROM public.profiles
    WHERE profiles.id = previous_client
    FOR SHARE;
  ELSE
    PERFORM 1
    FROM public.profiles
    WHERE profiles.id = target_client_id
    FOR SHARE;
  END IF;

  SELECT profiles.role, profiles.status
    INTO client_role, client_status
  FROM public.profiles
  WHERE profiles.id = target_client_id;

  IF previous_client IS NOT DISTINCT FROM target_client_id THEN
    IF client_role IS DISTINCT FROM 'client'
      OR client_status IS NULL
      OR client_status NOT IN (
        'pending_verification',
        'pending_approval',
        'active',
        'rejected',
        'inactive'
      )
    THEN
      RAISE EXCEPTION 'Choose a client account.';
    END IF;
  ELSE
    IF client_role IS DISTINCT FROM 'client' THEN
      RAISE EXCEPTION 'Choose a client account.';
    END IF;

    IF client_status IS DISTINCT FROM 'active' THEN
      RAISE EXCEPTION 'Choose a client account. Only active clients can be newly assigned to projects.';
    END IF;
  END IF;

  IF previous_client IS NOT NULL AND previous_client IS DISTINCT FROM target_client_id THEN
    DELETE FROM public.access_grants
    WHERE access_grants.user_id = previous_client
      AND access_grants.resource = 'projects'
      AND pg_catalog.btrim(access_grants.record_id) = canonical_id;

    SELECT profiles.role
      INTO previous_role
    FROM public.profiles
    WHERE profiles.id = previous_client;

    IF previous_role = 'client' THEN
      DELETE FROM public.project_assignments
      WHERE project_assignments.user_id = previous_client
        AND project_assignments.project_id = locked_id;
    END IF;
  END IF;

  SELECT EXISTS (
    SELECT 1
    FROM public.access_grants
    WHERE access_grants.user_id = target_client_id
      AND access_grants.resource = 'projects'
      AND pg_catalog.btrim(access_grants.record_id) = canonical_id
  )
    INTO grant_exists;

  IF previous_client IS NOT DISTINCT FROM target_client_id THEN
    IF NOT grant_exists
      AND client_role = 'client'
      AND client_status = 'active'
    THEN
      INSERT INTO public.access_grants (user_id, resource, record_id)
      VALUES (target_client_id, 'projects', canonical_id);
    END IF;
  ELSIF NOT grant_exists THEN
    INSERT INTO public.access_grants (user_id, resource, record_id)
    VALUES (target_client_id, 'projects', canonical_id);
  END IF;

  UPDATE public.projects
  SET
    client_user_id = target_client_id,
    developer_user_id = CASE
      WHEN previous_client IS NOT NULL
        AND previous_client IS DISTINCT FROM target_client_id
        AND previous_developer IS NOT DISTINCT FROM previous_client
      THEN NULL
      ELSE previous_developer
    END
  WHERE projects.id = locked_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'The project client could not be saved.';
  END IF;
END;
$expected_body$);
INSERT INTO working_local_expected_body (phase, signature, exact_body) VALUES ('final', 'public.reassign_project_client_expected(text,uuid,uuid)', $expected_body$
DECLARE
  locked_id integer;
  locked_client uuid;
BEGIN
  IF auth.uid() IS NULL OR auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'Sign in before reassigning a project client.';
  END IF;

  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'An active admin is required to reassign a project client.';
  END IF;

  IF target_client_id IS NULL THEN
    RAISE EXCEPTION 'A client is required to reassign a project. Use clear_project_client to remove the association.';
  END IF;

  IF target_project_id IS NULL
    OR pg_catalog.btrim(target_project_id) !~ '^[0-9]{1,10}$'
    OR pg_catalog.btrim(target_project_id)::numeric > 2147483647
    OR pg_catalog.btrim(target_project_id)::integer::text IS DISTINCT FROM pg_catalog.btrim(target_project_id)
  THEN
    RAISE EXCEPTION 'That project was not found.';
  END IF;

  SELECT projects.id, projects.client_user_id
    INTO locked_id, locked_client
  FROM public.projects
  WHERE projects.id = pg_catalog.btrim(target_project_id)::integer
  FOR UPDATE;

  IF locked_id IS NULL THEN
    RAISE EXCEPTION 'That project was not found.';
  END IF;

  IF locked_client IS DISTINCT FROM expected_client_id THEN
    RAISE EXCEPTION 'The project''s client association has changed. Refresh the project and try again.';
  END IF;

  PERFORM public.reassign_project_client(locked_id::text, target_client_id);
END;
$expected_body$);
INSERT INTO working_local_expected_body (phase, signature, exact_body) VALUES ('final', 'public.clear_project_client(text,uuid)', $expected_body$
DECLARE
  locked_id integer;
  previous_client uuid;
  previous_developer uuid;
  previous_role text;
  canonical_id text;
BEGIN
  IF auth.uid() IS NULL OR auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'Sign in before clearing a project client.';
  END IF;

  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'An active admin is required to clear a project client.';
  END IF;

  IF target_project_id IS NULL
    OR pg_catalog.btrim(target_project_id) !~ '^[0-9]{1,10}$'
    OR pg_catalog.btrim(target_project_id)::numeric > 2147483647
    OR pg_catalog.btrim(target_project_id)::integer::text IS DISTINCT FROM pg_catalog.btrim(target_project_id)
  THEN
    RAISE EXCEPTION 'That project was not found.';
  END IF;

  SELECT projects.id, projects.client_user_id, projects.developer_user_id
    INTO locked_id, previous_client, previous_developer
  FROM public.projects
  WHERE projects.id = pg_catalog.btrim(target_project_id)::integer
  FOR UPDATE;

  IF locked_id IS NULL THEN
    RAISE EXCEPTION 'That project was not found.';
  END IF;

  IF previous_client IS NULL THEN
    RETURN;
  END IF;

  IF expected_client_id IS DISTINCT FROM previous_client THEN
    RAISE EXCEPTION 'The project''s client association has changed. Refresh the project and try again.';
  END IF;

  canonical_id := locked_id::text;

  PERFORM 1
  FROM public.profiles
  WHERE profiles.id = previous_client
  FOR SHARE;

  DELETE FROM public.access_grants
  WHERE access_grants.user_id = previous_client
    AND access_grants.resource = 'projects'
    AND pg_catalog.btrim(access_grants.record_id) = canonical_id;

  SELECT profiles.role
    INTO previous_role
  FROM public.profiles
  WHERE profiles.id = previous_client;

  IF previous_role = 'client' THEN
    DELETE FROM public.project_assignments
    WHERE project_assignments.user_id = previous_client
      AND project_assignments.project_id = locked_id;
  END IF;

  UPDATE public.projects
  SET
    client_user_id = NULL,
    developer_user_id = CASE
      WHEN previous_developer IS NOT DISTINCT FROM previous_client THEN NULL
      ELSE previous_developer
    END
  WHERE projects.id = locked_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'The project client could not be cleared.';
  END IF;
END;
$expected_body$);
INSERT INTO working_local_expected_body (phase, signature, exact_body) VALUES ('final', 'public.revoke_project_access(text,uuid,boolean)', $expected_body$
DECLARE
  canonical_id text;
BEGIN
  IF auth.uid() IS NULL OR auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'Sign in before revoking project access.';
  END IF;

  IF target_user_id IS NULL OR target_project_id IS NULL OR pg_catalog.btrim(target_project_id) = '' THEN
    RAISE EXCEPTION 'A project and a user are required to revoke project access.';
  END IF;

  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'An active admin is required to revoke project access.';
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM public.profiles
    WHERE profiles.id = auth.uid()
      AND profiles.role = 'admin'
      AND profiles.status = 'active'
  ) THEN
    RAISE EXCEPTION 'An active admin is required to revoke project access.';
  END IF;

  SELECT projects.id::text
    INTO canonical_id
  FROM public.projects
  WHERE projects.id::text = pg_catalog.btrim(target_project_id)
  FOR UPDATE;

  IF canonical_id IS NULL THEN
    RAISE EXCEPTION 'That project was not found.';
  END IF;

  DELETE FROM public.access_grants
  WHERE access_grants.user_id = target_user_id
    AND access_grants.resource = 'projects'
    AND pg_catalog.btrim(access_grants.record_id) = canonical_id;

  UPDATE public.projects
  SET
    client_user_id = CASE
      WHEN projects.client_user_id = target_user_id THEN NULL
      ELSE projects.client_user_id
    END,
    developer_user_id = CASE
      WHEN projects.developer_user_id = target_user_id THEN NULL
      ELSE projects.developer_user_id
    END
  WHERE projects.id::text = canonical_id
    AND (
      projects.client_user_id = target_user_id
      OR projects.developer_user_id = target_user_id
    );

  IF COALESCE(remove_assignment, false) THEN
    DELETE FROM public.project_assignments
    WHERE project_assignments.user_id = target_user_id
      AND project_assignments.project_id::text = canonical_id;

    UPDATE public.tasks
    SET assignee_user_id = NULL
    WHERE tasks.assignee_user_id = target_user_id
      AND tasks.project_id::text = canonical_id;
  END IF;
END;
$expected_body$);
INSERT INTO working_local_expected_body (phase, signature, exact_body) VALUES ('final', 'public.save_project_atomic(text,uuid,text,uuid,uuid,text,uuid,text,integer,numeric,text,text,date,date,text)', $expected_body$
DECLARE
  locked_id integer;
  locked_client uuid;
  locked_employer uuid;
  locked_status text;
  trimmed_name text;
  trimmed_description text;
  trimmed_scope text;
  trimmed_status text;
  employer_role text;
  employer_status text;
  profile_to_lock uuid;
  lock_ids uuid[] := ARRAY[]::uuid[];
BEGIN
  IF auth.uid() IS NULL OR auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'Sign in before saving a project.';
  END IF;

  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'An active admin is required to save a project.';
  END IF;

  IF target_project_id IS NULL
    OR pg_catalog.btrim(target_project_id) !~ '^[0-9]{1,10}$'
    OR pg_catalog.btrim(target_project_id)::numeric > 2147483647
    OR pg_catalog.btrim(target_project_id)::integer::text IS DISTINCT FROM pg_catalog.btrim(target_project_id)
  THEN
    RAISE EXCEPTION 'That project was not found.';
  END IF;

  IF client_intent IS NULL
    OR client_intent NOT IN ('unchanged', 'assign', 'replace', 'clear')
  THEN
    RAISE EXCEPTION 'The client change is incomplete.';
  END IF;

  IF employer_intent IS NULL
    OR employer_intent NOT IN ('unchanged', 'set')
  THEN
    RAISE EXCEPTION 'The employer change is incomplete.';
  END IF;

  IF client_intent = 'assign' THEN
    IF expected_client_id IS NOT NULL OR target_client_id IS NULL THEN
      RAISE EXCEPTION 'The client change is incomplete.';
    END IF;
  ELSIF client_intent = 'replace' THEN
    IF expected_client_id IS NULL
      OR target_client_id IS NULL
      OR target_client_id IS NOT DISTINCT FROM expected_client_id
    THEN
      RAISE EXCEPTION 'The client change is incomplete.';
    END IF;
  ELSIF client_intent = 'clear' THEN
    IF expected_client_id IS NULL OR target_client_id IS NOT NULL THEN
      RAISE EXCEPTION 'The client change is incomplete.';
    END IF;
  END IF;

  trimmed_name := pg_catalog.btrim(coalesce(project_name, ''));
  IF trimmed_name = '' THEN
    RAISE EXCEPTION 'Project name is required.';
  END IF;

  IF project_lead_id IS NULL OR project_lead_id <= 0 THEN
    RAISE EXCEPTION 'Project lead is required.';
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM public.leads
    WHERE leads.id = project_lead_id
  ) THEN
    RAISE EXCEPTION 'Project lead is required.';
  END IF;

  IF project_budget IS NULL OR project_budget < 0 THEN
    RAISE EXCEPTION 'Budget is required and must be a valid number that is zero or greater.';
  END IF;

  IF project_start_date IS NOT NULL
    AND project_deadline IS NOT NULL
    AND project_deadline < project_start_date
  THEN
    RAISE EXCEPTION 'Deadline cannot be earlier than the start date.';
  END IF;

  trimmed_status := pg_catalog.btrim(coalesce(project_status, ''));
  IF trimmed_status = '' THEN
    RAISE EXCEPTION 'Choose a valid project status.';
  END IF;

  trimmed_description := nullif(pg_catalog.btrim(coalesce(project_description, '')), '');
  trimmed_scope := nullif(pg_catalog.btrim(coalesce(project_scope, '')), '');

  SELECT
    projects.id,
    projects.client_user_id,
    projects.employer_user_id,
    projects.status
    INTO
      locked_id,
      locked_client,
      locked_employer,
      locked_status
  FROM public.projects
  WHERE projects.id = pg_catalog.btrim(target_project_id)::integer
  FOR UPDATE;

  IF locked_id IS NULL THEN
    RAISE EXCEPTION 'That project was not found.';
  END IF;

  IF trimmed_status NOT IN ('pending', 'in_progress', 'completed', 'on_hold')
    AND trimmed_status IS DISTINCT FROM locked_status
  THEN
    RAISE EXCEPTION 'Choose a valid project status.';
  END IF;

  IF client_intent IN ('assign', 'replace', 'clear')
    AND locked_client IS DISTINCT FROM expected_client_id
  THEN
    RAISE EXCEPTION 'The project''s client association has changed. Refresh the project and try again.';
  END IF;

  IF employer_intent = 'set'
    AND locked_employer IS DISTINCT FROM expected_employer_id
  THEN
    RAISE EXCEPTION 'The project''s employer association has changed. Refresh the project and try again.';
  END IF;

  IF client_intent IN ('assign', 'replace') THEN
    lock_ids := lock_ids || target_client_id;
    IF expected_client_id IS NOT NULL THEN
      lock_ids := lock_ids || expected_client_id;
    END IF;
  ELSIF client_intent = 'clear' THEN
    lock_ids := lock_ids || expected_client_id;
  END IF;

  IF employer_intent = 'set'
    AND target_employer_id IS NOT NULL
    AND target_employer_id IS DISTINCT FROM locked_employer
  THEN
    lock_ids := lock_ids || target_employer_id;
  END IF;

  FOR profile_to_lock IN
    SELECT DISTINCT candidate.lock_id
    FROM unnest(lock_ids) AS candidate(lock_id)
    WHERE candidate.lock_id IS NOT NULL
    ORDER BY candidate.lock_id
  LOOP
    PERFORM 1
    FROM public.profiles
    WHERE profiles.id = profile_to_lock
    FOR SHARE;
  END LOOP;

  IF employer_intent = 'set'
    AND target_employer_id IS NOT NULL
    AND target_employer_id IS DISTINCT FROM locked_employer
  THEN
    SELECT profiles.role, profiles.status
      INTO employer_role, employer_status
    FROM public.profiles
    WHERE profiles.id = target_employer_id;

    IF employer_role IS DISTINCT FROM 'employer'
      OR employer_status IS DISTINCT FROM 'active'
    THEN
      RAISE EXCEPTION 'Choose an employer account. Only active employers can be newly assigned to projects.';
    END IF;

    PERFORM 1
    FROM public.employers
    WHERE employers.user_id = target_employer_id
    FOR SHARE;

    IF NOT EXISTS (
      SELECT 1
      FROM public.employers
      WHERE employers.user_id = target_employer_id
    ) THEN
      RAISE EXCEPTION 'Choose an employer account. Only active employers can be newly assigned to projects.';
    END IF;
  END IF;

  IF client_intent IN ('assign', 'replace') THEN
    PERFORM public.reassign_project_client_expected(
      locked_id::text,
      expected_client_id,
      target_client_id
    );
  ELSIF client_intent = 'clear' THEN
    PERFORM public.clear_project_client(locked_id::text, expected_client_id);
  END IF;

  UPDATE public.projects
  SET
    name = trimmed_name,
    lead_id = project_lead_id,
    budget = project_budget,
    description = trimmed_description,
    status = trimmed_status,
    start_date = project_start_date,
    deadline = project_deadline,
    scope = trimmed_scope,
    employer_user_id = CASE
      WHEN employer_intent = 'set' THEN target_employer_id
      ELSE locked_employer
    END
  WHERE projects.id = locked_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'The project could not be saved.';
  END IF;

  RETURN locked_id;
END;
$expected_body$);

CREATE TEMP TABLE working_local_preserved_relation (
  relation_name text PRIMARY KEY,
  required boolean NOT NULL
) ON COMMIT DROP;

INSERT INTO working_local_preserved_relation (relation_name, required) VALUES
  ('auth.users', TRUE),
  ('auth.identities', TRUE),
  ('auth.sessions', TRUE),
  ('auth.refresh_tokens', TRUE),
  ('public.users', TRUE),
  ('public.profiles', TRUE),
  ('public.projects', TRUE),
  ('public.access_grants', TRUE),
  ('public.project_assignments', TRUE),
  ('public.tasks', TRUE),
  ('public.clients', TRUE),
  ('public.employees', TRUE),
  ('public.employers', TRUE),
  ('public.leads', TRUE),
  ('public.project_milestones', TRUE),
  ('public.project_updates', TRUE),
  ('public.project_messages', TRUE),
  ('public.project_message_reads', TRUE),
  ('public.task_updates', TRUE),
  ('public.invoices', TRUE),
  ('public.invoice_items', TRUE),
  ('public.invoice_payments', TRUE),
  ('public.expenses', TRUE),
  ('public.salary_records', TRUE),
  ('public.payments', TRUE),
  ('public.notifications', TRUE),
  ('public.notification_email_status', TRUE),
  ('public.email_outbox', TRUE),
  ('public.workspace_settings', TRUE),
  ('public.rate_limit_counters', TRUE),
  ('public.project_github_connections', TRUE),
  ('public.project_github_activity', TRUE),
  ('storage.buckets', TRUE),
  ('storage.objects', TRUE);

INSERT INTO working_local_preserved_relation (relation_name, required)
SELECT optional.relation_name, FALSE
FROM (
  VALUES
    ('auth.mfa_amr_claims'),
    ('auth.mfa_challenges'),
    ('auth.mfa_factors'),
    ('auth.mfa_recovery_code_sets'),
    ('auth.mfa_recovery_codes'),
    ('auth.oauth_authorizations'),
    ('auth.oauth_consents'),
    ('auth.one_time_tokens'),
    ('auth.audit_log_entries'),
    ('auth.webauthn_challenges'),
    ('auth.webauthn_credentials'),
    ('auth.scim_users'),
    ('auth.flow_state'),
    ('storage.s3_multipart_uploads'),
    ('storage.s3_multipart_uploads_parts'),
    ('storage.prefixes'),
    ('storage.migrations')
) AS optional(relation_name)
WHERE pg_catalog.to_regclass(optional.relation_name) IS NOT NULL;

CREATE TEMP TABLE working_local_function_snapshot ON COMMIT DROP AS
SELECT
  n.nspname AS schema_name,
  p.proname AS function_name,
  p.oid::regprocedure AS function_identity,
  pg_catalog.pg_get_userbyid(p.proowner) AS owner,
  p.prosecdef AS security_definer,
  p.provolatile AS volatility,
  p.proconfig AS config,
  p.proargnames AS argument_names,
  pg_catalog.pg_get_function_result(p.oid) AS return_type,
  p.prosrc AS body,
  pg_catalog.pg_get_functiondef(p.oid) AS definition,
  pg_catalog.obj_description(p.oid, 'pg_proc') AS comment,
  pg_catalog.has_function_privilege('authenticated', p.oid, 'EXECUTE') AS authenticated_execute,
  pg_catalog.has_function_privilege('anon', p.oid, 'EXECUTE') AS anon_execute,
  pg_catalog.has_function_privilege('service_role', p.oid, 'EXECUTE') AS service_role_execute,
  pg_catalog.has_function_privilege('postgres', p.oid, 'EXECUTE') AS postgres_execute
FROM pg_catalog.pg_proc AS p
JOIN pg_catalog.pg_namespace AS n
  ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
  AND p.proname NOT IN (
    'reassign_project_client',
    'reassign_project_client_expected',
    'clear_project_client',
    'revoke_project_access',
    'projects_guard_client_eligibility',
    'save_project_atomic'
  );

CREATE TEMP TABLE working_local_trigger_snapshot ON COMMIT DROP AS
SELECT
  n.nspname AS schema_name,
  c.relname AS table_name,
  t.tgname AS trigger_name,
  t.tgenabled AS enabled_status,
  t.tgisinternal AS is_internal,
  t.tgconstraint AS constraint_oid,
  pg_catalog.pg_get_triggerdef(t.oid, true) AS trigger_definition
FROM pg_catalog.pg_trigger AS t
JOIN pg_catalog.pg_class AS c
  ON c.oid = t.tgrelid
JOIN pg_catalog.pg_namespace AS n
  ON n.oid = c.relnamespace
WHERE n.nspname IN ('public', 'auth', 'storage');

CREATE TEMP TABLE working_local_policy_snapshot ON COMMIT DROP AS
SELECT
  policy_row.schemaname,
  policy_row.tablename,
  policy_row.policyname,
  policy_row.permissive,
  policy_row.roles,
  policy_row.cmd,
  policy_row.qual,
  policy_row.with_check
FROM pg_catalog.pg_policies AS policy_row
WHERE policy_row.schemaname IN ('public', 'auth', 'storage');

CREATE TEMP TABLE working_local_rls_snapshot ON COMMIT DROP AS
SELECT
  n.nspname AS schema_name,
  c.relname AS table_name,
  c.relrowsecurity AS rls_enabled,
  c.relforcerowsecurity AS rls_forced,
  pg_catalog.pg_get_userbyid(c.relowner) AS owner
FROM pg_catalog.pg_class AS c
JOIN pg_catalog.pg_namespace AS n
  ON n.oid = c.relnamespace
WHERE n.nspname IN ('public', 'auth', 'storage')
  AND c.relkind = 'r';

CREATE TEMP TABLE working_local_column_snapshot ON COMMIT DROP AS
SELECT
  n.nspname AS schema_name,
  c.relname AS table_name,
  a.attname AS column_name,
  a.attnum AS column_number,
  pg_catalog.format_type(a.atttypid, a.atttypmod) AS data_type,
  a.attnotnull AS not_null
FROM pg_catalog.pg_attribute AS a
JOIN pg_catalog.pg_class AS c
  ON c.oid = a.attrelid
JOIN pg_catalog.pg_namespace AS n
  ON n.oid = c.relnamespace
WHERE n.nspname IN ('public', 'auth', 'storage')
  AND c.relkind = 'r'
  AND a.attnum > 0
  AND NOT a.attisdropped;

CREATE TEMP TABLE working_local_constraint_snapshot ON COMMIT DROP AS
SELECT
  n.nspname AS schema_name,
  c.relname AS table_name,
  con.conname AS constraint_name,
  con.contype AS constraint_type,
  con.convalidated AS constraint_validated,
  con.condeferrable AS constraint_deferrable,
  con.condeferred AS constraint_initially_deferred,
  con.confdeltype AS delete_action,
  con.confupdtype AS update_action,
  pg_catalog.pg_get_constraintdef(con.oid, true) AS definition
FROM pg_catalog.pg_constraint AS con
JOIN pg_catalog.pg_class AS c
  ON c.oid = con.conrelid
JOIN pg_catalog.pg_namespace AS n
  ON n.oid = c.relnamespace
WHERE n.nspname IN ('public', 'auth', 'storage');

CREATE TEMP TABLE working_local_index_snapshot ON COMMIT DROP AS
SELECT
  n.nspname AS schema_name,
  t.relname AS table_name,
  idx.relname AS index_name,
  i.indisunique AS is_unique,
  i.indisprimary AS is_primary,
  i.indisvalid AS is_valid,
  pg_catalog.pg_get_indexdef(i.indexrelid) AS definition
FROM pg_catalog.pg_index AS i
JOIN pg_catalog.pg_class AS idx
  ON idx.oid = i.indexrelid
JOIN pg_catalog.pg_class AS t
  ON t.oid = i.indrelid
JOIN pg_catalog.pg_namespace AS n
  ON n.oid = t.relnamespace
WHERE n.nspname IN ('public', 'auth', 'storage');

CREATE TEMP TABLE working_local_table_acl_snapshot ON COMMIT DROP AS
SELECT
  n.nspname AS schema_name,
  c.relname AS table_name,
  c.relacl::text AS table_acl
FROM pg_catalog.pg_class AS c
JOIN pg_catalog.pg_namespace AS n
  ON n.oid = c.relnamespace
WHERE n.nspname IN ('public', 'auth', 'storage')
  AND c.relkind = 'r';

CREATE TEMP TABLE working_local_column_acl_snapshot ON COMMIT DROP AS
SELECT
  n.nspname AS schema_name,
  c.relname AS table_name,
  a.attname AS column_name,
  a.attacl::text AS column_acl
FROM pg_catalog.pg_attribute AS a
JOIN pg_catalog.pg_class AS c
  ON c.oid = a.attrelid
JOIN pg_catalog.pg_namespace AS n
  ON n.oid = c.relnamespace
WHERE n.nspname IN ('public', 'auth', 'storage')
  AND c.relkind = 'r'
  AND a.attnum > 0
  AND NOT a.attisdropped;

CREATE TEMP TABLE working_local_sequence_snapshot (
  schema_name text NOT NULL,
  sequence_name text NOT NULL,
  last_value bigint,
  is_called boolean,
  PRIMARY KEY (schema_name, sequence_name)
) ON COMMIT DROP;

DO $sequence_before$
DECLARE
  sequence_schema text;
  sequence_name text;
  sequence_last_value bigint;
  sequence_is_called boolean;
BEGIN
  FOR sequence_schema, sequence_name IN
    SELECT n.nspname, c.relname
    FROM pg_catalog.pg_class AS c
    JOIN pg_catalog.pg_namespace AS n
      ON n.oid = c.relnamespace
    WHERE c.relkind = 'S'
      AND n.nspname IN ('public', 'auth', 'storage')
    ORDER BY n.nspname, c.relname
  LOOP
    EXECUTE pg_catalog.format(
      'SELECT last_value, is_called FROM %I.%I',
      sequence_schema,
      sequence_name
    ) INTO sequence_last_value, sequence_is_called;
    INSERT INTO working_local_sequence_snapshot (
      schema_name, sequence_name, last_value, is_called
    ) VALUES (
      sequence_schema, sequence_name, sequence_last_value, sequence_is_called
    );
  END LOOP;
END
$sequence_before$;

CREATE TEMP TABLE working_local_privilege_snapshot ON COMMIT DROP AS
SELECT
  pg_catalog.has_table_privilege('authenticated', 'public.projects', 'SELECT') AS authenticated_select,
  pg_catalog.has_table_privilege('authenticated', 'public.projects', 'INSERT') AS authenticated_insert,
  pg_catalog.has_table_privilege('authenticated', 'public.projects', 'DELETE') AS authenticated_delete,
  pg_catalog.has_table_privilege('anon', 'public.projects', 'SELECT') AS anon_select,
  pg_catalog.has_table_privilege('anon', 'public.projects', 'INSERT') AS anon_insert,
  pg_catalog.has_table_privilege('anon', 'public.projects', 'DELETE') AS anon_delete,
  pg_catalog.has_table_privilege('service_role', 'public.projects', 'SELECT') AS service_role_select,
  pg_catalog.has_table_privilege('service_role', 'public.projects', 'INSERT') AS service_role_insert,
  pg_catalog.has_table_privilege('service_role', 'public.projects', 'DELETE') AS service_role_delete,
  pg_catalog.has_column_privilege('authenticated', 'public.projects', 'name', 'SELECT') AS authenticated_select_name,
  pg_catalog.has_column_privilege('authenticated', 'public.projects', 'client_user_id', 'SELECT') AS authenticated_select_client,
  pg_catalog.has_column_privilege('authenticated', 'public.projects', 'budget', 'SELECT') AS authenticated_select_budget,
  pg_catalog.has_column_privilege('authenticated', 'public.projects', 'lead_id', 'SELECT') AS authenticated_select_lead,
  pg_catalog.has_table_privilege('authenticated', 'public.profiles', 'SELECT') AS profiles_authenticated_select,
  pg_catalog.has_table_privilege('authenticated', 'public.profiles', 'UPDATE') AS profiles_authenticated_update,
  pg_catalog.has_table_privilege('authenticated', 'public.access_grants', 'SELECT') AS grants_authenticated_select,
  pg_catalog.has_table_privilege('authenticated', 'public.access_grants', 'INSERT') AS grants_authenticated_insert,
  pg_catalog.has_table_privilege('authenticated', 'public.access_grants', 'DELETE') AS grants_authenticated_delete;

CREATE TEMP TABLE working_local_row_fingerprint (
  relation_name text PRIMARY KEY,
  row_count bigint NOT NULL,
  fingerprint text NOT NULL
) ON COMMIT DROP;

DO $preflight$
DECLARE
  function_oid regprocedure;
  function_owner text;
  argument_names text[];
  expected_argument_names text[];
  return_type text;
  live_body text;
  expected_body text;
  security_definer boolean;
  search_path_setting text;
  volatility "char";
  trigger_enabled "char";
  trigger_def text;
  trigger_type smallint;
  trigger_nargs smallint;
  trigger_qual text;
  trigger_function text;
  trigger_attr_first smallint;
  trigger_attr_second smallint;
  client_user_id_attnum smallint;
  auth_fk_count integer;
  profile_fk_count integer;
  relation_name text;
  required_relations text[] := ARRAY[
    'auth.users',
    'auth.identities',
    'auth.sessions',
    'auth.refresh_tokens',
    'public.users',
    'public.profiles',
    'public.projects',
    'public.access_grants',
    'public.project_assignments',
    'public.tasks',
    'public.clients',
    'public.employees',
    'public.employers',
    'public.leads',
    'public.project_milestones',
    'public.project_updates',
    'public.project_messages',
    'public.project_message_reads',
    'public.task_updates',
    'public.invoices',
    'public.invoice_items',
    'public.invoice_payments',
    'public.expenses',
    'public.salary_records',
    'public.payments',
    'public.notifications',
    'public.notification_email_status',
    'public.email_outbox',
    'public.workspace_settings',
    'public.rate_limit_counters',
    'public.project_github_connections',
    'public.project_github_activity',
    'storage.buckets',
    'storage.objects'
  ];
  required_helpers text[] := ARRAY[
    'public.is_admin()',
    'public.can_read_record(text,text)',
    'public.app_role()',
    'public.profile_status()',
    'public.is_project_member(text)',
    'public.projects_guard_progress()',
    'public.apply_project_progress(integer)',
    'public.tasks_sync_project_progress()',
    'auth.uid()',
    'auth.role()'
  ];
  helper_name text;
  column_name text;
  required_project_columns text[] := ARRAY[
    'id', 'lead_id', 'name', 'description', 'budget', 'status', 'start_date',
    'deadline', 'assigned_to', 'created_at', 'updated_at', 'client_user_id',
    'employer_user_id', 'developer_user_id', 'scope', 'progress'
  ];
BEGIN
  FOREACH relation_name IN ARRAY required_relations
  LOOP
    IF pg_catalog.to_regclass(relation_name) IS NULL THEN
      RAISE EXCEPTION 'Required relation % is missing. Installation was not applied.', relation_name;
    END IF;
  END LOOP;

  FOREACH helper_name IN ARRAY required_helpers
  LOOP
    IF pg_catalog.to_regprocedure(helper_name) IS NULL THEN
      RAISE EXCEPTION 'Required authorization helper % is missing. Installation was not applied.', helper_name;
    END IF;
  END LOOP;

  IF NOT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_proc AS p
    WHERE p.oid = pg_catalog.to_regprocedure('public.apply_project_progress(integer)')
      AND p.prosecdef
      AND pg_catalog.pg_get_function_result(p.oid) = 'void'
      AND p.proargnames IS NOT DISTINCT FROM ARRAY['target_project_id']::text[]
  ) OR NOT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_proc AS p
    WHERE p.oid = pg_catalog.to_regprocedure('public.tasks_sync_project_progress()')
      AND p.prosecdef
      AND pg_catalog.pg_get_function_result(p.oid) = 'trigger'
  ) OR NOT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_proc AS p
    WHERE p.oid = pg_catalog.to_regprocedure('public.projects_guard_progress()')
      AND pg_catalog.pg_get_function_result(p.oid) = 'trigger'
  ) THEN
    RAISE EXCEPTION 'A required progress helper is missing the reviewed signature or security metadata. Installation was not applied.';
  END IF;

  FOREACH column_name IN ARRAY required_project_columns
  LOOP
    IF NOT EXISTS (
      SELECT 1
      FROM pg_catalog.pg_attribute AS a
      WHERE a.attrelid = pg_catalog.to_regclass('public.projects')
        AND a.attname = column_name
        AND a.attnum > 0
        AND NOT a.attisdropped
    ) THEN
      RAISE EXCEPTION 'public.projects.% is missing. Installation was not applied.', column_name;
    END IF;
  END LOOP;

  IF NOT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_attribute AS a
    WHERE a.attrelid = pg_catalog.to_regclass('public.leads')
      AND a.attname = 'client_user_id'
      AND NOT a.attisdropped
  ) OR NOT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_attribute AS a
    WHERE a.attrelid = pg_catalog.to_regclass('public.leads')
      AND a.attname = 'converted_at'
      AND NOT a.attisdropped
  ) THEN
    RAISE EXCEPTION 'Lead client-link columns are missing. Installation was not applied.';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_class
    WHERE oid = pg_catalog.to_regclass('public.projects') AND relrowsecurity
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_class
    WHERE oid = pg_catalog.to_regclass('public.profiles') AND relrowsecurity
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_class
    WHERE oid = pg_catalog.to_regclass('public.access_grants') AND relrowsecurity
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_class
    WHERE oid = pg_catalog.to_regclass('public.tasks') AND relrowsecurity
  ) THEN
    RAISE EXCEPTION 'RLS is not enabled on a required table. Installation was not applied.';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_policies
    WHERE schemaname = 'public' AND tablename = 'projects' AND policyname = 'crm_admin_write'
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_policies
    WHERE schemaname = 'public' AND tablename = 'projects' AND policyname = 'crm_member_select'
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_policies
    WHERE schemaname = 'public' AND tablename = 'profiles' AND policyname = 'profiles_select'
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_policies
    WHERE schemaname = 'public' AND tablename = 'access_grants' AND policyname = 'grants_admin_write'
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_policies
    WHERE schemaname = 'public' AND tablename = 'tasks' AND policyname = 'tasks_select'
  ) THEN
    RAISE EXCEPTION 'A required RLS policy is missing. Installation was not applied.';
  END IF;

  IF (
    SELECT count(*)
    FROM pg_catalog.pg_proc AS p
    JOIN pg_catalog.pg_namespace AS n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.proname = 'save_project_atomic'
  ) <> 0 THEN
    RAISE EXCEPTION 'A save_project_atomic overload is already present. Installation was not applied.';
  END IF;

  IF (
    SELECT count(*)
    FROM pg_catalog.pg_proc AS p
    JOIN pg_catalog.pg_namespace AS n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.proname IN (
        'reassign_project_client',
        'reassign_project_client_expected',
        'clear_project_client',
        'revoke_project_access',
        'projects_guard_client_eligibility'
      )
  ) <> 5 THEN
    RAISE EXCEPTION 'An unexpected relationship or eligibility overload is present. Installation was not applied.';
  END IF;

  FOREACH function_oid IN ARRAY ARRAY[
    pg_catalog.to_regprocedure('public.reassign_project_client(text,uuid)'),
    pg_catalog.to_regprocedure('public.reassign_project_client_expected(text,uuid,uuid)'),
    pg_catalog.to_regprocedure('public.clear_project_client(text,uuid)'),
    pg_catalog.to_regprocedure('public.revoke_project_access(text,uuid,boolean)')
  ]
  LOOP
    IF function_oid IS NULL THEN
      RAISE EXCEPTION 'A required baseline relationship RPC is missing. Installation was not applied.';
    END IF;

    expected_argument_names := CASE function_oid
      WHEN pg_catalog.to_regprocedure('public.reassign_project_client(text,uuid)') THEN
        ARRAY['target_project_id', 'target_client_id']::text[]
      WHEN pg_catalog.to_regprocedure('public.reassign_project_client_expected(text,uuid,uuid)') THEN
        ARRAY['target_project_id', 'expected_client_id', 'target_client_id']::text[]
      WHEN pg_catalog.to_regprocedure('public.clear_project_client(text,uuid)') THEN
        ARRAY['target_project_id', 'expected_client_id']::text[]
      ELSE
        ARRAY['target_project_id', 'target_user_id', 'remove_assignment']::text[]
    END;

    SELECT
      pg_catalog.pg_get_userbyid(p.proowner),
      p.proargnames,
      pg_catalog.pg_get_function_result(p.oid),
      p.prosrc,
      p.prosecdef,
      p.provolatile,
      (
        SELECT pg_catalog.btrim(pg_catalog.split_part(config_item, '=', 2))
        FROM pg_catalog.unnest(p.proconfig) AS config_item
        WHERE pg_catalog.split_part(config_item, '=', 1) = 'search_path'
        LIMIT 1
      )
    INTO function_owner, argument_names, return_type, live_body, security_definer, volatility, search_path_setting
    FROM pg_catalog.pg_proc AS p
    WHERE p.oid = function_oid;

    SELECT expected.exact_body
      INTO expected_body
    FROM working_local_expected_body AS expected
    WHERE expected.phase = 'baseline'
      AND pg_catalog.to_regprocedure(expected.signature) = function_oid;

    IF expected_body IS NULL
      OR NOT pg_temp.working_local_bodies_match(live_body, expected_body)
    THEN
      RAISE EXCEPTION
        'Baseline body mismatch for %. Installation was not applied.',
        function_oid;
    END IF;

    IF pg_temp.working_local_bodies_match(
      live_body,
      (
        SELECT expected.exact_body
        FROM working_local_expected_body AS expected
        WHERE expected.phase = 'final'
          AND pg_catalog.to_regprocedure(expected.signature) = function_oid
      )
    ) THEN
      RAISE EXCEPTION
        '% already matches the approved final definition. Installation was not applied.',
        function_oid;
    END IF;

    IF function_owner IS DISTINCT FROM 'postgres'
      OR argument_names IS DISTINCT FROM expected_argument_names
      OR return_type IS DISTINCT FROM 'void'
      OR security_definer IS DISTINCT FROM FALSE
      OR search_path_setting IS DISTINCT FROM 'public'
      OR volatility IS DISTINCT FROM 'v'
    THEN
      RAISE EXCEPTION
        '% is not the reviewed baseline owner, arguments, security mode, search path, or volatility. Installation was not applied.',
        function_oid;
    END IF;

    IF NOT pg_catalog.has_function_privilege('authenticated', function_oid, 'EXECUTE')
      OR pg_catalog.has_function_privilege('anon', function_oid, 'EXECUTE')
      OR pg_catalog.has_function_privilege('service_role', function_oid, 'EXECUTE')
      OR EXISTS (
        SELECT 1
        FROM pg_catalog.pg_proc AS p
        CROSS JOIN LATERAL pg_catalog.aclexplode(
          COALESCE(p.proacl, pg_catalog.acldefault('f', p.proowner))
        ) AS acl
        WHERE p.oid = function_oid
          AND acl.grantee = 0
          AND acl.privilege_type = 'EXECUTE'
      )
    THEN
      RAISE EXCEPTION
        '% EXECUTE privileges are not the reviewed baseline grants. Installation was not applied.',
        function_oid;
    END IF;
  END LOOP;

  function_oid := pg_catalog.to_regprocedure('public.projects_guard_client_eligibility()');
  IF function_oid IS NULL THEN
    RAISE EXCEPTION 'public.projects_guard_client_eligibility() is missing. Installation was not applied.';
  END IF;
  SELECT
    pg_catalog.pg_get_userbyid(p.proowner),
    pg_catalog.pg_get_function_result(p.oid),
    p.prosrc,
    p.prosecdef,
    p.provolatile,
    (
      SELECT pg_catalog.btrim(pg_catalog.split_part(config_item, '=', 2))
      FROM pg_catalog.unnest(p.proconfig) AS config_item
      WHERE pg_catalog.split_part(config_item, '=', 1) = 'search_path'
      LIMIT 1
    )
  INTO function_owner, return_type, live_body, security_definer, volatility, search_path_setting
  FROM pg_catalog.pg_proc AS p
  WHERE p.oid = function_oid;

  SELECT expected.exact_body
    INTO expected_body
  FROM working_local_expected_body AS expected
  WHERE expected.phase = 'baseline'
    AND expected.signature = 'public.projects_guard_client_eligibility()';

  IF expected_body IS NULL
    OR NOT pg_temp.working_local_bodies_match(live_body, expected_body)
  THEN
    RAISE EXCEPTION
      'projects_guard_client_eligibility() does not match the complete historical baseline body. Installation was not applied.';
  END IF;

  IF pg_temp.working_local_bodies_match(
    live_body,
    (
      SELECT expected.exact_body
      FROM working_local_expected_body AS expected
      WHERE expected.phase = 'final'
        AND expected.signature = 'public.projects_guard_client_eligibility()'
    )
  ) THEN
    RAISE EXCEPTION
      'projects_guard_client_eligibility() already matches the approved locking definition. Installation was not applied.';
  END IF;

  IF function_owner IS DISTINCT FROM 'postgres'
    OR return_type IS DISTINCT FROM 'trigger'
    OR security_definer IS DISTINCT FROM FALSE
    OR search_path_setting IS DISTINCT FROM 'public'
    OR volatility IS DISTINCT FROM 'v'
  THEN
    RAISE EXCEPTION
      'projects_guard_client_eligibility() is not the reviewed baseline invoker definition. Installation was not applied.';
  END IF;

  IF NOT pg_catalog.has_function_privilege('authenticated', function_oid, 'EXECUTE')
    OR NOT pg_catalog.has_function_privilege('postgres', function_oid, 'EXECUTE')
    OR pg_catalog.has_function_privilege('anon', function_oid, 'EXECUTE')
    OR pg_catalog.has_function_privilege('service_role', function_oid, 'EXECUTE')
  THEN
    RAISE EXCEPTION
      'projects_guard_client_eligibility() EXECUTE privileges are not the reviewed baseline grants. Installation was not applied.';
  END IF;

  SELECT
    t.tgenabled,
    pg_catalog.pg_get_triggerdef(t.oid, true),
    t.tgtype,
    t.tgnargs,
    t.tgqual::text,
    fn_nsp.nspname || '.' || fn.proname,
    t.tgattr[0],
    t.tgattr[1],
    client_col.attnum
  INTO
    trigger_enabled,
    trigger_def,
    trigger_type,
    trigger_nargs,
    trigger_qual,
    trigger_function,
    trigger_attr_first,
    trigger_attr_second,
    client_user_id_attnum
  FROM pg_catalog.pg_trigger AS t
  JOIN pg_catalog.pg_proc AS fn
    ON fn.oid = t.tgfoid
  JOIN pg_catalog.pg_namespace AS fn_nsp
    ON fn_nsp.oid = fn.pronamespace
  JOIN pg_catalog.pg_attribute AS client_col
    ON client_col.attrelid = t.tgrelid
   AND client_col.attname = 'client_user_id'
   AND NOT client_col.attisdropped
  WHERE t.tgrelid = pg_catalog.to_regclass('public.projects')
    AND t.tgname = 'projects_guard_client_eligibility'
    AND NOT t.tgisinternal;

  IF trigger_enabled IS DISTINCT FROM 'O'
    OR trigger_def IS NULL
    OR trigger_nargs IS DISTINCT FROM 0
    OR trigger_qual IS NOT NULL
    OR trigger_function IS DISTINCT FROM 'public.projects_guard_client_eligibility'
    OR trigger_attr_first IS DISTINCT FROM client_user_id_attnum
    OR trigger_attr_second IS NOT NULL
    OR (trigger_type & 1) <> 1
    OR (trigger_type & 2) <> 2
    OR (trigger_type & 4) <> 4
    OR (trigger_type & 16) <> 16
    OR (trigger_type & 8) <> 0
    OR (trigger_type & 32) <> 0
    OR (trigger_type & 64) <> 0
    OR pg_catalog.regexp_replace(pg_catalog.btrim(trigger_def), '[[:space:]]+', ' ', 'g')
      NOT IN (
        'CREATE TRIGGER projects_guard_client_eligibility BEFORE INSERT OR UPDATE OF client_user_id ON public.projects FOR EACH ROW EXECUTE FUNCTION public.projects_guard_client_eligibility()',
        'CREATE TRIGGER projects_guard_client_eligibility BEFORE INSERT OR UPDATE OF client_user_id ON public.projects FOR EACH ROW EXECUTE PROCEDURE public.projects_guard_client_eligibility()',
        'CREATE TRIGGER projects_guard_client_eligibility BEFORE INSERT OR UPDATE OF client_user_id ON projects FOR EACH ROW EXECUTE FUNCTION projects_guard_client_eligibility()',
        'CREATE TRIGGER projects_guard_client_eligibility BEFORE INSERT OR UPDATE OF client_user_id ON projects FOR EACH ROW EXECUTE PROCEDURE projects_guard_client_eligibility()'
      )
  THEN
    RAISE EXCEPTION 'projects_guard_client_eligibility trigger definition or metadata is unexpected. Installation was not applied.';
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_trigger AS t
    WHERE t.tgrelid = pg_catalog.to_regclass('public.projects')
      AND t.tgname = 'projects_guard_progress'
      AND NOT t.tgisinternal
      AND t.tgenabled <> 'D'
  ) OR NOT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_trigger AS t
    WHERE t.tgrelid = pg_catalog.to_regclass('public.access_grants')
      AND t.tgname = 'access_grants_limit_recipient'
      AND NOT t.tgisinternal
      AND t.tgenabled <> 'D'
  ) OR NOT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_trigger AS t
    WHERE t.tgrelid = pg_catalog.to_regclass('public.access_grants')
      AND t.tgname = 'access_grants_require_project'
      AND NOT t.tgisinternal
      AND t.tgenabled <> 'D'
  ) THEN
    RAISE EXCEPTION 'A required trigger is missing or disabled. Installation was not applied.';
  END IF;

  IF NOT pg_catalog.has_table_privilege('authenticated', 'public.projects', 'UPDATE') THEN
    RAISE EXCEPTION
      'authenticated does not have the expected baseline table-level UPDATE privilege on public.projects. Installation was not applied.';
  END IF;
  IF NOT pg_catalog.has_table_privilege('authenticated', 'public.projects', 'INSERT')
    OR NOT pg_catalog.has_table_privilege('authenticated', 'public.projects', 'DELETE')
    OR NOT pg_catalog.has_column_privilege('authenticated', 'public.projects', 'name', 'SELECT')
    OR NOT pg_catalog.has_column_privilege('authenticated', 'public.projects', 'client_user_id', 'SELECT')
  THEN
    RAISE EXCEPTION 'authenticated is missing a required baseline project SELECT, INSERT, or DELETE privilege. Installation was not applied.';
  END IF;
  IF pg_catalog.has_column_privilege('authenticated', 'public.projects', 'budget', 'SELECT')
    OR pg_catalog.has_column_privilege('authenticated', 'public.projects', 'lead_id', 'SELECT')
  THEN
    RAISE EXCEPTION 'authenticated can SELECT budget or lead_id directly. Installation was not applied.';
  END IF;

  SELECT count(*)
    INTO auth_fk_count
  FROM pg_catalog.pg_constraint AS con
  WHERE con.conrelid = pg_catalog.to_regclass('public.access_grants')
    AND con.contype = 'f'
    AND con.confrelid = pg_catalog.to_regclass('auth.users')
    AND con.convalidated
    AND con.confdeltype = 'c'
    AND (
      SELECT att.attname
      FROM pg_catalog.pg_attribute AS att
      WHERE att.attrelid = con.conrelid
        AND att.attnum = con.conkey[1]
    ) = 'user_id';
  IF auth_fk_count <> 1 THEN
    RAISE EXCEPTION 'The validated access_grants Auth-user foreign key is missing or not unique. Installation was not applied.';
  END IF;

  SELECT count(*)
    INTO profile_fk_count
  FROM pg_catalog.pg_constraint AS con
  WHERE con.conrelid = pg_catalog.to_regclass('public.access_grants')
    AND con.contype = 'f'
    AND con.confrelid = pg_catalog.to_regclass('public.profiles');
  IF profile_fk_count <> 0
    OR EXISTS (
      SELECT 1
      FROM pg_catalog.pg_constraint AS con
      WHERE con.conname = 'access_grants_profile_user_id_fkey'
    )
  THEN
    RAISE EXCEPTION 'The profile-grant foreign key is already present. Installation was not applied.';
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_constraint AS con
    WHERE con.conname = 'projects_client_user_id_fkey'
      AND con.conrelid = pg_catalog.to_regclass('public.projects')
      AND con.contype = 'f'
      AND con.confdeltype = 'n'
  ) OR NOT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_constraint AS con
    WHERE con.conname = 'projects_employer_user_id_fkey'
      AND con.conrelid = pg_catalog.to_regclass('public.projects')
      AND con.contype = 'f'
      AND con.confdeltype = 'n'
  ) OR NOT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_constraint AS con
    WHERE con.conname = 'projects_developer_user_id_fkey'
      AND con.conrelid = pg_catalog.to_regclass('public.projects')
      AND con.contype = 'f'
      AND con.confdeltype = 'n'
  ) OR NOT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_constraint AS con
    WHERE con.conrelid = pg_catalog.to_regclass('public.projects')
      AND con.contype = 'f'
      AND pg_catalog.pg_get_constraintdef(con.oid) ILIKE '%FOREIGN KEY (lead_id)%'
  ) OR NOT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_constraint AS con
    WHERE con.conname = 'projects_progress_range'
      AND con.conrelid = pg_catalog.to_regclass('public.projects')
  ) THEN
    RAISE EXCEPTION 'A required project relationship constraint is missing. Installation was not applied.';
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_index AS i
    JOIN pg_catalog.pg_class AS t ON t.oid = i.indrelid
    WHERE t.oid = pg_catalog.to_regclass('public.access_grants')
      AND i.indisunique
      AND i.indisvalid
      AND i.indkey[0] = (
        SELECT att.attnum
        FROM pg_catalog.pg_attribute AS att
        WHERE att.attrelid = t.oid
          AND att.attname = 'user_id'
          AND NOT att.attisdropped
      )
  ) THEN
    RAISE EXCEPTION 'The access_grants unique index beginning with user_id is missing. Installation was not applied.';
  END IF;
END
$preflight$;

DO $data_ready$
DECLARE
  invalid_count bigint;
BEGIN
  SELECT count(*) INTO invalid_count
  FROM public.access_grants
  LEFT JOIN auth.users ON users.id = access_grants.user_id
  WHERE users.id IS NULL;
  IF invalid_count > 0 THEN
    RAISE EXCEPTION 'Access grants without matching Auth users were found and left unchanged. count=%', invalid_count;
  END IF;

  SELECT count(*) INTO invalid_count
  FROM public.access_grants
  LEFT JOIN public.profiles ON profiles.id = access_grants.user_id
  WHERE profiles.id IS NULL;
  IF invalid_count > 0 THEN
    RAISE EXCEPTION 'Access grants without matching profiles were found and left unchanged. count=%', invalid_count;
  END IF;

  SELECT count(*) INTO invalid_count
  FROM public.profiles
  LEFT JOIN auth.users ON users.id = profiles.id
  WHERE users.id IS NULL;
  IF invalid_count > 0 THEN
    RAISE EXCEPTION 'Profiles without matching Auth users were found and left unchanged. count=%', invalid_count;
  END IF;

  SELECT count(*) INTO invalid_count
  FROM public.projects
  LEFT JOIN public.profiles ON profiles.id = projects.client_user_id
  WHERE projects.client_user_id IS NOT NULL AND profiles.id IS NULL;
  IF invalid_count > 0 THEN
    RAISE EXCEPTION 'A project client association does not match a profile. count=%', invalid_count;
  END IF;

  SELECT count(*) INTO invalid_count
  FROM public.projects
  LEFT JOIN public.profiles ON profiles.id = projects.employer_user_id
  WHERE projects.employer_user_id IS NOT NULL AND profiles.id IS NULL;
  IF invalid_count > 0 THEN
    RAISE EXCEPTION 'A project employer association does not match a profile. count=%', invalid_count;
  END IF;

  SELECT count(*) INTO invalid_count
  FROM public.projects
  LEFT JOIN public.profiles ON profiles.id = projects.developer_user_id
  WHERE projects.developer_user_id IS NOT NULL AND profiles.id IS NULL;
  IF invalid_count > 0 THEN
    RAISE EXCEPTION 'A project developer association does not match a profile. count=%', invalid_count;
  END IF;

  SELECT count(*) INTO invalid_count
  FROM public.projects
  LEFT JOIN public.leads ON leads.id = projects.lead_id
  WHERE projects.lead_id IS NOT NULL AND leads.id IS NULL;
  IF invalid_count > 0 THEN
    RAISE EXCEPTION 'A project lead reference does not match a lead. count=%', invalid_count;
  END IF;

  SELECT count(*) INTO invalid_count
  FROM public.project_assignments
  LEFT JOIN public.profiles ON profiles.id = project_assignments.user_id
  WHERE project_assignments.user_id IS NOT NULL AND profiles.id IS NULL;
  IF invalid_count > 0 THEN
    RAISE EXCEPTION 'A project assignment does not match a profile. count=%', invalid_count;
  END IF;

  SELECT count(*) INTO invalid_count
  FROM public.project_assignments
  LEFT JOIN public.projects ON projects.id = project_assignments.project_id
  WHERE projects.id IS NULL;
  IF invalid_count > 0 THEN
    RAISE EXCEPTION 'A project assignment does not match a project. count=%', invalid_count;
  END IF;

  SELECT count(*) INTO invalid_count
  FROM public.tasks
  LEFT JOIN public.profiles ON profiles.id = tasks.assignee_user_id
  WHERE tasks.assignee_user_id IS NOT NULL AND profiles.id IS NULL;
  IF invalid_count > 0 THEN
    RAISE EXCEPTION 'A task assignee does not match a profile. count=%', invalid_count;
  END IF;

  SELECT count(*) INTO invalid_count
  FROM public.tasks
  LEFT JOIN public.projects ON projects.id = tasks.project_id
  WHERE tasks.project_id IS NOT NULL AND projects.id IS NULL;
  IF invalid_count > 0 THEN
    RAISE EXCEPTION 'A task project reference does not match a project. count=%', invalid_count;
  END IF;

  SELECT count(*) INTO invalid_count
  FROM public.leads
  LEFT JOIN public.clients ON clients.user_id = leads.client_user_id
  WHERE leads.client_user_id IS NOT NULL AND clients.user_id IS NULL;
  IF invalid_count > 0 THEN
    RAISE EXCEPTION 'A lead client link does not match a client row. count=%', invalid_count;
  END IF;

  SELECT count(*) INTO invalid_count
  FROM public.leads
  WHERE (leads.client_user_id IS NULL) IS DISTINCT FROM (leads.converted_at IS NULL);
  IF invalid_count > 0 THEN
    RAISE EXCEPTION 'A lead has only one of client_user_id and converted_at. count=%', invalid_count;
  END IF;

  SELECT count(*) INTO invalid_count
  FROM public.projects
  WHERE projects.progress IS NOT NULL
    AND (projects.progress < 0 OR projects.progress > 100);
  IF invalid_count > 0 THEN
    RAISE EXCEPTION 'A project progress value is outside 0 through 100. count=%', invalid_count;
  END IF;

  SELECT count(*) INTO invalid_count
  FROM public.profiles
  WHERE profiles.role = 'admin'
    AND profiles.status = 'active';
  IF invalid_count < 1 THEN
    RAISE EXCEPTION 'At least one active administrator is required. Installation was not applied.';
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM storage.buckets
    WHERE buckets.id = 'project-files'
      AND buckets.public IS FALSE
  ) THEN
    RAISE EXCEPTION 'The required private project-files bucket is missing. Installation was not applied.';
  END IF;
END
$data_ready$;

DO $fingerprint_before$
DECLARE
  relation_name text;
  schema_name text;
  table_name text;
  row_count bigint;
  fingerprint text;
BEGIN
  FOR relation_name IN
    SELECT preserved.relation_name
    FROM working_local_preserved_relation AS preserved
    ORDER BY preserved.relation_name
  LOOP
    schema_name := pg_catalog.split_part(relation_name, '.', 1);
    table_name := pg_catalog.split_part(relation_name, '.', 2);
    EXECUTE pg_catalog.format(
      'SELECT count(*)::bigint, md5(coalesce(string_agg(md5(pg_catalog.row_to_json(src)::text), '''' ORDER BY md5(pg_catalog.row_to_json(src)::text), pg_catalog.row_to_json(src)::text), '''')) FROM %I.%I AS src',
      schema_name,
      table_name
    ) INTO row_count, fingerprint;
    INSERT INTO working_local_row_fingerprint (relation_name, row_count, fingerprint)
    VALUES (relation_name, row_count, fingerprint);
  END LOOP;
END
$fingerprint_before$;

-- Install the approved locking eligibility definition.
-- The existing trigger is preserved when it is already correct.
create or replace function public.projects_guard_client_eligibility()
returns trigger
language plpgsql
security invoker
set search_path = public
as $function$
declare
  client_role text;
  client_status text;
begin
  if tg_op = 'UPDATE'
    and new.client_user_id is not distinct from old.client_user_id
  then
    return new;
  end if;

  if new.client_user_id is null then
    return new;
  end if;

  -- Lock the target profile until this transaction ends. After a wait,
  -- READ COMMITTED returns the latest committed role and status.
  select profiles.role, profiles.status
    into client_role, client_status
  from public.profiles
  where profiles.id = new.client_user_id
  for share;

  if client_role is distinct from 'client'
    or client_status is distinct from 'active'
  then
    raise exception 'Choose a client account. Only active clients can be newly assigned to projects.';
  end if;

  return new;
end;
$function$;

alter function public.projects_guard_client_eligibility() owner to postgres;

revoke all on function public.projects_guard_client_eligibility() from public;
revoke all on function public.projects_guard_client_eligibility() from anon;
revoke all on function public.projects_guard_client_eligibility() from service_role;
grant execute on function public.projects_guard_client_eligibility() to postgres, authenticated;

comment on function public.projects_guard_client_eligibility() is
  'Allows a null or unchanged project client. A new client must be a visible profile with role client and status active. The target profile is locked FOR SHARE until the transaction ends.';

-- Install the four hardened relationship RPCs.
CREATE OR REPLACE FUNCTION public.reassign_project_client(
  target_project_id text,
  target_client_id uuid
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $function$
DECLARE
  locked_id integer;
  previous_client uuid;
  previous_developer uuid;
  previous_role text;
  client_role text;
  client_status text;
  canonical_id text;
  grant_exists boolean;
BEGIN
  IF auth.uid() IS NULL OR auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'Sign in before reassigning a project client.';
  END IF;

  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'An active admin is required to reassign a project client.';
  END IF;

  IF target_client_id IS NULL
    OR target_project_id IS NULL
    OR pg_catalog.btrim(target_project_id) !~ '^[0-9]{1,10}$'
    OR pg_catalog.btrim(target_project_id)::numeric > 2147483647
    OR pg_catalog.btrim(target_project_id)::integer::text IS DISTINCT FROM pg_catalog.btrim(target_project_id)
  THEN
    RAISE EXCEPTION 'That project was not found.';
  END IF;

  SELECT projects.id, projects.client_user_id, projects.developer_user_id
    INTO locked_id, previous_client, previous_developer
  FROM public.projects
  WHERE projects.id = pg_catalog.btrim(target_project_id)::integer
  FOR UPDATE;

  IF locked_id IS NULL THEN
    RAISE EXCEPTION 'That project was not found.';
  END IF;

  canonical_id := locked_id::text;

  IF previous_client IS NOT NULL
    AND previous_client IS DISTINCT FROM target_client_id
    AND previous_client < target_client_id
  THEN
    PERFORM 1
    FROM public.profiles
    WHERE profiles.id = previous_client
    FOR SHARE;

    PERFORM 1
    FROM public.profiles
    WHERE profiles.id = target_client_id
    FOR SHARE;
  ELSIF previous_client IS NOT NULL
    AND previous_client IS DISTINCT FROM target_client_id
  THEN
    PERFORM 1
    FROM public.profiles
    WHERE profiles.id = target_client_id
    FOR SHARE;

    PERFORM 1
    FROM public.profiles
    WHERE profiles.id = previous_client
    FOR SHARE;
  ELSE
    PERFORM 1
    FROM public.profiles
    WHERE profiles.id = target_client_id
    FOR SHARE;
  END IF;

  SELECT profiles.role, profiles.status
    INTO client_role, client_status
  FROM public.profiles
  WHERE profiles.id = target_client_id;

  IF previous_client IS NOT DISTINCT FROM target_client_id THEN
    IF client_role IS DISTINCT FROM 'client'
      OR client_status IS NULL
      OR client_status NOT IN (
        'pending_verification',
        'pending_approval',
        'active',
        'rejected',
        'inactive'
      )
    THEN
      RAISE EXCEPTION 'Choose a client account.';
    END IF;
  ELSE
    IF client_role IS DISTINCT FROM 'client' THEN
      RAISE EXCEPTION 'Choose a client account.';
    END IF;

    IF client_status IS DISTINCT FROM 'active' THEN
      RAISE EXCEPTION 'Choose a client account. Only active clients can be newly assigned to projects.';
    END IF;
  END IF;

  IF previous_client IS NOT NULL AND previous_client IS DISTINCT FROM target_client_id THEN
    DELETE FROM public.access_grants
    WHERE access_grants.user_id = previous_client
      AND access_grants.resource = 'projects'
      AND pg_catalog.btrim(access_grants.record_id) = canonical_id;

    SELECT profiles.role
      INTO previous_role
    FROM public.profiles
    WHERE profiles.id = previous_client;

    IF previous_role = 'client' THEN
      DELETE FROM public.project_assignments
      WHERE project_assignments.user_id = previous_client
        AND project_assignments.project_id = locked_id;
    END IF;
  END IF;

  SELECT EXISTS (
    SELECT 1
    FROM public.access_grants
    WHERE access_grants.user_id = target_client_id
      AND access_grants.resource = 'projects'
      AND pg_catalog.btrim(access_grants.record_id) = canonical_id
  )
    INTO grant_exists;

  IF previous_client IS NOT DISTINCT FROM target_client_id THEN
    IF NOT grant_exists
      AND client_role = 'client'
      AND client_status = 'active'
    THEN
      INSERT INTO public.access_grants (user_id, resource, record_id)
      VALUES (target_client_id, 'projects', canonical_id);
    END IF;
  ELSIF NOT grant_exists THEN
    INSERT INTO public.access_grants (user_id, resource, record_id)
    VALUES (target_client_id, 'projects', canonical_id);
  END IF;

  UPDATE public.projects
  SET
    client_user_id = target_client_id,
    developer_user_id = CASE
      WHEN previous_client IS NOT NULL
        AND previous_client IS DISTINCT FROM target_client_id
        AND previous_developer IS NOT DISTINCT FROM previous_client
      THEN NULL
      ELSE previous_developer
    END
  WHERE projects.id = locked_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'The project client could not be saved.';
  END IF;
END;
$function$;

ALTER FUNCTION public.reassign_project_client(text, uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.reassign_project_client(text, uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.reassign_project_client(text, uuid) FROM anon;
REVOKE ALL ON FUNCTION public.reassign_project_client(text, uuid) FROM service_role;
GRANT EXECUTE ON FUNCTION public.reassign_project_client(text, uuid) TO authenticated;

COMMENT ON FUNCTION public.reassign_project_client(text, uuid) IS
  'Moves one project client in a single transaction. Locks the project, then the involved profiles FOR SHARE in ascending UUID order. Deletes the previous client project grant, deletes that user''s assignment only when the locked role is client, and clears developer_user_id only when it is the previous client. A same-client request keeps a historical association and restores a missing grant only for an active client.';

CREATE OR REPLACE FUNCTION public.reassign_project_client_expected(
  target_project_id text,
  expected_client_id uuid,
  target_client_id uuid
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $function$
DECLARE
  locked_id integer;
  locked_client uuid;
BEGIN
  IF auth.uid() IS NULL OR auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'Sign in before reassigning a project client.';
  END IF;

  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'An active admin is required to reassign a project client.';
  END IF;

  IF target_client_id IS NULL THEN
    RAISE EXCEPTION 'A client is required to reassign a project. Use clear_project_client to remove the association.';
  END IF;

  IF target_project_id IS NULL
    OR pg_catalog.btrim(target_project_id) !~ '^[0-9]{1,10}$'
    OR pg_catalog.btrim(target_project_id)::numeric > 2147483647
    OR pg_catalog.btrim(target_project_id)::integer::text IS DISTINCT FROM pg_catalog.btrim(target_project_id)
  THEN
    RAISE EXCEPTION 'That project was not found.';
  END IF;

  SELECT projects.id, projects.client_user_id
    INTO locked_id, locked_client
  FROM public.projects
  WHERE projects.id = pg_catalog.btrim(target_project_id)::integer
  FOR UPDATE;

  IF locked_id IS NULL THEN
    RAISE EXCEPTION 'That project was not found.';
  END IF;

  IF locked_client IS DISTINCT FROM expected_client_id THEN
    RAISE EXCEPTION 'The project''s client association has changed. Refresh the project and try again.';
  END IF;

  PERFORM public.reassign_project_client(locked_id::text, target_client_id);
END;
$function$;

ALTER FUNCTION public.reassign_project_client_expected(text, uuid, uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.reassign_project_client_expected(text, uuid, uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.reassign_project_client_expected(text, uuid, uuid) FROM anon;
REVOKE ALL ON FUNCTION public.reassign_project_client_expected(text, uuid, uuid) FROM service_role;
GRANT EXECUTE ON FUNCTION public.reassign_project_client_expected(text, uuid, uuid) TO authenticated;

COMMENT ON FUNCTION public.reassign_project_client_expected(text, uuid, uuid) IS
  'Reassigns one project client when the locked client matches the expected id. A mismatch raises before any change. A match calls reassign_project_client in the same transaction.';

CREATE OR REPLACE FUNCTION public.clear_project_client(
  target_project_id text,
  expected_client_id uuid
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $function$
DECLARE
  locked_id integer;
  previous_client uuid;
  previous_developer uuid;
  previous_role text;
  canonical_id text;
BEGIN
  IF auth.uid() IS NULL OR auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'Sign in before clearing a project client.';
  END IF;

  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'An active admin is required to clear a project client.';
  END IF;

  IF target_project_id IS NULL
    OR pg_catalog.btrim(target_project_id) !~ '^[0-9]{1,10}$'
    OR pg_catalog.btrim(target_project_id)::numeric > 2147483647
    OR pg_catalog.btrim(target_project_id)::integer::text IS DISTINCT FROM pg_catalog.btrim(target_project_id)
  THEN
    RAISE EXCEPTION 'That project was not found.';
  END IF;

  SELECT projects.id, projects.client_user_id, projects.developer_user_id
    INTO locked_id, previous_client, previous_developer
  FROM public.projects
  WHERE projects.id = pg_catalog.btrim(target_project_id)::integer
  FOR UPDATE;

  IF locked_id IS NULL THEN
    RAISE EXCEPTION 'That project was not found.';
  END IF;

  IF previous_client IS NULL THEN
    RETURN;
  END IF;

  IF expected_client_id IS DISTINCT FROM previous_client THEN
    RAISE EXCEPTION 'The project''s client association has changed. Refresh the project and try again.';
  END IF;

  canonical_id := locked_id::text;

  PERFORM 1
  FROM public.profiles
  WHERE profiles.id = previous_client
  FOR SHARE;

  DELETE FROM public.access_grants
  WHERE access_grants.user_id = previous_client
    AND access_grants.resource = 'projects'
    AND pg_catalog.btrim(access_grants.record_id) = canonical_id;

  SELECT profiles.role
    INTO previous_role
  FROM public.profiles
  WHERE profiles.id = previous_client;

  IF previous_role = 'client' THEN
    DELETE FROM public.project_assignments
    WHERE project_assignments.user_id = previous_client
      AND project_assignments.project_id = locked_id;
  END IF;

  UPDATE public.projects
  SET
    client_user_id = NULL,
    developer_user_id = CASE
      WHEN previous_developer IS NOT DISTINCT FROM previous_client THEN NULL
      ELSE previous_developer
    END
  WHERE projects.id = locked_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'The project client could not be cleared.';
  END IF;
END;
$function$;

ALTER FUNCTION public.clear_project_client(text, uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.clear_project_client(text, uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.clear_project_client(text, uuid) FROM anon;
REVOKE ALL ON FUNCTION public.clear_project_client(text, uuid) FROM service_role;
GRANT EXECUTE ON FUNCTION public.clear_project_client(text, uuid) TO authenticated;

COMMENT ON FUNCTION public.clear_project_client(text, uuid) IS
  'Clears one project client in a single transaction when the locked client matches the expected id. Locks the previous profile FOR SHARE, deletes that user''s project grant, deletes the assignment only when the locked role is client, and clears developer_user_id only when it is that client.';

CREATE OR REPLACE FUNCTION public.revoke_project_access(
  target_project_id text,
  target_user_id uuid,
  remove_assignment boolean
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $function$
DECLARE
  canonical_id text;
BEGIN
  IF auth.uid() IS NULL OR auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'Sign in before revoking project access.';
  END IF;

  IF target_user_id IS NULL OR target_project_id IS NULL OR pg_catalog.btrim(target_project_id) = '' THEN
    RAISE EXCEPTION 'A project and a user are required to revoke project access.';
  END IF;

  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'An active admin is required to revoke project access.';
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM public.profiles
    WHERE profiles.id = auth.uid()
      AND profiles.role = 'admin'
      AND profiles.status = 'active'
  ) THEN
    RAISE EXCEPTION 'An active admin is required to revoke project access.';
  END IF;

  SELECT projects.id::text
    INTO canonical_id
  FROM public.projects
  WHERE projects.id::text = pg_catalog.btrim(target_project_id)
  FOR UPDATE;

  IF canonical_id IS NULL THEN
    RAISE EXCEPTION 'That project was not found.';
  END IF;

  DELETE FROM public.access_grants
  WHERE access_grants.user_id = target_user_id
    AND access_grants.resource = 'projects'
    AND pg_catalog.btrim(access_grants.record_id) = canonical_id;

  UPDATE public.projects
  SET
    client_user_id = CASE
      WHEN projects.client_user_id = target_user_id THEN NULL
      ELSE projects.client_user_id
    END,
    developer_user_id = CASE
      WHEN projects.developer_user_id = target_user_id THEN NULL
      ELSE projects.developer_user_id
    END
  WHERE projects.id::text = canonical_id
    AND (
      projects.client_user_id = target_user_id
      OR projects.developer_user_id = target_user_id
    );

  IF COALESCE(remove_assignment, false) THEN
    DELETE FROM public.project_assignments
    WHERE project_assignments.user_id = target_user_id
      AND project_assignments.project_id::text = canonical_id;

    UPDATE public.tasks
    SET assignee_user_id = NULL
    WHERE tasks.assignee_user_id = target_user_id
      AND tasks.project_id::text = canonical_id;
  END IF;
END;
$function$;

ALTER FUNCTION public.revoke_project_access(text, uuid, boolean) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.revoke_project_access(text, uuid, boolean) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.revoke_project_access(text, uuid, boolean) FROM anon;
REVOKE ALL ON FUNCTION public.revoke_project_access(text, uuid, boolean) FROM service_role;
GRANT EXECUTE ON FUNCTION public.revoke_project_access(text, uuid, boolean) TO authenticated;

COMMENT ON FUNCTION public.revoke_project_access(text, uuid, boolean) IS
  'Active admin revocation of one user on one project. When remove_assignment is true, that user''s assignment is removed and only that user''s tasks on that project are unassigned.';

-- Install the approved project UPDATE privilege rewrite.
REVOKE UPDATE ON TABLE public.projects FROM PUBLIC;
REVOKE UPDATE ON TABLE public.projects FROM anon;
REVOKE UPDATE ON TABLE public.projects FROM authenticated;
REVOKE UPDATE ON TABLE public.projects FROM service_role;

DO $revoke_column_update$
DECLARE
  column_name text;
BEGIN
  FOR column_name IN
    SELECT a.attname
    FROM pg_catalog.pg_attribute AS a
    WHERE a.attrelid = pg_catalog.to_regclass('public.projects')
      AND a.attnum > 0
      AND NOT a.attisdropped
    ORDER BY a.attnum
  LOOP
    EXECUTE pg_catalog.format(
      'REVOKE UPDATE (%I) ON TABLE public.projects FROM PUBLIC, anon, authenticated, service_role',
      column_name
    );
  END LOOP;
END
$revoke_column_update$;

GRANT UPDATE (
  lead_id,
  name,
  description,
  budget,
  status,
  start_date,
  deadline,
  assigned_to,
  updated_at,
  employer_user_id,
  developer_user_id,
  scope
) ON TABLE public.projects TO authenticated;

-- Install the validated profile-grant foreign key.
ALTER TABLE public.access_grants
  ADD CONSTRAINT access_grants_profile_user_id_fkey
  FOREIGN KEY (user_id)
  REFERENCES public.profiles(id)
  ON DELETE CASCADE;

-- Install the atomic project save RPC.
CREATE FUNCTION public.save_project_atomic(
  target_project_id text,
  expected_client_id uuid,
  client_intent text,
  target_client_id uuid,
  expected_employer_id uuid,
  employer_intent text,
  target_employer_id uuid,
  project_name text,
  project_lead_id integer,
  project_budget numeric,
  project_description text,
  project_status text,
  project_start_date date,
  project_deadline date,
  project_scope text
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $function$
DECLARE
  locked_id integer;
  locked_client uuid;
  locked_employer uuid;
  locked_status text;
  trimmed_name text;
  trimmed_description text;
  trimmed_scope text;
  trimmed_status text;
  employer_role text;
  employer_status text;
  profile_to_lock uuid;
  lock_ids uuid[] := ARRAY[]::uuid[];
BEGIN
  IF auth.uid() IS NULL OR auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'Sign in before saving a project.';
  END IF;

  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'An active admin is required to save a project.';
  END IF;

  IF target_project_id IS NULL
    OR pg_catalog.btrim(target_project_id) !~ '^[0-9]{1,10}$'
    OR pg_catalog.btrim(target_project_id)::numeric > 2147483647
    OR pg_catalog.btrim(target_project_id)::integer::text IS DISTINCT FROM pg_catalog.btrim(target_project_id)
  THEN
    RAISE EXCEPTION 'That project was not found.';
  END IF;

  IF client_intent IS NULL
    OR client_intent NOT IN ('unchanged', 'assign', 'replace', 'clear')
  THEN
    RAISE EXCEPTION 'The client change is incomplete.';
  END IF;

  IF employer_intent IS NULL
    OR employer_intent NOT IN ('unchanged', 'set')
  THEN
    RAISE EXCEPTION 'The employer change is incomplete.';
  END IF;

  IF client_intent = 'assign' THEN
    IF expected_client_id IS NOT NULL OR target_client_id IS NULL THEN
      RAISE EXCEPTION 'The client change is incomplete.';
    END IF;
  ELSIF client_intent = 'replace' THEN
    IF expected_client_id IS NULL
      OR target_client_id IS NULL
      OR target_client_id IS NOT DISTINCT FROM expected_client_id
    THEN
      RAISE EXCEPTION 'The client change is incomplete.';
    END IF;
  ELSIF client_intent = 'clear' THEN
    IF expected_client_id IS NULL OR target_client_id IS NOT NULL THEN
      RAISE EXCEPTION 'The client change is incomplete.';
    END IF;
  END IF;

  trimmed_name := pg_catalog.btrim(coalesce(project_name, ''));
  IF trimmed_name = '' THEN
    RAISE EXCEPTION 'Project name is required.';
  END IF;

  IF project_lead_id IS NULL OR project_lead_id <= 0 THEN
    RAISE EXCEPTION 'Project lead is required.';
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM public.leads
    WHERE leads.id = project_lead_id
  ) THEN
    RAISE EXCEPTION 'Project lead is required.';
  END IF;

  IF project_budget IS NULL OR project_budget < 0 THEN
    RAISE EXCEPTION 'Budget is required and must be a valid number that is zero or greater.';
  END IF;

  IF project_start_date IS NOT NULL
    AND project_deadline IS NOT NULL
    AND project_deadline < project_start_date
  THEN
    RAISE EXCEPTION 'Deadline cannot be earlier than the start date.';
  END IF;

  trimmed_status := pg_catalog.btrim(coalesce(project_status, ''));
  IF trimmed_status = '' THEN
    RAISE EXCEPTION 'Choose a valid project status.';
  END IF;

  trimmed_description := nullif(pg_catalog.btrim(coalesce(project_description, '')), '');
  trimmed_scope := nullif(pg_catalog.btrim(coalesce(project_scope, '')), '');

  SELECT
    projects.id,
    projects.client_user_id,
    projects.employer_user_id,
    projects.status
    INTO
      locked_id,
      locked_client,
      locked_employer,
      locked_status
  FROM public.projects
  WHERE projects.id = pg_catalog.btrim(target_project_id)::integer
  FOR UPDATE;

  IF locked_id IS NULL THEN
    RAISE EXCEPTION 'That project was not found.';
  END IF;

  IF trimmed_status NOT IN ('pending', 'in_progress', 'completed', 'on_hold')
    AND trimmed_status IS DISTINCT FROM locked_status
  THEN
    RAISE EXCEPTION 'Choose a valid project status.';
  END IF;

  IF client_intent IN ('assign', 'replace', 'clear')
    AND locked_client IS DISTINCT FROM expected_client_id
  THEN
    RAISE EXCEPTION 'The project''s client association has changed. Refresh the project and try again.';
  END IF;

  IF employer_intent = 'set'
    AND locked_employer IS DISTINCT FROM expected_employer_id
  THEN
    RAISE EXCEPTION 'The project''s employer association has changed. Refresh the project and try again.';
  END IF;

  IF client_intent IN ('assign', 'replace') THEN
    lock_ids := lock_ids || target_client_id;
    IF expected_client_id IS NOT NULL THEN
      lock_ids := lock_ids || expected_client_id;
    END IF;
  ELSIF client_intent = 'clear' THEN
    lock_ids := lock_ids || expected_client_id;
  END IF;

  IF employer_intent = 'set'
    AND target_employer_id IS NOT NULL
    AND target_employer_id IS DISTINCT FROM locked_employer
  THEN
    lock_ids := lock_ids || target_employer_id;
  END IF;

  FOR profile_to_lock IN
    SELECT DISTINCT candidate.lock_id
    FROM unnest(lock_ids) AS candidate(lock_id)
    WHERE candidate.lock_id IS NOT NULL
    ORDER BY candidate.lock_id
  LOOP
    PERFORM 1
    FROM public.profiles
    WHERE profiles.id = profile_to_lock
    FOR SHARE;
  END LOOP;

  IF employer_intent = 'set'
    AND target_employer_id IS NOT NULL
    AND target_employer_id IS DISTINCT FROM locked_employer
  THEN
    SELECT profiles.role, profiles.status
      INTO employer_role, employer_status
    FROM public.profiles
    WHERE profiles.id = target_employer_id;

    IF employer_role IS DISTINCT FROM 'employer'
      OR employer_status IS DISTINCT FROM 'active'
    THEN
      RAISE EXCEPTION 'Choose an employer account. Only active employers can be newly assigned to projects.';
    END IF;

    PERFORM 1
    FROM public.employers
    WHERE employers.user_id = target_employer_id
    FOR SHARE;

    IF NOT EXISTS (
      SELECT 1
      FROM public.employers
      WHERE employers.user_id = target_employer_id
    ) THEN
      RAISE EXCEPTION 'Choose an employer account. Only active employers can be newly assigned to projects.';
    END IF;
  END IF;

  IF client_intent IN ('assign', 'replace') THEN
    PERFORM public.reassign_project_client_expected(
      locked_id::text,
      expected_client_id,
      target_client_id
    );
  ELSIF client_intent = 'clear' THEN
    PERFORM public.clear_project_client(locked_id::text, expected_client_id);
  END IF;

  UPDATE public.projects
  SET
    name = trimmed_name,
    lead_id = project_lead_id,
    budget = project_budget,
    description = trimmed_description,
    status = trimmed_status,
    start_date = project_start_date,
    deadline = project_deadline,
    scope = trimmed_scope,
    employer_user_id = CASE
      WHEN employer_intent = 'set' THEN target_employer_id
      ELSE locked_employer
    END
  WHERE projects.id = locked_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'The project could not be saved.';
  END IF;

  RETURN locked_id;
END;
$function$;

ALTER FUNCTION public.save_project_atomic(
  text, uuid, text, uuid, uuid, text, uuid, text, integer, numeric, text, text, date, date, text
) OWNER TO postgres;

REVOKE ALL ON FUNCTION public.save_project_atomic(
  text, uuid, text, uuid, uuid, text, uuid, text, integer, numeric, text, text, date, date, text
) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.save_project_atomic(
  text, uuid, text, uuid, uuid, text, uuid, text, integer, numeric, text, text, date, date, text
) FROM anon;
REVOKE ALL ON FUNCTION public.save_project_atomic(
  text, uuid, text, uuid, uuid, text, uuid, text, integer, numeric, text, text, date, date, text
) FROM service_role;
GRANT EXECUTE ON FUNCTION public.save_project_atomic(
  text, uuid, text, uuid, uuid, text, uuid, text, integer, numeric, text, text, date, date, text
) TO authenticated;

COMMENT ON FUNCTION public.save_project_atomic(
  text, uuid, text, uuid, uuid, text, uuid, text, integer, numeric, text, text, date, date, text
) IS
  'Active-admin atomic project save. Unchanged client or employer intents keep the locked database association. Intentional client changes compare the expected client, then call reassign_project_client_expected or clear_project_client. Intentional employer changes compare the expected employer and require an active employer account for a new association. Ordinary fields are allowlisted. The function does not write client_user_id, progress, developer_user_id, assigned_to, id, or created_at, and it does not delete leftover employer grants.';

DO $postflight$
DECLARE
  function_oid regprocedure;
  function_owner text;
  argument_names text[];
  expected_argument_names text[];
  return_type text;
  live_body text;
  expected_body text;
  security_definer boolean;
  search_path_setting text;
  volatility "char";
  approved_columns text[] := ARRAY[
    'lead_id', 'name', 'description', 'budget', 'status', 'start_date',
    'deadline', 'assigned_to', 'updated_at', 'employer_user_id',
    'developer_user_id', 'scope'
  ];
  column_name text;
  v_relation_name text;
  schema_name text;
  table_name text;
  row_count bigint;
  fingerprint text;
  before_count bigint;
  before_fingerprint text;
  trigger_enabled "char";
  trigger_def text;
  trigger_type smallint;
  trigger_nargs smallint;
  trigger_qual text;
  trigger_function text;
  trigger_attr_first smallint;
  trigger_attr_second smallint;
  client_user_id_attnum smallint;
  new_fk_oid oid;
  v_sequence_schema text;
  v_sequence_name text;
  sequence_last_value bigint;
  sequence_is_called boolean;
  before_last_value bigint;
  before_is_called boolean;
BEGIN
  FOREACH function_oid IN ARRAY ARRAY[
    pg_catalog.to_regprocedure('public.projects_guard_client_eligibility()'),
    pg_catalog.to_regprocedure('public.reassign_project_client(text,uuid)'),
    pg_catalog.to_regprocedure('public.reassign_project_client_expected(text,uuid,uuid)'),
    pg_catalog.to_regprocedure('public.clear_project_client(text,uuid)'),
    pg_catalog.to_regprocedure('public.revoke_project_access(text,uuid,boolean)'),
    pg_catalog.to_regprocedure('public.save_project_atomic(text,uuid,text,uuid,uuid,text,uuid,text,integer,numeric,text,text,date,date,text)')
  ]
  LOOP
    IF function_oid IS NULL THEN
      RAISE EXCEPTION 'A required final function is missing after installation.';
    END IF;

    expected_argument_names := CASE function_oid
      WHEN pg_catalog.to_regprocedure('public.reassign_project_client(text,uuid)') THEN
        ARRAY['target_project_id', 'target_client_id']::text[]
      WHEN pg_catalog.to_regprocedure('public.reassign_project_client_expected(text,uuid,uuid)') THEN
        ARRAY['target_project_id', 'expected_client_id', 'target_client_id']::text[]
      WHEN pg_catalog.to_regprocedure('public.clear_project_client(text,uuid)') THEN
        ARRAY['target_project_id', 'expected_client_id']::text[]
      WHEN pg_catalog.to_regprocedure('public.revoke_project_access(text,uuid,boolean)') THEN
        ARRAY['target_project_id', 'target_user_id', 'remove_assignment']::text[]
      WHEN pg_catalog.to_regprocedure('public.save_project_atomic(text,uuid,text,uuid,uuid,text,uuid,text,integer,numeric,text,text,date,date,text)') THEN
        ARRAY[
          'target_project_id', 'expected_client_id', 'client_intent', 'target_client_id',
          'expected_employer_id', 'employer_intent', 'target_employer_id', 'project_name',
          'project_lead_id', 'project_budget', 'project_description', 'project_status',
          'project_start_date', 'project_deadline', 'project_scope'
        ]::text[]
      ELSE
        NULL
    END;

    SELECT
      pg_catalog.pg_get_userbyid(p.proowner),
      p.proargnames,
      pg_catalog.pg_get_function_result(p.oid),
      p.prosrc,
      p.prosecdef,
      p.provolatile,
      (
        SELECT pg_catalog.btrim(pg_catalog.split_part(config_item, '=', 2))
        FROM pg_catalog.unnest(p.proconfig) AS config_item
        WHERE pg_catalog.split_part(config_item, '=', 1) = 'search_path'
        LIMIT 1
      )
    INTO function_owner, argument_names, return_type, live_body, security_definer, volatility, search_path_setting
    FROM pg_catalog.pg_proc AS p
    WHERE p.oid = function_oid;

    SELECT expected.exact_body
      INTO expected_body
    FROM working_local_expected_body AS expected
    WHERE expected.phase = 'final'
      AND pg_catalog.to_regprocedure(expected.signature) = function_oid;

    IF expected_body IS NULL
      OR NOT pg_temp.working_local_bodies_match(live_body, expected_body)
    THEN
      RAISE EXCEPTION 'Final body mismatch for %. Installation was not applied.', function_oid;
    END IF;

    IF function_owner IS DISTINCT FROM 'postgres' OR volatility IS DISTINCT FROM 'v' THEN
      RAISE EXCEPTION '% is not owned by postgres or is not volatile.', function_oid;
    END IF;

    IF expected_argument_names IS NOT NULL
      AND argument_names IS DISTINCT FROM expected_argument_names
    THEN
      RAISE EXCEPTION '% argument names are not the reviewed names.', function_oid;
    END IF;

    IF function_oid = pg_catalog.to_regprocedure('public.projects_guard_client_eligibility()') THEN
      IF return_type IS DISTINCT FROM 'trigger'
        OR security_definer IS DISTINCT FROM FALSE
        OR search_path_setting IS DISTINCT FROM 'public'
      THEN
        RAISE EXCEPTION 'projects_guard_client_eligibility() is not the approved invoker definition.';
      END IF;
      IF NOT pg_catalog.has_function_privilege('authenticated', function_oid, 'EXECUTE')
        OR NOT pg_catalog.has_function_privilege('postgres', function_oid, 'EXECUTE')
        OR pg_catalog.has_function_privilege('anon', function_oid, 'EXECUTE')
        OR pg_catalog.has_function_privilege('service_role', function_oid, 'EXECUTE')
      THEN
        RAISE EXCEPTION 'projects_guard_client_eligibility() EXECUTE privileges changed from the approved grants.';
      END IF;
    ELSIF function_oid = pg_catalog.to_regprocedure('public.save_project_atomic(text,uuid,text,uuid,uuid,text,uuid,text,integer,numeric,text,text,date,date,text)') THEN
      IF return_type IS DISTINCT FROM 'integer'
        OR security_definer IS DISTINCT FROM TRUE
        OR search_path_setting IS DISTINCT FROM 'pg_catalog, public, pg_temp'
      THEN
        RAISE EXCEPTION 'save_project_atomic is not the reviewed signature, owner, or security definition.';
      END IF;
    ELSE
      IF return_type IS DISTINCT FROM 'void'
        OR security_definer IS DISTINCT FROM TRUE
        OR search_path_setting IS DISTINCT FROM 'pg_catalog, public, pg_temp'
      THEN
        RAISE EXCEPTION 'A relationship RPC is not the approved SECURITY DEFINER definition.';
      END IF;
    END IF;

    IF function_oid <> pg_catalog.to_regprocedure('public.projects_guard_client_eligibility()') THEN
      IF NOT pg_catalog.has_function_privilege('authenticated', function_oid, 'EXECUTE')
        OR pg_catalog.has_function_privilege('anon', function_oid, 'EXECUTE')
        OR pg_catalog.has_function_privilege('service_role', function_oid, 'EXECUTE')
        OR EXISTS (
          SELECT 1
          FROM pg_catalog.pg_proc AS p
          CROSS JOIN LATERAL pg_catalog.aclexplode(
            COALESCE(p.proacl, pg_catalog.acldefault('f', p.proowner))
          ) AS acl
          WHERE p.oid = function_oid
            AND acl.grantee = 0
            AND acl.privilege_type = 'EXECUTE'
        )
      THEN
        RAISE EXCEPTION '% EXECUTE privilege is not limited to authenticated.', function_oid;
      END IF;
    END IF;
  END LOOP;

  IF (
    SELECT count(*)
    FROM pg_catalog.pg_proc AS p
    JOIN pg_catalog.pg_namespace AS n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.proname IN (
        'reassign_project_client',
        'reassign_project_client_expected',
        'clear_project_client',
        'revoke_project_access',
        'projects_guard_client_eligibility',
        'save_project_atomic'
      )
  ) <> 6 THEN
    RAISE EXCEPTION 'An unexpected function overload is present after installation.';
  END IF;

  SELECT
    t.tgenabled,
    pg_catalog.pg_get_triggerdef(t.oid, true),
    t.tgtype,
    t.tgnargs,
    t.tgqual::text,
    fn_nsp.nspname || '.' || fn.proname,
    t.tgattr[0],
    t.tgattr[1],
    client_col.attnum
  INTO
    trigger_enabled,
    trigger_def,
    trigger_type,
    trigger_nargs,
    trigger_qual,
    trigger_function,
    trigger_attr_first,
    trigger_attr_second,
    client_user_id_attnum
  FROM pg_catalog.pg_trigger AS t
  JOIN pg_catalog.pg_proc AS fn
    ON fn.oid = t.tgfoid
  JOIN pg_catalog.pg_namespace AS fn_nsp
    ON fn_nsp.oid = fn.pronamespace
  JOIN pg_catalog.pg_attribute AS client_col
    ON client_col.attrelid = t.tgrelid
   AND client_col.attname = 'client_user_id'
   AND NOT client_col.attisdropped
  WHERE t.tgrelid = pg_catalog.to_regclass('public.projects')
    AND t.tgname = 'projects_guard_client_eligibility'
    AND NOT t.tgisinternal;

  IF trigger_enabled IS DISTINCT FROM 'O'
    OR trigger_def IS NULL
    OR trigger_nargs IS DISTINCT FROM 0
    OR trigger_qual IS NOT NULL
    OR trigger_function IS DISTINCT FROM 'public.projects_guard_client_eligibility'
    OR trigger_attr_first IS DISTINCT FROM client_user_id_attnum
    OR trigger_attr_second IS NOT NULL
    OR (trigger_type & 1) <> 1
    OR (trigger_type & 2) <> 2
    OR (trigger_type & 4) <> 4
    OR (trigger_type & 16) <> 16
    OR (trigger_type & 8) <> 0
    OR (trigger_type & 32) <> 0
    OR (trigger_type & 64) <> 0
    OR pg_catalog.regexp_replace(pg_catalog.btrim(trigger_def), '[[:space:]]+', ' ', 'g')
      NOT IN (
        'CREATE TRIGGER projects_guard_client_eligibility BEFORE INSERT OR UPDATE OF client_user_id ON public.projects FOR EACH ROW EXECUTE FUNCTION public.projects_guard_client_eligibility()',
        'CREATE TRIGGER projects_guard_client_eligibility BEFORE INSERT OR UPDATE OF client_user_id ON public.projects FOR EACH ROW EXECUTE PROCEDURE public.projects_guard_client_eligibility()',
        'CREATE TRIGGER projects_guard_client_eligibility BEFORE INSERT OR UPDATE OF client_user_id ON projects FOR EACH ROW EXECUTE FUNCTION projects_guard_client_eligibility()',
        'CREATE TRIGGER projects_guard_client_eligibility BEFORE INSERT OR UPDATE OF client_user_id ON projects FOR EACH ROW EXECUTE PROCEDURE projects_guard_client_eligibility()'
      )
  THEN
    RAISE EXCEPTION 'projects_guard_client_eligibility trigger changed from the preserved definition.';
  END IF;

  IF pg_catalog.has_table_privilege('authenticated', 'public.projects', 'UPDATE')
    OR pg_catalog.has_table_privilege('anon', 'public.projects', 'UPDATE')
    OR pg_catalog.has_table_privilege('service_role', 'public.projects', 'UPDATE')
  THEN
    RAISE EXCEPTION 'A table-level UPDATE privilege remains on public.projects.';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM pg_catalog.pg_class AS c
    CROSS JOIN LATERAL pg_catalog.aclexplode(
      COALESCE(c.relacl, pg_catalog.acldefault('r', c.relowner))
    ) AS acl
    WHERE c.oid = pg_catalog.to_regclass('public.projects')
      AND acl.grantee = 0
      AND acl.privilege_type = 'UPDATE'
  ) OR EXISTS (
    SELECT 1
    FROM pg_catalog.pg_attribute AS a
    CROSS JOIN LATERAL pg_catalog.aclexplode(a.attacl) AS acl
    WHERE a.attrelid = pg_catalog.to_regclass('public.projects')
      AND a.attacl IS NOT NULL
      AND acl.grantee = 0
      AND acl.privilege_type = 'UPDATE'
  ) THEN
    RAISE EXCEPTION 'PUBLIC still has an UPDATE privilege on public.projects.';
  END IF;

  IF pg_catalog.has_any_column_privilege('anon', 'public.projects', 'UPDATE')
    OR pg_catalog.has_any_column_privilege('service_role', 'public.projects', 'UPDATE')
  THEN
    RAISE EXCEPTION 'anon or service_role can UPDATE public.projects.';
  END IF;

  FOR column_name IN
    SELECT a.attname
    FROM pg_catalog.pg_attribute AS a
    WHERE a.attrelid = pg_catalog.to_regclass('public.projects')
      AND a.attnum > 0
      AND NOT a.attisdropped
    ORDER BY a.attnum
  LOOP
    IF column_name = ANY (approved_columns) THEN
      IF NOT pg_catalog.has_column_privilege('authenticated', 'public.projects', column_name, 'UPDATE') THEN
        RAISE EXCEPTION 'authenticated cannot UPDATE public.projects.%.', column_name;
      END IF;
    ELSIF pg_catalog.has_column_privilege('authenticated', 'public.projects', column_name, 'UPDATE') THEN
      RAISE EXCEPTION 'authenticated can still UPDATE public.projects.%.', column_name;
    END IF;
  END LOOP;

  IF EXISTS (
    SELECT 1
    FROM working_local_privilege_snapshot AS before_row
    WHERE before_row.authenticated_select IS DISTINCT FROM pg_catalog.has_table_privilege('authenticated', 'public.projects', 'SELECT')
      OR before_row.authenticated_insert IS DISTINCT FROM pg_catalog.has_table_privilege('authenticated', 'public.projects', 'INSERT')
      OR before_row.authenticated_delete IS DISTINCT FROM pg_catalog.has_table_privilege('authenticated', 'public.projects', 'DELETE')
      OR before_row.anon_select IS DISTINCT FROM pg_catalog.has_table_privilege('anon', 'public.projects', 'SELECT')
      OR before_row.anon_insert IS DISTINCT FROM pg_catalog.has_table_privilege('anon', 'public.projects', 'INSERT')
      OR before_row.anon_delete IS DISTINCT FROM pg_catalog.has_table_privilege('anon', 'public.projects', 'DELETE')
      OR before_row.service_role_select IS DISTINCT FROM pg_catalog.has_table_privilege('service_role', 'public.projects', 'SELECT')
      OR before_row.service_role_insert IS DISTINCT FROM pg_catalog.has_table_privilege('service_role', 'public.projects', 'INSERT')
      OR before_row.service_role_delete IS DISTINCT FROM pg_catalog.has_table_privilege('service_role', 'public.projects', 'DELETE')
      OR before_row.authenticated_select_name IS DISTINCT FROM pg_catalog.has_column_privilege('authenticated', 'public.projects', 'name', 'SELECT')
      OR before_row.authenticated_select_client IS DISTINCT FROM pg_catalog.has_column_privilege('authenticated', 'public.projects', 'client_user_id', 'SELECT')
      OR before_row.authenticated_select_budget IS DISTINCT FROM pg_catalog.has_column_privilege('authenticated', 'public.projects', 'budget', 'SELECT')
      OR before_row.authenticated_select_lead IS DISTINCT FROM pg_catalog.has_column_privilege('authenticated', 'public.projects', 'lead_id', 'SELECT')
      OR before_row.profiles_authenticated_select IS DISTINCT FROM pg_catalog.has_table_privilege('authenticated', 'public.profiles', 'SELECT')
      OR before_row.profiles_authenticated_update IS DISTINCT FROM pg_catalog.has_table_privilege('authenticated', 'public.profiles', 'UPDATE')
      OR before_row.grants_authenticated_select IS DISTINCT FROM pg_catalog.has_table_privilege('authenticated', 'public.access_grants', 'SELECT')
      OR before_row.grants_authenticated_insert IS DISTINCT FROM pg_catalog.has_table_privilege('authenticated', 'public.access_grants', 'INSERT')
      OR before_row.grants_authenticated_delete IS DISTINCT FROM pg_catalog.has_table_privilege('authenticated', 'public.access_grants', 'DELETE')
  ) THEN
    RAISE EXCEPTION 'A preserved SELECT, INSERT, DELETE, or profile/grant privilege changed.';
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_constraint AS con
    WHERE con.conname = 'access_grants_profile_user_id_fkey'
      AND con.conrelid = pg_catalog.to_regclass('public.access_grants')
      AND con.contype = 'f'
      AND con.confrelid = pg_catalog.to_regclass('public.profiles')
      AND con.convalidated
      AND con.confdeltype = 'c'
      AND con.confupdtype = 'a'
      AND NOT con.condeferrable
      AND NOT con.condeferred
      AND pg_catalog.cardinality(con.conkey) = 1
      AND pg_catalog.cardinality(con.confkey) = 1
      AND (
        SELECT att.attname
        FROM pg_catalog.pg_attribute AS att
        WHERE att.attrelid = con.conrelid
          AND att.attnum = con.conkey[1]
      ) = 'user_id'
      AND (
        SELECT att.attname
        FROM pg_catalog.pg_attribute AS att
        WHERE att.attrelid = con.confrelid
          AND att.attnum = con.confkey[1]
      ) = 'id'
  ) THEN
    RAISE EXCEPTION 'The installed profile-grant foreign key does not match the reviewed definition.';
  END IF;

  SELECT con.oid
    INTO new_fk_oid
  FROM pg_catalog.pg_constraint AS con
  WHERE con.conname = 'access_grants_profile_user_id_fkey'
    AND con.conrelid = pg_catalog.to_regclass('public.access_grants');

  IF (
    SELECT count(*)
    FROM pg_catalog.pg_constraint AS con
    WHERE con.conrelid = pg_catalog.to_regclass('public.access_grants')
      AND con.contype = 'f'
      AND con.confrelid = pg_catalog.to_regclass('auth.users')
      AND con.convalidated
      AND con.confdeltype = 'c'
  ) <> 1 THEN
    RAISE EXCEPTION 'The original Auth-user foreign key is no longer present with ON DELETE CASCADE.';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM working_local_function_snapshot AS before_row
    JOIN pg_catalog.pg_proc AS p
      ON p.oid = before_row.function_identity
    WHERE before_row.owner IS DISTINCT FROM pg_catalog.pg_get_userbyid(p.proowner)
      OR before_row.security_definer IS DISTINCT FROM p.prosecdef
      OR before_row.volatility IS DISTINCT FROM p.provolatile
      OR before_row.config IS DISTINCT FROM p.proconfig
      OR before_row.body IS DISTINCT FROM p.prosrc
      OR before_row.definition IS DISTINCT FROM pg_catalog.pg_get_functiondef(p.oid)
      OR before_row.comment IS DISTINCT FROM pg_catalog.obj_description(p.oid, 'pg_proc')
      OR before_row.authenticated_execute IS DISTINCT FROM pg_catalog.has_function_privilege('authenticated', p.oid, 'EXECUTE')
      OR before_row.anon_execute IS DISTINCT FROM pg_catalog.has_function_privilege('anon', p.oid, 'EXECUTE')
      OR before_row.service_role_execute IS DISTINCT FROM pg_catalog.has_function_privilege('service_role', p.oid, 'EXECUTE')
  ) OR EXISTS (
    SELECT 1
    FROM working_local_function_snapshot AS before_row
    WHERE NOT EXISTS (
      SELECT 1 FROM pg_catalog.pg_proc AS p WHERE p.oid = before_row.function_identity
    )
  ) OR EXISTS (
    SELECT 1
    FROM pg_catalog.pg_proc AS p
    JOIN pg_catalog.pg_namespace AS n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.proname NOT IN (
        'reassign_project_client',
        'reassign_project_client_expected',
        'clear_project_client',
        'revoke_project_access',
        'projects_guard_client_eligibility',
        'save_project_atomic'
      )
      AND NOT EXISTS (
        SELECT 1
        FROM working_local_function_snapshot AS before_row
        WHERE before_row.function_identity = p.oid::regprocedure
      )
  ) THEN
    RAISE EXCEPTION 'An unrelated public function changed.';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM working_local_trigger_snapshot AS before_row
    FULL JOIN (
      SELECT
        n.nspname AS schema_name,
        c.relname AS table_name,
        t.tgname AS trigger_name,
        t.tgenabled AS enabled_status,
        t.tgisinternal AS is_internal,
        t.tgconstraint AS constraint_oid,
        pg_catalog.pg_get_triggerdef(t.oid, true) AS trigger_definition
      FROM pg_catalog.pg_trigger AS t
      JOIN pg_catalog.pg_class AS c ON c.oid = t.tgrelid
      JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace
      WHERE n.nspname IN ('public', 'auth', 'storage')
    ) AS after_row
      ON after_row.schema_name = before_row.schema_name
     AND after_row.table_name = before_row.table_name
     AND after_row.trigger_name = before_row.trigger_name
    WHERE (
        before_row.trigger_name IS NULL
        AND NOT (
          after_row.is_internal
          AND after_row.constraint_oid = new_fk_oid
          AND after_row.schema_name = 'public'
          AND after_row.table_name IN ('access_grants', 'profiles')
        )
      )
      OR (
        after_row.trigger_name IS NULL
      )
      OR (
        before_row.trigger_name IS NOT NULL
        AND (
          before_row.enabled_status IS DISTINCT FROM after_row.enabled_status
          OR before_row.is_internal IS DISTINCT FROM after_row.is_internal
          OR before_row.constraint_oid IS DISTINCT FROM after_row.constraint_oid
          OR before_row.trigger_definition IS DISTINCT FROM after_row.trigger_definition
        )
      )
  ) THEN
    RAISE EXCEPTION 'An existing trigger definition or enablement changed.';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM working_local_policy_snapshot AS before_row
    FULL JOIN (
      SELECT
        policy_row.schemaname,
        policy_row.tablename,
        policy_row.policyname,
        policy_row.permissive,
        policy_row.roles,
        policy_row.cmd,
        policy_row.qual,
        policy_row.with_check
      FROM pg_catalog.pg_policies AS policy_row
      WHERE policy_row.schemaname IN ('public', 'auth', 'storage')
    ) AS after_row
      ON after_row.schemaname = before_row.schemaname
     AND after_row.tablename = before_row.tablename
     AND after_row.policyname = before_row.policyname
    WHERE before_row.policyname IS NULL
      OR after_row.policyname IS NULL
      OR before_row.permissive IS DISTINCT FROM after_row.permissive
      OR before_row.roles IS DISTINCT FROM after_row.roles
      OR before_row.cmd IS DISTINCT FROM after_row.cmd
      OR before_row.qual IS DISTINCT FROM after_row.qual
      OR before_row.with_check IS DISTINCT FROM after_row.with_check
  ) THEN
    RAISE EXCEPTION 'An existing RLS policy changed.';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM working_local_rls_snapshot AS before_row
    FULL JOIN (
      SELECT
        n.nspname AS schema_name,
        c.relname AS table_name,
        c.relrowsecurity AS rls_enabled,
        c.relforcerowsecurity AS rls_forced,
        pg_catalog.pg_get_userbyid(c.relowner) AS owner
      FROM pg_catalog.pg_class AS c
      JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace
      WHERE n.nspname IN ('public', 'auth', 'storage')
        AND c.relkind = 'r'
    ) AS after_row
      ON after_row.schema_name = before_row.schema_name
     AND after_row.table_name = before_row.table_name
    WHERE before_row.table_name IS NULL
      OR after_row.table_name IS NULL
      OR before_row.rls_enabled IS DISTINCT FROM after_row.rls_enabled
      OR before_row.rls_forced IS DISTINCT FROM after_row.rls_forced
      OR before_row.owner IS DISTINCT FROM after_row.owner
  ) THEN
    RAISE EXCEPTION 'An existing RLS flag or table owner changed.';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM working_local_column_snapshot AS before_row
    FULL JOIN (
      SELECT
        n.nspname AS schema_name,
        c.relname AS table_name,
        a.attname AS column_name,
        a.attnum AS column_number,
        pg_catalog.format_type(a.atttypid, a.atttypmod) AS data_type,
        a.attnotnull AS not_null
      FROM pg_catalog.pg_attribute AS a
      JOIN pg_catalog.pg_class AS c ON c.oid = a.attrelid
      JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace
      WHERE n.nspname IN ('public', 'auth', 'storage')
        AND c.relkind = 'r'
        AND a.attnum > 0
        AND NOT a.attisdropped
    ) AS after_row
      ON after_row.schema_name = before_row.schema_name
     AND after_row.table_name = before_row.table_name
     AND after_row.column_name = before_row.column_name
    WHERE before_row.column_name IS NULL
      OR after_row.column_name IS NULL
      OR before_row.column_number IS DISTINCT FROM after_row.column_number
      OR before_row.data_type IS DISTINCT FROM after_row.data_type
      OR before_row.not_null IS DISTINCT FROM after_row.not_null
  ) THEN
    RAISE EXCEPTION 'An existing column definition changed.';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM working_local_constraint_snapshot AS before_row
    FULL JOIN (
      SELECT
        n.nspname AS schema_name,
        c.relname AS table_name,
        con.conname AS constraint_name,
        con.contype AS constraint_type,
        con.convalidated AS constraint_validated,
        con.condeferrable AS constraint_deferrable,
        con.condeferred AS constraint_initially_deferred,
        con.confdeltype AS delete_action,
        con.confupdtype AS update_action,
        pg_catalog.pg_get_constraintdef(con.oid, true) AS definition
      FROM pg_catalog.pg_constraint AS con
      JOIN pg_catalog.pg_class AS c ON c.oid = con.conrelid
      JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace
      WHERE n.nspname IN ('public', 'auth', 'storage')
    ) AS after_row
      ON after_row.schema_name = before_row.schema_name
     AND after_row.table_name = before_row.table_name
     AND after_row.constraint_name = before_row.constraint_name
    WHERE (
        before_row.constraint_name IS NULL
        AND after_row.constraint_name IS DISTINCT FROM 'access_grants_profile_user_id_fkey'
      )
      OR after_row.constraint_name IS NULL
      OR (
        before_row.constraint_name IS NOT NULL
        AND (
          before_row.constraint_type IS DISTINCT FROM after_row.constraint_type
          OR before_row.constraint_validated IS DISTINCT FROM after_row.constraint_validated
          OR before_row.definition IS DISTINCT FROM after_row.definition
        )
      )
  ) THEN
    RAISE EXCEPTION 'An unexpected constraint change was found.';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM working_local_index_snapshot AS before_row
    FULL JOIN (
      SELECT
        n.nspname AS schema_name,
        t.relname AS table_name,
        idx.relname AS index_name,
        i.indisunique AS is_unique,
        i.indisprimary AS is_primary,
        i.indisvalid AS is_valid,
        pg_catalog.pg_get_indexdef(i.indexrelid) AS definition
      FROM pg_catalog.pg_index AS i
      JOIN pg_catalog.pg_class AS idx ON idx.oid = i.indexrelid
      JOIN pg_catalog.pg_class AS t ON t.oid = i.indrelid
      JOIN pg_catalog.pg_namespace AS n ON n.oid = t.relnamespace
      WHERE n.nspname IN ('public', 'auth', 'storage')
    ) AS after_row
      ON after_row.schema_name = before_row.schema_name
     AND after_row.table_name = before_row.table_name
     AND after_row.index_name = before_row.index_name
    WHERE before_row.index_name IS NULL
      OR after_row.index_name IS NULL
      OR before_row.definition IS DISTINCT FROM after_row.definition
      OR before_row.is_valid IS DISTINCT FROM after_row.is_valid
  ) THEN
    RAISE EXCEPTION 'An unexpected index change was found.';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM working_local_table_acl_snapshot AS before_row
    FULL JOIN (
      SELECT
        n.nspname AS schema_name,
        c.relname AS table_name,
        c.relacl::text AS table_acl
      FROM pg_catalog.pg_class AS c
      JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace
      WHERE n.nspname IN ('public', 'auth', 'storage')
        AND c.relkind = 'r'
    ) AS after_row
      ON after_row.schema_name = before_row.schema_name
     AND after_row.table_name = before_row.table_name
    WHERE before_row.table_name IS NULL
      OR after_row.table_name IS NULL
      OR (
        NOT (before_row.schema_name = 'public' AND before_row.table_name = 'projects')
        AND before_row.table_acl IS DISTINCT FROM after_row.table_acl
      )
  ) THEN
    RAISE EXCEPTION 'An unrelated table privilege changed.';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM working_local_column_acl_snapshot AS before_row
    FULL JOIN (
      SELECT
        n.nspname AS schema_name,
        c.relname AS table_name,
        a.attname AS column_name,
        a.attacl::text AS column_acl
      FROM pg_catalog.pg_attribute AS a
      JOIN pg_catalog.pg_class AS c ON c.oid = a.attrelid
      JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace
      WHERE n.nspname IN ('public', 'auth', 'storage')
        AND c.relkind = 'r'
        AND a.attnum > 0
        AND NOT a.attisdropped
    ) AS after_row
      ON after_row.schema_name = before_row.schema_name
     AND after_row.table_name = before_row.table_name
     AND after_row.column_name = before_row.column_name
    WHERE before_row.column_name IS NULL
      OR after_row.column_name IS NULL
      OR (
        NOT (before_row.schema_name = 'public' AND before_row.table_name = 'projects')
        AND before_row.column_acl IS DISTINCT FROM after_row.column_acl
      )
  ) THEN
    RAISE EXCEPTION 'An unrelated column privilege changed.';
  END IF;

  -- Sequence last_value and is_called are nontransactional. This check detects
  -- concurrent sequence use. It does not restore sequence state.
  FOR v_sequence_schema, v_sequence_name IN
    SELECT n.nspname, c.relname
    FROM pg_catalog.pg_class AS c
    JOIN pg_catalog.pg_namespace AS n
      ON n.oid = c.relnamespace
    WHERE c.relkind = 'S'
      AND n.nspname IN ('public', 'auth', 'storage')
    ORDER BY n.nspname, c.relname
  LOOP
    EXECUTE pg_catalog.format(
      'SELECT last_value, is_called FROM %I.%I',
      v_sequence_schema,
      v_sequence_name
    ) INTO sequence_last_value, sequence_is_called;
    SELECT before_row.last_value, before_row.is_called
      INTO before_last_value, before_is_called
    FROM working_local_sequence_snapshot AS before_row
    WHERE before_row.schema_name = v_sequence_schema
      AND before_row.sequence_name = v_sequence_name;
    IF before_last_value IS DISTINCT FROM sequence_last_value
      OR before_is_called IS DISTINCT FROM sequence_is_called
    THEN
      RAISE EXCEPTION 'An existing sequence value changed.';
    END IF;
  END LOOP;

  IF EXISTS (
    SELECT 1
    FROM working_local_sequence_snapshot AS before_row
    WHERE NOT EXISTS (
      SELECT 1
      FROM pg_catalog.pg_class AS c
      JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace
      WHERE c.relkind = 'S'
        AND n.nspname = before_row.schema_name
        AND c.relname = before_row.sequence_name
    )
  ) THEN
    RAISE EXCEPTION 'An existing sequence value changed.';
  END IF;

  FOR v_relation_name IN
    SELECT preserved.relation_name
    FROM working_local_preserved_relation AS preserved
    ORDER BY preserved.relation_name
  LOOP
    schema_name := pg_catalog.split_part(v_relation_name, '.', 1);
    table_name := pg_catalog.split_part(v_relation_name, '.', 2);
    EXECUTE pg_catalog.format(
      'SELECT count(*)::bigint, md5(coalesce(string_agg(md5(pg_catalog.row_to_json(src)::text), '''' ORDER BY md5(pg_catalog.row_to_json(src)::text), pg_catalog.row_to_json(src)::text), '''')) FROM %I.%I AS src',
      schema_name,
      table_name
    ) INTO row_count, fingerprint;
    SELECT before_row.row_count, before_row.fingerprint
      INTO before_count, before_fingerprint
    FROM working_local_row_fingerprint AS before_row
    WHERE before_row.relation_name = v_relation_name;
    IF before_count IS DISTINCT FROM row_count
      OR before_fingerprint IS DISTINCT FROM fingerprint
    THEN
      RAISE EXCEPTION 'Application or storage metadata rows changed in %.', v_relation_name;
    END IF;
  END LOOP;
END
$postflight$;

COMMIT;
