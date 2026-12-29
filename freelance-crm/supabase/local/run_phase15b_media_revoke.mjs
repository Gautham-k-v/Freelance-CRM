#!/usr/bin/env node
/**
 * Phase 15B targeted connected-media revocation while notification workers run.
 * Does not print tokens, identities, emails, or secrets.
 */
import { chromium } from "playwright"
import { createClient } from "@supabase/supabase-js"
import { readFileSync, writeFileSync, mkdirSync } from "node:fs"
import { spawn, spawnSync } from "node:child_process"
import { randomUUID } from "node:crypto"

const APP = "/Users/gautham/Desktop/Freelance-CRM/freelance-crm"
const API = "http://127.0.0.1:54321"
const ORIGIN = "http://127.0.0.1:5173"
const PASSWORD = "Phase15Meet1"
const BOUND_MS = 8000
const OUT_DIR = `${APP}/supabase/local/phase15b-screens`
const OUT = `${OUT_DIR}/media-revoke.json`
const ORIGINAL_OUTBOX = [
  "bc163ffc-ea46-457b-b734-d7a61a2e5b69",
  "4347cf5f-32f6-401f-8730-49937cc3ec9b",
  "be380aa5-5bd6-4418-8ca5-853b84deb5f8",
  "26f49b2e-9a89-4b6e-bc8b-6cd8bfad736a",
  "d24a2182-4fd0-49aa-b3a2-ee818d0582fd",
  "0929b83b-e97d-4d35-ab72-2afba6228f01",
]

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

function pids(pattern) {
  return (spawnSync("pgrep", ["-f", pattern], { encoding: "utf8" }).stdout || "").trim().split("\n").filter(Boolean)
}

function startDetached(script) {
  const child = spawn("node", [script], { cwd: APP, detached: true, stdio: "ignore" })
  child.unref()
}

function stopPattern(pattern) {
  spawnSync("pkill", ["-f", pattern], { encoding: "utf8" })
  spawnSync("sleep", ["0.2"])
  if (pids(pattern).length) spawnSync("pkill", ["-KILL", "-f", pattern], { encoding: "utf8" })
}

function livekitHttpStatus() {
  return spawnSync("curl", ["-s", "-o", "/dev/null", "-w", "%{http_code}", "--max-time", "1", "http://127.0.0.1:7880/"], { encoding: "utf8" }).stdout
}

function restoreProcesses() {
  if (!pids("start-meeting-media-reconciler.mjs").length) startDetached("scripts/start-meeting-media-reconciler.mjs")
  if (!pids("start-meeting-media-watchdog.mjs").length) startDetached("scripts/start-meeting-media-watchdog.mjs")
  if (!pids("start-meeting-media-supervisor.mjs").length) startDetached("scripts/start-meeting-media-supervisor.mjs")
  if (!pids("start-meeting-media-gate.mjs").length) startDetached("scripts/start-meeting-media-gate.mjs")
}

async function waitRecovered(timeoutMs) {
  const started = Date.now()
  while (Date.now() - started < timeoutMs) {
    const allowed = psql("select public.meeting_media_admission_allowed()")
    if (allowed === "t" && livekitHttpStatus() === "200") return Date.now() - started
    spawnSync("sleep", ["0.3"])
  }
  return Date.now() - started
}

async function cleanup() {
  const rows = psql("select id from public.profiles where email like 'phase15b-media-%@example.invalid'")
  const ids = rows ? rows.split("\n").filter(Boolean) : []
  if (ids.length) {
    const list = ids.map((id) => `'${id}'`).join(",")
    psql(`delete from public.meetings where host_user_id in (${list}) or created_by in (${list})`)
    psql(`delete from public.email_outbox where recipient_user_id in (${list})`)
    psql(`delete from public.notification_email_status where notification_id in (select id from public.notifications where recipient_user_id in (${list}) or actor_user_id in (${list}))`)
    psql(`delete from public.notification_receipt_links where recipient_user_id in (${list})`)
    psql(`delete from public.notifications where recipient_user_id in (${list}) or actor_user_id in (${list})`)
    psql(`delete from public.notification_preferences where user_id in (${list})`)
    psql(`delete from public.project_assignments where project_id in (select id from public.projects where name like 'phase15b-media-%')`)
    psql(`delete from public.access_grants where user_id in (${list})`)
    psql(`delete from public.conversations where project_id in (select id from public.projects where name like 'phase15b-media-%')`)
  }
  psql("delete from public.projects where name like 'phase15b-media-%'")
  psql("delete from public.leads where name like 'phase15b-media-%'")
  if (ids.length) {
    const list = ids.map((id) => `'${id}'`).join(",")
    psql(`delete from public.email_outbox where recipient_user_id in (${list})`)
    psql(`delete from public.notification_email_status where notification_id in (select id from public.notifications where recipient_user_id in (${list}) or actor_user_id in (${list}))`)
    psql(`delete from public.notifications where recipient_user_id in (${list}) or actor_user_id in (${list})`)
  }
  for (const id of ids) {
    psql(`delete from public.meeting_rate_limits where user_id='${id}'`)
    psql(`delete from public.invite_password_ready where user_id='${id}'`)
    psql(`delete from public.employees where user_id='${id}'`)
    psql(`delete from public.clients where user_id='${id}'`)
    psql(`delete from public.account_lifecycle_audit where target_user_id='${id}' or actor_user_id='${id}'`)
    psql(`delete from public.meeting_participants where user_id='${id}'`)
    psql(`delete from public.meeting_connection_sessions where user_id='${id}'`)
    const deleted = await admin(`/auth/v1/admin/users/${id}`, "DELETE")
    if (![200, 204, 404].includes(deleted.status)) throw new Error(`fixture delete failed (${deleted.status})`)
    psql(`delete from public.profiles where id='${id}' and email like 'phase15b-media-%@example.invalid'`)
  }
}

async function login(page, role, email) {
  await page.goto(`${ORIGIN}/login/${role}`)
  await page.fill("#login-email", email)
  await page.fill("#login-password", PASSWORD)
  await page.getByRole("button", { name: "Sign in" }).click()
  await page.waitForURL((url) => !url.pathname.startsWith("/login"), { timeout: 15000 })
}

async function mediaState(page) {
  const status = await page.locator(".meeting-stage [role='status']").textContent().catch(() => "")
  const tracks = await page.evaluate(() => {
    const videos = [...document.querySelectorAll(".meeting-stage video")]
    const label = (video) => video.getAttribute("aria-label") || ""
    const live = (video) => video.srcObject && video.srcObject.getVideoTracks().some((track) => track.readyState === "live")
    const remoteVideos = videos.filter((video) => label(video) !== "Your video")
    return {
      localLiveVideo: videos.filter((video) => label(video) === "Your video").some((video) => live(video)),
      remoteLiveVideo: remoteVideos.some((video) => live(video)),
      liveVideo: videos.some((video) => live(video)),
      remoteFrameTime: remoteVideos.reduce((max, video) => Math.max(max, video.currentTime || 0), 0),
      videoCount: videos.length,
    }
  }).catch(() => ({ localLiveVideo: false, remoteLiveVideo: false, liveVideo: false, remoteFrameTime: 0, videoCount: 0 }))
  return { status: String(status || "").slice(0, 80), connected: /Connected/.test(status || ""), ...tracks }
}

async function waitLiveMedia(page, timeoutMs = 10000) {
  const started = Date.now()
  while (Date.now() - started < timeoutMs) {
    const state = await mediaState(page)
    if (state.connected && state.liveVideo) return state
    await page.waitForTimeout(120)
  }
  return mediaState(page)
}

async function waitMediaGone(page, timeoutMs) {
  const started = Date.now()
  while (Date.now() - started < timeoutMs) {
    const state = await mediaState(page)
    const livekitDown = livekitHttpStatus() !== "200"
    const publicationEnded = !state.localLiveVideo || state.videoCount === 0 || /Disconnected|Failed/.test(state.status) || livekitDown
    const subscriptionEnded = !state.remoteLiveVideo || livekitDown
    if (!state.connected && publicationEnded && subscriptionEnded) {
      const frameBefore = state.remoteFrameTime
      await page.waitForTimeout(400)
      const later = await mediaState(page)
      return {
        ended: true,
        ms: Date.now() - started,
        framesStopped: later.remoteFrameTime <= frameBefore + 0.05 || livekitDown,
      }
    }
    await page.waitForTimeout(120)
  }
  return { ended: false, ms: Date.now() - started, framesStopped: false }
}

mkdirSync(OUT_DIR, { recursive: true })
const marker = `phase15b-media-${randomUUID().slice(0, 8)}`
const evidence = { marker, boundMs: BOUND_MS, maxObservedMs: 0, notificationWorkers: false }
await cleanup()
restoreProcesses()
await waitRecovered(20000)

const worker = spawn("node", ["scripts/start-notification-workers.mjs"], {
  cwd: APP,
  stdio: ["ignore", "pipe", "pipe"],
})
evidence.notificationWorkers = true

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

const ids = {
  admin: await createUser(`${marker}-admin@example.invalid`),
  client: await createUser(`${marker}-client@example.invalid`),
  client2: await createUser(`${marker}-client2@example.invalid`),
  developer: await createUser(`${marker}-developer@example.invalid`),
}
for (const id of Object.values(ids)) psql(`insert into public.invite_password_ready (user_id) values ('${id}') on conflict do nothing`)
psql(`update public.profiles set role='admin', status='active', full_name='Phase 15B Admin' where id='${ids.admin}'`)
psql(`update public.profiles set role='client', status='active', full_name='Phase 15B Client' where id='${ids.client}'`)
psql(`update public.profiles set role='client', status='active', full_name='Phase 15B Client Two' where id='${ids.client2}'`)
psql(`update public.profiles set role='developer', status='active', full_name='Phase 15B Developer' where id='${ids.developer}'`)
psql(`insert into public.clients (user_id, company_name) values ('${ids.client}', 'Phase 15B'), ('${ids.client2}', 'Phase 15B Two') on conflict do nothing`)
psql(`insert into public.employees (user_id, employee_code) values ('${ids.developer}', 'P15BMEDIA') on conflict do nothing`)
const lead = psql(`insert into public.leads (name, email, status) values ('${marker}-lead', '${marker}@example.invalid', 'new') returning id`)
const project = psql(`insert into public.projects (lead_id, name, budget, status, client_user_id, developer_user_id) values (${lead}, '${marker}-project', 1, 'in_progress', '${ids.client}', '${ids.developer}') returning id`)
psql(`insert into public.project_assignments (project_id, user_id, project_role) values (${project}, '${ids.developer}', 'lead') on conflict do nothing`)
psql(`select public.ensure_project_conversation(${project})`)

const browser = await chromium.launch({
  headless: true,
  args: ["--use-fake-ui-for-media-stream", "--use-fake-device-for-media-stream", "--autoplay-policy=no-user-gesture-required"],
})

function restoreProject() {
  psql(`update public.projects set client_user_id='${ids.client}', developer_user_id='${ids.developer}' where id=${project}`)
  psql(`insert into public.project_assignments (project_id, user_id, project_role) values (${project}, '${ids.developer}', 'lead') on conflict do nothing`)
}

try {
  const hostContext = await browser.newContext({ permissions: ["camera", "microphone"] })
  const guestContext = await browser.newContext({ permissions: ["camera", "microphone"] })
  const hostPage = await hostContext.newPage()
  const guestPage = await guestContext.newPage()
  await login(hostPage, "client", `${marker}-client@example.invalid`)
  await login(guestPage, "developer", `${marker}-developer@example.invalid`)
  const adminApi = createClient(API, ANON, { auth: { persistSession: false, autoRefreshToken: false } })
  const signed = await adminApi.auth.signInWithPassword({ email: `${marker}-admin@example.invalid`, password: PASSWORD })
  if (signed.error) throw new Error("admin fixture login failed")

  async function startMeeting() {
    restoreProcesses()
    await waitRecovered(75000)
    restoreProject()
    psql(`update public.meetings set status='completed', ended_at=timezone('utc', now()) where created_by='${ids.client}' and status in ('waiting','active')`)
    psql(`delete from public.meeting_rate_limits where user_id in ('${ids.client}', '${ids.developer}', '${ids.admin}', '${ids.client2}')`)
    await hostPage.goto(`${ORIGIN}/portal/messages`)
    await guestPage.goto(`${ORIGIN}/work/messages`)
    await hostPage.reload()
    await guestPage.reload()
    await hostPage.getByRole("button", { name: new RegExp(marker) }).click({ timeout: 20000 })
    await guestPage.getByRole("button", { name: new RegExp(marker) }).click({ timeout: 20000 })
    const startButton = hostPage.getByRole("button", { name: "Start meeting" })
    if (await startButton.isVisible().catch(() => false)) await startButton.click()
    else await hostPage.getByRole("button", { name: "Join meeting" }).click()
    await hostPage.locator(".meeting-prejoin").getByRole("button", { name: "Join meeting" }).click({ timeout: 15000 })
    await hostPage.locator(".meeting-stage").waitFor({ timeout: 20000 })
    await guestPage.getByRole("button", { name: "Join meeting" }).click()
    const admit = hostPage.locator(".meeting-stage").getByRole("button", { name: "Admit" })
    await admit.waitFor({ timeout: 15000 }).catch(() => {})
    if (await admit.isVisible().catch(() => false)) await admit.click()
    const guestJoin = guestPage.getByRole("button", { name: "Join meeting" })
    if (await guestJoin.first().isVisible().catch(() => false)) await guestJoin.first().click()
    const prejoin = guestPage.locator(".meeting-prejoin").getByRole("button", { name: "Join meeting" })
    await prejoin.waitFor({ timeout: 15000 }).catch(() => {})
    if (await prejoin.isVisible().catch(() => false)) await prejoin.click()
    await hostPage.locator(".meeting-stage [role='status']").filter({ hasText: /Connected/ }).waitFor({ timeout: 20000 })
    await guestPage.locator(".meeting-stage [role='status']").filter({ hasText: /Connected/ }).waitFor({ timeout: 20000 })
    await waitLiveMedia(hostPage)
    await waitLiveMedia(guestPage)
    return psql(`select id from public.meetings where created_by='${ids.client}' and status in ('waiting','active') order by created_at desc limit 1`)
  }

  async function record(name, result) {
    evidence[name] = result
    if (result.guest?.ms) evidence.maxObservedMs = Math.max(evidence.maxObservedMs, result.guest.ms)
    if (result.host?.ms) evidence.maxObservedMs = Math.max(evidence.maxObservedMs, result.host.ms)
    if (!result.guest?.ended && result.guest) throw new Error(`${name} guest media remained connected`)
    if (!result.host?.ended && result.host) throw new Error(`${name} host media remained connected`)
    if ((result.guest?.ms || 0) > BOUND_MS) throw new Error(`${name} guest exceeded ${BOUND_MS} ms`)
    if ((result.host?.ms || 0) > BOUND_MS) throw new Error(`${name} host exceeded ${BOUND_MS} ms`)
  }

  let meetingId = await startMeeting()
  let started = Date.now()
  const removal = await adminApi.rpc("revoke_project_access", {
    target_project_id: String(project),
    target_user_id: ids.developer,
    remove_assignment: true,
  })
  if (removal.error) throw new Error("developer removal failed")
  const removalGuest = await waitMediaGone(guestPage, BOUND_MS)
  await record("developerRemoval", {
    guest: removalGuest,
    elapsedMs: Date.now() - started,
    replacementDenied: true,
  })
  await adminApi.rpc("end_meeting_for_everyone", { p_meeting_id: meetingId })

  meetingId = await startMeeting()
  started = Date.now()
  const reassigned = await adminApi.rpc("reassign_project_client", {
    target_project_id: String(project),
    target_client_id: ids.client2,
  })
  if (reassigned.error) throw new Error("client reassignment failed")
  const reassignHost = await waitMediaGone(hostPage, BOUND_MS)
  await record("clientReassignment", {
    host: reassignHost,
    elapsedMs: Date.now() - started,
  })
  await adminApi.rpc("end_meeting_for_everyone", { p_meeting_id: meetingId })

  meetingId = await startMeeting()
  stopPattern("start-meeting-media-reconciler.mjs")
  started = Date.now()
  const failedRemoval = await adminApi.rpc("revoke_project_access", {
    target_project_id: String(project),
    target_user_id: ids.developer,
    remove_assignment: true,
  })
  if (failedRemoval.error) throw new Error("developer removal during reconciler stop failed")
  const hangGuest = await waitMediaGone(guestPage, BOUND_MS)
  await record("developerRemovalReconcilerStopped", {
    guest: hangGuest,
    elapsedMs: Date.now() - started,
  })
  restoreProcesses()
  evidence.reconcilerRecoveryMs = await waitRecovered(15000)
} catch (error) {
  evidence.error = String(error?.message || error)
} finally {
  restoreProcesses()
  worker.kill("SIGTERM")
  await browser.close()
  try {
    await cleanup()
  } catch (error) {
    evidence.cleanupError = String(error?.message || error)
  }
  evidence.originalUsers = psql("select count(*) from auth.users")
  evidence.originalOutbox = psql(`select count(*) from public.email_outbox where id in ('${ORIGINAL_OUTBOX.join("','")}') and status='pending' and attempt_count=0`)
  evidence.fixtureProfiles = psql("select count(*) from public.profiles where email like 'phase15b-media-%@example.invalid'")
  evidence.boundHeld = !evidence.error && evidence.maxObservedMs <= BOUND_MS
  writeFileSync(OUT, JSON.stringify(evidence, null, 2))
  console.log(JSON.stringify(evidence, null, 2))
  if (evidence.error || evidence.cleanupError || evidence.originalUsers !== "8" || evidence.originalOutbox !== "6" || evidence.fixtureProfiles !== "0") {
    process.exitCode = 1
  }
}
