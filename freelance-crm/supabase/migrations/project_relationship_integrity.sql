-- Project relationship integrity.
-- Run this after supabase/migrations/project_access_revocation.sql.
-- It also requires the existing projects, project history, task, and access grant tables.
--
-- public.projects is not created by this repository. This file does not invent
-- its columns or a project-deletion workflow. It continues only when projects.id
-- is already an integer, which is the type used by tasks.project_id,
-- invoices.project_id, and notifications.project_id.
--
-- project_updates.project_ref, project_milestones.project_ref,
-- project_messages.project_ref, and task_updates.project_ref stay text.
-- Row policies and the project activity triggers pass that text to
-- can_read_record() and compare it as text. Replacing those policies is
-- intentionally not part of this file.
--
-- Each history table gains project_id integer. A before-insert/update trigger
-- sets it only from an exact projects.id::text match. The foreign key then
-- deletes that history when the project row is deleted. Existing values are
-- not rewritten when they are not already an exact project id.
--
-- access_grants.record_id stays a shared text reference for leads, projects,
-- payments, notes, and users. A foreign key on record_id would make non-project
-- grants impossible. Project grants are checked on write, and a project delete
-- removes only resource = 'projects' grants for that id.
--
-- Invoices keep ON DELETE SET NULL. Notifications keep ON DELETE SET NULL.
-- Tasks and project assignments already cascade through their own foreign keys.
-- Storage files are not database children of projects. This file does not
-- delete objects in the project-files bucket. After a project row is gone, a
-- separate storage cleanup must remove objects whose first path segment is
-- that project id, in the form <project id>/<uploader id>/<file name>.
--
-- Do not run supabase/migrations/project_access_revocation.sql again after
-- this file. That older definition clears access without clearing the removed
-- assignee's tasks.

begin;

do $preflight$
declare
  project_id_type text;
  task_project_type text;
  orphan_report text := '';
  orphan_count bigint;
  history_table text;
begin
  if to_regclass('public.projects') is null
    or to_regclass('public.project_updates') is null
    or to_regclass('public.project_milestones') is null
    or to_regclass('public.project_messages') is null
    or to_regclass('public.task_updates') is null
    or to_regclass('public.access_grants') is null
    or to_regclass('public.tasks') is null
    or to_regclass('public.project_assignments') is null
    or to_regclass('public.profiles') is null
  then
    raise exception 'A project relationship table was not found. No rows were changed.';
  end if;

  if to_regprocedure('auth.uid()') is null or to_regprocedure('auth.role()') is null then
    raise exception 'auth.uid() or auth.role() was not found. No rows were changed.';
  end if;

  select format_type(attribute.atttypid, attribute.atttypmod)
    into project_id_type
  from pg_attribute attribute
  where attribute.attrelid = 'public.projects'::regclass
    and attribute.attname = 'id'
    and attribute.attnum > 0
    and not attribute.attisdropped;

  if project_id_type is distinct from 'integer' then
    raise exception 'public.projects.id is %, not integer. Project history was not converted and no constraint was added.',
      coalesce(project_id_type, 'missing');
  end if;

  select format_type(attribute.atttypid, attribute.atttypmod)
    into task_project_type
  from pg_attribute attribute
  where attribute.attrelid = 'public.tasks'::regclass
    and attribute.attname = 'project_id'
    and attribute.attnum > 0
    and not attribute.attisdropped;

  if task_project_type is distinct from 'integer' then
    raise exception 'public.tasks.project_id is %, not integer. Task assignment cleanup was not changed.',
      coalesce(task_project_type, 'missing');
  end if;

  if exists (
    select 1
    from pg_attribute attribute
    where attribute.attrelid = 'public.tasks'::regclass
      and attribute.attname = 'assignee_user_id'
      and attribute.attnum > 0
      and not attribute.attisdropped
      and attribute.attnotnull
  ) then
    raise exception 'public.tasks.assignee_user_id is required. This migration does not delete tasks to clear an assignee.';
  end if;

  if exists (
    select 1
    from (
      values
        ('project_updates', 'project_ref'),
        ('project_milestones', 'project_ref'),
        ('project_messages', 'project_ref'),
        ('task_updates', 'project_ref'),
        ('access_grants', 'resource'),
        ('access_grants', 'record_id'),
        ('tasks', 'assignee_user_id'),
        ('tasks', 'project_id')
    ) as needed(table_name, column_name)
    where not exists (
      select 1
      from information_schema.columns
      where columns.table_schema = 'public'
        and columns.table_name = needed.table_name
        and columns.column_name = needed.column_name
        and columns.data_type = case
          when needed.column_name in ('project_ref', 'resource', 'record_id') then 'text'
          when needed.column_name = 'assignee_user_id' then 'uuid'
          else columns.data_type
        end
    )
  ) then
    raise exception 'A project reference column has a different type than this migration expects. No rows were changed.';
  end if;

  foreach history_table in array array['project_updates', 'project_milestones', 'project_messages', 'task_updates']
  loop
    execute format(
      'select count(*) from public.%I history where not exists (select 1 from public.projects where projects.id::text = history.project_ref)',
      history_table
    ) into orphan_count;
    if orphan_count > 0 then
      orphan_report := orphan_report || history_table || '=' || orphan_count::text || ' ';
    end if;
  end loop;

  select count(*)
    into orphan_count
  from public.access_grants
  where access_grants.resource = 'projects'
    and not exists (
      select 1
      from public.projects
      where projects.id::text = access_grants.record_id
    );
  if orphan_count > 0 then
    orphan_report := orphan_report || 'project access_grants=' || orphan_count::text;
  end if;

  if orphan_report <> '' then
    raise exception 'Orphan project references were found and left unchanged: %', btrim(orphan_report);
  end if;
end
$preflight$;

alter table public.project_updates add column if not exists project_id integer;
alter table public.project_milestones add column if not exists project_id integer;
alter table public.project_messages add column if not exists project_id integer;
alter table public.task_updates add column if not exists project_id integer;

do $align$
declare
  history_table text;
  mismatched bigint;
begin
  foreach history_table in array array['project_updates', 'project_milestones', 'project_messages', 'task_updates']
  loop
    execute format(
      'select count(*) from public.%I where project_id is not null and project_id::text is distinct from project_ref',
      history_table
    ) into mismatched;
    if mismatched > 0 then
      raise exception '% project_id values do not match project_ref. Those values were not rewritten.', history_table;
    end if;

    execute format(
      'update public.%I history set project_id = projects.id from public.projects where history.project_id is null and projects.id::text = history.project_ref',
      history_table
    );

    execute format(
      'select count(*) from public.%I where project_id is null',
      history_table
    ) into mismatched;
    if mismatched > 0 then
      raise exception '% still has rows without a project link. No constraint was added.', history_table;
    end if;
  end loop;
end
$align$;

alter table public.project_updates alter column project_id set not null;
alter table public.project_milestones alter column project_id set not null;
alter table public.project_messages alter column project_id set not null;
alter table public.task_updates alter column project_id set not null;

do $constraints$
declare
  history_table text;
  constraint_name text;
  constraint_definition text;
  delete_action "char";
begin
  foreach history_table in array array['project_updates', 'project_milestones', 'project_messages', 'task_updates']
  loop
    constraint_name := history_table || '_project_ref_id_match';
    select pg_get_constraintdef(constraint_row.oid)
      into constraint_definition
    from pg_constraint constraint_row
    where constraint_row.conname = constraint_name
      and constraint_row.conrelid = format('public.%I', history_table)::regclass;

    if constraint_definition is null then
      execute format(
        'alter table public.%I add constraint %I check (project_id::text = project_ref)',
        history_table,
        constraint_name
      );
    elsif constraint_definition not like 'CHECK %'
      or position('project_id' in constraint_definition) = 0
      or position('project_ref' in constraint_definition) = 0
    then
      raise exception '% already exists with a different definition. It was not replaced.', constraint_name;
    end if;

    constraint_name := history_table || '_project_id_fkey';
    select constraint_row.confdeltype, pg_get_constraintdef(constraint_row.oid)
      into delete_action, constraint_definition
    from pg_constraint constraint_row
    where constraint_row.conname = constraint_name
      and constraint_row.conrelid = format('public.%I', history_table)::regclass;

    if delete_action is null then
      execute format(
        'alter table public.%I add constraint %I foreign key (project_id) references public.projects (id) on delete cascade',
        history_table,
        constraint_name
      );
    elsif delete_action is distinct from 'c'
      or constraint_definition not like 'FOREIGN KEY (project_id)%'
      or position('projects' in constraint_definition) = 0
    then
      raise exception '% already exists with a different definition. It was not replaced.', constraint_name;
    end if;

    execute format(
      'create index if not exists %I on public.%I (project_id)',
      history_table || '_project_id_idx',
      history_table
    );
  end loop;
end
$constraints$;

comment on column public.project_updates.project_id is
  'Integer projects.id link. project_ref stays the exact text form used by policies and triggers. Deleting the project deletes the update.';
comment on column public.project_milestones.project_id is
  'Integer projects.id link. project_ref stays the exact text form used by policies and triggers. Deleting the project deletes the milestone.';
comment on column public.project_messages.project_id is
  'Integer projects.id link. project_ref stays the exact text form used by policies and triggers. Deleting the project deletes the message.';
comment on column public.task_updates.project_id is
  'Integer projects.id link. project_ref stays the exact text form used by policies and triggers. Deleting the project deletes the task update.';

create or replace function public.project_history_bind_project_id()
returns trigger
language plpgsql
security definer
set search_path = public
as $function$
declare
  candidate integer;
begin
  if tg_op is null then
    raise exception 'project_history_bind_project_id can only run as a trigger.';
  end if;

  if new.project_ref is null
    or new.project_ref !~ '^[0-9]{1,10}$'
    or new.project_ref::numeric > 2147483647
    or new.project_ref::integer::text is distinct from new.project_ref
  then
    raise exception 'The project reference does not match a project.';
  end if;

  candidate := new.project_ref::integer;
  if not exists (select 1 from public.projects where projects.id = candidate) then
    raise exception 'The project reference does not match a project.';
  end if;

  new.project_id := candidate;
  return new;
end;
$function$;

create or replace function public.access_grants_require_project()
returns trigger
language plpgsql
security definer
set search_path = public
as $function$
begin
  if tg_op is null then
    raise exception 'access_grants_require_project can only run as a trigger.';
  end if;

  if new.resource is distinct from 'projects' then
    return new;
  end if;

  if new.record_id is null
    or new.record_id !~ '^[0-9]{1,10}$'
    or new.record_id::numeric > 2147483647
    or new.record_id::integer::text is distinct from new.record_id
    or not exists (
      select 1 from public.projects where projects.id = new.record_id::integer
    )
  then
    raise exception 'The project grant does not match a project.';
  end if;

  return new;
end;
$function$;

create or replace function public.projects_delete_project_grants()
returns trigger
language plpgsql
security definer
set search_path = public
as $function$
begin
  if tg_op is distinct from 'DELETE' then
    raise exception 'projects_delete_project_grants can only run as a delete trigger.';
  end if;

  delete from public.access_grants
  where access_grants.resource = 'projects'
    and access_grants.record_id = old.id::text;

  return old;
end;
$function$;

alter function public.project_history_bind_project_id() owner to postgres;
alter function public.access_grants_require_project() owner to postgres;
alter function public.projects_delete_project_grants() owner to postgres;

revoke all on function public.project_history_bind_project_id() from public, anon, service_role;
revoke all on function public.access_grants_require_project() from public, anon, service_role;
revoke all on function public.projects_delete_project_grants() from public, anon, service_role;
grant execute on function public.project_history_bind_project_id() to postgres, authenticated;
grant execute on function public.access_grants_require_project() to postgres, authenticated;
grant execute on function public.projects_delete_project_grants() to postgres, authenticated;

drop trigger if exists project_updates_bind_project_id on public.project_updates;
create trigger project_updates_bind_project_id
  before insert or update on public.project_updates
  for each row execute function public.project_history_bind_project_id();

drop trigger if exists project_milestones_bind_project_id on public.project_milestones;
create trigger project_milestones_bind_project_id
  before insert or update on public.project_milestones
  for each row execute function public.project_history_bind_project_id();

drop trigger if exists project_messages_bind_project_id on public.project_messages;
create trigger project_messages_bind_project_id
  before insert or update on public.project_messages
  for each row execute function public.project_history_bind_project_id();

drop trigger if exists task_updates_bind_project_id on public.task_updates;
create trigger task_updates_bind_project_id
  before insert or update on public.task_updates
  for each row execute function public.project_history_bind_project_id();

drop trigger if exists access_grants_require_project on public.access_grants;
create trigger access_grants_require_project
  before insert or update on public.access_grants
  for each row execute function public.access_grants_require_project();

drop trigger if exists projects_delete_project_grants on public.projects;
create trigger projects_delete_project_grants
  before delete on public.projects
  for each row execute function public.projects_delete_project_grants();

create or replace function public.revoke_project_access(
  target_project_id text,
  target_user_id uuid,
  remove_assignment boolean
)
returns void
language plpgsql
volatile
security invoker
set search_path = public
as $function$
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
$function$;

alter function public.revoke_project_access(text, uuid, boolean) owner to postgres;

revoke all on function public.revoke_project_access(text, uuid, boolean) from public;
revoke all on function public.revoke_project_access(text, uuid, boolean) from anon;
revoke all on function public.revoke_project_access(text, uuid, boolean) from service_role;
grant execute on function public.revoke_project_access(text, uuid, boolean) to authenticated;

comment on function public.revoke_project_access(text, uuid, boolean) is
  'Active admin revocation of one user on one project. When remove_assignment is true, that user''s assignment is removed and only that user''s tasks on that project are unassigned.';

commit;
