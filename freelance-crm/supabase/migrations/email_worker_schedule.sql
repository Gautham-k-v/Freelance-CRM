-- SEC-08 notification email worker schedule.
-- Run this after supabase/migrations/email_delivery_reliability.sql.
-- It schedules one POST every five minutes to send-notification-email.
-- The worker secret and function URL are read from Supabase Vault when the job runs.
-- Create these Vault secret names before running this file. Do not put the values here
-- or in a Vite variable:
--   email_worker_url    the send-notification-email function URL
--   email_worker_secret the same value as the function environment name email_worker_secret
-- This file also needs pg_cron, pg_net, and vault.decrypted_secrets.
-- If any of those is missing, it stops and does not create a schedule.
-- Running it again does not create a second job.
-- Do not run it against production from this change.

begin;

do $schedule$
declare
  post_signature text;
begin
  if not exists (select 1 from pg_extension where extname = 'pg_cron') then
    raise exception 'pg_cron is not available. The email worker was not scheduled.';
  end if;

  if to_regprocedure('net.http_post(text,jsonb,jsonb,jsonb,integer)') is null then
    raise exception 'net.http_post(text, jsonb, jsonb, jsonb, integer) was not found. Enable pg_net. The email worker was not scheduled.';
  end if;

  if to_regclass('vault.decrypted_secrets') is null then
    raise exception 'vault.decrypted_secrets was not found. The email worker was not scheduled.';
  end if;

  select pg_get_function_identity_arguments(function_row.oid)
    into post_signature
  from pg_proc as function_row
  where function_row.oid = to_regprocedure('net.http_post(text,jsonb,jsonb,jsonb,integer)');

  if post_signature is distinct from 'url text, body jsonb, params jsonb, headers jsonb, timeout_milliseconds integer' then
    raise exception 'net.http_post has signature %. The email worker was not scheduled.', coalesce(post_signature, 'missing');
  end if;

  if not exists (
    select 1 from vault.decrypted_secrets where name = 'email_worker_url'
  ) or not exists (
    select 1 from vault.decrypted_secrets where name = 'email_worker_secret'
  ) then
    raise exception 'Vault secrets named email_worker_url and email_worker_secret are required. The email worker was not scheduled.';
  end if;

  if not exists (
    select 1 from cron.job where jobname = 'notification-email-worker'
  ) then
    perform cron.schedule(
      'notification-email-worker',
      '*/5 * * * *',
      $job$
      select net.http_post(
        url := (
          select decrypted_secret
          from vault.decrypted_secrets
          where name = 'email_worker_url'
          limit 1
        ),
        body := '{}'::jsonb,
        params := '{}'::jsonb,
        headers := jsonb_build_object(
          'Content-Type', 'application/json',
          'x-email-worker-secret', (
            select decrypted_secret
            from vault.decrypted_secrets
            where name = 'email_worker_secret'
            limit 1
          )
        ),
        timeout_milliseconds := 15000
      );
      $job$
    );
  end if;
end
$schedule$;

commit;
