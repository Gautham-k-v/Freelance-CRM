-- Phase 16B: administrator payment requests.
-- Apply after supabase/local/phase16b_payment_gateway.sql.
-- Do not run this file on hosted Supabase.

begin;

do $$
begin
  if to_regclass('public.payment_requests') is null then
    raise exception 'Phase 16B payment requests need public.payment_requests.';
  end if;
end $$;

create or replace function public.invoice_requestable_amount(target uuid)
returns numeric(12,2)
language sql
stable
security definer
set search_path = public
as $$
  select greatest(
    coalesce(public.invoice_outstanding_amount(target), 0) - coalesce(public.invoice_reserved_amount(target), 0),
    0
  )::numeric(12,2);
$$;

create or replace function public.create_payment_request(
  p_client_user_id uuid,
  p_project_id integer,
  p_invoice_id uuid,
  p_purpose text,
  p_amount numeric,
  p_description text,
  p_due_date date,
  p_idempotency_key text
)
returns public.payment_requests
language plpgsql
security definer
set search_path = public
as $$
declare
  invoice_row public.invoices%rowtype;
  existing public.payment_requests%rowtype;
  created public.payment_requests%rowtype;
  client_status text;
  project_client uuid;
  resolved_project_id integer := p_project_id;
  clean_purpose text := lower(btrim(coalesce(p_purpose, '')));
  clean_key text := btrim(coalesce(p_idempotency_key, ''));
  clean_description text := nullif(btrim(coalesce(p_description, '')), '');
  paise integer;
  requestable numeric(12,2);
begin
  if not public.is_admin() then
    raise exception 'Only an active administrator can create a payment request.';
  end if;
  if p_client_user_id is null or p_invoice_id is null then
    raise exception 'Choose a client and an invoice.';
  end if;
  if clean_purpose not in ('advance', 'milestone', 'partial', 'final_settlement') then
    raise exception 'Choose a supported payment purpose.';
  end if;
  if char_length(clean_key) < 8 or char_length(clean_key) > 80 then
    raise exception 'The payment request could not be created.';
  end if;
  if clean_description is not null and char_length(clean_description) > 500 then
    raise exception 'The description must be 500 characters or fewer.';
  end if;

  select * into existing
  from public.payment_requests
  where idempotency_key = clean_key;
  if found then
    if existing.created_by is distinct from auth.uid()
      or existing.client_user_id is distinct from p_client_user_id
      or existing.invoice_id is distinct from p_invoice_id
      or existing.amount is distinct from round(p_amount, 2) then
      raise exception 'This payment request was already submitted.';
    end if;
    return existing;
  end if;

  select status into client_status
  from public.profiles
  where id = p_client_user_id
    and role = 'client';
  if client_status is distinct from 'active' then
    raise exception 'Choose an active client account.';
  end if;
  if not exists (select 1 from public.clients where user_id = p_client_user_id) then
    raise exception 'Choose an active client account.';
  end if;

  select * into invoice_row
  from public.invoices
  where id = p_invoice_id
  for update;
  if not found then
    raise exception 'The invoice was not found.';
  end if;
  if invoice_row.client_user_id is distinct from p_client_user_id then
    raise exception 'The invoice does not belong to this client.';
  end if;
  if invoice_row.status <> 'sent' then
    raise exception 'Payment requests require a sent invoice with an outstanding balance.';
  end if;

  if resolved_project_id is not null then
    select client_user_id into project_client
    from public.projects
    where id = resolved_project_id;
    if project_client is distinct from p_client_user_id then
      raise exception 'The project does not belong to this client.';
    end if;
    if invoice_row.project_id is not null and invoice_row.project_id is distinct from resolved_project_id then
      raise exception 'The project does not match the invoice.';
    end if;
  elsif invoice_row.project_id is not null then
    resolved_project_id := invoice_row.project_id;
  end if;

  paise := public.payment_amount_to_paise(p_amount);
  requestable := public.invoice_requestable_amount(p_invoice_id);
  if public.payment_paise_to_amount(paise) > requestable then
    raise exception 'The requested amount cannot exceed the remaining payable balance.';
  end if;
  if clean_purpose = 'final_settlement' and public.payment_paise_to_amount(paise) <> requestable then
    raise exception 'A final settlement must request the remaining payable balance.';
  end if;

  insert into public.payment_requests (
    request_number,
    client_user_id,
    project_id,
    invoice_id,
    purpose,
    amount,
    amount_paise,
    currency,
    description,
    due_date,
    status,
    reserved_amount,
    created_by,
    idempotency_key
  ) values (
    'PR-' || to_char(timezone('utc', now()), 'YYYY') || '-' || lpad(nextval('public.payment_request_number_seq')::text, 4, '0'),
    p_client_user_id,
    resolved_project_id,
    p_invoice_id,
    clean_purpose,
    public.payment_paise_to_amount(paise),
    paise,
    'INR',
    clean_description,
    p_due_date,
    'pending',
    public.payment_paise_to_amount(paise),
    auth.uid(),
    clean_key
  )
  returning * into created;

  insert into public.payment_audit_events (actor_id, action, entity_table, entity_id, detail)
  values (auth.uid(), 'payment_request_created', 'payment_requests', created.id::text, created.request_number);

  return created;
end;
$$;

create or replace function public.cancel_payment_request(p_request_id uuid)
returns public.payment_requests
language plpgsql
security definer
set search_path = public
as $$
declare
  request_row public.payment_requests%rowtype;
begin
  if not public.is_admin() then
    raise exception 'Only an active administrator can cancel a payment request.';
  end if;

  select * into request_row
  from public.payment_requests
  where id = p_request_id
  for update;
  if not found then
    raise exception 'The payment request was not found.';
  end if;
  if request_row.status in ('recorded', 'captured', 'refund_pending', 'partially_refunded', 'fully_refunded', 'reconciliation_required') then
    raise exception 'This payment request can no longer be cancelled.';
  end if;
  if request_row.status = 'cancelled' then
    return request_row;
  end if;

  update public.payment_requests
  set status = 'cancelled',
      reserved_amount = 0,
      cancelled_by = auth.uid(),
      cancelled_at = timezone('utc', now())
  where id = request_row.id
  returning * into request_row;

  insert into public.payment_audit_events (actor_id, action, entity_table, entity_id, detail)
  values (auth.uid(), 'payment_request_cancelled', 'payment_requests', request_row.id::text, request_row.request_number);

  return request_row;
end;
$$;

revoke all on function public.invoice_requestable_amount(uuid) from public, anon;
revoke all on function public.create_payment_request(uuid, integer, uuid, text, numeric, text, date, text) from public, anon;
revoke all on function public.cancel_payment_request(uuid) from public, anon;
grant execute on function public.invoice_requestable_amount(uuid) to service_role;
grant execute on function public.create_payment_request(uuid, integer, uuid, text, numeric, text, date, text) to authenticated;
grant execute on function public.cancel_payment_request(uuid) to authenticated;

commit;
