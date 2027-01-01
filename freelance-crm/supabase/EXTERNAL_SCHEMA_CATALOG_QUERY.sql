-- Schema-only catalog inspection for the external tables this repository does not create.
-- The schema owner runs this file and returns every result set.
--
-- This file is not part of SQL_EXECUTION_ORDER.md. Do not include it in a database install.
-- Every statement is a SELECT against PostgreSQL catalogs. None of them reads, writes,
-- or counts rows in public.projects, public.leads, or public.payments.
-- Do not add a password, key, token, or connection string to the results.
--
-- Run it as a role that can read pg_catalog, such as postgres in the Supabase SQL editor.
-- information_schema is joined only as a supplement. A column hidden from information_schema
-- still appears from pg_catalog, with the information_schema fields left null.

-- ---------------------------------------------------------------------------
-- 1. Table presence, relation kind, and row-level security flags.
-- A missing table returns table_exists = false. relkind is r for an ordinary
-- table, p for a partitioned table, and v for a view.
-- ---------------------------------------------------------------------------

select
  wanted.table_name,
  pg_class.oid is not null as table_exists,
  pg_class.relkind,
  pg_class.relrowsecurity as rls_enabled,
  pg_class.relforcerowsecurity as rls_forced
from (
  values ('projects'), ('leads'), ('payments')
) as wanted(table_name)
left join pg_namespace
  on pg_namespace.nspname = 'public'
left join pg_class
  on pg_class.relnamespace = pg_namespace.oid
 and pg_class.relname = wanted.table_name
order by wanted.table_name;


-- ---------------------------------------------------------------------------
-- 2. Complete column definitions for all three tables.
-- stored_data_type includes modifiers such as numeric precision.
-- Rows appear only for columns that exist. Section 11 reports named columns
-- that are absent. Dropped columns are excluded.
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
  and pg_class.relname in ('projects', 'leads', 'payments')
order by pg_class.relname, pg_attribute.attnum;


-- ---------------------------------------------------------------------------
-- 3. Enum labels for column types on these tables.
-- This is type metadata. It does not read values stored in the tables.
-- An empty result means none of the existing columns uses an enum.
-- ---------------------------------------------------------------------------

select
  pg_class.relname as table_name,
  pg_attribute.attname as column_name,
  pg_type.typname as enum_type,
  pg_enum.enumsortorder,
  pg_enum.enumlabel
from pg_class
join pg_namespace
  on pg_namespace.oid = pg_class.relnamespace
join pg_attribute
  on pg_attribute.attrelid = pg_class.oid
 and pg_attribute.attnum > 0
 and not pg_attribute.attisdropped
join pg_type
  on pg_type.oid = pg_attribute.atttypid
 and pg_type.typtype = 'e'
join pg_enum
  on pg_enum.enumtypid = pg_type.oid
where pg_namespace.nspname = 'public'
  and pg_class.relname in ('projects', 'leads', 'payments')
order by pg_class.relname, pg_attribute.attnum, pg_enum.enumsortorder;


-- ---------------------------------------------------------------------------
-- 4. Primary keys, unique constraints, foreign keys, check constraints,
-- and exclusion constraints. constraint_definition includes the referenced
-- table and columns for a foreign key, and the expression for a check.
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
  and source_relation.relname in ('projects', 'leads', 'payments')
order by source_relation.relname, pg_constraint.contype, pg_constraint.conname;


-- ---------------------------------------------------------------------------
-- 5. One-row answer for the projects.lead_id relationship.
-- True only when a foreign key pairs projects.lead_id with public.leads.id.
-- False when the column, the table, or that foreign key is absent.
-- ---------------------------------------------------------------------------

select exists (
  select 1
  from pg_constraint
  join pg_class as source_relation
    on source_relation.oid = pg_constraint.conrelid
  join pg_namespace as source_namespace
    on source_namespace.oid = source_relation.relnamespace
  join pg_class as referenced_relation
    on referenced_relation.oid = pg_constraint.confrelid
  join pg_namespace as referenced_namespace
    on referenced_namespace.oid = referenced_relation.relnamespace
  cross join lateral unnest(pg_constraint.conkey, pg_constraint.confkey)
    as key_pair(source_attnum, referenced_attnum)
  join pg_attribute as source_column
    on source_column.attrelid = pg_constraint.conrelid
   and source_column.attnum = key_pair.source_attnum
  join pg_attribute as referenced_column
    on referenced_column.attrelid = pg_constraint.confrelid
   and referenced_column.attnum = key_pair.referenced_attnum
  where pg_constraint.contype = 'f'
    and source_namespace.nspname = 'public'
    and source_relation.relname = 'projects'
    and source_column.attname = 'lead_id'
    and referenced_namespace.nspname = 'public'
    and referenced_relation.relname = 'leads'
    and referenced_column.attname = 'id'
) as projects_lead_id_references_public_leads_id;


-- ---------------------------------------------------------------------------
-- 6. Indexes, including primary and unique indexes.
-- index_definition is the CREATE INDEX statement recorded by PostgreSQL.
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
  and table_relation.relname in ('projects', 'leads', 'payments')
order by table_relation.relname, index_relation.relname;


-- ---------------------------------------------------------------------------
-- 7. Triggers and the functions they call.
-- Internal constraint triggers are omitted here because section 4 returns the
-- foreign keys those triggers implement. tgenabled is O origin, D disabled,
-- R replica, or A always.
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
  pg_get_function_identity_arguments(pg_proc.oid) as function_arguments,
  pg_get_functiondef(pg_proc.oid) as function_definition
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
  and pg_class.relname in ('projects', 'leads', 'payments')
  and not pg_trigger.tgisinternal
order by pg_class.relname, pg_trigger.tgname;


-- ---------------------------------------------------------------------------
-- 8. Policies.
-- Section 1 reports whether RLS and FORCE RLS are enabled. This section is
-- empty when a table has no policies. roles is the name array from pg_policies,
-- and PUBLIC is represented by that view when the policy applies to it.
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
  and tablename in ('projects', 'leads', 'payments')
order by tablename, policyname;


-- ---------------------------------------------------------------------------
-- 9. Table-level privileges stored in pg_class.relacl.
-- uses_default_privileges is true when PostgreSQL has no explicit ACL.
-- Grantee zero is PUBLIC. This does not read rows from the tables.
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
  values ('projects'), ('leads'), ('payments')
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
order by wanted.table_name, grantee, privilege_entry.privilege_type;


-- ---------------------------------------------------------------------------
-- 10. Explicit column-level privileges.
-- A column with no attacl is omitted. That column has no column-specific
-- grant, so its access comes from the table privileges in section 9.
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
  and pg_class.relname in ('projects', 'leads', 'payments')
order by pg_class.relname, pg_attribute.attnum, grantee, privilege_entry.privilege_type;


-- ---------------------------------------------------------------------------
-- 11. Named-column verification.
-- The names below are questions, not a statement that the columns exist.
-- column_exists is false when the table or column is absent. Type, nullability,
-- default, length, precision, and identity fields are null in that case.
-- The projects rows cover description, created_at, budget, and lead_id.
-- The payments rows cover the nine fingerprint columns and the six lookup names.
-- Section 2 remains the complete column list for public.leads.
-- ---------------------------------------------------------------------------

select
  wanted.table_name,
  wanted.column_name,
  wanted.reason,
  pg_attribute.attname is not null as column_exists,
  format_type(pg_attribute.atttypid, pg_attribute.atttypmod) as stored_data_type,
  pg_attribute.attnotnull as not_null,
  pg_get_expr(pg_attrdef.adbin, pg_attrdef.adrelid) as default_expression,
  information_schema_columns.character_maximum_length,
  information_schema_columns.numeric_precision,
  information_schema_columns.numeric_scale,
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
  end as generated_status
from (
  values
    ('projects', 'description', 'stored type is not established by this repository'),
    ('projects', 'created_at', 'stored type is not established by this repository'),
    ('projects', 'budget', 'stored type is not established by this repository'),
    ('projects', 'lead_id', 'stored type is not established by this repository'),
    ('payments', 'id', 'read by the invoice_payments fingerprint'),
    ('payments', 'project_id', 'read by the invoice_payments fingerprint'),
    ('payments', 'amount', 'read by the invoice_payments fingerprint'),
    ('payments', 'milestone', 'read by the invoice_payments fingerprint'),
    ('payments', 'status', 'read by the invoice_payments fingerprint'),
    ('payments', 'due_date', 'read by the invoice_payments fingerprint'),
    ('payments', 'paid_at', 'read by the invoice_payments fingerprint'),
    ('payments', 'payment_method', 'read by the invoice_payments fingerprint'),
    ('payments', 'created_at', 'read by the invoice_payments fingerprint'),
    ('payments', 'updated_at', 'read by the invoice_payments fingerprint'),
    ('payments', 'employee_user_id', 'frontend lookup name; existence is unknown'),
    ('payments', 'developer_user_id', 'frontend lookup name; existence is unknown'),
    ('payments', 'employer_user_id', 'frontend lookup name; existence is unknown'),
    ('payments', 'employer_id', 'frontend lookup name; existence is unknown'),
    ('payments', 'client_user_id', 'historical lookup name; existence is unknown'),
    ('payments', 'client_id', 'historical lookup name; existence is unknown')
) as wanted(table_name, column_name, reason)
left join pg_namespace
  on pg_namespace.nspname = 'public'
left join pg_class
  on pg_class.relnamespace = pg_namespace.oid
 and pg_class.relname = wanted.table_name
left join pg_attribute
  on pg_attribute.attrelid = pg_class.oid
 and pg_attribute.attname = wanted.column_name
 and pg_attribute.attnum > 0
 and not pg_attribute.attisdropped
left join pg_attrdef
  on pg_attrdef.adrelid = pg_attribute.attrelid
 and pg_attrdef.adnum = pg_attribute.attnum
left join information_schema.columns as information_schema_columns
  on information_schema_columns.table_schema = 'public'
 and information_schema_columns.table_name = wanted.table_name
 and information_schema_columns.column_name = wanted.column_name
order by wanted.table_name, wanted.column_name;
