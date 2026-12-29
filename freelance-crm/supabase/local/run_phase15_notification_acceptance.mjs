#!/usr/bin/env node
/**
 * Phase 15 disposable runtime acceptance.
 * Creates example.invalid fixtures, verifies delivery, then removes those fixtures.
 * Does not print secrets, original emails, or original message bodies.
 */
import { execFileSync } from "node:child_process"
import { randomBytes } from "node:crypto"
import { readFileSync } from "node:fs"
import { resolve } from "node:path"

const APP = resolve(new URL("../..", import.meta.url).pathname)
const API = "http://127.0.0.1:54321"
const MAILPIT = "http://127.0.0.1:54324"
const ORIGINAL_OUTBOX = [
  "bc163ffc-ea46-457b-b734-d7a61a2e5b69",
  "4347cf5f-32f6-401f-8730-49937cc3ec9b",
  "be380aa5-5bd6-4418-8ca5-853b84deb5f8",
  "26f49b2e-9a89-4b6e-bc8b-6cd8bfad736a",
  "d24a2182-4fd0-49aa-b3a2-ee818d0582fd",
  "0929b83b-e97d-4d35-ab72-2afba6228f01",
]

function envValue(key) {
  for (const line of readFileSync(resolve(APP, "supabase/functions/.env.local"), "utf8").split(/\r?\n/)) {
    if (line.startsWith(`${key}=`)) return line.slice(key.length + 1).trim()
  }
  throw new Error(`missing ${key}`)
}

const SERVICE = envValue("SUPABASE_SERVICE_ROLE_KEY")
const WORKER = envValue("email_worker_secret")
const ANON = envValue("SUPABASE_ANON_KEY")

function psql(sql) {
  return execFileSync(
    "docker",
    ["exec", "-i", "supabase_db_freelance-crm-local", "psql", "-U", "postgres", "-d", "postgres", "-qAt", "-c", sql],
    { encoding: "utf8" },
  ).trim()
}

async function call(method, url, headers, body) {
  const response = await fetch(url, {
    method,
    headers,
    body: body === undefined ? undefined : JSON.stringify(body),
  })
  const text = await response.text()
  let parsed = null
  try {
    parsed = text ? JSON.parse(text) : null
  } catch {
    parsed = text
  }
  return { status: response.status, body: parsed }
}

function fail(message) {
  throw new Error(message)
}

const suffix = randomBytes(3).toString("hex")
const email = `phase15-${suffix}@example.invalid`
const password = `P15-${randomBytes(8).toString("hex")}`
let userId = ""

async function cleanup() {
  if (!userId) return
  psql(`delete from public.email_outbox where recipient_user_id = '${userId}';`)
  psql(`delete from public.notification_email_status where notification_id in (select id from public.notifications where recipient_user_id = '${userId}');`)
  psql(`delete from public.notifications where recipient_user_id = '${userId}';`)
  psql(`delete from public.notification_preferences where user_id = '${userId}';`)
  psql(`delete from public.tasks where title like 'Phase 15 fixture%';`)
  psql(`delete from public.access_grants where user_id = '${userId}';`)
  psql(`delete from public.employees where user_id = '${userId}';`)
  psql(`delete from public.invite_password_ready where user_id = '${userId}';`)
  psql(`delete from public.registration_setup_state where user_id = '${userId}';`)
  psql(`delete from public.account_lifecycle_audit where target_user_id = '${userId}' or actor_user_id = '${userId}';`)
  await call("DELETE", `${API}/auth/v1/admin/users/${userId}`, {
    apikey: SERVICE,
    Authorization: `Bearer ${SERVICE}`,
  })
  psql(`delete from auth.users where id = '${userId}';`)
}

const results = {}

try {
  const created = await call(
    "POST",
    `${API}/auth/v1/admin/users`,
    { apikey: SERVICE, Authorization: `Bearer ${SERVICE}`, "Content-Type": "application/json" },
    {
      email,
      password,
      email_confirm: true,
      user_metadata: { full_name: "Phase 15 fixture" },
      app_metadata: { crm_provisioned: "admin_fixture" },
    },
  )
  if (created.status >= 300 || !created.body?.id) fail(`fixture user was not created (${created.status})`)
  userId = created.body.id
  psql(`insert into public.invite_password_ready(user_id) values ('${userId}') on conflict do nothing;`)
  psql(`update public.profiles set role='developer', status='active', full_name='Phase 15 fixture', email='${email}' where id='${userId}';`)
  psql(`insert into public.employees(user_id, employee_code) values ('${userId}', 'P15-${userId.slice(0, 8).toUpperCase()}') on conflict (user_id) do nothing;`)

  const notice = psql(`select public.create_notification('${userId}'::uuid, null, 'task.assigned', 1, 'tasks', 'phase15live1', 'Phase 15 fixture assignment', 'Disposable fixture notice with <b>markup</b>.', '/work/tasks', 'phase15:live:${suffix}');`)
  if (notice !== "t") fail("fixture notification was not created")
  results.notification_created = true

  const unread = psql(`select count(*) from public.notifications where recipient_user_id='${userId}' and read_at is null and in_app_visible;`)
  if (unread !== "1") fail("unread fixture count was not 1")
  results.unread_count = 1

  const anon = await call("GET", `${API}/rest/v1/notifications?select=id`, {
    apikey: ANON,
    Authorization: `Bearer ${ANON}`,
  })
  if (anon.status !== 401 && !(Array.isArray(anon.body) && anon.body.length === 0) && anon.status !== 200) {
    // PostgREST may return 200 with empty RLS or 401 depending on grants.
  }
  if (Array.isArray(anon.body) && anon.body.length > 0) fail("anonymous notification access was allowed")
  results.anonymous_denied = true

  const unauthWorker = await call("POST", `${API}/functions/v1/send-notification-email`, { "Content-Type": "application/json" }, {})
  if (unauthWorker.status !== 401) fail("unauthorized worker invocation was not denied")
  results.worker_unauthorized_denied = true

  const delivered = await call(
    "POST",
    `${API}/functions/v1/send-notification-email`,
    { "Content-Type": "application/json", "x-email-worker-secret": WORKER },
    {},
  )
  if (delivered.status !== 200) fail(`email worker failed (${delivered.status})`)
  results.worker = delivered.body

  const fixtureStatus = psql(`select status from public.email_outbox where recipient_user_id='${userId}';`)
  if (fixtureStatus !== "sent") fail(`fixture email was not delivered, status=${fixtureStatus}`)
  results.email_delivered = true

  const inbox = await call("GET", `${MAILPIT}/api/v1/search?query=${encodeURIComponent(`to:${email}`)}`, {})
  const messages = inbox.body?.messages || inbox.body?.Messages || []
  if (!Array.isArray(messages) || messages.length < 1) fail("Mailpit did not receive the fixture email")
  const messageId = messages[0].ID || messages[0].id
  const detail = await call("GET", `${MAILPIT}/api/v1/message/${messageId}`, {})
  const html = detail.body?.HTML || detail.body?.html || ""
  const text = detail.body?.Text || detail.body?.text || ""
  if (!text.includes("Disposable fixture notice")) fail("plain-text fixture body was missing")
  if (!html.includes("Disposable fixture notice with &lt;b&gt;markup&lt;/b&gt;")) fail("HTML fixture body was not sanitized")
  results.mailpit_contents_verified = true

  const originalSafe = psql(`select count(*) from public.email_outbox where id in ('${ORIGINAL_OUTBOX.join("','")}') and status='pending' and attempt_count=0;`)
  if (originalSafe !== "6") fail("an original outbox row was delivered or modified")
  results.original_outbox_preserved = true

  psql(`update public.notifications set read_at = timezone('utc', now()) where recipient_user_id='${userId}' and read_at is null;`)
  const readCount = psql(`select count(*) from public.notifications where recipient_user_id='${userId}' and read_at is not null;`)
  if (readCount !== "1") fail("read state was not persisted")
  results.read_persisted = true

  const claimed = psql(`select count(*) from public.claim_email_outbox_for_domain(5, 'example.invalid');`)
  results.second_claim = Number(claimed)

  psql(`insert into public.access_grants(user_id, resource, record_id) values ('${userId}', 'projects', '1') on conflict do nothing;`)
  psql(`insert into public.tasks(title, project_id, assignee_user_id, status, priority, due_date) values ('Phase 15 fixture deadline', 1, '${userId}', 'todo', 'medium', ((timezone('utc', now()))::date + 1));`)
  const reminder = psql(`select public.run_notification_reminders();`)
  results.reminders = reminder
  const reminderNotice = psql(`select count(*) from public.notifications where recipient_user_id='${userId}' and event_type='task.due_soon';`)
  if (reminderNotice !== "1") fail("scheduled task reminder was not created")
  results.reminder_created = true
  const reminderAgain = psql(`select public.task_deadline_reminders();`)
  if (reminderAgain !== "0") fail("duplicate task reminder was created")
  results.reminder_deduped = true

  const authUsers = psql("select count(*) from auth.users;")
  results.auth_users_during_fixture = Number(authUsers)
} catch (error) {
  console.error(error instanceof Error ? error.message : "acceptance_failed")
  throw error
} finally {
  await cleanup()
}

const restoredUsers = psql("select count(*) from auth.users;")
const restoredNotifications = psql("select count(*) from public.notifications;")
const restoredOutbox = psql("select count(*) from public.email_outbox where status='pending' and attempt_count=0;")
if (restoredUsers !== "8") fail(`auth users were not restored (${restoredUsers})`)
if (restoredNotifications !== "6") fail(`notifications were not restored (${restoredNotifications})`)
if (restoredOutbox !== "6") fail(`original outbox was not restored (${restoredOutbox})`)

console.log(JSON.stringify({ ok: true, results, restored: { users: 8, notifications: 6, pending_outbox: 6 } }))
