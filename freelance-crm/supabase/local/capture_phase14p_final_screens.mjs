#!/usr/bin/env node
/**
 * Capture sanitized Phase 14P-FINAL visual evidence with disposable fixtures.
 * Screenshots stay in a gitignored local directory. Does not print tokens or emails.
 */
import { chromium } from "playwright"
import { mkdirSync, writeFileSync } from "node:fs"
import { spawnSync } from "node:child_process"
import { randomUUID } from "node:crypto"
import { readFileSync } from "node:fs"
import { createClient } from "@supabase/supabase-js"

const APP = "/Users/gautham/Desktop/Freelance-CRM/freelance-crm"
const API = "http://127.0.0.1:54321"
const ORIGIN = "http://127.0.0.1:5173"
const PASSWORD = "Phase14Meet1"
const OUT = `${APP}/supabase/local/phase14p-final-screens`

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
  const userRows = psql("select id from public.profiles where email like 'phase14p-%@example.invalid'")
  const fixtureIds = userRows ? userRows.split("\n").filter(Boolean) : []
  const projectRows = psql("select id from public.projects where name like 'phase14p-%'")
  const projectIds = projectRows ? projectRows.split("\n").filter(Boolean) : []
  if (fixtureIds.length) {
    const list = fixtureIds.map((id) => `'${id}'`).join(",")
    psql(`delete from public.meetings where host_user_id in (${list}) or created_by in (${list})`)
    psql(`delete from public.conversations where kind in ('direct','group') and (direct_user_low in (${list}) or direct_user_high in (${list}) or created_by in (${list}))`)
  }
  if (projectIds.length || fixtureIds.length) {
    const projectList = projectIds.length ? projectIds.join(",") : "null"
    const userList = fixtureIds.length ? fixtureIds.map((id) => `'${id}'`).join(",") : "null"
    const noticeFilter = `project_id in (${projectList}) or recipient_user_id in (${userList}) or actor_user_id in (${userList})`
    psql(`delete from public.email_outbox where notification_id in (select id from public.notifications where ${noticeFilter})`)
    psql(`delete from public.notification_email_status where notification_id in (select id from public.notifications where ${noticeFilter})`)
    psql(`delete from public.notifications where ${noticeFilter}`)
  }
  if (projectIds.length) {
    psql(`delete from public.conversations where project_id in (${projectIds.join(",")})`)
    psql(`delete from public.projects where id in (${projectIds.join(",")})`)
  }
  psql("delete from public.leads where name like 'phase14p-%'")
  for (const id of fixtureIds) {
    psql(`delete from public.meeting_rate_limits where user_id='${id}'`)
    psql(`delete from public.invite_password_ready where user_id='${id}'`)
    psql(`delete from public.employees where user_id='${id}'`)
    psql(`delete from public.clients where user_id='${id}'`)
    psql(`delete from public.employers where user_id='${id}'`)
    psql(`delete from public.messaging_rate_limits where user_id='${id}'`)
    psql(`delete from public.account_lifecycle_audit where target_user_id='${id}' or actor_user_id='${id}'`)
    await admin(`/auth/v1/admin/users/${id}`, "DELETE")
  }
}

async function runAxe(page, name) {
  try {
    await page.addScriptTag({ path: "/tmp/axe.min.js" })
    return await page.evaluate(async () => {
      const result = await window.axe.run(document, { resultTypes: ["violations"] })
      return result.violations.map((item) => ({ id: item.id, impact: item.impact, nodes: item.nodes.length }))
    })
  } catch (error) {
    return [{ id: "axe-unavailable", impact: "n/a", nodes: 0, detail: String(error?.message || error), name }]
  }
}

async function overflow(page) {
  return page.evaluate(() => ({
    x: document.documentElement.scrollWidth > document.documentElement.clientWidth + 1,
    y: document.documentElement.scrollHeight > document.documentElement.clientHeight + 1,
  }))
}

async function admitAndJoin(hostPage, guestPage) {
  await guestPage.getByRole("button", { name: "Join meeting" }).click()
  const waiting = guestPage.getByText("Waiting for admission")
  const prejoin = guestPage.locator(".meeting-prejoin")
  await Promise.race([
    waiting.waitFor({ timeout: 15000 }),
    prejoin.waitFor({ timeout: 15000 }),
  ])
  if (await waiting.isVisible().catch(() => false)) {
    const admit = hostPage.locator(".meeting-stage").getByRole("button", { name: "Admit" }).first()
    await admit.waitFor({ timeout: 15000 })
    await admit.click()
    await waiting.waitFor({ state: "hidden", timeout: 15000 })
    await guestPage.getByRole("button", { name: "Join meeting" }).click()
  }
  await prejoin.getByRole("button", { name: "Join meeting" }).click({ timeout: 15000 })
  await guestPage.locator(".meeting-stage").waitFor({ timeout: 20000 })
}

mkdirSync(OUT, { recursive: true })
const marker = `phase14p-${randomUUID().slice(0, 8)}`
const evidence = { screens: [], grids: {}, names: {}, overflow: {}, axe: {}, privacy: {}, viewports: {} }
const browser = await chromium.launch({
  headless: true,
  args: [
    "--use-fake-ui-for-media-stream",
    "--use-fake-device-for-media-stream",
    "--autoplay-policy=no-user-gesture-required",
    "--auto-select-desktop-capture-source=Entire screen",
  ],
})

try {
  await cleanup()
  const clientId = await createUser(`${marker}-client@example.invalid`)
  const developerIds = []
  psql(`insert into public.invite_password_ready (user_id) values ('${clientId}') on conflict do nothing`)
  psql(`update public.profiles set role='client', status='active', full_name='Phase 14P Client' where id='${clientId}'`)
  psql(`insert into public.clients (user_id, company_name) values ('${clientId}', 'Phase 14P') on conflict do nothing`)
  for (let index = 0; index < 7; index += 1) {
    const id = await createUser(`${marker}-dev${index}@example.invalid`)
    developerIds.push(id)
    psql(`insert into public.invite_password_ready (user_id) values ('${id}') on conflict do nothing`)
    psql(`update public.profiles set role='developer', status='active', full_name='Phase 14P Participant ${index + 1}' where id='${id}'`)
    psql(`insert into public.employees (user_id, employee_code) values ('${id}', 'P14PF${index}') on conflict do nothing`)
  }
  const lead = psql(`insert into public.leads (name, email, status) values ('${marker}-lead', '${marker}@example.invalid', 'new') returning id`)
  const project = psql(`insert into public.projects (lead_id, name, budget, status, client_user_id, developer_user_id) values (${lead}, '${marker}-project', 1, 'in_progress', '${clientId}', '${developerIds[0]}') returning id`)
  for (const id of developerIds.slice(1)) {
    psql(`insert into public.project_assignments (project_id, user_id, project_role) values (${project}, '${id}', 'support') on conflict do nothing`)
  }
  psql(`select public.ensure_project_conversation(${project})`)

  const hostApi = createClient(API, ANON, { auth: { persistSession: false, autoRefreshToken: false } })
  await hostApi.auth.signInWithPassword({ email: `${marker}-client@example.invalid`, password: PASSWORD })
  const first = await hostApi.rpc("send_project_message", {
    p_project_id: Number(project),
    p_body: "Phase 14P fixture message one",
    p_reply_to_id: null,
    p_client_nonce: "finalmsg001",
  })
  await hostApi.rpc("send_project_message", {
    p_project_id: Number(project),
    p_body: "Phase 14P fixture message two with a long URL https://example.invalid/very/long/path/that/should/wrap/without-overflow",
    p_reply_to_id: first.data?.id || null,
    p_client_nonce: "finalmsg002",
  })
  await hostApi.rpc("send_project_message", {
    p_project_id: Number(project),
    p_body: "Phase 14P consecutive grouped message",
    p_reply_to_id: null,
    p_client_nonce: "finalmsg003",
  })

  const hostContext = await browser.newContext({
    permissions: ["camera", "microphone"],
    viewport: { width: 1440, height: 900 },
  })
  const hostPage = await hostContext.newPage()
  await hostPage.addInitScript(() => {
    window.__gumCalls = 0
    const original = navigator.mediaDevices.getUserMedia.bind(navigator.mediaDevices)
    navigator.mediaDevices.getUserMedia = (...args) => {
      window.__gumCalls += 1
      return original(...args)
    }
  })
  await login(hostPage, "client", `${marker}-client@example.invalid`)
  await hostPage.goto(`${ORIGIN}/portal/messages`)
  await hostPage.getByRole("button", { name: new RegExp(`${marker}-project`) }).click({ timeout: 20000 })
  await hostPage.locator(".chat-log").getByText("Phase 14P consecutive grouped message").waitFor({ timeout: 15000 })
  await hostPage.screenshot({ path: `${OUT}/messaging-workspace-1440.png` })
  evidence.screens.push("messaging-workspace-1440.png")
  evidence.axe.messaging = await runAxe(hostPage, "messaging")
  evidence.overflow.messaging = await overflow(hostPage)

  await hostPage.getByRole("button", { name: "Start meeting" }).click()
  await hostPage.locator(".meeting-prejoin").waitFor({ timeout: 15000 })
  evidence.privacy.gumBeforePreview = await hostPage.evaluate(() => window.__gumCalls)
  await hostPage.screenshot({ path: `${OUT}/prejoin-before-preview-1440.png` })
  evidence.screens.push("prejoin-before-preview-1440.png")
  evidence.axe.prejoin = await runAxe(hostPage, "prejoin")
  await hostPage.getByRole("button", { name: "Start preview" }).click()
  await hostPage.waitForTimeout(800)
  evidence.privacy.gumAfterPreview = await hostPage.evaluate(() => window.__gumCalls)
  await hostPage.screenshot({ path: `${OUT}/prejoin-1440.png` })
  evidence.screens.push("prejoin-1440.png")
  await hostPage.locator(".meeting-prejoin").getByRole("button", { name: "Join meeting" }).click()
  await hostPage.locator(".meeting-stage").waitFor({ timeout: 20000 })
  await hostPage.locator(".meeting-stage [role='status']").filter({ hasText: /Connected/ }).waitFor({ timeout: 20000 })
  await hostPage.screenshot({ path: `${OUT}/grid-1-1440.png` })
  evidence.screens.push("grid-1-1440.png")
  evidence.grids[1] = await hostPage.locator(".meeting-tile").count()
  evidence.axe.meeting = await runAxe(hostPage, "meeting")

  const guestPages = []
  for (let index = 0; index < 7; index += 1) {
    const context = await browser.newContext({
      permissions: ["camera", "microphone"],
      viewport: { width: 1440, height: 900 },
    })
    const page = await context.newPage()
    await login(page, "developer", `${marker}-dev${index}@example.invalid`)
    await page.goto(`${ORIGIN}/work/messages`)
    await page.getByRole("button", { name: new RegExp(`${marker}-project`) }).click({ timeout: 15000 })
    if (index === 0) {
      await page.getByRole("button", { name: "Join meeting" }).click()
      await page.getByText("Waiting for admission").waitFor({ timeout: 15000 })
      await page.screenshot({ path: `${OUT}/waiting-room-1440.png` })
      evidence.screens.push("waiting-room-1440.png")
      evidence.axe.waiting = await runAxe(page, "waiting")
      const admit = hostPage.locator(".meeting-stage").getByRole("button", { name: "Admit" }).first()
      await admit.waitFor({ timeout: 15000 })
      await admit.click()
      await page.getByText("Waiting for admission").waitFor({ state: "hidden", timeout: 15000 })
      await page.getByRole("button", { name: "Join meeting" }).click()
      await page.locator(".meeting-prejoin").getByRole("button", { name: "Join meeting" }).click({ timeout: 15000 })
      await page.locator(".meeting-stage").waitFor({ timeout: 20000 })
    } else {
      await admitAndJoin(hostPage, page)
    }
    guestPages.push(page)
    const count = index + 2
    await hostPage.waitForFunction((expected) => document.querySelectorAll(".meeting-tile").length === expected, count, { timeout: 20000 })
    await hostPage.locator(".meeting-tile-meta strong").filter({ hasText: `Phase 14P Participant ${index + 1}` }).waitFor({ timeout: 15000 })
    await hostPage.waitForFunction(() => [...document.querySelectorAll(".meeting-tile-video")].every((node) => node.videoWidth > 0), null, { timeout: 15000 }).catch(() => {})
    await hostPage.screenshot({ path: `${OUT}/grid-${count}-1440.png` })
    evidence.screens.push(`grid-${count}-1440.png`)
    evidence.grids[count] = await hostPage.locator(".meeting-tile").count()
    evidence.names[count] = await hostPage.locator(".meeting-tile-meta strong").allTextContents()
  }

  for (const width of [1920, 1440, 1024, 768, 375, 320]) {
    await hostPage.setViewportSize({ width, height: width <= 375 ? 812 : 900 })
    await hostPage.waitForTimeout(400)
    await hostPage.screenshot({ path: `${OUT}/grid-8-${width}.png` })
    evidence.screens.push(`grid-8-${width}.png`)
    evidence.viewports[width] = {
      tiles: await hostPage.locator(".meeting-tile").count(),
      overflow: await overflow(hostPage),
    }
  }
  await hostPage.setViewportSize({ width: 1440, height: 900 })

  await hostPage.getByRole("button", { name: "Participants" }).click().catch(() => {})
  await hostPage.screenshot({ path: `${OUT}/participant-panel-1440.png` })
  evidence.screens.push("participant-panel-1440.png")
  evidence.axe.participants = await runAxe(hostPage, "participants")
  await hostPage.getByRole("button", { name: "Show chat" }).click()
  await hostPage.locator(".meeting-chat").waitFor({ timeout: 10000 })
  await hostPage.locator(".meeting-chat").getByText("Phase 14P consecutive grouped message").waitFor({ timeout: 10000 })
  evidence.meetingChatClasses = await hostPage.locator(".meeting-chat .bubble").evaluateAll((nodes) => nodes.map((node) => node.className))
  await hostPage.screenshot({ path: `${OUT}/meeting-chat-1440.png` })
  evidence.screens.push("meeting-chat-1440.png")
  const stillConnected = await hostPage.locator(".meeting-stage-head [role='status']").textContent()
  evidence.panelDidNotDisconnect = /Connected/.test(stillConnected || "")
  evidence.panelStatus = stillConnected

  await hostPage.getByRole("button", { name: "Hide chat" }).click().catch(() => {})
  await hostPage.getByRole("button", { name: "Close participants" }).click().catch(() => {})
  const share = hostPage.getByRole("button", { name: /Share screen|Stop sharing/ })
  if (await share.isVisible().catch(() => false)) {
    await share.click()
    await hostPage.waitForTimeout(2000)
    await hostPage.screenshot({ path: `${OUT}/presenter-1440.png` })
    evidence.screens.push("presenter-1440.png")
    evidence.presenter = await hostPage.locator(".meeting-presenter").count()
    await hostPage.setViewportSize({ width: 768, height: 1024 })
    await hostPage.screenshot({ path: `${OUT}/presenter-768.png` })
    evidence.screens.push("presenter-768.png")
    await hostPage.setViewportSize({ width: 375, height: 812 })
    await hostPage.screenshot({ path: `${OUT}/presenter-375.png` })
    evidence.screens.push("presenter-375.png")
    await hostPage.setViewportSize({ width: 1440, height: 900 })
    const stop = hostPage.getByRole("button", { name: "Stop sharing" }).first()
    if (await stop.isVisible().catch(() => false)) await stop.click()
  }

  await hostPage.getByRole("button", { name: "End meeting" }).click()
  await hostPage.getByRole("button", { name: "End meeting for everyone" }).click({ force: true })
  await hostPage.locator(".meeting-stage").waitFor({ state: "hidden", timeout: 15000 }).catch(() => {})

  await hostPage.goto(`${ORIGIN}/portal/messages`)
  await hostPage.getByRole("button", { name: new RegExp(`${marker}-project`) }).click({ timeout: 15000 })
  await hostPage.screenshot({ path: `${OUT}/history-and-invites-1440.png` })
  evidence.screens.push("history-and-invites-1440.png")
  await hostPage.getByRole("button", { name: "Schedule meeting" }).click()
  evidence.axe.schedule = await runAxe(hostPage, "schedule")
  await hostPage.screenshot({ path: `${OUT}/schedule-1440.png` })
  evidence.screens.push("schedule-1440.png")
  const start = new Date(Date.now() + 60 * 60 * 1000)
  const end = new Date(start.getTime() + 30 * 60 * 1000)
  const stamp = (value) => {
    const pad = (part) => String(part).padStart(2, "0")
    return `${value.getFullYear()}-${pad(value.getMonth() + 1)}-${pad(value.getDate())}T${pad(value.getHours())}:${pad(value.getMinutes())}`
  }
  await hostPage.locator(".meeting-schedule input[maxlength='80']").fill("Phase 14P scheduled fixture")
  await hostPage.locator(".meeting-schedule input[type='datetime-local']").nth(0).fill(stamp(start))
  await hostPage.locator(".meeting-schedule input[type='datetime-local']").nth(1).fill(stamp(end))
  await hostPage.locator(".meeting-schedule").getByLabel("Phase 14P Participant 1").check()
  await hostPage.getByRole("button", { name: "Schedule meeting" }).last().click()
  await hostPage.getByText("Phase 14P scheduled fixture").waitFor({ timeout: 10000 })
  await hostPage.screenshot({ path: `${OUT}/upcoming-meeting-1440.png` })
  evidence.screens.push("upcoming-meeting-1440.png")

  const guestContext = await browser.newContext({
    permissions: ["camera", "microphone"],
    viewport: { width: 1440, height: 900 },
  })
  const guestPage = await guestContext.newPage()
  await login(guestPage, "developer", `${marker}-dev0@example.invalid`)
  await hostPage.goto(`${ORIGIN}/portal/messages`)
  await guestPage.goto(`${ORIGIN}/work/messages`)
  await hostPage.getByRole("button", { name: "New direct message" }).click()
  await hostPage.getByRole("button", { name: /Phase 14P Participant 1/ }).click({ timeout: 10000 })
  await hostPage.getByRole("heading", { name: "Phase 14P Participant 1" }).waitFor({ timeout: 10000 })
  await hostPage.locator(".chat-log").getByText("No messages in this conversation yet.").waitFor({ timeout: 10000 })
  evidence.directThreadIsolated = await hostPage.locator(".chat-log").getByText("Phase 14P fixture message one").count() === 0
  await hostPage.getByRole("button", { name: "Video call" }).click()
  await hostPage.getByRole("dialog", { name: /calling/i }).waitFor({ timeout: 10000 })
  await hostPage.screenshot({ path: `${OUT}/outgoing-call-1440.png` })
  evidence.screens.push("outgoing-call-1440.png")
  await guestPage.getByRole("dialog", { name: /incoming video call/i }).waitFor({ timeout: 15000 })
  await guestPage.screenshot({ path: `${OUT}/incoming-call-1440.png` })
  evidence.screens.push("incoming-call-1440.png")
  await guestPage.getByRole("button", { name: "Accept", exact: true }).click()
  await hostPage.locator(".meeting-prejoin").getByRole("button", { name: "Join meeting" }).click({ timeout: 15000 })
  await guestPage.locator(".meeting-prejoin").getByRole("button", { name: "Join meeting" }).click({ timeout: 15000 })
  await hostPage.locator(".meeting-stage").waitFor({ timeout: 20000 })
  await guestPage.locator(".meeting-stage").waitFor({ timeout: 20000 })
  await hostPage.locator(".meeting-stage [role='status']").filter({ hasText: /Connected/ }).waitFor({ timeout: 20000 })
  await hostPage.waitForFunction(() => document.querySelectorAll(".meeting-tile").length >= 2, null, { timeout: 20000 })
  await hostPage.screenshot({ path: `${OUT}/two-participant-1440.png` })
  evidence.screens.push("two-participant-1440.png")
  await hostPage.getByRole("button", { name: "Leave" }).click({ force: true }).catch(() => {})
  await guestPage.getByRole("button", { name: "Leave" }).click({ force: true }).catch(() => {})
  await hostPage.locator(".meeting-stage").waitFor({ state: "hidden", timeout: 10000 }).catch(() => {})

  await hostPage.getByRole("button", { name: "Voice call" }).click()
  await guestPage.getByRole("dialog", { name: /incoming voice call/i }).waitFor({ timeout: 15000 })
  await guestPage.getByRole("button", { name: "Accept audio only" }).click()
  await hostPage.locator(".meeting-prejoin").getByRole("button", { name: "Join meeting" }).click({ timeout: 15000 })
  await guestPage.locator(".meeting-prejoin").getByRole("button", { name: "Join meeting" }).click({ timeout: 15000 })
  await hostPage.locator(".meeting-stage").waitFor({ timeout: 15000 })
  await hostPage.locator(".meeting-stage [role='status']").filter({ hasText: /Connected/ }).waitFor({ timeout: 20000 })
  await hostPage.waitForFunction(() => document.querySelectorAll(".meeting-tile").length >= 2, null, { timeout: 20000 })
  await hostPage.screenshot({ path: `${OUT}/voice-call-1440.png` })
  evidence.screens.push("voice-call-1440.png")

  await hostPage.setViewportSize({ width: 375, height: 812 })
  await hostPage.screenshot({ path: `${OUT}/mobile-meeting-375.png` })
  evidence.screens.push("mobile-meeting-375.png")
  await hostPage.getByRole("button", { name: "Leave" }).click({ force: true }).catch(() => {})
  await guestPage.getByRole("button", { name: "Leave" }).click({ force: true }).catch(() => {})
  await hostPage.goto(`${ORIGIN}/portal/messages`)
  await hostPage.getByRole("button", { name: new RegExp(`${marker}-project`) }).click({ timeout: 15000 })
  await hostPage.locator(".chat-log p").filter({ hasText: "Phase 14P consecutive grouped message" }).waitFor({ timeout: 15000 })
  await hostPage.locator(".chat-log").scrollIntoViewIfNeeded()
  await hostPage.screenshot({ path: `${OUT}/mobile-chat-375.png` })
  evidence.screens.push("mobile-chat-375.png")
  evidence.overflow.mobileChat = await overflow(hostPage)

  writeFileSync(`${OUT}/evidence.json`, JSON.stringify(evidence, null, 2))
  console.log(JSON.stringify({
    out: OUT,
    grids: evidence.grids,
    names: evidence.names,
    privacy: evidence.privacy,
    presenter: evidence.presenter,
    axe: evidence.axe,
    viewports: evidence.viewports,
    screens: evidence.screens.length,
    users: psql("select count(*) from auth.users"),
  }, null, 2))
} catch (error) {
  evidence.error = String(error?.message || error)
  writeFileSync(`${OUT}/evidence.json`, JSON.stringify(evidence, null, 2))
  console.log(JSON.stringify(evidence, null, 2))
  process.exitCode = 1
} finally {
  await browser.close()
  await cleanup()
}
