-- Lead-to-client link columns.
-- Run this by hand in the local SQL Editor after client_management.sql.
-- public.leads and public.clients must already exist.
-- migrations/lead_management.sql stays unchanged and does not add these columns.
--
-- client_user_id and converted_at are both null or both set.
-- converted_at is the current link time. Clearing the link clears both fields.
-- Several leads may reference one clients.user_id.
-- The foreign key uses ON DELETE SET NULL and the default ON UPDATE NO ACTION.
-- A matching object is left in place. A different definition raises and rolls back.
-- This script does not change projects, lead status, assigned_to, RLS, or table grants.
-- Do not run it against the hosted project.

begin;

do $preflight$
declare
  leads_rel regclass;
  clients_rel regclass;
  leads_owner oid;
  user_id_type text;
  user_id_nullable text;
  client_user_attnum smallint;
  converted_at_type text;
  converted_at_nullable text;
  pair_mismatch boolean;
  pair_oid oid;
  pair_text text;
  pair_validated boolean;
  link_oid oid;
  link_delete "char";
  link_update "char";
  link_match "char";
  link_deferrable boolean;
  link_deferred boolean;
  link_validated boolean;
  link_ref regclass;
  link_keys smallint[];
  link_refkeys smallint[];
  user_id_attnum smallint;
  index_oid oid;
  index_unique boolean;
  index_primary boolean;
  index_exclusion boolean;
  index_valid boolean;
  index_ready boolean;
  index_table oid;
  index_predicate pg_node_tree;
  index_expressions pg_node_tree;
  index_keys smallint;
  index_attributes smallint;
  index_option smallint;
  index_first_attnum smallint;
  index_first_name text;
  index_method text;
  fn regprocedure;
  fn_definer boolean;
  fn_body text;
  fn_config text[];
  fn_owner oid;
  fn_volatile "char";
  fn_parallel "char";
  fn_args smallint;
  fn_return oid;
  fn_lang oid;
  fn_kind "char";
  fn_acl aclitem[];
  plpgsql_oid oid;
  trigger_oid oid;
  trigger_type smallint;
  trigger_enabled "char";
  trigger_fn oid;
  trigger_when pg_node_tree;
  trigger_args smallint;
  trigger_columns smallint[];
  expected_body constant text := $body$
begin
  update public.leads
  set client_user_id = null,
      converted_at = null
  where client_user_id = old.user_id;
  return old;
end
$body$;
  expected_check constant text := 'checkclient_user_idisnullandconverted_atisnullorclient_user_idisnotnullandconverted_atisnotnull';
begin
  leads_rel := to_regclass('public.leads');
  if leads_rel is null then
    raise exception 'public.leads was not found. This script does not create the leads table.';
  end if;

  clients_rel := to_regclass('public.clients');
  if clients_rel is null then
    raise exception 'public.clients was not found. Run client_management.sql first. No lead columns were added.';
  end if;

  if to_regclass('public.profiles') is null then
    raise exception 'public.profiles was not found. No lead columns were added.';
  end if;

  select relowner into leads_owner from pg_class where oid = leads_rel;
  if leads_owner is distinct from (select oid from pg_roles where rolname = current_user)
    or (select relowner from pg_class where oid = clients_rel) is distinct from leads_owner
  then
    raise exception 'Run this script as the owner of public.leads and public.clients. No objects were changed.';
  end if;

  if not exists (select 1 from pg_roles where rolname = 'anon')
    or not exists (select 1 from pg_roles where rolname = 'authenticated')
    or not exists (select 1 from pg_roles where rolname = 'service_role')
  then
    raise exception 'The local anon, authenticated, or service_role role was not found. No objects were changed.';
  end if;

  select data_type, is_nullable
  into user_id_type, user_id_nullable
  from information_schema.columns
  where table_schema = 'public'
    and table_name = 'clients'
    and column_name = 'user_id';

  if user_id_type is distinct from 'uuid' or user_id_nullable is distinct from 'NO' then
    raise exception 'public.clients.user_id must be uuid and NOT NULL. No lead columns were added.';
  end if;

  select attnum
  into user_id_attnum
  from pg_attribute
  where attrelid = clients_rel
    and attname = 'user_id'
    and not attisdropped;

  if not exists (
    select 1
    from pg_constraint constraint_row
    join pg_attribute attribute
      on attribute.attrelid = constraint_row.conrelid
     and attribute.attnum = any (constraint_row.conkey)
    where constraint_row.conrelid = clients_rel
      and constraint_row.contype = 'u'
      and cardinality(constraint_row.conkey) = 1
      and attribute.attname = 'user_id'
  ) then
    raise exception 'public.clients.user_id is not a single-column unique key. No lead columns were added.';
  end if;

  if not exists (
    select 1
    from pg_constraint constraint_row
    join pg_attribute local_column
      on local_column.attrelid = constraint_row.conrelid
     and local_column.attnum = any (constraint_row.conkey)
    join pg_attribute referenced_column
      on referenced_column.attrelid = constraint_row.confrelid
     and referenced_column.attnum = any (constraint_row.confkey)
    where constraint_row.conrelid = clients_rel
      and constraint_row.contype = 'f'
      and constraint_row.confdeltype = 'c'
      and cardinality(constraint_row.conkey) = 1
      and local_column.attname = 'user_id'
      and constraint_row.confrelid = to_regclass('public.profiles')
      and referenced_column.attname = 'id'
  ) then
    raise exception 'public.clients.user_id must reference public.profiles(id) on delete cascade. No lead columns were added.';
  end if;

  select attnum
  into client_user_attnum
  from pg_attribute
  where attrelid = leads_rel
    and attname = 'client_user_id'
    and not attisdropped;

  select data_type, is_nullable
  into converted_at_type, converted_at_nullable
  from information_schema.columns
  where table_schema = 'public'
    and table_name = 'leads'
    and column_name = 'converted_at';

  if exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'leads'
      and column_name = 'client_user_id'
      and (data_type is distinct from 'uuid' or is_nullable is distinct from 'YES')
  ) or (
    converted_at_type is not null
    and (converted_at_type is distinct from 'timestamp with time zone' or converted_at_nullable is distinct from 'YES')
  ) then
    raise exception 'public.leads.client_user_id or converted_at already exists with a different type or nullability. It was not replaced.';
  end if;

  if (client_user_attnum is not null) is distinct from (converted_at_type is not null) then
    raise exception 'Only one of public.leads.client_user_id and converted_at exists. Neither column was changed.';
  end if;

  -- Planned only at EXECUTE time. A static query is parsed when this DO block
  -- compiles, before either column is guaranteed to exist.
  if client_user_attnum is not null and converted_at_type is not null then
    execute $mismatch$
      select exists (
        select 1
        from public.leads
        where (client_user_id is null) is distinct from (converted_at is null)
      )
    $mismatch$
    into pair_mismatch;

    if pair_mismatch then
      raise exception 'A lead already has only one of client_user_id and converted_at. Those rows were not changed.';
    end if;
  end if;

  select oid, pg_get_constraintdef(oid), convalidated
  into pair_oid, pair_text, pair_validated
  from pg_constraint
  where conrelid = leads_rel
    and conname = 'leads_client_link_pair_check'
    and contype = 'c';

  if pair_oid is null and exists (
    select 1
    from pg_constraint
    where conrelid = leads_rel
      and conname = 'leads_client_link_pair_check'
  ) then
    raise exception 'leads_client_link_pair_check exists but is not a check constraint. It was not replaced.';
  end if;

  if pair_oid is not null then
    pair_text := replace(replace(regexp_replace(lower(pair_text), '[[:space:]]+', '', 'g'), '(', ''), ')', '');
    if not pair_validated or pair_text is distinct from expected_check then
      raise exception 'leads_client_link_pair_check does not require both columns to be null or both to be non-null. It was not replaced.';
    end if;
  end if;

  select
    oid,
    confdeltype,
    confupdtype,
    confmatchtype,
    condeferrable,
    condeferred,
    convalidated,
    confrelid,
    conkey,
    confkey
  into
    link_oid,
    link_delete,
    link_update,
    link_match,
    link_deferrable,
    link_deferred,
    link_validated,
    link_ref,
    link_keys,
    link_refkeys
  from pg_constraint
  where conrelid = leads_rel
    and conname = 'leads_client_user_id_fkey'
    and contype = 'f';

  if link_oid is null and exists (
    select 1
    from pg_constraint
    where conrelid = leads_rel
      and conname = 'leads_client_user_id_fkey'
  ) then
    raise exception 'leads_client_user_id_fkey exists but is not a foreign key. It was not replaced.';
  end if;

  if link_oid is not null then
    if client_user_attnum is null
      or link_delete is distinct from 'n'::"char"
      or link_update is distinct from 'a'::"char"
      or link_match is distinct from 's'::"char"
      or link_deferrable
      or link_deferred
      or not link_validated
      or link_ref is distinct from clients_rel
      or link_keys is distinct from array[client_user_attnum]::smallint[]
      or link_refkeys is distinct from array[user_id_attnum]::smallint[]
    then
      raise exception 'leads_client_user_id_fkey does not reference only public.clients(user_id) from public.leads(client_user_id) with ON DELETE SET NULL and ON UPDATE NO ACTION. It was not replaced.';
    end if;
  end if;

  select
    index_class.oid,
    index_row.indisunique,
    index_row.indisprimary,
    index_row.indisexclusion,
    index_row.indisvalid,
    index_row.indisready,
    index_row.indrelid,
    index_row.indpred,
    index_row.indexprs,
    index_row.indnkeyatts,
    index_row.indnatts,
    -- int2vector keeps a zero lower bound after the smallint[] cast.
    (index_row.indoption::smallint[])[0],
    (index_row.indkey::smallint[])[0],
    access_method.amname
  into
    index_oid,
    index_unique,
    index_primary,
    index_exclusion,
    index_valid,
    index_ready,
    index_table,
    index_predicate,
    index_expressions,
    index_keys,
    index_attributes,
    index_option,
    index_first_attnum,
    index_method
  from pg_class index_class
  join pg_namespace index_namespace on index_namespace.oid = index_class.relnamespace
  join pg_index index_row on index_row.indexrelid = index_class.oid
  join pg_am access_method on access_method.oid = index_class.relam
  where index_namespace.nspname = 'public'
    and index_class.relname = 'leads_client_user_id_idx';

  if index_oid is not null then
    select attname
    into index_first_name
    from pg_attribute
    where attrelid = index_table
      and attnum = index_first_attnum
      and not attisdropped;

    if index_unique
      or index_primary
      or index_exclusion
      or not index_valid
      or not index_ready
      or index_table is distinct from leads_rel
      or index_predicate is not null
      or index_expressions is not null
      or index_keys is distinct from 1
      or index_attributes is distinct from 1
      or index_option is distinct from 0
      or index_method is distinct from 'btree'
      or index_first_attnum is distinct from client_user_attnum
      or index_first_name is distinct from 'client_user_id'
    then
      raise exception 'leads_client_user_id_idx is not a non-unique, non-partial btree index on only public.leads.client_user_id. It was not replaced.';
    end if;
  end if;

  select oid into plpgsql_oid from pg_language where lanname = 'plpgsql';
  fn := to_regprocedure('public.clients_clear_lead_links()');
  if fn is not null then
    select
      proc.prosecdef,
      proc.prosrc,
      proc.proconfig,
      proc.proowner,
      proc.provolatile,
      proc.proparallel,
      proc.pronargs,
      proc.prorettype,
      proc.prolang,
      proc.prokind,
      proc.proacl
    into
      fn_definer,
      fn_body,
      fn_config,
      fn_owner,
      fn_volatile,
      fn_parallel,
      fn_args,
      fn_return,
      fn_lang,
      fn_kind,
      fn_acl
    from pg_proc proc
    where proc.oid = fn;

    if not fn_definer
      or fn_owner is distinct from leads_owner
      or fn_volatile is distinct from 'v'::"char"
      or fn_parallel is distinct from 'u'::"char"
      or fn_args is distinct from 0
      or fn_return is distinct from 'trigger'::regtype
      or fn_lang is distinct from plpgsql_oid
      or fn_kind is distinct from 'f'::"char"
      or fn_config is distinct from array['search_path=public']::text[]
      or btrim(fn_body) is distinct from btrim(expected_body)
    then
      raise exception 'public.clients_clear_lead_links() already exists with a different definition. It was not replaced.';
    end if;

    if fn_acl is null or exists (
      select 1
      from aclexplode(fn_acl) as acl
      where acl.privilege_type = 'EXECUTE'
        and (
          acl.grantee = 0
          or acl.grantee in (
            select oid
            from pg_roles
            where rolname in ('anon', 'authenticated', 'service_role')
          )
        )
    ) then
      raise exception 'public.clients_clear_lead_links() can be executed by public, anon, authenticated, or service_role. Privileges were not changed.';
    end if;
  end if;

  select
    trigger_row.oid,
    trigger_row.tgtype,
    trigger_row.tgenabled,
    trigger_row.tgfoid,
    trigger_row.tgqual,
    trigger_row.tgnargs,
    trigger_row.tgattr::smallint[]
  into
    trigger_oid,
    trigger_type,
    trigger_enabled,
    trigger_fn,
    trigger_when,
    trigger_args,
    trigger_columns
  from pg_trigger trigger_row
  where trigger_row.tgrelid = clients_rel
    and trigger_row.tgname = 'clients_clear_lead_links'
    and not trigger_row.tgisinternal;

  if trigger_oid is not null then
    if fn is null
      or trigger_fn is distinct from fn
      or trigger_type is distinct from 11
      or trigger_enabled is distinct from 'O'::"char"
      or trigger_when is not null
      or trigger_args is distinct from 0
      or coalesce(cardinality(trigger_columns), 0) is distinct from 0
    then
      raise exception 'clients_clear_lead_links is not a BEFORE DELETE FOR EACH ROW trigger on public.clients calling public.clients_clear_lead_links(). It was not replaced.';
    end if;
  end if;
end
$preflight$;

do $columns$
begin
  if not exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'leads'
      and column_name = 'client_user_id'
  ) then
    alter table public.leads add column client_user_id uuid;
  end if;

  if not exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'leads'
      and column_name = 'converted_at'
  ) then
    alter table public.leads add column converted_at timestamptz;
  end if;
end
$columns$;

do $pair_check$
begin
  if not exists (
    select 1
    from pg_constraint
    where conrelid = 'public.leads'::regclass
      and conname = 'leads_client_link_pair_check'
  ) then
    alter table public.leads
      add constraint leads_client_link_pair_check
      check (
        (client_user_id is null and converted_at is null)
        or (client_user_id is not null and converted_at is not null)
      );
  end if;
end
$pair_check$;

do $link_fkey$
begin
  if not exists (
    select 1
    from pg_constraint
    where conrelid = 'public.leads'::regclass
      and conname = 'leads_client_user_id_fkey'
  ) then
    alter table public.leads
      add constraint leads_client_user_id_fkey
      foreign key (client_user_id) references public.clients (user_id)
      on delete set null;
  end if;
end
$link_fkey$;

do $link_index$
begin
  if to_regclass('public.leads_client_user_id_idx') is null then
    create index leads_client_user_id_idx on public.leads (client_user_id);
  end if;
end
$link_index$;

-- SECURITY DEFINER is required. ON DELETE SET NULL updates leads as the table
-- owner and bypasses RLS, but a BEFORE DELETE trigger without definer rights
-- updates leads as the caller. Auth-user deletion has no admin JWT, so that
-- update would change no rows, leave converted_at set, and the pair check
-- would reject the client delete. The owner clears both columns first.
do $clear_function$
begin
  if to_regprocedure('public.clients_clear_lead_links()') is null then
    create function public.clients_clear_lead_links()
    returns trigger
    language plpgsql
    security definer
    set search_path = public
    as $fn$
begin
  update public.leads
  set client_user_id = null,
      converted_at = null
  where client_user_id = old.user_id;
  return old;
end
$fn$;

    revoke all on function public.clients_clear_lead_links() from public;
    revoke all on function public.clients_clear_lead_links() from anon;
    revoke all on function public.clients_clear_lead_links() from authenticated;
    revoke all on function public.clients_clear_lead_links() from service_role;
  end if;
end
$clear_function$;

do $clear_trigger$
begin
  if not exists (
    select 1
    from pg_trigger
    where tgrelid = 'public.clients'::regclass
      and tgname = 'clients_clear_lead_links'
      and not tgisinternal
  ) then
    create trigger clients_clear_lead_links
      before delete on public.clients
      for each row
      execute function public.clients_clear_lead_links();
  end if;
end
$clear_trigger$;

commit;
