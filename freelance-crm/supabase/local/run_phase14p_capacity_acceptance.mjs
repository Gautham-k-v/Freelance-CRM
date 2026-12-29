#!/usr/bin/env node
/**
 * Local capacity and in-meeting chat acceptance.
 * Uses synthetic Chromium media. Does not print tokens or passwords.
 */
import { chromium } from "playwright"
import { createClient } from "@supabase/supabase-js"
import { readFileSync } from "node:fs"
import { spawnSync } from "node:child_process"
import { randomUUID } from "node:crypto"

const APP = "/Users/gautham/Desktop/Freelance-CRM/freelance-crm"
const API = "http://127.0.0.1:54321"
const ORIGIN = "http://127.0.0.1:5173"
const PASSWORD = "Phase14Meet1"

function envValue(path, key) {
  for (const line of readFileSync(path, "utf8").split("\n")) {
    if (line.startsWith(`${key}=`)) return line.slice(key.length + 1).trim()
  }
  throw new Error(`missing ${key}`)
}

const ANON = envValue(`${APP}/.env.local`, "VITE_SUPABASE_ANON_KEY")
const SERVICE = envValue(`${APP}/supabase/functions/.env.local`, "SUPABASE_SERVICE_ROLE_KEY")

function psql(sql) {
  const result = spawnSync(
    "docker",
    ["exec", "-i", "supabase_db_freelance-crm-local", "psql", "-U", "postgres", "-d", "postgres", "-v", "ON_ERROR_STOP=1", "-qAt", "-c", sql],
    { encoding: "utf8" },
  )
  if (result.status !== 0) throw new Error(result.stderr || "psql failed")
  return result.stdout.trim().split("\n").filter((line) => line && !/^(INSERT|UPDATE|DELETE) /.test(line)).join("\n")
}

async function admin(path, method, body) {
  const response = await fetch(`${API}${path}`, {
    method,
    headers: {
      apikey: SERVICE,
      Authorization: `Bearer ${SERVICE}`,
      "Content-Type": "application/json",
    },
    body: body ? JSON.stringify(body) : undefined,
  })
  const text = await response.text()
  return { status: response.status, body: text ? JSON.parse(text) : null }
}

async function createUser(email) {
  const created = await admin("/auth/v1/admin/users", "POST", {
    email,
    password: PASSWORD,
    email_confirm: true,
    app_metadata: { crm_provisioned: "admin_fixture" },
  })
  if (![200, 201].includes(created.status) || !created.body?.id) throw new Error("fixture create failed")
  return created.body.id
}

async function login(page, role, email) {
  await page.goto(`${ORIGIN}/login/${role}`)
  await page.fill("#login-email", email)
  await page.fill("#login-password", PASSWORD)
  await page.getByRole("button", { name: "Sign in" }).click()
  await page.waitForURL((url) => !url.pathname.startsWith("/login"), { timeout: 15000 })
}

function dockerStats() {
  const result = spawnSync("docker", ["stats", "--no-stream", "--format", "{{.Name}} {{.CPUPerc}} {{.MemUsage}}", "freelance-crm-livekit-local"], { encoding: "utf8" })
  return (result.stdout || "").trim()
}

const marker = `phase14p-${randomUUID().slice(0, 8)}`
const results = {}
function record(name, ok, detail) {
  results[name] = { ok: Boolean(ok), detail }
}

async function cleanup() {
  const rows = psql("select id from public.profiles where email like 'phase14p-%@example.invalid'")
  const fixtureIds = rows ? rows.split("\n").filter(Boolean) : []
  if (fixtureIds.length) {
    const list = fixtureIds.map((id) => `'${id}'`).join(",")
    psql(`delete from public.meetings where host_user_id in (${list}) or created_by in (${list})`)
    psql(`delete from public.conversations where kind in ('direct','group') and (direct_user_low in (${list}) or direct_user_high in (${list}) or created_by in (${list}))`)
    psql(`delete from public.meeting_audit_events where actor_id in (${list})`)
  }
  for (const id of fixtureIds) {
    psql(`delete from public.email_outbox where notification_id in (select id from public.notifications where recipient_user_id='${id}' or actor_user_id='${id}')`)
    psql(`delete from public.notifications where recipient_user_id='${id}' or actor_user_id='${id}'`)
  }
  psql("delete from public.conversations where project_id in (select id from public.projects where name like 'phase14p-%')")
  psql("delete from public.projects where name like 'phase14p-%'")
  psql("delete from public.leads where name like 'phase14p-%'")
  for (const id of fixtureIds) {
    psql(`delete from public.meeting_rate_limits where user_id='${id}'`)
    psql(`delete from public.invite_password_ready where user_id='${id}'`)
    psql(`delete from public.employees where user_id='${id}'`)
    psql(`delete from public.clients where user_id='${id}'`)
    psql(`delete from public.account_lifecycle_audit where target_user_id='${id}' or actor_user_id='${id}'`)
    await admin(`/auth/v1/admin/users/${id}`, "DELETE")
  }
}

const browser = await chromium.launch({
  headless: true,
  args: [
    "--use-fake-ui-for-media-stream",
    "--use-fake-device-for-media-stream",
    "--autoplay-policy=no-user-gesture-required",
  ],
})

try {
  await cleanup()
  const clientId = await createUser(`${marker}-client@example.invalid`)
  const developerIds = []
  psql(`insert into public.invite_password_ready (user_id) values ('${clientId}') on conflict do nothing`)
  psql(`update public.profiles set role='client', status='active', full_name='Phase 14P Client' where id='${clientId}'`)
  psql(`insert into public.clients (user_id, company_name) values ('${clientId}', 'Phase 14P') on conflict do nothing`)
  for (let index = 0; index < 8; index += 1) {
    const id = await createUser(`${marker}-dev${index}@example.invalid`)
    developerIds.push(id)
    psql(`insert into public.invite_password_ready (user_id) values ('${id}') on conflict do nothing`)
    psql(`update public.profiles set role='developer', status='active', full_name='Phase 14P Dev ${index}' where id='${id}'`)
    psql(`insert into public.employees (user_id, employee_code) values ('${id}', 'P14PC${index}') on conflict do nothing`)
  }
  const lead = psql(`insert into public.leads (name, email, status) values ('${marker}-lead', '${marker}@example.invalid', 'new') returning id`)
  const project = psql(`insert into public.projects (lead_id, name, budget, status, client_user_id, developer_user_id) values (${lead}, '${marker}-project', 1, 'in_progress', '${clientId}', '${developerIds[0]}') returning id`)
  for (const id of developerIds.slice(1)) {
    psql(`insert into public.project_assignments (project_id, user_id, project_role, responsibility) values (${project}, '${id}', 'support', 'capacity') on conflict do nothing`)
  }
  const conversation = psql(`select public.ensure_project_conversation(${project})`)

  const hostApi = createClient(API, ANON, { auth: { persistSession: false, autoRefreshToken: false } })
  const signed = await hostApi.auth.signInWithPassword({ email: `${marker}-client@example.invalid`, password: PASSWORD })
  if (signed.error) throw new Error("host api sign-in failed")
  const started = await hostApi.rpc("start_conversation_meeting", {
    p_conversation_id: conversation,
    p_media_mode: "video",
    p_waiting_room: false,
  })
  if (started.error || !started.data?.id) throw new Error("meeting start failed")
  const meetingId = started.data.id

  const pages = []
  const hostContext = await browser.newContext({ permissions: ["camera", "microphone"] })
  const hostPage = await hostContext.newPage()
  await login(hostPage, "client", `${marker}-client@example.invalid`)
  await hostPage.goto(`${ORIGIN}/portal/messages`)
  await hostPage.getByRole("button", { name: new RegExp(`${marker}-project`) }).click({ timeout: 15000 })
  await hostPage.getByRole("button", { name: "Join meeting" }).click()
  await hostPage.locator(".meeting-prejoin").getByRole("button", { name: "Join meeting" }).click({ timeout: 15000 })
  await hostPage.locator(".meeting-stage").waitFor({ timeout: 20000 })
  pages.push(hostPage)

  for (let index = 0; index < 7; index += 1) {
    const context = await browser.newContext({ permissions: ["camera", "microphone"] })
    const page = await context.newPage()
    await login(page, "developer", `${marker}-dev${index}@example.invalid`)
    await page.goto(`${ORIGIN}/work/messages`)
    await page.getByRole("button", { name: new RegExp(`${marker}-project`) }).click({ timeout: 15000 })
    await page.getByRole("button", { name: "Join meeting" }).click()
    await page.locator(".meeting-prejoin").getByRole("button", { name: "Join meeting" }).click({ timeout: 20000 })
    await page.locator(".meeting-stage").waitFor({ timeout: 25000 })
    pages.push(page)
  }

  await hostPage.waitForTimeout(4000)
  const connected = []
  for (const page of pages) {
    const status = await page.locator(".meeting-stage [role='status']").textContent()
    connected.push(/Connected/.test(status || ""))
  }
  const livekitParticipants = psql(`select count(*) from public.meeting_connection_sessions where meeting_id='${meetingId}' and status in ('issued','connected')`)
  record("eight_media_sessions", connected.filter(Boolean).length === 8, `connected_ui ${connected.filter(Boolean).length} db_sessions ${livekitParticipants}`)

  const ninth = createClient(API, ANON, { auth: { persistSession: false, autoRefreshToken: false } })
  const ninthSign = await ninth.auth.signInWithPassword({ email: `${marker}-dev7@example.invalid`, password: PASSWORD })
  if (ninthSign.error) throw new Error("ninth sign-in failed")
  const ninthJoin = await ninth.rpc("join_meeting", { p_meeting_id: meetingId })
  record("ninth_join_denied", Boolean(ninthJoin.error), ninthJoin.error ? "denied" : "unexpectedly admitted")

  await hostPage.getByRole("button", { name: "Show chat" }).click()
  await hostPage.locator(".meeting-chat").waitFor({ timeout: 10000 })
  await hostPage.fill("#meeting-chat-draft", "Phase 14P in-meeting chat")
  await hostPage.getByLabel("Conversation chat").getByRole("button", { name: "Send" }).click()
  await hostPage.getByLabel("Conversation chat").getByText("Phase 14P in-meeting chat").waitFor({ timeout: 10000 })
  record("in_meeting_chat", true, "host sent and saw conversation chat")

  const stats = dockerStats()
  record("livekit_stats", Boolean(stats), stats || "unavailable")
  const ninthAfter = psql(`select count(*) from public.meeting_participants where meeting_id='${meetingId}' and admission_state='admitted' and removed_at is null`)
  record("capacity_held_at_eight", ninthAfter === "8", `admitted ${ninthAfter}`)

  for (const page of pages) {
    await page.getByRole("button", { name: "Leave" }).click({ force: true }).catch(() => {})
  }
} catch (error) {
  record("capacity_run", false, String(error?.message || error))
} finally {
  await browser.close()
  await cleanup()
}

const failed = Object.entries(results).filter(([, item]) => !item.ok).map(([name]) => name)
console.log(JSON.stringify({
  syntheticMedia: true,
  physicalCamera: false,
  passed: Object.keys(results).length - failed.length,
  failed,
  results,
  originalUsers: psql("select count(*) from auth.users"),
}, null, 2))
process.exit(failed.length || psql("select count(*) from auth.users") !== "8" ? 1 : 0)
