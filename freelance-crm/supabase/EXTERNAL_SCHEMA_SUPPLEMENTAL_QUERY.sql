-- Supplemental schema-only catalog inspection.
-- The schema owner runs this file and returns every result set.
--
-- This file is not part of SQL_EXECUTION_ORDER.md. Do not include it in a database install.
-- Every statement is a SELECT against PostgreSQL catalogs. None of them reads, writes,
-- or counts rows in public.users, public.projects, public.leads, public.payments,
-- public.profiles, or auth.users.
--
-- Do not add a password, key, token, connection string, Vault secret, or decrypted
-- secret to the results. Statements below select function definitions for four named
-- helpers and trigger definitions. They do not select vault.decrypted_secrets, the
-- vault.secrets.secret column, cron.job commands, or auth credentials.
--
-- Run it as a role that can read pg_catalog, such as postgres in the Supabase SQL editor.
-- Statement 14 references vault.secrets. Skip statement 14 when statement 13 reports
-- that vault.secrets does not exist. Do not replace it with a query that selects
-- decrypted_secret or secret.

-- ---------------------------------------------------------------------------
-- 1. public.users presence, relation kind, and row-level security flags.
-- A missing table returns table_exists = false.
-- ---------------------------------------------------------------------------

select
  wanted.table_name,
  pg_class.oid is not null as table_exists,
  pg_class.relkind,
  pg_class.relrowsecurity as rls_enabled,
  pg_class.relforcerowsecurity as rls_forced
from (
  values ('users')
) as wanted(table_name)
left join pg_namespace
  on pg_namespace.nspname = 'public'
left join pg_class
  on pg_class.relnamespace = pg_namespace.oid
 and pg_class.relname = wanted.table_name
order by wanted.table_name;


-- ---------------------------------------------------------------------------
-- 2. Complete public.users column definitions.
-- Rows appear only for columns that exist. An empty result together with
-- table_exists = false in statement 1 means the table is absent. It does not
-- mean a present table has no columns.
-- ---------------------------------------------------------------------------

select
  pg_namespace.nspname as schema_name,
  pg_class.relname as table_name,
  pg_attribute.attnum as ordinal_position,
  pg_attribute.attname as column_name,
  format_type(pg_attribute.atttypid, pg_attribute.atttypmod) as stored_data_type,
  pg_type.typname as type_name,
  case pg_type.typtype
    when 'b' then 'base'
    when 'd' then 'domain'
    when 'e' then 'enum'
    when 'r' then 'range'
    when 'm' then 'multirange'
    else pg_type.typtype::text
  end as type_kind,
  pg_attribute.attnotnull as not_null,
  pg_get_expr(pg_attrdef.adbin, pg_attrdef.adrelid) as default_expression,
  information_schema_columns.character_maximum_length,
  information_schema_columns.numeric_precision,
  information_schema_columns.numeric_scale,
  information_schema_columns.numeric_precision_radix,
  information_schema_columns.datetime_precision,
  case pg_attribute.attidentity
    when 'a' then 'ALWAYS'
    when 'd' then 'BY DEFAULT'
    when '' then 'NOT IDENTITY'
    else pg_attribute.attidentity::text
  end as identity_status,
  case pg_attribute.attgenerated
    when '' then 'NOT GENERATED'
    when 's' then 'STORED'
    when 'v' then 'VIRTUAL'
    else pg_attribute.attgenerated::text
  end as generated_status,
  information_schema_columns.is_generated as information_schema_is_generated,
  information_schema_columns.generation_expression
from pg_class
join pg_namespace
  on pg_namespace.oid = pg_class.relnamespace
join pg_attribute
  on pg_attribute.attrelid = pg_class.oid
 and pg_attribute.attnum > 0
 and not pg_attribute.attisdropped
join pg_type
  on pg_type.oid = pg_attribute.atttypid
left join pg_attrdef
  on pg_attrdef.adrelid = pg_attribute.attrelid
 and pg_attrdef.adnum = pg_attribute.attnum
left join information_schema.columns as information_schema_columns
  on information_schema_columns.table_schema = pg_namespace.nspname
 and information_schema_columns.table_name = pg_class.relname
 and information_schema_columns.column_name = pg_attribute.attname
where pg_namespace.nspname = 'public'
  and pg_class.relname = 'users'
order by pg_attribute.attnum;


-- ---------------------------------------------------------------------------
-- 3. Constraints defined on public.users.
-- ---------------------------------------------------------------------------

select
  source_namespace.nspname as schema_name,
  source_relation.relname as table_name,
  pg_constraint.conname as constraint_name,
  case pg_constraint.contype
    when 'p' then 'PRIMARY KEY'
    when 'u' then 'UNIQUE'
    when 'f' then 'FOREIGN KEY'
    when 'c' then 'CHECK'
    when 'x' then 'EXCLUSION'
    else pg_constraint.contype::text
  end as constraint_type,
  pg_get_constraintdef(pg_constraint.oid, true) as constraint_definition,
  referenced_namespace.nspname as referenced_schema,
  referenced_relation.relname as referenced_table,
  source_columns.columns as source_columns,
  referenced_columns.columns as referenced_columns
from pg_constraint
join pg_class as source_relation
  on source_relation.oid = pg_constraint.conrelid
join pg_namespace as source_namespace
  on source_namespace.oid = source_relation.relnamespace
left join pg_class as referenced_relation
  on referenced_relation.oid = pg_constraint.confrelid
left join pg_namespace as referenced_namespace
  on referenced_namespace.oid = referenced_relation.relnamespace
left join lateral (
  select array_agg(pg_attribute.attname order by key_column.ordinality) as columns
  from unnest(pg_constraint.conkey) with ordinality as key_column(attnum, ordinality)
  join pg_attribute
    on pg_attribute.attrelid = pg_constraint.conrelid
   and pg_attribute.attnum = key_column.attnum
) as source_columns
  on true
left join lateral (
  select array_agg(pg_attribute.attname order by key_column.ordinality) as columns
  from unnest(pg_constraint.confkey) with ordinality as key_column(attnum, ordinality)
  join pg_attribute
    on pg_attribute.attrelid = pg_constraint.confrelid
   and pg_attribute.attnum = key_column.attnum
) as referenced_columns
  on pg_constraint.contype = 'f'
where source_namespace.nspname = 'public'
  and source_relation.relname = 'users'
order by pg_constraint.contype, pg_constraint.conname;


-- ---------------------------------------------------------------------------
-- 4. Foreign keys that reference public.users, including assigned_to.
-- This does not read rows from the referencing tables.
-- ---------------------------------------------------------------------------

select
  source_namespace.nspname as source_schema,
  source_relation.relname as source_table,
  pg_constraint.conname as constraint_name,
  pg_get_constraintdef(pg_constraint.oid, true) as constraint_definition,
  source_columns.columns as source_columns,
  referenced_columns.columns as referenced_columns
from pg_constraint
join pg_class as source_relation
  on source_relation.oid = pg_constraint.conrelid
join pg_namespace as source_namespace
  on source_namespace.oid = source_relation.relnamespace
join pg_class as referenced_relation
  on referenced_relation.oid = pg_constraint.confrelid
join pg_namespace as referenced_namespace
  on referenced_namespace.oid = referenced_relation.relnamespace
left join lateral (
  select array_agg(pg_attribute.attname order by key_column.ordinality) as columns
  from unnest(pg_constraint.conkey) with ordinality as key_column(attnum, ordinality)
  join pg_attribute
    on pg_attribute.attrelid = pg_constraint.conrelid
   and pg_attribute.attnum = key_column.attnum
) as source_columns
  on true
left join lateral (
  select array_agg(pg_attribute.attname order by key_column.ordinality) as columns
  from unnest(pg_constraint.confkey) with ordinality as key_column(attnum, ordinality)
  join pg_attribute
    on pg_attribute.attrelid = pg_constraint.confrelid
   and pg_attribute.attnum = key_column.attnum
) as referenced_columns
  on true
where pg_constraint.contype = 'f'
  and referenced_namespace.nspname = 'public'
  and referenced_relation.relname = 'users'
order by source_relation.relname, pg_constraint.conname;


-- ---------------------------------------------------------------------------
-- 5. Indexes on public.users.
-- ---------------------------------------------------------------------------

select
  pg_namespace.nspname as schema_name,
  table_relation.relname as table_name,
  index_relation.relname as index_name,
  pg_index.indisprimary as is_primary,
  pg_index.indisunique as is_unique,
  pg_index.indisvalid as is_valid,
  pg_get_indexdef(pg_index.indexrelid, 0, true) as index_definition
from pg_index
join pg_class as table_relation
  on table_relation.oid = pg_index.indrelid
join pg_namespace
  on pg_namespace.oid = table_relation.relnamespace
join pg_class as index_relation
  on index_relation.oid = pg_index.indexrelid
where pg_namespace.nspname = 'public'
  and table_relation.relname = 'users'
order by index_relation.relname;


-- ---------------------------------------------------------------------------
-- 6. Non-internal triggers on public.users.
-- The trigger definition names the called function. The function body is not
-- returned, because an unknown trigger function is not one of the reviewed
-- helpers and might contain something other than schema metadata.
-- An empty result means there is no non-internal trigger. It is not evidence
-- that the table is absent; use statement 1 for that.
-- ---------------------------------------------------------------------------

select
  pg_namespace.nspname as schema_name,
  pg_class.relname as table_name,
  pg_trigger.tgname as trigger_name,
  pg_trigger.tgenabled as enabled_code,
  case pg_trigger.tgenabled
    when 'O' then 'origin'
    when 'D' then 'disabled'
    when 'R' then 'replica'
    when 'A' then 'always'
    else pg_trigger.tgenabled::text
  end as enabled_state,
  pg_get_triggerdef(pg_trigger.oid, true) as trigger_definition,
  function_namespace.nspname as function_schema,
  pg_proc.proname as function_name,
  pg_get_function_identity_arguments(pg_proc.oid) as function_arguments
from pg_trigger
join pg_class
  on pg_class.oid = pg_trigger.tgrelid
join pg_namespace
  on pg_namespace.oid = pg_class.relnamespace
join pg_proc
  on pg_proc.oid = pg_trigger.tgfoid
join pg_namespace as function_namespace
  on function_namespace.oid = pg_proc.pronamespace
where pg_namespace.nspname = 'public'
  and pg_class.relname = 'users'
  and not pg_trigger.tgisinternal
order by pg_trigger.tgname;


-- ---------------------------------------------------------------------------
-- 7. Policies on public.users.
-- An empty result means the table has no policies, or the table is absent.
-- ---------------------------------------------------------------------------

select
  schemaname as schema_name,
  tablename as table_name,
  policyname as policy_name,
  permissive,
  roles,
  cmd as command,
  qual as using_expression,
  with_check as with_check_expression
from pg_policies
where schemaname = 'public'
  and tablename = 'users'
order by policyname;


-- ---------------------------------------------------------------------------
-- 8. Table privileges on public.users.
-- uses_default_privileges is true when PostgreSQL has no explicit ACL.
-- Grantee zero is PUBLIC.
-- ---------------------------------------------------------------------------

select
  wanted.table_name,
  pg_class.oid is not null as table_exists,
  pg_class.relacl is null as uses_default_privileges,
  case
    when privilege_entry.grantee = 0 then 'PUBLIC'
    else grantee_role.rolname
  end as grantee,
  case
    when privilege_entry.grantor = 0 then 'PUBLIC'
    else grantor_role.rolname
  end as grantor,
  privilege_entry.privilege_type,
  privilege_entry.is_grantable
from (
  values ('users')
) as wanted(table_name)
left join pg_namespace
  on pg_namespace.nspname = 'public'
left join pg_class
  on pg_class.relnamespace = pg_namespace.oid
 and pg_class.relname = wanted.table_name
left join lateral aclexplode(pg_class.relacl) as privilege_entry
  on true
left join pg_roles as grantee_role
  on grantee_role.oid = privilege_entry.grantee
left join pg_roles as grantor_role
  on grantor_role.oid = privilege_entry.grantor
order by grantee, privilege_entry.privilege_type;


-- ---------------------------------------------------------------------------
-- 9. Explicit column privileges on public.users.
-- An empty result means no column has an explicit column ACL. Confirm
-- table_exists in statement 1 before treating it as an empty ACL result.
-- ---------------------------------------------------------------------------

select
  pg_namespace.nspname as schema_name,
  pg_class.relname as table_name,
  pg_attribute.attname as column_name,
  case
    when privilege_entry.grantee = 0 then 'PUBLIC'
    else grantee_role.rolname
  end as grantee,
  case
    when privilege_entry.grantor = 0 then 'PUBLIC'
    else grantor_role.rolname
  end as grantor,
  privilege_entry.privilege_type,
  privilege_entry.is_grantable
from pg_class
join pg_namespace
  on pg_namespace.oid = pg_class.relnamespace
join pg_attribute
  on pg_attribute.attrelid = pg_class.oid
 and pg_attribute.attnum > 0
 and not pg_attribute.attisdropped
 and pg_attribute.attacl is not null
cross join lateral aclexplode(pg_attribute.attacl) as privilege_entry
left join pg_roles as grantee_role
  on grantee_role.oid = privilege_entry.grantee
left join pg_roles as grantor_role
  on grantor_role.oid = privilege_entry.grantor
where pg_namespace.nspname = 'public'
  and pg_class.relname = 'users'
order by pg_attribute.attnum, grantee, privilege_entry.privilege_type;


-- ---------------------------------------------------------------------------
-- 10. Installed definitions of the four named functions.
-- A missing function returns function_exists = false and a null definition.
-- Review the definition text before sharing it. These repository functions do
-- not embed secrets. Stop if an installed body contains a credential.
-- ---------------------------------------------------------------------------

select
  wanted.function_name,
  wanted.identity_arguments,
  pg_proc.oid is not null as function_exists,
  pg_proc.prokind,
  l.lanname as language_name,
  pg_get_function_result(pg_proc.oid) as result_type,
  pg_proc.prosecdef as security_definer,
  pg_proc.provolatile as volatility_code,
  pg_proc.proconfig as configuration,
  pg_get_userbyid(pg_proc.proowner) as owner_name,
  pg_get_functiondef(pg_proc.oid) as function_definition
from (
  values
    ('app_role', ''),
    ('is_admin', ''),
    ('can_read_record', 'text, text'),
    ('admin_read_projects', 'integer')
) as wanted(function_name, identity_arguments)
left join pg_namespace
  on pg_namespace.nspname = 'public'
left join pg_proc
  on pg_proc.pronamespace = pg_namespace.oid
 and pg_proc.proname = wanted.function_name
 and pg_get_function_identity_arguments(pg_proc.oid) = wanted.identity_arguments
left join pg_language as l
  on l.oid = pg_proc.prolang
order by wanted.function_name;


-- ---------------------------------------------------------------------------
-- 11. Execute privileges for those same functions.
-- A null proacl means PostgreSQL is using the default function privileges.
-- ---------------------------------------------------------------------------

select
  wanted.function_name,
  wanted.identity_arguments,
  pg_proc.oid is not null as function_exists,
  pg_proc.proacl is null as uses_default_privileges,
  case
    when privilege_entry.grantee = 0 then 'PUBLIC'
    else grantee_role.rolname
  end as grantee,
  privilege_entry.privilege_type,
  privilege_entry.is_grantable
from (
  values
    ('app_role', ''),
    ('is_admin', ''),
    ('can_read_record', 'text, text'),
    ('admin_read_projects', 'integer')
) as wanted(function_name, identity_arguments)
left join pg_namespace
  on pg_namespace.nspname = 'public'
left join pg_proc
  on pg_proc.pronamespace = pg_namespace.oid
 and pg_proc.proname = wanted.function_name
 and pg_get_function_identity_arguments(pg_proc.oid) = wanted.identity_arguments
left join lateral aclexplode(pg_proc.proacl) as privilege_entry
  on true
left join pg_roles as grantee_role
  on grantee_role.oid = privilege_entry.grantee
order by wanted.function_name, grantee, privilege_entry.privilege_type;


-- ---------------------------------------------------------------------------
-- 12. Stored projects.created_at type, for comparison with admin_read_projects.
-- This reads one catalog attribute. It does not read project rows.
-- ---------------------------------------------------------------------------

select
  pg_namespace.nspname as schema_name,
  pg_class.relname as table_name,
  pg_attribute.attname as column_name,
  format_type(pg_attribute.atttypid, pg_attribute.atttypmod) as stored_data_type
from pg_class
join pg_namespace
  on pg_namespace.oid = pg_class.relnamespace
join pg_attribute
  on pg_attribute.attrelid = pg_class.oid
 and pg_attribute.attname = 'created_at'
 and pg_attribute.attnum > 0
 and not pg_attribute.attisdropped
where pg_namespace.nspname = 'public'
  and pg_class.relname = 'projects';


-- ---------------------------------------------------------------------------
-- 13. Extension and relation prerequisites.
-- Missing extensions return extension_exists = false. The second result reports
-- whether the cron and Vault relations exist. It does not read their rows.
-- ---------------------------------------------------------------------------

select
  wanted.extension_name,
  pg_extension.oid is not null as extension_exists,
  pg_extension.extversion,
  pg_namespace.nspname as extension_schema
from (
  values
    ('pg_cron'),
    ('pg_net'),
    ('supabase_vault'),
    ('pgsodium')
) as wanted(extension_name)
left join pg_extension
  on pg_extension.extname = wanted.extension_name
left join pg_namespace
  on pg_namespace.oid = pg_extension.extnamespace
order by wanted.extension_name;

select
  to_regprocedure('net.http_post(text,jsonb,jsonb,jsonb,integer)') is not null as net_http_post_signature_exists,
  pg_get_function_identity_arguments(
    to_regprocedure('net.http_post(text,jsonb,jsonb,jsonb,integer)')
  ) as net_http_post_identity_arguments,
  to_regclass('cron.job') is not null as cron_job_exists,
  to_regclass('vault.secrets') is not null as vault_secrets_exists,
  to_regclass('vault.decrypted_secrets') is not null as vault_decrypted_secrets_exists;


-- ---------------------------------------------------------------------------
-- 14. Presence of the two required Vault secret names.
-- Run this statement only when statement 13 reports vault_secrets_exists.
-- The select list is the requested name and a boolean. It does not select
-- vault.secrets.secret or vault.decrypted_secrets.decrypted_secret.
-- ---------------------------------------------------------------------------

select
  wanted.secret_name,
  vault_secret.name is not null as name_present
from (
  values
    ('email_worker_url'),
    ('email_worker_secret')
) as wanted(secret_name)
left join vault.secrets as vault_secret
  on vault_secret.name = wanted.secret_name
order by wanted.secret_name;
