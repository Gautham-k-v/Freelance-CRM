#!/usr/bin/env node
/**
 * Capture sanitized Phase 14P-UI screenshots with disposable fixtures.
 * Does not print tokens, passwords, or original account emails.
 */
import { chromium } from "playwright"
import { mkdirSync } from "node:fs"
import { spawnSync } from "node:child_process"
import { randomUUID } from "node:crypto"
import { readFileSync } from "node:fs"

const APP = "/Users/gautham/Desktop/Freelance-CRM/freelance-crm"
const API = "http://127.0.0.1:54321"
const ORIGIN = "http://127.0.0.1:5173"
const PASSWORD = "Phase14Meet1"
const OUT = process.argv[2] || `${APP}/supabase/local/phase14p-ui-screens/before`

function envValue(path, key) {
  for (const line of readFileSync(path, "utf8").split("\n")) {
    if (line.startsWith(`${key}=`)) return line.slice(key.length + 1).trim()
  }
  throw new Error(`missing ${key}`)
}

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
    headers: { apikey: SERVICE, Authorization: `Bearer ${SERVICE}`, "Content-Type": "application/json" },
    body: body ? JSON.stringify(body) : undefined,
  })
  const text = await response.text()
  return { status: response.status, body: text ? JSON.parse(text) : null }
}

async function createUser(email) {
  const created = await admin("/auth/v1/admin/users", "POST", {
    email, password: PASSWORD, email_confirm: true, app_metadata: { crm_provisioned: "admin_fixture" },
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

async function cleanup() {
  const rows = psql("select id from public.profiles where email like 'phase14p-%@example.invalid'")
  const fixtureIds = rows ? rows.split("\n").filter(Boolean) : []
  for (const id of fixtureIds) {
    psql(`delete from public.email_outbox where notification_id in (select id from public.notifications where recipient_user_id='${id}' or actor_user_id='${id}')`)
    psql(`delete from public.notifications where recipient_user_id='${id}' or actor_user_id='${id}'`)
  }
  if (fixtureIds.length) {
    const list = fixtureIds.map((id) => `'${id}'`).join(",")
    psql(`delete from public.meetings where host_user_id in (${list}) or created_by in (${list})`)
    psql(`delete from public.conversations where kind in ('direct','group') and (direct_user_low in (${list}) or direct_user_high in (${list}) or created_by in (${list}))`)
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

mkdirSync(OUT, { recursive: true })
const marker = `phase14p-${randomUUID().slice(0, 8)}`
const browser = await chromium.launch({
  headless: true,
  args: ["--use-fake-ui-for-media-stream", "--use-fake-device-for-media-stream", "--autoplay-policy=no-user-gesture-required"],
})

try {
  await cleanup()
  const clientId = await createUser(`${marker}-client@example.invalid`)
  const developerId = await createUser(`${marker}-developer@example.invalid`)
  psql(`insert into public.invite_password_ready (user_id) values ('${clientId}'), ('${developerId}') on conflict do nothing`)
  psql(`update public.profiles set role='client', status='active', full_name='Phase 14P Client' where id='${clientId}'`)
  psql(`update public.profiles set role='developer', status='active', full_name='Phase 14P Developer' where id='${developerId}'`)
  psql(`insert into public.clients (user_id, company_name) values ('${clientId}', 'Phase 14P') on conflict do nothing`)
  psql(`insert into public.employees (user_id, employee_code) values ('${developerId}', 'P14PUI') on conflict do nothing`)
  const lead = psql(`insert into public.leads (name, email, status) values ('${marker}-lead', '${marker}@example.invalid', 'new') returning id`)
  const project = psql(`insert into public.projects (lead_id, name, budget, status, client_user_id, developer_user_id) values (${lead}, '${marker}-project', 1, 'in_progress', '${clientId}', '${developerId}') returning id`)
  psql(`select public.ensure_project_conversation(${project})`)

  const clientContext = await browser.newContext({ permissions: ["camera", "microphone"], viewport: { width: 1440, height: 900 } })
  const developerContext = await browser.newContext({ permissions: ["camera", "microphone"], viewport: { width: 1440, height: 900 } })
  const clientPage = await clientContext.newPage()
  const developerPage = await developerContext.newPage()
  await login(clientPage, "client", `${marker}-client@example.invalid`)
  await login(developerPage, "developer", `${marker}-developer@example.invalid`)

  await clientPage.goto(`${ORIGIN}/portal/messages`)
  await developerPage.goto(`${ORIGIN}/work/messages`)
  await clientPage.getByRole("button", { name: new RegExp(`${marker}-project`) }).click({ timeout: 20000 })
  await clientPage.screenshot({ path: `${OUT}/messaging-project-1440.png` })

  await clientPage.getByRole("button", { name: "Start meeting" }).click()
  await clientPage.locator(".meeting-prejoin").waitFor({ timeout: 20000 }).catch(() => {})
  await clientPage.waitForTimeout(1500)
  await clientPage.screenshot({ path: `${OUT}/prejoin-1440.png` })
  const hostJoin = clientPage.locator(".meeting-prejoin").getByRole("button", { name: "Join meeting" })
  if (await hostJoin.isVisible().catch(() => false)) await hostJoin.click()
  await clientPage.locator(".meeting-stage").waitFor({ timeout: 20000 }).catch(() => {})
  await clientPage.locator(".meeting-stage [role='status']").filter({ hasText: /Connected/ }).waitFor({ timeout: 20000 }).catch(() => {})
  await clientPage.screenshot({ path: `${OUT}/group-meeting-host-1440.png` })

  await developerPage.getByRole("button", { name: new RegExp(`${marker}-project`) }).click({ timeout: 20000 })
  await developerPage.getByRole("button", { name: "Join meeting" }).waitFor({ timeout: 15000 }).catch(() => {})
  await developerPage.screenshot({ path: `${OUT}/waiting-or-join-1440.png` })
  const join = developerPage.getByRole("button", { name: "Join meeting" })
  if (await join.isVisible().catch(() => false)) await join.click()
  await developerPage.getByText("Waiting for admission").waitFor({ timeout: 10000 }).catch(() => {})
  await developerPage.screenshot({ path: `${OUT}/waiting-room-1440.png` })

  const admit = clientPage.locator(".meeting-stage, .meeting-panel").getByRole("button", { name: "Admit" }).first()
  if (await admit.isVisible().catch(() => false)) await admit.click()
  if (await join.isVisible().catch(() => false)) await join.click()
  const guestJoin = developerPage.locator(".meeting-prejoin").getByRole("button", { name: "Join meeting" })
  if (await guestJoin.isVisible().catch(() => false)) await guestJoin.click()
  await developerPage.locator(".meeting-stage, .meeting-prejoin").first().waitFor({ timeout: 15000 }).catch(() => {})
  const chat = clientPage.getByRole("button", { name: /Show chat|Chat/ })
  if (await chat.isVisible().catch(() => false)) await chat.click()
  await clientPage.screenshot({ path: `${OUT}/meeting-chat-1440.png` })
  await clientPage.setViewportSize({ width: 375, height: 812 })
  await clientPage.screenshot({ path: `${OUT}/meeting-mobile-375.png` })

  await clientPage.getByRole("button", { name: /Leave|End meeting/ }).first().click({ force: true }).catch(() => {})
  await developerPage.getByRole("button", { name: /Leave|End meeting/ }).first().click({ force: true }).catch(() => {})

  await clientPage.setViewportSize({ width: 1440, height: 900 })
  await clientPage.goto(`${ORIGIN}/portal/messages`)
  await developerPage.goto(`${ORIGIN}/work/messages`)
  const clientApi = await clientPage.evaluate(async () => true)
  void clientApi
  await clientPage.getByRole("button", { name: "New direct message" }).click()
  await clientPage.getByRole("button", { name: /Phase 14P Developer/ }).click({ timeout: 10000 }).catch(() => {})
  await clientPage.waitForTimeout(800)
  await clientPage.screenshot({ path: `${OUT}/direct-conversation-1440.png` })
  const videoCall = clientPage.getByRole("button", { name: "Video call" })
  if (await videoCall.isVisible().catch(() => false)) {
    await videoCall.click()
    await clientPage.getByRole("dialog", { name: /calling/i }).waitFor({ timeout: 10000 }).catch(() => {})
    await clientPage.screenshot({ path: `${OUT}/outgoing-call-1440.png` })
    await developerPage.getByRole("dialog", { name: /incoming video call/i }).waitFor({ timeout: 15000 }).catch(() => {})
    await developerPage.screenshot({ path: `${OUT}/incoming-call-1440.png` })
    const accept = developerPage.getByRole("button", { name: "Accept", exact: true })
    if (await accept.isVisible().catch(() => false)) await accept.click()
    await clientPage.locator(".meeting-prejoin").waitFor({ timeout: 15000 }).catch(() => {})
    await developerPage.locator(".meeting-prejoin").waitFor({ timeout: 15000 }).catch(() => {})
    const clientPrejoin = clientPage.locator(".meeting-prejoin").getByRole("button", { name: "Join meeting" })
    const developerPrejoin = developerPage.locator(".meeting-prejoin").getByRole("button", { name: "Join meeting" })
    if (await clientPrejoin.isVisible().catch(() => false)) await clientPrejoin.click()
    if (await developerPrejoin.isVisible().catch(() => false)) await developerPrejoin.click()
    await clientPage.locator(".meeting-stage").waitFor({ timeout: 15000 }).catch(() => {})
    await clientPage.locator(".meeting-stage [role='status']").filter({ hasText: /Connected/ }).waitFor({ timeout: 15000 }).catch(() => {})
    await clientPage.locator(".meeting-tile").nth(1).waitFor({ timeout: 15000 }).catch(() => {})
    await clientPage.screenshot({ path: `${OUT}/active-video-call-1440.png` })
  }

  console.log(JSON.stringify({ out: OUT, users: psql("select count(*) from auth.users") }))
} finally {
  await browser.close()
  await cleanup()
}
