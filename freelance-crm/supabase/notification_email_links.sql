-- Portal links for notification emails that did not include one.
-- Run this file once in the Supabase SQL Editor after
-- supabase/task_assignment_email.sql, supabase/invoice_sent_email.sql,
-- and supabase/payment_recorded_email.sql.
-- It replaces the three activity functions and keeps their current email text.
-- It does not change assignment, invoice-sent, or payment-confirmation messages.
-- It does not change reminders, project updates, milestones, policies, or the email worker.
-- It does not grant execute on public.create_notification.
-- It does not insert sample rows.

begin;

do $$
begin
  if to_regprocedure('public.tasks_notify_activity()') is null
    or to_regprocedure('public.invoices_notify_activity()') is null
    or to_regprocedure('public.invoice_payments_notify_activity()') is null
    or to_regprocedure('public.create_notification(uuid,uuid,text,integer,text,text,text,text,text,text)') is null
    or to_regprocedure('public.enqueue_notification_email(uuid)') is null
  then
    raise exception 'The task, invoice, or payment notification function was not found. Run the existing email migrations first.';
  end if;
end $$;

create or replace function public.tasks_notify_activity()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  actor uuid := auth.uid();
  actor_role text;
  task_row_id uuid;
  project_ref integer;
  assignee uuid;
  task_title text;
  task_status text;
  task_description text;
  task_priority text;
  task_due date;
  row_updated timestamptz;
  project_label text;
  stamp text;
  event_name text;
  title_prefix text;
  detail text;
  audience text := 'none';
  recipient_id uuid;
  notification_title text;
  notification_body text;
  dedupe_key text;
  link_path text;
  room integer;
  label text;
  priority_label text;
  status_label text;
  parts text[];
  message_prefix text;
  message_suffix text;
  description_text text;
  description_room integer;
begin
  if tg_op is null or tg_op not in ('INSERT', 'UPDATE', 'DELETE') then
    raise exception 'tasks_notify_activity can only run as a trigger.';
  end if;

  if actor is null or pg_trigger_depth() > 1 then
    return null;
  end if;

  select role into actor_role from public.profiles where id = actor;

  if tg_op = 'DELETE' then
    task_row_id := old.id;
    project_ref := old.project_id;
    assignee := old.assignee_user_id;
    task_title := old.title;
    task_status := old.status;
    row_updated := old.updated_at;
    if assignee is not null then
      audience := 'developer';
      event_name := 'task.deleted';
      title_prefix := 'Deleted: ';
      detail := 'This task was deleted.';
    end if;
  elsif tg_op = 'INSERT' then
    task_row_id := new.id;
    project_ref := new.project_id;
    assignee := new.assignee_user_id;
    task_title := new.title;
    task_status := new.status;
    task_description := new.description;
    task_priority := new.priority;
    task_due := new.due_date;
    row_updated := new.updated_at;
    if assignee is not null then
      audience := 'developer';
      event_name := 'task.assigned';
      title_prefix := 'Assigned: ';
      detail := 'This task was assigned to you.';
    end if;
  else
    task_row_id := new.id;
    project_ref := new.project_id;
    assignee := new.assignee_user_id;
    task_title := new.title;
    task_status := new.status;
    task_description := new.description;
    task_priority := new.priority;
    task_due := new.due_date;
    row_updated := new.updated_at;

    if old.assignee_user_id is distinct from new.assignee_user_id and new.assignee_user_id is not null then
      audience := 'developer';
      event_name := 'task.assigned';
      title_prefix := 'Assigned: ';
      detail := 'This task was assigned to you.';
    elsif old.status is distinct from new.status then
      event_name := 'task.status';
      status_label := case new.status
        when 'todo' then 'To do'
        when 'in_progress' then 'In progress'
        when 'review' then 'Review'
        when 'completed' then 'Completed'
        when 'blocked' then 'Blocked'
        else 'Updated'
      end;
      if new.status = 'completed' then
        title_prefix := 'Completed: ';
        detail := 'This task was marked completed.';
      else
        title_prefix := 'Status: ';
        detail := 'The status is now ' || status_label || '.';
      end if;
      if actor_role = 'developer' then
        audience := 'admins';
      elsif actor_role = 'admin' then
        audience := 'developer';
      end if;
    elsif actor_role = 'admin'
      and old.assignee_user_id is not distinct from new.assignee_user_id
      and old.status is not distinct from new.status
      and (
        old.title is distinct from new.title
        or old.priority is distinct from new.priority
        or old.due_date is distinct from new.due_date
      )
    then
      audience := 'developer';
      event_name := 'task.updated';
      title_prefix := 'Updated: ';
      priority_label := case new.priority
        when 'low' then 'Low'
        when 'medium' then 'Medium'
        when 'high' then 'High'
        when 'urgent' then 'Urgent'
        else 'Updated'
      end;
      parts := array[]::text[];
      if old.title is distinct from new.title then
        parts := parts || 'The title was changed.';
      end if;
      if old.priority is distinct from new.priority then
        parts := parts || ('Priority is now ' || priority_label || '.');
      end if;
      if old.due_date is distinct from new.due_date then
        if new.due_date is null then
          parts := parts || 'The due date was removed.';
        else
          parts := parts || ('The due date is now ' || to_char(new.due_date, 'YYYY-MM-DD') || '.');
        end if;
      end if;
      detail := array_to_string(parts, ' ');
    end if;
  end if;

  if audience = 'none' or event_name is null or detail is null then
    return null;
  end if;

  select nullif(btrim(name), '') into project_label
  from public.projects
  where id = project_ref;

  if event_name = 'task.assigned' then
    priority_label := case coalesce(task_priority, '')
      when 'low' then 'Low'
      when 'medium' then 'Medium'
      when 'high' then 'High'
      when 'urgent' then 'Urgent'
      else 'Medium'
    end;
    message_suffix := E'\n\nOpen your tasks: /work/tasks';
    message_prefix := 'This task was assigned to you.' || E'\n\n'
      || 'Title: ' || left(coalesce(nullif(btrim(task_title), ''), 'Task'), 160) || E'\n'
      || 'Project: ' || left(coalesce(project_label, 'Not specified'), 160) || E'\n'
      || 'Priority: ' || priority_label || E'\n'
      || 'Due date: ' || coalesce(to_char(task_due, 'YYYY-MM-DD'), 'Not set') || E'\n\n';
    description_text := nullif(btrim(coalesce(task_description, '')), '');
    if description_text is null then
      detail := message_prefix || 'No description was added.' || message_suffix;
    else
      message_prefix := message_prefix || 'Description:' || E'\n';
      description_room := 2000 - char_length(message_prefix) - char_length(message_suffix);
      if description_room < 1 then
        detail := left(message_prefix || message_suffix, 2000);
      else
        if char_length(description_text) > description_room then
          if description_room = 1 then
            description_text := '…';
          else
            description_text := left(description_text, description_room - 1) || '…';
          end if;
        end if;
        detail := message_prefix || description_text || message_suffix;
      end if;
    end if;
  elsif project_label is not null then
    detail := detail || ' Project: ' || left(project_label, 160) || '.';
  end if;

  if char_length(detail) > 2000 then
    detail := left(detail, 1999) || '…';
  end if;

  label := nullif(btrim(coalesce(task_title, '')), '');
  if label is null then
    label := 'Task';
  end if;
  room := 160 - char_length(title_prefix);
  if room < 1 then
    notification_title := left(title_prefix, 160);
  else
    if char_length(label) > room then
      if room = 1 then
        label := '…';
      else
        label := left(label, room - 1) || '…';
      end if;
    end if;
    notification_title := title_prefix || label;
  end if;

  stamp := coalesce(
    (extract(epoch from row_updated) * 1000000)::bigint,
    (extract(epoch from timezone('utc', now())) * 1000000)::bigint
  )::text;

  if audience = 'admins' then
    for recipient_id in
      select id
      from public.profiles
      where role = 'admin'
        and status = 'active'
        and id is distinct from actor
    loop
      dedupe_key := 'task_status:' || task_row_id::text || ':' || recipient_id::text || ':' || task_status || ':' || stamp;
      perform public.create_notification(
        recipient_id,
        actor,
        event_name,
        project_ref,
        'tasks',
        task_row_id::text,
        notification_title,
        left(detail, 2000 - char_length(E'\n\nOpen your tasks: /tasks')) || E'\n\nOpen your tasks: /tasks',
        '/tasks',
        dedupe_key
      );
    end loop;
    return null;
  end if;

  if assignee is null or assignee = actor then
    return null;
  end if;

  if not exists (
    select 1
    from public.profiles
    where id = assignee
      and role = 'developer'
      and status = 'active'
      and id is distinct from actor
      and (
        exists (
          select 1
          from public.project_assignments
          where user_id = assignee
            and project_id = project_ref
        )
        or exists (
          select 1
          from public.projects
          where id = project_ref
            and developer_user_id = assignee
        )
      )
  ) then
    return null;
  end if;

  if event_name = 'task.assigned' then
    dedupe_key := 'task_assign:' || task_row_id::text || ':' || assignee::text || ':' || stamp;
  elsif event_name = 'task.updated' then
    dedupe_key := 'task_update:' || task_row_id::text || ':' || assignee::text || ':' || stamp;
  elsif event_name = 'task.deleted' then
    dedupe_key := 'task_delete:' || task_row_id::text || ':' || assignee::text || ':' || stamp;
  else
    dedupe_key := 'task_status:' || task_row_id::text || ':' || assignee::text || ':' || task_status || ':' || stamp;
  end if;

  link_path := '/work/tasks';
  notification_body := detail;
  if event_name is distinct from 'task.assigned' then
    notification_body := left(detail, 2000 - char_length(E'\n\nOpen your tasks: /work/tasks'))
      || E'\n\nOpen your tasks: /work/tasks';
  end if;
  perform public.create_notification(
    assignee,
    actor,
    event_name,
    project_ref,
    'tasks',
    task_row_id::text,
    notification_title,
    notification_body,
    link_path,
    dedupe_key
  );
  return null;
end;
$$;

create or replace function public.invoices_notify_activity()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  actor uuid := auth.uid();
  recipient_id uuid;
  project_ref integer;
  invoice_label text;
  named_invoice boolean;
  due_label text;
  event_name text;
  notification_title text;
  notification_body text;
  dedupe_key text;
  row_updated timestamptz;
  stamp text;
  project_label text;
  amount_label text;
begin
  if tg_op is null or tg_op not in ('INSERT', 'UPDATE', 'DELETE') then
    raise exception 'invoices_notify_activity can only run as a trigger.';
  end if;

  if actor is null or pg_trigger_depth() > 1 then
    return null;
  end if;

  if tg_op <> 'UPDATE' then
    return null;
  end if;

  if old.status = 'draft' and new.status = 'sent' then
    event_name := 'invoice.sent';
    notification_title := 'Invoice sent';
  elsif old.status in ('sent', 'paid') and new.status = 'void' then
    event_name := 'invoice.voided';
    notification_title := 'Invoice voided';
  elsif old.status = 'sent' and new.status = 'paid' then
    event_name := 'invoice.paid';
    notification_title := 'Invoice paid';
  else
    return null;
  end if;

  if not exists (
    select 1
    from public.profiles
    where id = new.client_user_id
      and role = 'client'
      and status = 'active'
      and id is distinct from actor
  ) then
    return null;
  end if;

  recipient_id := new.client_user_id;
  project_ref := new.project_id;
  invoice_label := nullif(btrim(new.invoice_number), '');
  named_invoice := invoice_label is not null;
  if invoice_label is not null and char_length(invoice_label) > 140 then
    invoice_label := left(invoice_label, 139) || '…';
  end if;

  if event_name = 'invoice.sent' then
    due_label := to_char(new.due_date, 'YYYY-MM-DD');
    amount_label := 'INR ' || to_char(new.total_amount, 'FM9999999990.00');
    select nullif(btrim(name), '')
      into project_label
    from public.projects
    where id = project_ref;
    notification_body := case
      when named_invoice then 'Invoice ' || invoice_label || ' was sent.'
      else 'An invoice was sent.'
    end
      || E'\n\n'
      || 'Invoice number: ' || coalesce(invoice_label, 'Not available') || E'\n'
      || 'Project: ' || left(coalesce(project_label, 'Not specified'), 160) || E'\n'
      || 'Amount: ' || amount_label || E'\n'
      || 'Due date: ' || due_label || E'\n'
      || 'Status: Sent'
      || E'\n\nOpen your invoices: /portal/invoices';
    dedupe_key := 'invoice_sent:' || new.id::text || ':' || recipient_id::text;
  elsif event_name = 'invoice.voided' then
    notification_body := case
      when named_invoice then 'Invoice ' || invoice_label || ' was voided. It is no longer an amount due.'
      else 'An invoice was voided. It is no longer an amount due.'
    end;
    dedupe_key := 'invoice_void:' || new.id::text || ':' || recipient_id::text;
  else
    notification_body := case
      when named_invoice then 'Invoice ' || invoice_label || ' is fully paid.'
      else 'An invoice is fully paid.'
    end;
    row_updated := new.updated_at;
    stamp := coalesce(
      (extract(epoch from row_updated) * 1000000)::bigint,
      (extract(epoch from timezone('utc', now())) * 1000000)::bigint
    )::text;
    dedupe_key := 'invoice_paid:' || new.id::text || ':manual:' || stamp || ':' || recipient_id::text;
  end if;

  if event_name in ('invoice.voided', 'invoice.paid') then
    notification_body := left(notification_body, 2000 - char_length(E'\n\nOpen your invoices: /portal/invoices'))
      || E'\n\nOpen your invoices: /portal/invoices';
  end if;

  if char_length(notification_body) > 2000 then
    notification_body := left(notification_body, 1999) || '…';
  end if;

  perform public.create_notification(
    recipient_id,
    actor,
    event_name,
    project_ref,
    'invoices',
    new.id::text,
    notification_title,
    notification_body,
    '/portal/invoices',
    dedupe_key
  );
  return null;
end;
$$;

create or replace function public.invoice_payments_notify_activity()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  actor uuid := auth.uid();
  payment_id uuid;
  row_updated timestamptz;
  stamp text;
  plan_invoice uuid[] := array[]::uuid[];
  plan_kind text[] := array[]::text[];
  plan_index integer;
  target_invoice uuid;
  plan_action text;
  recipient_id uuid;
  project_ref integer;
  invoice_status text;
  invoice_label text;
  named_invoice boolean;
  invoice_tax numeric;
  on_invoice text;
  item_sum numeric(12,2);
  expected_total numeric(12,2);
  recorded_total numeric(12,2);
  previous_total numeric(12,2);
  event_name text;
  notification_title text;
  notification_body text;
  dedupe_key text;
  old_client uuid;
  new_client uuid;
  project_label text;
  method_label text;
  balance_amount numeric(12,2);
  payment_status text;
begin
  if tg_op is null or tg_op not in ('INSERT', 'UPDATE', 'DELETE') then
    raise exception 'invoice_payments_notify_activity can only run as a trigger.';
  end if;

  if actor is null or pg_trigger_depth() > 1 then
    return null;
  end if;

  if tg_op = 'DELETE' then
    payment_id := old.id;
    row_updated := old.updated_at;
    if old.status = 'recorded' then
      plan_invoice := array_append(plan_invoice, old.invoice_id);
      plan_kind := array_append(plan_kind, 'removed');
    end if;
  else
    payment_id := new.id;
    row_updated := new.updated_at;

    if tg_op = 'INSERT' then
      if new.status = 'recorded' then
        plan_invoice := array_append(plan_invoice, new.invoice_id);
        plan_kind := array_append(plan_kind, 'recorded');
      end if;
    elsif old.invoice_id is distinct from new.invoice_id
      and old.status = 'recorded'
      and new.status = 'recorded' then
      select invoices.client_user_id into old_client from public.invoices where id = old.invoice_id;
      select invoices.client_user_id into new_client from public.invoices where id = new.invoice_id;
      -- One person owns both invoices. Send the destination alert only so the
      -- move does not create two alerts or name both invoice numbers.
      if old_client is not null and old_client is not distinct from new_client then
        plan_invoice := array_append(plan_invoice, new.invoice_id);
        plan_kind := array_append(plan_kind, 'recorded');
      else
        plan_invoice := array_append(plan_invoice, old.invoice_id);
        plan_kind := array_append(plan_kind, 'removed');
        plan_invoice := array_append(plan_invoice, new.invoice_id);
        plan_kind := array_append(plan_kind, 'recorded');
      end if;
    elsif old.status = 'recorded' and new.status = 'void' then
      if old.invoice_id is distinct from new.invoice_id then
        plan_invoice := array_append(plan_invoice, old.invoice_id);
      else
        plan_invoice := array_append(plan_invoice, new.invoice_id);
      end if;
      plan_kind := array_append(plan_kind, 'voided');
    elsif new.status = 'recorded' and old.status is distinct from 'recorded' then
      plan_invoice := array_append(plan_invoice, new.invoice_id);
      plan_kind := array_append(plan_kind, 'recorded');
    elsif old.status = 'recorded'
      and new.status = 'recorded'
      and old.invoice_id is not distinct from new.invoice_id
      and (
        old.amount is distinct from new.amount
        or old.paid_on is distinct from new.paid_on
      ) then
      plan_invoice := array_append(plan_invoice, new.invoice_id);
      plan_kind := array_append(plan_kind, 'edited');
    end if;
  end if;

  if coalesce(array_length(plan_invoice, 1), 0) = 0 then
    return null;
  end if;

  stamp := coalesce(
    (extract(epoch from row_updated) * 1000000)::bigint,
    (extract(epoch from timezone('utc', now())) * 1000000)::bigint
  )::text;

  for plan_index in 1 .. array_length(plan_invoice, 1) loop
    target_invoice := plan_invoice[plan_index];
    plan_action := plan_kind[plan_index];
    recipient_id := null;
    project_ref := null;
    invoice_status := null;
    invoice_label := null;
    invoice_tax := null;

    select
      invoices.client_user_id,
      invoices.project_id,
      invoices.status,
      invoices.tax_rate,
      nullif(btrim(invoices.invoice_number), '')
      into recipient_id, project_ref, invoice_status, invoice_tax, invoice_label
    from public.invoices
    where invoices.id = target_invoice;

    if recipient_id is null or invoice_status is null or invoice_status = 'draft' then
      continue;
    end if;
    if invoice_status not in ('sent', 'paid', 'void') then
      continue;
    end if;
    if plan_action in ('recorded', 'edited') and invoice_status not in ('sent', 'paid') then
      continue;
    end if;

    if not exists (
      select 1
      from public.profiles
      where id = recipient_id
        and role = 'client'
        and status = 'active'
        and id is distinct from actor
    ) then
      continue;
    end if;

    select coalesce(round(sum(line_total), 2), 0)::numeric(12,2)
      into item_sum
    from public.invoice_items
    where invoice_id = target_invoice;

    expected_total := item_sum + round(item_sum * invoice_tax / 100, 2);

    select coalesce(sum(amount), 0)::numeric(12,2)
      into recorded_total
    from public.invoice_payments
    where invoice_id = target_invoice
      and status = 'recorded';

    named_invoice := invoice_label is not null;
    if invoice_label is not null and char_length(invoice_label) > 140 then
      invoice_label := left(invoice_label, 139) || '…';
    end if;
    on_invoice := case
      when named_invoice then 'invoice ' || invoice_label
      else 'this invoice'
    end;

    event_name := null;
    notification_title := null;
    notification_body := null;
    dedupe_key := null;

    if plan_action = 'removed' then
      event_name := 'invoice.payment_removed';
      notification_title := 'Payment removed';
      notification_body := 'A recorded payment was removed from ' || on_invoice || '. The balance was recalculated.';
      if invoice_status = 'void' then
        notification_body := notification_body || ' The invoice is not an amount due.';
      elsif recorded_total = expected_total then
        notification_body := notification_body || ' The invoice remains fully paid.';
      else
        notification_body := notification_body || ' A balance remains.';
      end if;
      dedupe_key := 'invoice_payment_removed:' || payment_id::text || ':' || target_invoice::text || ':' || recipient_id::text || ':' || stamp;
    elsif plan_action = 'voided' then
      event_name := 'invoice.payment_voided';
      notification_title := 'Payment voided';
      notification_body := 'A payment on ' || on_invoice || ' was voided and no longer counts toward the invoice balance.';
      if invoice_status = 'void' then
        notification_body := notification_body || ' The invoice is not an amount due.';
      elsif recorded_total = expected_total then
        notification_body := notification_body || ' The invoice remains fully paid.';
      else
        notification_body := notification_body || ' A balance remains.';
      end if;
      dedupe_key := 'invoice_payment_void:' || payment_id::text || ':' || recipient_id::text || ':' || stamp;
    elsif plan_action = 'recorded' then
      if recorded_total = expected_total then
        event_name := 'invoice.paid';
        notification_title := 'Invoice paid';
        payment_status := 'Paid';
        balance_amount := 0;
      else
        event_name := 'invoice.payment_recorded';
        notification_title := 'Payment recorded';
        payment_status := 'Partially paid';
        balance_amount := expected_total - recorded_total;
        if balance_amount < 0 then
          balance_amount := 0;
        end if;
      end if;

      select nullif(btrim(name), '')
        into project_label
      from public.projects
      where id = project_ref;

      method_label := case coalesce(new.method, '')
        when 'bank_transfer' then 'Bank Transfer'
        when 'upi' then 'UPI'
        when 'cash' then 'Cash'
        when 'card' then 'Card'
        when 'cheque' then 'Cheque'
        when 'other' then 'Other'
        else 'Not specified'
      end;

      notification_body := 'Payment received.'
        || E'\n\n'
        || 'Invoice number: ' || coalesce(invoice_label, 'Not available') || E'\n'
        || 'Project: ' || left(coalesce(project_label, 'Not specified'), 160) || E'\n'
        || 'Amount received: INR ' || to_char(new.amount, 'FM9999999990.00') || E'\n'
        || 'Payment date: ' || coalesce(to_char(new.paid_on, 'YYYY-MM-DD'), 'Not set') || E'\n'
        || 'Payment method: ' || method_label || E'\n'
        || 'Invoice total: INR ' || to_char(expected_total, 'FM9999999990.00') || E'\n'
        || 'Total paid: INR ' || to_char(recorded_total, 'FM9999999990.00') || E'\n'
        || 'Remaining balance: INR ' || to_char(balance_amount, 'FM9999999990.00') || E'\n'
        || 'Payment status: ' || payment_status
        || E'\n\nOpen your invoices: /portal/invoices';
      dedupe_key := 'payment_confirm:' || payment_id::text || ':' || target_invoice::text || ':' || recipient_id::text;
    elsif plan_action = 'edited' then
      previous_total := recorded_total - new.amount + old.amount;
      if recorded_total = expected_total and previous_total < expected_total then
        event_name := 'invoice.paid';
        notification_title := 'Invoice paid';
        notification_body := 'A payment on ' || on_invoice || ' was updated. The invoice is now fully paid.';
        dedupe_key := 'invoice_paid:' || target_invoice::text || ':' || payment_id::text || ':' || recipient_id::text || ':' || stamp;
      elsif recorded_total = expected_total then
        event_name := 'invoice.payment_updated';
        notification_title := 'Payment updated';
        notification_body := 'A payment on ' || on_invoice || ' was updated. The invoice remains fully paid.';
        dedupe_key := 'invoice_payment:' || payment_id::text || ':' || recipient_id::text || ':' || stamp;
      else
        event_name := 'invoice.payment_updated';
        notification_title := 'Payment updated';
        notification_body := 'A payment on ' || on_invoice || ' was updated. A balance remains.';
        dedupe_key := 'invoice_payment:' || payment_id::text || ':' || recipient_id::text || ':' || stamp;
      end if;
    end if;

    if plan_action in ('removed', 'voided', 'edited') and notification_body is not null then
      notification_body := left(notification_body, 2000 - char_length(E'\n\nOpen your invoices: /portal/invoices'))
        || E'\n\nOpen your invoices: /portal/invoices';
    end if;

    if event_name is null or notification_title is null or notification_body is null or dedupe_key is null then
      continue;
    end if;
    if char_length(notification_body) > 2000 then
      notification_body := left(notification_body, 1999) || '…';
    end if;

    perform public.create_notification(
      recipient_id,
      actor,
      event_name,
      project_ref,
      'invoice_payments',
      payment_id::text,
      notification_title,
      notification_body,
      '/portal/invoices',
      dedupe_key
    );
  end loop;

  return null;
end;
$$;
commit;
