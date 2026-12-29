# Phase 15 baseline audit

Sanitized. Do not record credentials, tokens, original message bodies, original account emails, or private media.

Verified on branch `feature/notification-delivery-workers` from synchronized `develop` `3932cd6f2419ac77518076a9a0d628ad92b08e83`.

## Identities

| Item | Expected | Actual |
| --- | --- | --- |
| `develop` / `origin/develop` | `3932cd6f2419ac77518076a9a0d628ad92b08e83` | matched |
| Phase 14 feature HEAD | `34a994fbd314e158447eb7eaa65364c00fab9589` | matched |
| Phase 14 merge | `795d30968fb0bcd93bbb1db9f1010cc461f450c5` | matched |
| `origin/main` | `7ba4755bf6b86525986d235c5947d92098eca237` | matched |
| PR `#9` | merged | merged into `develop` |

Local `main` remains ahead of `origin/main` by 6 commits and was not modified.

## Live original-data snapshot

- Auth users: 8
- Google identities: 7
- Active accounts: 4
- Pending-approval accounts: 4
- Leads: 2 and 3
- Projects: 1 and 2
- Conversations: 2
- Legitimate project messages: 2
- Notifications: 6
- Email outbox rows: 6, all `pending`, `attempt_count` 0
- Completed meeting: `131c8ee7-11dd-4eda-9ef6-ff9c0c92d8d4`
- Waiting meeting: `861ad771-e74e-404f-8f61-b68f0af4e86a`

Original notification event types: `task.assigned` 1, `task.status` 1, `message.project` 2, `project.update` 1, `project.milestone` 1.

## Installed infrastructure

### Tables

- `public.notifications`
- `public.email_outbox` with `next_attempt_at`
- `public.notification_email_status`
- `public.meeting_reminders` (0 rows)
- `public.invitation_email_claims`
- `public.conversation_preferences` (conversation mute, not CRM notification preferences)
- `public.rate_limit_counters`

No `notification_preferences` table.

### Outbox

Statuses: `pending`, `processing`, `sent`, `failed`. Unique `notification_id` and `dedupe_key`. `claim_email_outbox(integer)` uses `FOR UPDATE SKIP LOCKED`, recovers stuck `processing` after 15 minutes, and marks exhausted rows `failed`. `complete_email_outbox` uses attempt-count compare-and-swap and backoff of 5 / 15 / 30 / 60 minutes. `requeue_failed_email` is active-admin only. Frontend has no outbox grants.

### `create_notification`

Live function accepts `admin`, `client`, `developer`, and `employer`. Insert is idempotent on `dedupe_key`. Email enqueue failures do not roll back the in-app row. Execute is granted to `postgres` only.

### RLS

`notifications_select` and `notifications_mark_read` allow active `admin` / `client` / `developer` recipients, plus `account.approved` and `account.rejected` for the recipient. Employers cannot read or mark CRM notifications. Anonymous table select is denied.

### Event producers present

Triggers exist for tasks, invoices, invoice payments, project updates, milestones, document uploads, salary paid, project messages, conversation messages, incoming/missed calls, and meeting invitations. Meeting cancellation and reminder producers exist in meeting follow-up SQL. Account approval inserts approval/rejection notices without enqueueing email.

### Email worker

`send-notification-email` is POST-only, authorized by `x-email-worker-secret`, claims 5 rows, and sends plain text through Resend with `Idempotency-Key`. Local function env has `INVITE_DELIVERY=mailpit` and no `resend_api_key`. Invitation delivery can use Mailpit. The notification worker cannot. The worker currently returns 405 to GET, which matches POST-only behavior. Mailpit is reachable on port 54324.

### Reminders

`deliver_meeting_reminders()` is installed and service-role executable. A local Python invoker exists. `task_deadline_reminders()`, `invoice_due_reminders()`, and `project_deadline_reminders()` exist as SQL files but are **not installed**, because those files require `pg_cron`. Live catalog: `pg_cron` and `pg_net` are absent. Installed extensions: `pg_stat_statements`, `pgcrypto`, `plpgsql`, `supabase_vault`, `uuid-ossp`.

### UI

Admin, developer, and client notification pages reuse `UnreadMessagesPage` and `ActivityNotifications`. Bell, unread count, mark one, mark all, loading, empty, and error states exist. There are no activity filters. Employer bell routes to `/company/messages`. Employer has no notifications route or nav item. Admin Settings shows failed/missing delivery problems and requeue, not pending/sent counts, attempt history, last processing time, or worker health.

### Scheduling

Hosted `email_worker_schedule.sql` requires `pg_cron`, `pg_net`, and Vault secrets. Local setup documents skipping that file. Meeting reminders have a local invoker. No local notification-email or deadline-reminder scheduler is running.

## Classification

### Implemented

- In-app notification table, dedupe, and read-state guard
- Durable outbox with concurrent claim, retry backoff, and stuck recovery
- Service-only claim/complete
- Many CRM event producers with private-message bodies omitted
- Meeting reminder RPC and cancelled/completed suppression
- Admin failed-email review and requeue
- Three-role notification pages and safe destination-link filtering
- Local Mailpit for invitations

### Partially implemented

- Employer recipients: create path accepts employers; RLS and UI do not
- Email worker: durable claim path exists; local delivery, HTML templates, and recipient/header hardening are incomplete
- Reminders: SQL and meeting worker exist; task/invoice/project reminder functions are not installed locally
- Admin monitoring: failed and missing only
- Preferences: conversation mute exists; CRM category/channel preferences do not

### Missing

- User-specific notification preferences and mandatory-event rules
- Local Mailpit path for notification email
- HTML plus plain-text templates with sanitization
- Local scheduler independent of the meeting-media watchdog
- Employer notification page and preferences UI
- Administrator operational monitoring for pending, sent, retry, attempts, last processing, and worker health
- Isolated fixture claiming that leaves the six original outbox rows undelivered
- Reusable payment-request, payment-result, and receipt-link template infrastructure for Phases 16B and 16C

## Original completion score

**56%.** Core in-app notifications, outbox claiming, and several event producers are present. Phase 15 still needs preferences, employer coverage, local email delivery, installed reminder processing, complete admin monitoring, and Razorpay-ready templates.

## Preservation rules for remaining work

- Do not deliver or rewrite the six original outbox rows during disposable testing
- Do not send mail to original users
- Do not install hosted `pg_cron` jobs
- Do not alter meeting-media watchdog, supervisor, reconciler, LiveKit gate, or restart hold
- Keep notification scheduling independent of media-security workers
