-- Project update and milestone emails for the assigned client and employer.
-- Run this file once in the Supabase SQL Editor after supabase/email_outbox.sql,
-- supabase/client_portal.sql, and supabase/employer_portal_security.sql.
-- It replaces public.create_notification only to accept an assigned employer recipient.
-- It adds insert triggers on public.project_updates and public.project_milestones.
-- It does not change the email outbox, notification policies, project policies,
-- the email worker, or the cron schedule.
-- It does not grant execute on public.create_notification.
-- It does not insert sample rows.

begin;

do $legacy_guard$
begin
  if to_regclass('public.notification_email_status') is not null then
    raise exception 'Notification delivery status is already recorded. supabase/project_activity_email.sql was not applied.';
  end if;

  if to_regprocedure('public.create_notification(uuid,uuid,text,integer,text,text,text,text,text,text)') is not null
    and position('notification_email_status' in pg_get_functiondef('public.create_notification(uuid,uuid,text,integer,text,text,text,text,text,text)'::regprocedure)) > 0
  then
    raise exception 'create_notification() already records delivery status. supabase/project_activity_email.sql was not applied.';
  end if;
end
$legacy_guard$;

do $$
begin
  if to_regclass('public.project_updates') is null
    or to_regclass('public.project_milestones') is null
    or to_regclass('public.projects') is null
    or to_regclass('public.profiles') is null
    or to_regclass('public.employers') is null
    or to_regclass('public.notifications') is null
  then
    raise exception 'Project activity email needs project updates, milestones, projects, profiles, employers, and notifications.';
  end if;

  if to_regprocedure('public.create_notification(uuid,uuid,text,integer,text,text,text,text,text,text)') is null
    or to_regprocedure('public.enqueue_notification_email(uuid)') is null
  then
    raise exception 'create_notification or enqueue_notification_email was not found. Run supabase/email_outbox.sql first.';
  end if;

  if not exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'projects'
      and column_name = 'name'
      and udt_name in ('text', 'varchar')
  ) or not exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'projects'
      and column_name = 'client_user_id'
      and udt_name = 'uuid'
  ) or not exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'projects'
      and column_name = 'employer_user_id'
      and udt_name = 'uuid'
  ) or not exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'project_updates'
      and column_name = 'body'
      and udt_name = 'text'
  ) or not exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'project_milestones'
      and column_name = 'title'
      and udt_name = 'text'
  ) or not exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'project_milestones'
      and column_name = 'detail'
      and udt_name = 'text'
  ) then
    raise exception 'A project, update, or milestone column was not found. Project activity email was not changed.';
  end if;
end $$;

-- Same validation, dedupe, and email enqueue as email_outbox.sql.
-- An assigned employer can be a recipient. Admin, client, and developer behavior is unchanged.
-- Notification read policies are unchanged, so an employer still cannot open the in-app list.
create or replace function public.create_notification(
  p_recipient uuid,
  p_actor uuid,
  p_event_type text,
  p_project_id integer,
  p_source_table text,
  p_source_id text,
  p_title text,
  p_body text,
  p_link_path text,
  p_dedupe_key text
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  recipient_role text;
  inserted_id uuid;
  clean_event text := lower(btrim(coalesce(p_event_type, '')));
  clean_title text := btrim(coalesce(p_title, ''));
  clean_key text := btrim(coalesce(p_dedupe_key, ''));
  clean_body text := nullif(btrim(coalesce(p_body, '')), '');
  clean_table text := nullif(lower(btrim(coalesce(p_source_table, ''))), '');
  clean_source text := nullif(btrim(coalesce(p_source_id, '')), '');
  clean_link text := nullif(btrim(coalesce(p_link_path, '')), '');
begin
  if p_recipient is null then
    raise exception 'A notification recipient is required.';
  end if;

  select role into recipient_role from public.profiles where id = p_recipient;
  if recipient_role is null or recipient_role not in ('admin', 'client', 'developer', 'employer') then
    raise exception 'That account cannot receive a CRM notification.';
  end if;

  if clean_event !~ '^[a-z][a-z0-9_.]{0,63}$' then
    raise exception 'A notification event type is required.';
  end if;
  if char_length(clean_title) < 1 or char_length(clean_title) > 160 then
    raise exception 'A notification title is required.';
  end if;
  if clean_body is not null and char_length(clean_body) > 2000 then
    raise exception 'A notification body is too long.';
  end if;
  if clean_table is not null and clean_table !~ '^[a-z_][a-z0-9_]{0,62}$' then
    raise exception 'A notification source table is not valid.';
  end if;
  if clean_source is not null and clean_source !~ '^[A-Za-z0-9_-]{1,80}$' then
    raise exception 'A notification source id is not valid.';
  end if;
  if clean_link is not null and (
    char_length(clean_link) < 2
    or char_length(clean_link) > 300
    or clean_link !~ '^/[A-Za-z0-9/_?&=.-]+$'
    or clean_link ~ '\.\.'
    or left(clean_link, 2) = '//'
  ) then
    raise exception 'A notification link must be an internal path.';
  end if;
  if clean_key !~ '^[A-Za-z0-9_:.-]{1,200}$' then
    raise exception 'A notification dedupe key is required.';
  end if;

  insert into public.notifications (
    recipient_user_id,
    actor_user_id,
    event_type,
    project_id,
    source_table,
    source_id,
    title,
    body,
    link_path,
    dedupe_key
  )
  values (
    p_recipient,
    p_actor,
    clean_event,
    p_project_id,
    clean_table,
    clean_source,
    clean_title,
    clean_body,
    clean_link,
    clean_key
  )
  on conflict (dedupe_key) do nothing
  returning id into inserted_id;

  if inserted_id is not null then
    begin
      perform public.enqueue_notification_email(inserted_id);
    exception
      when others then
        raise warning 'The in-app notification was saved, and the email queue did not accept it. SQLSTATE %', sqlstate;
    end;
  end if;

  return inserted_id is not null;
end;
$$;

create or replace function public.project_updates_notify_activity()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  actor uuid := auth.uid();
  project_key integer;
  project_label text;
  client_id uuid;
  employer_id uuid;
  author_label text;
  update_text text;
  posted_on text;
  message_prefix text;
  message_suffix text;
  notice_body text;
  description_room integer;
  recipient_id uuid;
  link_path text;
  notice_title text;
begin
  if tg_op is distinct from 'INSERT' then
    raise exception 'project_updates_notify_activity can only run as an insert trigger.';
  end if;

  if actor is null or pg_trigger_depth() > 1 then
    return null;
  end if;

  if new.project_ref is null
    or new.project_ref !~ '^[0-9]{1,10}$'
    or new.project_ref::numeric > 2147483647
  then
    return null;
  end if;

  project_key := new.project_ref::integer;

  select
    nullif(btrim(regexp_replace(coalesce(projects.name, ''), '[[:cntrl:]]', ' ', 'g')), ''),
    projects.client_user_id,
    projects.employer_user_id
    into project_label, client_id, employer_id
  from public.projects
  where projects.id = project_key;

  if not found then
    return null;
  end if;

  select nullif(btrim(regexp_replace(coalesce(profiles.full_name, ''), '[[:cntrl:]]', ' ', 'g')), '')
    into author_label
  from public.profiles
  where profiles.id = new.author_id;

  if author_label is null then
    author_label := 'A project member';
  end if;
  author_label := left(author_label, 160);

  update_text := nullif(btrim(regexp_replace(coalesce(new.body, ''), '[[:cntrl:]]', ' ', 'g')), '');
  if update_text is null then
    return null;
  end if;

  posted_on := to_char(new.created_at at time zone 'utc', 'YYYY-MM-DD');
  notice_title := left('Update: ' || coalesce(project_label, 'Project'), 160);
  message_prefix := 'A project update was posted.' || E'\n\n'
    || 'Project: ' || left(coalesce(project_label, 'Not specified'), 160) || E'\n'
    || 'Author: ' || author_label || E'\n'
    || 'Date: ' || coalesce(posted_on, 'Not stored') || E'\n\n';

  if client_id is not null
    and client_id is distinct from actor
    and client_id is distinct from new.author_id
    and exists (
      select 1
      from public.profiles
      where profiles.id = client_id
        and profiles.role = 'client'
        and profiles.status = 'active'
    )
  then
    recipient_id := client_id;
    link_path := '/portal/projects/' || project_key::text;
    message_suffix := E'\n\nOpen the project: ' || link_path;
    description_room := 2000 - char_length(message_prefix) - char_length(message_suffix);
    if description_room < 1 then
      notice_body := left(message_prefix || message_suffix, 2000);
    elsif char_length(update_text) > description_room then
      notice_body := message_prefix || left(update_text, description_room - 1) || '…' || message_suffix;
    else
      notice_body := message_prefix || update_text || message_suffix;
    end if;

    begin
      perform public.create_notification(
        recipient_id,
        actor,
        'project.update',
        project_key,
        'project_updates',
        new.id::text,
        notice_title,
        notice_body,
        link_path,
        'project_update:' || new.id::text || ':' || recipient_id::text
      );
    exception
      when others then
        raise warning 'The project update was saved, and its notification was not created. SQLSTATE %', sqlstate;
    end;
  end if;

  if employer_id is not null
    and employer_id is distinct from actor
    and employer_id is distinct from new.author_id
    and employer_id is distinct from client_id
    and exists (
      select 1
      from public.profiles
      where profiles.id = employer_id
        and profiles.role = 'employer'
        and profiles.status = 'active'
    )
    and exists (
      select 1
      from public.employers
      where employers.user_id = employer_id
    )
  then
    recipient_id := employer_id;
    link_path := '/company/projects/' || project_key::text;
    message_suffix := E'\n\nOpen the project: ' || link_path;
    description_room := 2000 - char_length(message_prefix) - char_length(message_suffix);
    if description_room < 1 then
      notice_body := left(message_prefix || message_suffix, 2000);
    elsif char_length(update_text) > description_room then
      notice_body := message_prefix || left(update_text, description_room - 1) || '…' || message_suffix;
    else
      notice_body := message_prefix || update_text || message_suffix;
    end if;

    begin
      perform public.create_notification(
        recipient_id,
        actor,
        'project.update',
        project_key,
        'project_updates',
        new.id::text,
        notice_title,
        notice_body,
        link_path,
        'project_update:' || new.id::text || ':' || recipient_id::text
      );
    exception
      when others then
        raise warning 'The project update was saved, and its notification was not created. SQLSTATE %', sqlstate;
    end;
  end if;

  return null;
end;
$$;

create or replace function public.project_milestones_notify_activity()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  actor uuid := auth.uid();
  project_key integer;
  project_label text;
  client_id uuid;
  employer_id uuid;
  milestone_title text;
  milestone_detail text;
  status_label text;
  message_prefix text;
  message_suffix text;
  notice_body text;
  description_room integer;
  recipient_id uuid;
  link_path text;
  notice_title text;
begin
  if tg_op is distinct from 'INSERT' then
    raise exception 'project_milestones_notify_activity can only run as an insert trigger.';
  end if;

  if actor is null or pg_trigger_depth() > 1 then
    return null;
  end if;

  if new.project_ref is null
    or new.project_ref !~ '^[0-9]{1,10}$'
    or new.project_ref::numeric > 2147483647
  then
    return null;
  end if;

  project_key := new.project_ref::integer;

  select
    nullif(btrim(regexp_replace(coalesce(projects.name, ''), '[[:cntrl:]]', ' ', 'g')), ''),
    projects.client_user_id,
    projects.employer_user_id
    into project_label, client_id, employer_id
  from public.projects
  where projects.id = project_key;

  if not found then
    return null;
  end if;

  milestone_title := nullif(btrim(regexp_replace(coalesce(new.title, ''), '[[:cntrl:]]', ' ', 'g')), '');
  if milestone_title is null then
    milestone_title := 'Milestone';
  end if;
  milestone_title := left(milestone_title, 160);
  milestone_detail := nullif(btrim(regexp_replace(coalesce(new.detail, ''), '[[:cntrl:]]', ' ', 'g')), '');
  status_label := case coalesce(new.status, '')
    when 'pending' then 'Pending'
    when 'in_progress' then 'In progress'
    when 'done' then 'Done'
    else 'Updated'
  end;

  notice_title := left('Milestone: ' || milestone_title, 160);
  message_prefix := 'A milestone was added.' || E'\n\n'
    || 'Project: ' || left(coalesce(project_label, 'Not specified'), 160) || E'\n'
    || 'Title: ' || milestone_title || E'\n'
    || 'Status: ' || status_label || E'\n'
    || 'Due date: Not stored' || E'\n\n';
  if milestone_detail is null then
    message_prefix := message_prefix || 'No description was added.';
  else
    message_prefix := message_prefix || 'Description:' || E'\n';
  end if;

  if client_id is not null
    and client_id is distinct from actor
    and exists (
      select 1
      from public.profiles
      where profiles.id = client_id
        and profiles.role = 'client'
        and profiles.status = 'active'
    )
  then
    recipient_id := client_id;
    link_path := '/portal/projects/' || project_key::text;
    message_suffix := E'\n\nOpen the project: ' || link_path;
    if milestone_detail is null then
      notice_body := left(message_prefix || message_suffix, 2000);
    else
      description_room := 2000 - char_length(message_prefix) - char_length(message_suffix);
      if description_room < 1 then
        notice_body := left(message_prefix || message_suffix, 2000);
      elsif char_length(milestone_detail) > description_room then
        notice_body := message_prefix || left(milestone_detail, greatest(description_room - 1, 0)) || '…' || message_suffix;
      else
        notice_body := message_prefix || milestone_detail || message_suffix;
      end if;
    end if;

    begin
      perform public.create_notification(
        recipient_id,
        actor,
        'project.milestone',
        project_key,
        'project_milestones',
        new.id::text,
        notice_title,
        left(notice_body, 2000),
        link_path,
        'project_milestone:' || new.id::text || ':' || recipient_id::text
      );
    exception
      when others then
        raise warning 'The milestone was saved, and its notification was not created. SQLSTATE %', sqlstate;
    end;
  end if;

  if employer_id is not null
    and employer_id is distinct from actor
    and employer_id is distinct from client_id
    and exists (
      select 1
      from public.profiles
      where profiles.id = employer_id
        and profiles.role = 'employer'
        and profiles.status = 'active'
    )
    and exists (
      select 1
      from public.employers
      where employers.user_id = employer_id
    )
  then
    recipient_id := employer_id;
    link_path := '/company/projects/' || project_key::text;
    message_suffix := E'\n\nOpen the project: ' || link_path;
    if milestone_detail is null then
      notice_body := left(message_prefix || message_suffix, 2000);
    else
      description_room := 2000 - char_length(message_prefix) - char_length(message_suffix);
      if description_room < 1 then
        notice_body := left(message_prefix || message_suffix, 2000);
      elsif char_length(milestone_detail) > description_room then
        notice_body := message_prefix || left(milestone_detail, greatest(description_room - 1, 0)) || '…' || message_suffix;
      else
        notice_body := message_prefix || milestone_detail || message_suffix;
      end if;
    end if;

    begin
      perform public.create_notification(
        recipient_id,
        actor,
        'project.milestone',
        project_key,
        'project_milestones',
        new.id::text,
        notice_title,
        left(notice_body, 2000),
        link_path,
        'project_milestone:' || new.id::text || ':' || recipient_id::text
      );
    exception
      when others then
        raise warning 'The milestone was saved, and its notification was not created. SQLSTATE %', sqlstate;
    end;
  end if;

  return null;
end;
$$;

revoke all on function public.project_updates_notify_activity() from public, anon, authenticated;
revoke all on function public.project_milestones_notify_activity() from public, anon, authenticated;

drop trigger if exists project_updates_notify_activity on public.project_updates;
create trigger project_updates_notify_activity
  after insert on public.project_updates
  for each row execute function public.project_updates_notify_activity();

drop trigger if exists project_milestones_notify_activity on public.project_milestones;
create trigger project_milestones_notify_activity
  after insert on public.project_milestones
  for each row execute function public.project_milestones_notify_activity();

commit;
