#!/usr/bin/env node
/**
 * Phase 15A live acceptance: project notices, worker faults, scheduler, receipts.
 * Uses example.invalid fixtures only. Does not print secrets, emails, or bodies.
 */
import { execFileSync, spawn } from "node:child_process"
import { createHash, randomBytes } from "node:crypto"
import { createServer } from "node:http"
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
const ORIGINAL_NOTIFICATIONS = [
  "3f5a1067-04d7-46c7-9723-b2c665925c7d",
  "10c30cf7-6e4b-4d2a-82bb-5d6252ed2cfa",
  "15ac9924-0779-4c71-b8ed-95534c0cd8a1",
  "3fb2a52d-7c58-4c40-a4dd-1d029a10344a",
  "ae4f7130-a6c6-4141-999b-59758c1d63df",
  "f02d9e79-0aa9-4786-8d80-b53210915d15",
]

function envValue(file, key) {
  for (const line of readFileSync(resolve(APP, file), "utf8").split(/\r?\n/)) {
    if (line.startsWith(`${key}=`)) return line.slice(key.length + 1).trim()
  }
  throw new Error(`missing ${key}`)
}

const SERVICE = envValue("supabase/functions/.env.local", "SUPABASE_SERVICE_ROLE_KEY")
const WORKER = envValue("supabase/functions/.env.local", "email_worker_secret")
const ANON = envValue(".env.local", "VITE_SUPABASE_ANON_KEY")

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
    body: body === undefined ? undefined : typeof body === "string" || body instanceof Uint8Array ? body : JSON.stringify(body),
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

function sleep(ms) {
  return new Promise((resolveSleep) => setTimeout(resolveSleep, ms))
}

const suffix = randomBytes(3).toString("hex")
const password = `P15A-${randomBytes(6).toString("hex")}9`
const users = {}
const createdProjects = []
const createdMeetings = []
const createdConversations = []
const createdInvoices = []
let mock
let schedulerProcess

function startMock(handler) {
  return new Promise((resolveStart) => {
    const server = createServer(handler)
    server.listen(0, "0.0.0.0", () => {
      const { port } = server.address()
      resolveStart({ server, origin: `http://host.docker.internal:${port}` })
    })
  })
}

async function createUser(role, label) {
  const email = `phase15a-${label}-${suffix}@example.invalid`
  const created = await call(
    "POST",
    `${API}/auth/v1/admin/users`,
    { apikey: SERVICE, Authorization: `Bearer ${SERVICE}`, "Content-Type": "application/json" },
    {
      email,
      password,
      email_confirm: true,
      user_metadata: { full_name: `Phase 15A ${label}` },
      app_metadata: { crm_provisioned: "admin_fixture" },
    },
  )
  if (created.status >= 300 || !created.body?.id) fail(`fixture ${label} was not created`)
  const id = created.body.id
  psql(`insert into public.invite_password_ready(user_id) values ('${id}') on conflict do nothing;`)
  psql(`update public.profiles set role='${role}', status='active', full_name='Phase 15A ${label}', email='${email}' where id='${id}';`)
  if (role === "client") psql(`insert into public.clients(user_id) values ('${id}') on conflict (user_id) do nothing;`)
  if (role === "developer") psql(`insert into public.employees(user_id, employee_code) values ('${id}', 'P15A-${id.slice(0, 8).toUpperCase()}') on conflict (user_id) do nothing;`)
  if (role === "employer") psql(`insert into public.employers(user_id) values ('${id}') on conflict (user_id) do nothing;`)
  users[label] = { id, email }
  return users[label]
}

async function signIn(label) {
  const result = await call(
    "POST",
    `${API}/auth/v1/token?grant_type=password`,
    { apikey: ANON, "Content-Type": "application/json" },
    { email: users[label].email, password },
  )
  if (result.status !== 200 || !result.body?.access_token) fail(`fixture ${label} could not sign in`)
  return result.body.access_token
}

async function worker(headers = {}) {
  return call(
    "POST",
    `${API}/functions/v1/send-notification-email`,
    { "Content-Type": "application/json", "x-email-worker-secret": WORKER, ...headers },
    {},
  )
}

function outboxState(userId) {
  return psql(`select status || ':' || attempt_count || ':' || coalesce(last_error, '') from public.email_outbox where recipient_user_id='${userId}' order by created_at desc limit 1;`)
}

async function cleanup() {
  const ids = Object.values(users).map((user) => `'${user.id}'`).join(",")
  if (schedulerProcess && !schedulerProcess.killed) {
    schedulerProcess.kill("SIGTERM")
  }
  try {
    psql(`select public.release_notification_scheduler_lock();`)
  } catch {
    // The lease table may already be unlocked.
  }
  if (createdMeetings.length) {
    psql(`delete from public.meeting_reminders where meeting_id in ('${createdMeetings.join("','")}');`)
    psql(`delete from public.meetings where id in ('${createdMeetings.join("','")}');`)
  }
  if (createdConversations.length) {
    psql(`delete from public.conversation_members where conversation_id in ('${createdConversations.join("','")}');`)
    psql(`delete from public.conversations where id in ('${createdConversations.join("','")}');`)
  }
  if (createdInvoices.length) {
    psql(`set session_replication_role = replica;
      delete from public.invoice_payments where invoice_id in ('${createdInvoices.join("','")}');
      delete from public.invoice_items where invoice_id in ('${createdInvoices.join("','")}');
      delete from public.invoices where id in ('${createdInvoices.join("','")}');
      set session_replication_role = origin;`)
  }
  psql(`set session_replication_role = replica;
    delete from public.invoice_items where invoice_id in (select id from public.invoices where client_user_id in (select id from public.profiles where email like 'phase15a-%@example.invalid'));
    delete from public.invoices where client_user_id in (select id from public.profiles where email like 'phase15a-%@example.invalid');
    set session_replication_role = origin;`)
  psql(`delete from public.tasks where title like 'Phase 15A%';`)
  psql(`delete from public.project_assignments where project_id in (select id from public.projects where name like 'Phase 15A%');`)
  if (createdProjects.length) {
    psql(`delete from public.tasks where project_id in (${createdProjects.join(",")});`)
    psql(`delete from public.project_assignments where project_id in (${createdProjects.join(",")});`)
    psql(`delete from public.access_grants where resource='projects' and record_id in (${createdProjects.map((id) => `'${id}'`).join(",")});`)
  }
  if (ids) {
    psql(`delete from public.email_outbox_attachments where outbox_id in (select id from public.email_outbox where recipient_user_id in (${ids}));`)
    psql(`delete from public.notification_receipt_links where recipient_user_id in (${ids});`)
    psql(`delete from public.email_outbox where recipient_user_id in (${ids});`)
    psql(`delete from public.notification_email_status where notification_id in (select id from public.notifications where recipient_user_id in (${ids}));`)
    psql(`delete from public.notifications where recipient_user_id in (${ids});`)
  }
  psql(`delete from public.email_outbox where recipient_email like 'phase15a-%@example.invalid';`)
  psql(`delete from public.notification_email_status where notification_id in (select id from public.notifications where recipient_user_id in (select id from public.profiles where email like 'phase15a-%@example.invalid'));`)
  psql(`delete from public.notifications where recipient_user_id in (select id from public.profiles where email like 'phase15a-%@example.invalid');`)
  psql(`delete from public.notifications where title like '%Phase 15A%';`)
  if (createdProjects.length) {
    psql(`delete from public.projects where id in (${createdProjects.join(",")}) and name like 'Phase 15A%';`)
  }
  psql(`delete from public.projects where name like 'Phase 15A%';`)
  psql(`delete from public.conversation_members where conversation_id in (select id from public.conversations where kind='project' and (project_id is null or project_id not in (1,2)));`)
  psql(`delete from public.conversations where kind='project' and (project_id is null or project_id not in (1,2));`)
  psql(`delete from public.profiles where full_name like 'Phase 15A%' and id not in (select id from auth.users);`)
  if (ids) {
    psql(`delete from public.notification_preferences where user_id in (${ids});`)
    psql(`delete from public.access_grants where user_id in (${ids});`)
    psql(`delete from public.employees where user_id in (${ids});`)
    psql(`delete from public.clients where user_id in (${ids});`)
    psql(`delete from public.employers where user_id in (${ids});`)
    psql(`delete from public.invite_password_ready where user_id in (${ids});`)
    psql(`delete from public.registration_setup_state where user_id in (${ids});`)
    psql(`delete from public.account_lifecycle_audit where target_user_id in (${ids}) or actor_user_id in (${ids});`)
    for (const user of Object.values(users)) {
      await call("DELETE", `${API}/auth/v1/admin/users/${user.id}`, {
        apikey: SERVICE,
        Authorization: `Bearer ${SERVICE}`,
      })
      psql(`delete from auth.users where id = '${user.id}';`)
    }
  }
  for (const user of Object.values(users)) {
    await call("DELETE", `${API}/storage/v1/object/payment-receipts/receipts/${user.id}/phase15a.pdf`, {
      apikey: SERVICE,
      Authorization: `Bearer ${SERVICE}`,
    })
  }
  if (mock?.server) mock.server.close()
}

const results = {}

try {
  await createUser("admin", "admin")
  await createUser("client", "client")
  await createUser("client", "client2")
  await createUser("developer", "developer")
  await createUser("employer", "employer")

  const projectId = Number(psql(`
    insert into public.projects (name, lead_id, budget, status, employer_user_id)
    values ('Phase 15A live project', 2, 0, 'pending', '${users.employer.id}')
    returning id;
  `))
  createdProjects.push(projectId)
  psql(`update public.projects set client_user_id='${users.client.id}' where id=${projectId};`)
  const createdNotice = psql(`select count(*) from public.notifications where recipient_user_id='${users.client.id}' and event_type='project.created' and project_id=${projectId};`)
  if (createdNotice !== "1") fail("atomic-style client assignment did not create project.created")
  results.project_created = true

  psql(`update public.projects set created_at = timezone('utc', now()) - interval '10 minutes' where id=${projectId};`)
  psql(`update public.projects set client_user_id='${users.client2.id}' where id=${projectId};`)
  if (psql(`select count(*) from public.notifications where recipient_user_id='${users.client.id}' and event_type='project.client_removed' and project_id is null;`) !== "1") {
    fail("client removal was not privacy-safe")
  }
  if (psql(`select count(*) from public.notifications where recipient_user_id='${users.client2.id}' and event_type='project.reassigned' and project_id=${projectId};`) !== "1") {
    fail("project reassignment did not notify the new client")
  }
  results.project_reassigned = true

  const assignmentId = psql(`insert into public.project_assignments (project_id, user_id) values (${projectId}, '${users.developer.id}') returning id;`)
  if (psql(`select count(*) from public.notifications where recipient_user_id='${users.developer.id}' and event_type='project.developer_assigned';`) !== "1") {
    fail("developer assignment notification missing")
  }
  psql(`insert into public.notification_preferences(user_id, in_app_activity, email_activity) values ('${users.developer.id}', false, false)
        on conflict (user_id) do update set in_app_activity=false, email_activity=false;`)
  psql(`delete from public.project_assignments where id='${assignmentId}';`)
  if (psql(`select count(*) from public.notifications where recipient_user_id='${users.developer.id}' and event_type='project.developer_removed';`) !== "0") {
    fail("developer removal ignored activity preferences")
  }
  results.preferences_honored = true
  psql(`delete from public.notification_preferences where user_id='${users.developer.id}';`)
  const assignmentId2 = psql(`insert into public.project_assignments (project_id, user_id) values (${projectId}, '${users.developer.id}') returning id;`)
  psql(`delete from public.project_assignments where id='${assignmentId2}';`)
  if (psql(`select link_path from public.notifications where recipient_user_id='${users.developer.id}' and event_type='project.developer_removed' order by created_at desc limit 1;`) !== "/work/notifications") {
    fail("developer removal link was not the notification page")
  }
  results.assignment_removal = true

  const delivered = await worker()
  if (delivered.status !== 200) fail("project email worker failed")
  const mail = await call("GET", `${MAILPIT}/api/v1/search?query=${encodeURIComponent(`to:${users.client.email}`)}`, {})
  const messages = mail.body?.messages || mail.body?.Messages || []
  if (!Array.isArray(messages) || messages.length < 1) fail("Mailpit did not receive the project creation email")
  results.project_email = true

  const faultUser = users.client2
  async function enqueueFault(tag) {
    psql(`select public.create_notification('${faultUser.id}'::uuid, null, 'task.assigned', null, 'tasks', '${tag}', 'Phase 15A fault ${tag}', 'Disposable fault notice.', '/portal/notifications', 'phase15a:fault:${suffix}:${tag}');`)
  }

  mock = await startMock((req, res) => {
    if (req.url !== "/api/v1/send") {
      res.writeHead(404)
      res.end()
      return
    }
    const mode = mock.mode
    if (mode === "hang") return
    if (mode === "drop") {
      req.resume()
      req.on("end", () => {
        res.writeHead(200, { "Content-Type": "application/json" })
        res.end("{}")
      })
      return
    }
    const status = mode === "500" ? 500 : mode === "429" ? 429 : mode === "400" ? 400 : 200
    req.resume()
    req.on("end", () => {
      res.writeHead(status, { "Content-Type": "application/json" })
      res.end("{}")
    })
  })

  await enqueueFault("refuse")
  let response = await worker({ "x-notification-provider-url": "http://host.docker.internal:9" })
  if (response.status !== 200) fail("refuse worker invocation failed")
  if (!outboxState(faultUser.id).startsWith("pending:1:")) fail(`connection refusal state ${outboxState(faultUser.id)}`)
  results.connection_refusal = true

  psql(`update public.email_outbox set next_attempt_at = timezone('utc', now()) - interval '1 second' where recipient_user_id='${faultUser.id}' and status='pending';`)
  mock.mode = "hang"
  await enqueueFault("timeout")
  response = await worker({
    "x-notification-provider-url": mock.origin,
    "x-notification-timeout-ms": "300",
  })
  if (response.status !== 200) fail("timeout worker invocation failed")
  results.timeout = psql(`select count(*) from public.email_outbox where recipient_user_id='${faultUser.id}' and last_error='timeout';`) !== "0"
  if (!results.timeout) fail("provider timeout was not recorded")

  psql(`update public.email_outbox set next_attempt_at = timezone('utc', now()) - interval '1 second' where recipient_user_id='${faultUser.id}' and status='pending';`)
  mock.mode = "500"
  await enqueueFault("http500")
  response = await worker({ "x-notification-provider-url": mock.origin })
  results.http_500 = psql(`select count(*) from public.email_outbox where recipient_user_id='${faultUser.id}' and last_error='provider_unavailable';`) !== "0"
  if (!results.http_500) fail("HTTP 500 was not recorded")

  psql(`update public.email_outbox set next_attempt_at = timezone('utc', now()) - interval '1 second' where recipient_user_id='${faultUser.id}' and status='pending';`)
  mock.mode = "429"
  await enqueueFault("http429")
  response = await worker({ "x-notification-provider-url": mock.origin })
  results.http_429 = psql(`select count(*) from public.email_outbox where recipient_user_id='${faultUser.id}' and last_error='provider_rate_limited';`) !== "0"
  if (!results.http_429) fail("HTTP 429 was not recorded")

  mock.server.close()
  mock = await startMock((_req, res) => {
    res.writeHead(503)
    res.end()
  })
  psql(`update public.email_outbox set next_attempt_at = timezone('utc', now()) - interval '1 second' where recipient_user_id='${faultUser.id}' and status='pending';`)
  await enqueueFault("unavailable")
  response = await worker({ "x-notification-provider-url": mock.origin })
  results.unavailable = psql(`select count(*) from public.email_outbox where recipient_user_id='${faultUser.id}' and last_error='provider_unavailable';`) !== "0"
  if (!results.unavailable) fail("temporary unavailability was not recorded")

  mock.server.close()
  mock = await startMock((req, res) => {
    req.resume()
    req.on("end", () => {
      res.writeHead(400)
      res.end()
    })
  })
  const rejectId = psql(`select public.create_notification('${users.employer.id}'::uuid, null, 'task.assigned', null, 'tasks', 'reject1', 'Phase 15A reject', 'Disposable reject notice.', '/company/notifications', 'phase15a:reject:${suffix}');`)
  if (rejectId !== "t") fail("reject fixture was not created")
  response = await worker({ "x-notification-provider-url": mock.origin })
  const rejectState = psql(`select status from public.email_outbox where recipient_user_id='${users.employer.id}' order by created_at desc limit 1;`)
  if (rejectState !== "pending" && rejectState !== "failed") fail(`permanent rejection state ${rejectState}`)
  results.permanent_rejection = rejectState

  psql(`update public.email_outbox set next_attempt_at = timezone('utc', now()) - interval '1 second', max_attempts = 1 where recipient_user_id='${users.employer.id}';`)
  if (rejectState === "pending") {
    await worker({ "x-notification-provider-url": mock.origin })
  }
  const exhausted = psql(`select status || ':' || attempt_count from public.email_outbox where recipient_user_id='${users.employer.id}' order by created_at desc limit 1;`)
  if (!exhausted.startsWith("failed:")) fail(`max attempts not exhausted: ${exhausted}`)
  results.max_attempts = exhausted

  const adminToken = await signIn("admin")
  const failedId = psql(`select id from public.email_outbox where recipient_user_id='${users.employer.id}' and status='failed' order by created_at desc limit 1;`)
  const requeue = await call(
    "POST",
    `${API}/rest/v1/rpc/requeue_failed_email`,
    { apikey: ANON, Authorization: `Bearer ${adminToken}`, "Content-Type": "application/json" },
    { p_id: failedId },
  )
  if (requeue.status !== 200 || requeue.body !== true) fail("authorized manual retry failed")
  results.manual_retry = true

  mock.server.close()
  mock = null
  response = await worker()
  const retried = psql(`select status from public.email_outbox where id='${failedId}';`)
  if (retried !== "sent") fail(`manual retry did not deliver, status=${retried}`)
  results.retry_delivered = true

  const interruptUser = users.developer
  psql(`select public.create_notification('${interruptUser.id}'::uuid, null, 'task.assigned', 1, 'tasks', 'interrupt1', 'Phase 15A interrupt', 'Disposable interrupt notice.', '/work/notifications', 'phase15a:interrupt:${suffix}');`)
  const claimed = psql(`select id from public.claim_email_outbox_for_domain(1, 'example.invalid') limit 1;`)
  if (!claimed) fail("interruption claim returned no row")
  if (psql(`select status from public.email_outbox where id='${claimed}';`) !== "processing") fail("claimed row was not processing")
  psql(`update public.email_outbox set attempted_at = timezone('utc', now()) - interval '16 minutes' where id='${claimed}';`)
  response = await worker()
  if (psql(`select status from public.email_outbox where id='${claimed}';`) !== "sent") fail("interrupted processing was not recovered")
  results.interruption_recovered = true

  const dupBefore = Number((await call("GET", `${MAILPIT}/api/v1/search?query=${encodeURIComponent(`to:${interruptUser.email}`)}`, {})).body?.messages_count
    || (await call("GET", `${MAILPIT}/api/v1/search?query=${encodeURIComponent(`to:${interruptUser.email}`)}`, {})).body?.total
    || 0)
  await worker()
  const dupAfter = Number((await call("GET", `${MAILPIT}/api/v1/search?query=${encodeURIComponent(`to:${interruptUser.email}`)}`, {})).body?.messages_count
    || (await call("GET", `${MAILPIT}/api/v1/search?query=${encodeURIComponent(`to:${interruptUser.email}`)}`, {})).body?.total
    || 0)
  if (dupAfter !== dupBefore) fail("a sent row was delivered again")
  results.duplicate_protection = true

  mock = await startMock((req, res) => {
    req.resume()
    req.on("end", () => {
      res.writeHead(200, { "Content-Type": "application/json" })
      res.end("{}")
    })
  })
  psql(`select public.create_notification('${users.admin.id}'::uuid, null, 'task.assigned', null, 'tasks', 'drop1', 'Phase 15A drop', 'Disposable drop notice.', '/notifications', 'phase15a:drop:${suffix}');`)
  response = await worker({
    "x-notification-provider-url": mock.origin,
    "x-notification-fault": "drop_after_accept",
  })
  const dropState = psql(`select status from public.email_outbox where recipient_user_id='${users.admin.id}' order by created_at desc limit 1;`)
  if (dropState !== "pending") fail(`lost provider response state ${dropState}`)
  results.lost_response_residual_risk = "provider accepted; worker recorded failure and will retry"
  mock.server.close()
  mock = null

  psql(`insert into public.access_grants(user_id, resource, record_id) values ('${users.developer.id}', 'projects', '${projectId}') on conflict do nothing;`)
  psql(`insert into public.project_assignments(project_id, user_id) values (${projectId}, '${users.developer.id}') on conflict do nothing;`)
  psql(`insert into public.tasks(title, project_id, assignee_user_id, status, priority, due_date) values ('Phase 15A due task', ${projectId}, '${users.developer.id}', 'todo', 'medium', ((timezone('utc', now()))::date + 1));`)
  psql(`insert into public.tasks(title, project_id, assignee_user_id, status, priority, due_date) values ('Phase 15A completed task', ${projectId}, '${users.developer.id}', 'completed', 'medium', ((timezone('utc', now()))::date + 1));`)
  psql(`update public.projects set deadline = ((timezone('utc', now()))::date + 1), client_user_id='${users.client2.id}' where id=${projectId};`)
  const completedProject = Number(psql(`
    insert into public.projects (name, lead_id, budget, status, client_user_id, deadline)
    values ('Phase 15A completed project', 2, 0, 'completed', '${users.client.id}', ((timezone('utc', now()))::date - 1))
    returning id;
  `))
  createdProjects.push(completedProject)

  const invoiceId = psql(`
    insert into public.invoices (invoice_number, client_user_id, project_id, due_date, status)
    values ('P15A-${suffix}', '${users.client2.id}', ${projectId}, ((timezone('utc', now()))::date + 1), 'draft')
    returning id;
  `)
  createdInvoices.push(invoiceId)
  psql(`insert into public.invoice_items (invoice_id, description, quantity, unit_price) values ('${invoiceId}', 'Phase 15A fixture', 1, 10);`)
  psql(`update public.invoices set status='sent', subtotal=10, total_amount=10 where id='${invoiceId}';`)
  const paidInvoice = psql(`
    insert into public.invoices (invoice_number, client_user_id, project_id, due_date, status)
    values ('P15A-PAID-${suffix}', '${users.client2.id}', ${projectId}, ((timezone('utc', now()))::date + 1), 'draft')
    returning id;
  `)
  createdInvoices.push(paidInvoice)
  psql(`insert into public.invoice_items (invoice_id, description, quantity, unit_price) values ('${paidInvoice}', 'Phase 15A paid fixture', 1, 10);`)
  psql(`update public.invoices set status='sent', subtotal=10, total_amount=10 where id='${paidInvoice}';`)
  psql(`insert into public.invoice_payments (invoice_id, client_user_id, amount, paid_on, method, status) values ('${paidInvoice}', '${users.client2.id}', 10, (timezone('utc', now()))::date, 'other', 'recorded');`)
  psql(`update public.invoices set status='paid' where id='${paidInvoice}' and status is distinct from 'paid';`)

  const conversationId = psql(`
    insert into public.conversations (kind, title, created_by)
    values ('group', 'Phase 15A fixture', '${users.admin.id}')
    returning id;
  `)
  createdConversations.push(conversationId)
  psql(`insert into public.conversation_members (conversation_id, user_id) values ('${conversationId}', '${users.admin.id}'), ('${conversationId}', '${users.developer.id}');`)
  const room = `mtg_${randomBytes(16).toString("hex")}`
  const meetingId = psql(`
    insert into public.meetings (conversation_id, room_name, kind, status, host_user_id, created_by, scheduled_start, scheduled_end, title)
    values ('${conversationId}', '${room}', 'scheduled', 'scheduled', '${users.admin.id}', '${users.admin.id}', timezone('utc', now()) + interval '20 minutes', timezone('utc', now()) + interval '50 minutes', 'Phase 15A meeting')
    returning id;
  `)
  createdMeetings.push(meetingId)
  psql(`insert into public.meeting_reminders (meeting_id, recipient_id, remind_at) values ('${meetingId}', '${users.developer.id}', timezone('utc', now()) - interval '1 second');`)
  const cancelledMeeting = psql(`
    insert into public.meetings (conversation_id, room_name, kind, status, host_user_id, created_by, scheduled_start, scheduled_end, ended_at, title)
    values ('${conversationId}', 'mtg_${randomBytes(16).toString("hex")}', 'scheduled', 'cancelled', '${users.admin.id}', '${users.admin.id}', timezone('utc', now()) + interval '20 minutes', timezone('utc', now()) + interval '50 minutes', timezone('utc', now()), 'Phase 15A cancelled')
    returning id;
  `)
  createdMeetings.push(cancelledMeeting)
  psql(`insert into public.meeting_reminders (meeting_id, recipient_id, remind_at) values ('${cancelledMeeting}', '${users.developer.id}', timezone('utc', now()) - interval '1 second');`)

  schedulerProcess = spawn("node", ["scripts/start-notification-workers.mjs"], {
    cwd: APP,
    env: { ...process.env, NOTIFICATION_WORKER_INTERVAL_MS: "2500" },
    stdio: ["ignore", "pipe", "pipe"],
  })
  let schedulerOut = ""
  schedulerProcess.stdout.on("data", (chunk) => {
    schedulerOut += chunk.toString()
  })
  const started = Date.now()
  while (!schedulerOut.includes("started: true") && Date.now() - started < 8000) await sleep(100)
  if (!schedulerOut.includes("started: true")) fail("scheduler did not start")
  results.scheduler_started = true

  const waitUntil = Date.now() + 12000
  while (Date.now() < waitUntil) {
    const taskReminder = psql(`select count(*) from public.notifications where recipient_user_id='${users.developer.id}' and event_type='task.due_soon' and source_id in (select id::text from public.tasks where title='Phase 15A due task');`)
    if (taskReminder === "1") break
    await sleep(400)
  }
  if (psql(`select count(*) from public.notifications where recipient_user_id='${users.developer.id}' and event_type='task.due_soon' and title like '%Phase 15A due task%';`) !== "1") {
    fail("scheduled task reminder was not created")
  }
  if (psql(`select count(*) from public.notifications where title like '%Phase 15A completed task%';`) !== "0") {
    fail("completed task produced a reminder")
  }
  if (psql(`select count(*) from public.notifications where recipient_user_id='${users.client2.id}' and event_type='project.due_soon' and project_id=${projectId};`) !== "1") {
    fail("scheduled project reminder was not created")
  }
  if (psql(`select count(*) from public.notifications where project_id=${completedProject} and event_type in ('project.due_soon','project.overdue');`) !== "0") {
    fail("completed project produced a reminder")
  }
  if (psql(`select count(*) from public.notifications where recipient_user_id='${users.client2.id}' and event_type='invoice.due_soon';`) !== "1") {
    fail("scheduled invoice reminder was not created")
  }
  if (psql(`select count(*) from public.notifications where recipient_user_id='${users.client2.id}' and event_type='invoice.due_soon';`) !== "1") {
    fail("paid invoice was not suppressed independently of the sent invoice")
  }
  if (psql(`select count(*) from public.notifications where recipient_user_id='${users.developer.id}' and event_type='meeting.reminder';`) !== "1") {
    fail("scheduled meeting reminder was not created")
  }
  if (psql(`select status from public.meeting_reminders where meeting_id='${cancelledMeeting}';`) !== "cancelled") {
    fail("cancelled meeting reminder was not suppressed")
  }
  results.scheduled_reminders = true

  await sleep(3000)
  if (psql(`select count(*) from public.notifications where recipient_user_id='${users.developer.id}' and event_type='task.due_soon' and title like '%Phase 15A due task%';`) !== "1") {
    fail("duplicate scheduled reminder was created")
  }
  results.reminder_deduped = true

  psql(`select public.try_notification_scheduler_lock();`)
  const overlap = spawn("node", ["scripts/start-notification-workers.mjs", "--once"], {
    cwd: APP,
    env: process.env,
    stdio: ["ignore", "pipe", "pipe"],
  })
  let overlapOut = ""
  overlap.stdout.on("data", (chunk) => {
    overlapOut += chunk.toString()
  })
  await new Promise((resolveWait) => overlap.on("exit", resolveWait))
  psql(`select public.release_notification_scheduler_lock();`)
  if (!overlapOut.includes("locked") && !overlapOut.includes("overlap")) fail("overlapping scheduler execution was not prevented")
  results.overlap_prevented = true

  schedulerProcess.kill("SIGTERM")
  await sleep(300)
  try {
    psql(`select public.release_notification_scheduler_lock();`)
  } catch {
    // The lease is released after a completed cycle.
  }
  const restarted = spawn("node", ["scripts/start-notification-workers.mjs", "--once"], {
    cwd: APP,
    env: process.env,
    stdio: ["ignore", "pipe", "pipe"],
  })
  let restartOut = ""
  restarted.stdout.on("data", (chunk) => {
    restartOut += chunk.toString()
  })
  await new Promise((resolveWait) => restarted.on("exit", resolveWait))
  if (!restartOut.includes("notification workers")) fail("scheduler restart did not run")
  results.scheduler_restarted = true

  const utcToday = psql(`select (timezone('utc', now()))::date;`)
  const localToday = psql(`select current_date;`)
  results.utc_boundary = { utcToday, localToday, reminders_use: "UTC date" }

  const receiptNotice = psql(`select public.create_notification('${users.client2.id}'::uuid, null, 'payment.receipt', null, 'payments', 'receiptlive', 'Phase 15A receipt', 'Disposable receipt.', '/portal/notifications', 'phase15a:receiptlive:${suffix}');`)
  if (receiptNotice !== "t") fail("live receipt notification was not created")
  const receiptId = psql(`select id from public.notifications where dedupe_key='phase15a:receiptlive:${suffix}';`)
  const pdf = Buffer.from("%PDF-1.1\n1 0 obj<<>>endobj\ntrailer<<>>\n%%EOF\n")
  const upload = await fetch(`${API}/storage/v1/object/payment-receipts/receipts/${users.client2.id}/phase15a.pdf`, {
    method: "POST",
    headers: {
      apikey: SERVICE,
      Authorization: `Bearer ${SERVICE}`,
      "Content-Type": "application/pdf",
    },
    body: pdf,
  })
  if (!upload.ok) fail(`receipt PDF upload failed (${upload.status})`)
  const prepared = psql(`select public.prepare_receipt_email_attachment('${receiptId}'::uuid, 'payment-receipts', 'receipts/${users.client2.id}/phase15a.pdf', 'phase15a.pdf');`)
  if (!prepared) fail("live receipt attachment was not prepared")
  const tokenHash = createHash("sha256").update(`phase15a-${suffix}`).digest("hex")
  psql(`select public.prepare_notification_receipt_link('${receiptId}'::uuid, '${tokenHash}', timezone('utc', now()) + interval '1 day');`)
  if (psql(`select count(*) from public.notification_receipt_links where notification_id='${receiptId}' and token_hash='${tokenHash}';`) !== "1") {
    fail("hashed receipt link was not stored")
  }
  const publicGet = await fetch(`${API}/storage/v1/object/public/payment-receipts/receipts/${users.client2.id}/phase15a.pdf`)
  if (publicGet.ok) fail("receipt PDF was publicly readable")
  results.receipt_prepared = true

  const originalOutbox = psql(`select count(*) from public.email_outbox where id in ('${ORIGINAL_OUTBOX.join("','")}') and status='pending' and attempt_count=0;`)
  const originalNotes = psql(`select count(*) from public.notifications where id in ('${ORIGINAL_NOTIFICATIONS.join("','")}');`)
  if (originalOutbox !== "6") fail("original outbox rows were modified")
  if (originalNotes !== "6") fail("original notifications were modified")
  results.original_preserved_during_test = true
} catch (error) {
  console.error(error instanceof Error ? error.message : "acceptance_failed")
  await cleanup()
  throw error
}

await cleanup()

const restoredUsers = psql("select count(*) from auth.users;")
const restoredNotifications = psql("select count(*) from public.notifications;")
const restoredOutbox = psql("select count(*) from public.email_outbox where status='pending' and attempt_count=0;")
if (restoredUsers !== "8") fail(`auth users were not restored (${restoredUsers})`)
if (restoredNotifications !== "6") fail(`notifications were not restored (${restoredNotifications})`)
if (restoredOutbox !== "6") fail(`original outbox was not restored (${restoredOutbox})`)

console.log(JSON.stringify({ ok: true, results, restored: { users: 8, notifications: 6, pending_outbox: 6 } }))
