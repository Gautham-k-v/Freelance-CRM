-- Phase 16B: emit prepared payment notifications from request and recording RPCs.
-- Apply after supabase/local/phase16b_refunds_notifications.sql.

begin;

create or replace function public.payment_requests_notify()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if tg_op = 'INSERT' then
    perform public.notify_payment_event(
      new.client_user_id, new.created_by, 'payment.request', new.project_id, new.id::text,
      'Payment requested', 'An administrator requested a payment for invoice collection.',
      '/portal/payments/' || new.id::text, 'payment.request:' || new.id::text
    );
  elsif tg_op = 'UPDATE' and new.status = 'cancelled' and old.status is distinct from 'cancelled' then
    perform public.notify_payment_event(
      new.client_user_id, new.cancelled_by, 'payment.cancelled', new.project_id, new.id::text,
      'Payment request cancelled', 'A payment request was cancelled.',
      '/portal/payments/' || new.id::text, 'payment.cancelled:' || new.id::text
    );
  elsif tg_op = 'UPDATE' and new.status = 'recorded' and old.status is distinct from 'recorded' then
    perform public.notify_payment_event(
      new.client_user_id, new.client_user_id, 'payment.succeeded', new.project_id, new.id::text,
      'Payment recorded', 'A verified payment was recorded against your invoice.',
      '/portal/payments/' || new.id::text, 'payment.succeeded:' || new.id::text
    );
  elsif tg_op = 'UPDATE' and new.status = 'reconciliation_required' and old.status is distinct from 'reconciliation_required' then
    perform public.notify_payment_event(
      new.created_by, new.client_user_id, 'payment.failed', new.project_id, new.id::text,
      'Payment reconciliation required', 'A captured payment needs administrator reconciliation.',
      '/payment-requests', 'payment.reconcile:' || new.id::text
    );
  end if;
  return new;
end;
$$;

drop trigger if exists payment_requests_notify on public.payment_requests;
create trigger payment_requests_notify
  after insert or update on public.payment_requests
  for each row execute function public.payment_requests_notify();

commit;
