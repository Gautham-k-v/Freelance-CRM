#!/usr/bin/env node
/**
 * Measure active media revocation for a connected meeting participant.
 * Does not print tokens, identities, or secrets.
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
  if (result.status !== 0) throw new Error("psql failed")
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

async function cleanup() {
  const rows = psql("select id from public.profiles where email like 'phase14p-%@example.invalid'")
  const ids = rows ? rows.split("\n").filter(Boolean) : []
  if (ids.length) {
    const list = ids.map((id) => `'${id}'`).join(",")
    psql(`delete from public.meetings where host_user_id in (${list}) or created_by in (${list})`)
    psql(`delete from public.conversations where kind='direct' and (direct_user_low in (${list}) or direct_user_high in (${list}))`)
    psql(`delete from public.meeting_audit_events where actor_id in (${list})`)
  }
  psql("delete from public.conversations where project_id in (select id from public.projects where name like 'phase14p-%')")
  psql("delete from public.projects where name like 'phase14p-%'")
  psql("delete from public.leads where name like 'phase14p-%'")
  for (const id of ids) {
    psql(`delete from public.email_outbox where notification_id in (select id from public.notifications where recipient_user_id='${id}' or actor_user_id='${id}')`)
    psql(`delete from public.notification_email_status where notification_id in (select id from public.notifications where recipient_user_id='${id}' or actor_user_id='${id}')`)
    psql(`delete from public.notifications where recipient_user_id='${id}' or actor_user_id='${id}'`)
    psql(`delete from public.meeting_rate_limits where user_id='${id}'`)
    psql(`delete from public.invite_password_ready where user_id='${id}'`)
    psql(`delete from public.employees where user_id='${id}'`)
    psql(`delete from public.clients where user_id='${id}'`)
    psql(`delete from public.account_lifecycle_audit where target_user_id='${id}' or actor_user_id='${id}'`)
    await admin(`/auth/v1/admin/users/${id}`, "DELETE")
  }
  spawnSync("python3", [`${APP}/supabase/local/reconcile_meeting_media.py`], { encoding: "utf8" })
}

async function login(page, role, email) {
  await page.goto(`${ORIGIN}/login/${role}`)
  await page.fill("#login-email", email)
  await page.fill("#login-password", PASSWORD)
  await page.getByRole("button", { name: "Sign in" }).click()
  await page.waitForURL((url) => !url.pathname.startsWith("/login"), { timeout: 15000 })
}

const marker = `phase14p-${randomUUID().slice(0, 8)}`
const evidence = {}
await cleanup()
const clientId = (await admin("/auth/v1/admin/users", "POST", {
  email: `${marker}-client@example.invalid`, password: PASSWORD, email_confirm: true, app_metadata: { crm_provisioned: "admin_fixture" },
})).body.id
const developerId = (await admin("/auth/v1/admin/users", "POST", {
  email: `${marker}-developer@example.invalid`, password: PASSWORD, email_confirm: true, app_metadata: { crm_provisioned: "admin_fixture" },
})).body.id
psql(`insert into public.invite_password_ready (user_id) values ('${clientId}'), ('${developerId}') on conflict do nothing`)
psql(`update public.profiles set role='client', status='active', full_name='Phase 14P Client' where id='${clientId}'`)
psql(`update public.profiles set role='developer', status='active', full_name='Phase 14P Developer' where id='${developerId}'`)
psql(`insert into public.clients (user_id, company_name) values ('${clientId}', 'Phase 14P') on conflict do nothing`)
psql(`insert into public.employees (user_id, employee_code) values ('${developerId}', 'P14PREV') on conflict do nothing`)
const lead = psql(`insert into public.leads (name, email, status) values ('${marker}-lead', '${marker}@example.invalid', 'new') returning id`)
const project = psql(`insert into public.projects (lead_id, name, budget, status, client_user_id, developer_user_id) values (${lead}, '${marker}-project', 1, 'in_progress', '${clientId}', '${developerId}') returning id`)
psql(`select public.ensure_project_conversation(${project})`)

const browser = await chromium.launch({
  headless: true,
  args: ["--use-fake-ui-for-media-stream", "--use-fake-device-for-media-stream", "--autoplay-policy=no-user-gesture-required"],
})

try {
  const hostContext = await browser.newContext({ permissions: ["camera", "microphone"] })
  const guestContext = await browser.newContext({ permissions: ["camera", "microphone"] })
  const hostPage = await hostContext.newPage()
  const guestPage = await guestContext.newPage()
  let capturedToken = ""
  let capturedUrl = ""
  guestPage.on("response", async (response) => {
    if (!response.url().includes("issue-meeting-token") || response.status() !== 200) return
    try {
      const body = await response.json()
      if (body?.token && body?.url) {
        capturedToken = body.token
        capturedUrl = body.url
      }
    } catch {
      capturedToken = ""
    }
  })
  await login(hostPage, "client", `${marker}-client@example.invalid`)
  await login(guestPage, "developer", `${marker}-developer@example.invalid`)
  await hostPage.goto(`${ORIGIN}/portal/messages`)
  await guestPage.goto(`${ORIGIN}/work/messages`)
  await hostPage.getByRole("button", { name: new RegExp(marker) }).click({ timeout: 20000 })
  await guestPage.getByRole("button", { name: new RegExp(marker) }).click({ timeout: 20000 })
  evidence.startVisible = await hostPage.getByRole("button", { name: "Start meeting" }).isVisible().catch(() => false)
  await hostPage.getByRole("button", { name: "Start meeting" }).click()
  await hostPage.locator(".meeting-prejoin").getByRole("button", { name: "Join meeting" }).click({ timeout: 15000 })
  await hostPage.locator(".meeting-stage").waitFor({ timeout: 20000 })
  await guestPage.getByRole("button", { name: "Join meeting" }).click()
  await hostPage.locator(".meeting-stage").getByRole("button", { name: "Admit" }).click({ timeout: 15000 })
  await guestPage.getByRole("button", { name: "Join meeting" }).click()
  await guestPage.locator(".meeting-prejoin").getByRole("button", { name: "Join meeting" }).click({ timeout: 15000 })
  try {
    await guestPage.locator(".meeting-stage").waitFor({ timeout: 20000 })
  } catch (error) {
    evidence.guestAfterJoin = (await guestPage.locator("body").innerText()).slice(0, 900)
    throw error
  }
  await hostPage.locator(".meeting-stage [role='status']").filter({ hasText: /Connected/ }).waitFor({ timeout: 20000 })
  await guestPage.locator(".meeting-stage [role='status']").filter({ hasText: /Connected/ }).waitFor({ timeout: 20000 })
  evidence.connected = true
  evidence.tokenCaptured = Boolean(capturedToken && capturedUrl)

  const meetingId = psql(`select id from public.meetings where created_by='${clientId}' and status in ('waiting','active')`)
  const hostApi = createClient(API, ANON, { auth: { persistSession: false, autoRefreshToken: false } })
  await hostApi.auth.signInWithPassword({ email: `${marker}-client@example.invalid`, password: PASSWORD })
  const guestApi = createClient(API, ANON, { auth: { persistSession: false, autoRefreshToken: false } })
  await guestApi.auth.signInWithPassword({ email: `${marker}-developer@example.invalid`, password: PASSWORD })

  const removed = await hostApi.rpc("remove_meeting_participant", { p_meeting_id: meetingId, p_user_id: developerId })
  evidence.removed = !removed.error
  if (capturedToken && capturedUrl) {
    evidence.immediateReuseAfterDbRemoval = await guestPage.evaluate(async ({ token, url }) => {
      const livekit = await import("/node_modules/livekit-client/dist/livekit-client.esm.mjs").catch(() => null)
      if (!livekit?.Room) return { attempted: false, connected: false }
      const room = new livekit.Room()
      try {
        await room.connect(url, token)
        const connected = room.state === "connected"
        room.disconnect()
        return { attempted: true, connected }
      } catch {
        return { attempted: true, connected: false }
      }
    }, { token: capturedToken, url: capturedUrl })
  }
  const startedAt = Date.now()
  const hostSession = await hostApi.auth.getSession()
  const reconcileHttp = await fetch(`${API}/functions/v1/reconcile-meeting-media`, {
    method: "POST",
    headers: {
      apikey: ANON,
      Authorization: `Bearer ${hostSession.data.session.access_token}`,
      "Content-Type": "application/json",
    },
    body: "{}",
  })
  evidence.reconcileHttp = reconcileHttp.status
  const python = spawnSync("python3", [`${APP}/supabase/local/reconcile_meeting_media.py`], { encoding: "utf8" })
  evidence.reconcile = (python.stdout || "").trim()

  evidence.dbSessionsAfterRemoval = Number(psql(`select count(*) from public.meeting_connection_sessions where meeting_id='${meetingId}' and user_id='${developerId}' and status in ('issued','connected')`))

  const replacement = await guestApi.functions.invoke("issue-meeting-token", { body: { meetingId } })
  evidence.replacementDenied = Boolean(replacement.error) || !replacement.data?.token

  let disconnected = false
  while (Date.now() - startedAt < 15000) {
    const status = await guestPage.locator(".meeting-stage [role='status']").textContent().catch(() => "")
    const stageGone = await guestPage.locator(".meeting-stage").count()
    if (/Disconnected|Failed/.test(status || "") || stageGone === 0) {
      disconnected = true
      break
    }
    await guestPage.waitForTimeout(250)
  }
  evidence.guestDisconnected = disconnected
  evidence.revocationMs = Date.now() - startedAt

  if (capturedToken && capturedUrl) {
    const reuse = await guestPage.evaluate(async ({ token, url }) => {
      const livekit = await import("/node_modules/livekit-client/dist/livekit-client.esm.mjs").catch(() => null)
      if (!livekit?.Room) return { attempted: false, connected: false }
      const room = new livekit.Room()
      try {
        await room.connect(url, token)
        const connected = room.state === "connected"
        room.disconnect()
        return { attempted: true, connected }
      } catch {
        return { attempted: true, connected: false }
      }
    }, { token: capturedToken, url: capturedUrl })
    evidence.unexpiredTokenReuseAttempted = reuse.attempted
    evidence.unexpiredTokenReconnected = reuse.connected
    if (reuse.connected) {
      const reuseStarted = Date.now()
      await guestPage.evaluate(async ({ token, url }) => {
        const livekit = await import("/node_modules/livekit-client/dist/livekit-client.esm.mjs")
        window.__reuseRoom = new livekit.Room()
        await window.__reuseRoom.connect(url, token)
      }, { token: capturedToken, url: capturedUrl })
      const hostSessionAfterReuse = await hostApi.auth.getSession()
      await fetch(`${API}/functions/v1/reconcile-meeting-media`, {
        method: "POST",
        headers: {
          apikey: ANON,
          Authorization: `Bearer ${hostSessionAfterReuse.data.session.access_token}`,
          "Content-Type": "application/json",
        },
        body: "{}",
      })
      await guestPage.waitForTimeout(1500)
      evidence.reuseStillConnectedAfterReconcile = await guestPage.evaluate(() => window.__reuseRoom?.state === "connected")
      evidence.reuseReconcileMs = Date.now() - reuseStarted
      await guestPage.evaluate(() => window.__reuseRoom?.disconnect())
    }
  }
  capturedToken = ""
  capturedUrl = ""
} catch (error) {
  evidence.error = String(error?.message || error)
} finally {
  await browser.close()
  await cleanup()
}

evidence.originalUsers = psql("select count(*) from auth.users")
console.log(JSON.stringify(evidence, null, 2))
const passed = evidence.connected
  && evidence.removed
  && evidence.replacementDenied
  && evidence.guestDisconnected
  && evidence.unexpiredTokenReuseAttempted
  && evidence.reuseStillConnectedAfterReconcile !== true
  && evidence.originalUsers === "8"
process.exit(passed ? 0 : 1)
