#!/usr/bin/env node
/**
 * Measure R69 residual media-token reuse after participant removal.
 * Does not print tokens, identities, emails, or secrets.
 */
import { chromium } from "playwright"
import { createClient } from "@supabase/supabase-js"
import { readFileSync, writeFileSync } from "node:fs"
import { spawnSync } from "node:child_process"
import { randomUUID } from "node:crypto"

const APP = "/Users/gautham/Desktop/Freelance-CRM/freelance-crm"
const API = "http://127.0.0.1:54321"
const ORIGIN = "http://127.0.0.1:5173"
const PASSWORD = "Phase14Meet1"
const OUT = `${APP}/supabase/local/phase14v-screens/r69-evidence.json`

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

function reconcile() {
  return spawnSync("python3", [`${APP}/supabase/local/reconcile_meeting_media.py`], { encoding: "utf8" })
}

async function cleanup() {
  const rows = psql("select id from public.profiles where email like 'phase14v-r69-%@example.invalid'")
  const ids = rows ? rows.split("\n").filter(Boolean) : []
  if (ids.length) {
    const list = ids.map((id) => `'${id}'`).join(",")
    psql(`delete from public.meetings where host_user_id in (${list}) or created_by in (${list})`)
    psql(`delete from public.conversations where kind in ('direct','group') and (direct_user_low in (${list}) or direct_user_high in (${list}) or created_by in (${list}))`)
    psql(`delete from public.meeting_audit_events where actor_id in (${list})`)
  }
  psql("delete from public.conversations where project_id in (select id from public.projects where name like 'phase14v-r69-%')")
  psql("delete from public.projects where name like 'phase14v-r69-%'")
  psql("delete from public.leads where name like 'phase14v-r69-%'")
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
  reconcile()
}

async function login(page, role, email) {
  await page.goto(`${ORIGIN}/login/${role}`)
  await page.fill("#login-email", email)
  await page.fill("#login-password", PASSWORD)
  await page.getByRole("button", { name: "Sign in" }).click()
  await page.waitForURL((url) => !url.pathname.startsWith("/login"), { timeout: 15000 })
}

async function freshReusePage(context) {
  const page = await context.newPage()
  await page.goto(`${ORIGIN}/login/developer`)
  return page
}

async function connectReuse(page, token, url) {
  return page.evaluate(async ({ token, url }) => {
    const livekit = await import("/node_modules/livekit-client/dist/livekit-client.esm.mjs")
    if (window.__reuseRoom) {
      try { window.__reuseRoom.disconnect() } catch { /* ignore */ }
    }
    window.__reuseRoom = new livekit.Room()
    const started = Date.now()
    try {
      await window.__reuseRoom.connect(url, token)
      const connectedImmediately = window.__reuseRoom.state === "connected"
      const remoteImmediately = window.__reuseRoom.remoteParticipants.size
      let published = false
      try {
        await window.__reuseRoom.localParticipant.setMicrophoneEnabled(true)
        published = window.__reuseRoom.localParticipant.isMicrophoneEnabled
      } catch {
        published = false
      }
      return {
        attempted: true,
        connected: connectedImmediately || window.__reuseRoom.state === "connected",
        connectedImmediately,
        published,
        remoteCount: Math.max(remoteImmediately, window.__reuseRoom.remoteParticipants.size),
        stillConnectedAfterPublish: window.__reuseRoom.state === "connected",
        connectMs: Date.now() - started,
      }
    } catch (error) {
      return {
        attempted: true,
        connected: false,
        published: false,
        remoteCount: 0,
        connectMs: Date.now() - started,
        errorName: error?.name || "Error",
      }
    }
  }, { token, url })
}

async function reuseState(page) {
  return page.evaluate(() => ({
    state: window.__reuseRoom?.state || "missing",
    connected: window.__reuseRoom?.state === "connected",
    published: Boolean(window.__reuseRoom?.localParticipant?.isMicrophoneEnabled),
    remoteCount: window.__reuseRoom?.remoteParticipants?.size || 0,
  })).catch(() => ({ state: "missing", connected: false, published: false, remoteCount: 0 }))
}

async function waitReuseGone(page, timeoutMs) {
  const started = Date.now()
  while (Date.now() - started < timeoutMs) {
    const state = await reuseState(page)
    if (!state.connected) return { removed: true, ms: Date.now() - started, state }
    await page.waitForTimeout(150)
  }
  return { removed: false, ms: Date.now() - started, state: await reuseState(page) }
}

async function disconnectReuse(page) {
  await page.evaluate(() => {
    try { window.__reuseRoom?.disconnect() } catch { /* ignore */ }
    window.__reuseRoom = null
  }).catch(() => {})
}

const marker = `phase14v-r69-${randomUUID().slice(0, 8)}`
const evidence = { marker, measurements: {} }
await cleanup()

const clientId = (await admin("/auth/v1/admin/users", "POST", {
  email: `${marker}-client@example.invalid`, password: PASSWORD, email_confirm: true, app_metadata: { crm_provisioned: "admin_fixture" },
})).body.id
const developerId = (await admin("/auth/v1/admin/users", "POST", {
  email: `${marker}-developer@example.invalid`, password: PASSWORD, email_confirm: true, app_metadata: { crm_provisioned: "admin_fixture" },
})).body.id
psql(`insert into public.invite_password_ready (user_id) values ('${clientId}'), ('${developerId}') on conflict do nothing`)
psql(`update public.profiles set role='client', status='active', full_name='Phase 14V R69 Client' where id='${clientId}'`)
psql(`update public.profiles set role='developer', status='active', full_name='Phase 14V R69 Developer' where id='${developerId}'`)
psql(`insert into public.clients (user_id, company_name) values ('${clientId}', 'Phase 14V R69') on conflict do nothing`)
psql(`insert into public.employees (user_id, employee_code) values ('${developerId}', 'P14VR69') on conflict do nothing`)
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
  const reusePage = await guestContext.newPage()
  await reusePage.goto(`${ORIGIN}/login/developer`)
  let capturedToken = ""
  let capturedUrl = ""
  let issuedAt = 0
  guestPage.on("response", async (response) => {
    if (!response.url().includes("issue-meeting-token") || response.status() !== 200) return
    try {
      const body = await response.json()
      if (body?.token && body?.url) {
        capturedToken = body.token
        capturedUrl = body.url
        issuedAt = Date.now()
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
  await hostPage.getByRole("button", { name: "Start meeting" }).click()
  await hostPage.locator(".meeting-prejoin").getByRole("button", { name: "Join meeting" }).click({ timeout: 15000 })
  await hostPage.locator(".meeting-stage").waitFor({ timeout: 20000 })
  await guestPage.getByRole("button", { name: "Join meeting" }).click()
  await hostPage.locator(".meeting-stage").getByRole("button", { name: "Admit" }).click({ timeout: 15000 })
  await guestPage.getByRole("button", { name: "Join meeting" }).click()
  await guestPage.locator(".meeting-prejoin").getByRole("button", { name: "Join meeting" }).click({ timeout: 15000 })
  await guestPage.locator(".meeting-stage").waitFor({ timeout: 20000 })
  await hostPage.locator(".meeting-stage [role='status']").filter({ hasText: /Connected/ }).waitFor({ timeout: 20000 })
  await guestPage.locator(".meeting-stage [role='status']").filter({ hasText: /Connected/ }).waitFor({ timeout: 20000 })

  const meetingId = psql(`select id from public.meetings where created_by='${clientId}' and status in ('waiting','active')`)
  const roomName = psql(`select room_name from public.meetings where id='${meetingId}'`)
  const hostApi = createClient(API, ANON, { auth: { persistSession: false, autoRefreshToken: false } })
  await hostApi.auth.signInWithPassword({ email: `${marker}-client@example.invalid`, password: PASSWORD })
  const guestApi = createClient(API, ANON, { auth: { persistSession: false, autoRefreshToken: false } })
  await guestApi.auth.signInWithPassword({ email: `${marker}-developer@example.invalid`, password: PASSWORD })

  evidence.measurements.tokenCaptured = Boolean(capturedToken && capturedUrl)
  evidence.measurements.issuedAtRecorded = issuedAt > 0

  const hostStatusBeforeExpiryWait = await hostPage.locator(".meeting-stage [role='status']").textContent()
  const removed = await hostApi.rpc("remove_meeting_participant", { p_meeting_id: meetingId, p_user_id: developerId })
  evidence.measurements.removed = !removed.error
  const hostSession = await hostApi.auth.getSession()
  const removalStarted = Date.now()
  await fetch(`${API}/functions/v1/reconcile-meeting-media`, {
    method: "POST",
    headers: {
      apikey: ANON,
      Authorization: `Bearer ${hostSession.data.session.access_token}`,
      "Content-Type": "application/json",
    },
    body: "{}",
  })
  let guestDisconnected = false
  while (Date.now() - removalStarted < 15000) {
    const status = await guestPage.locator(".meeting-stage [role='status']").textContent().catch(() => "")
    const stageGone = await guestPage.locator(".meeting-stage").count()
    if (/Disconnected|Failed/.test(status || "") || stageGone === 0) {
      guestDisconnected = true
      break
    }
    await guestPage.waitForTimeout(150)
  }
  evidence.measurements.connectedRemovalMs = Date.now() - removalStarted
  evidence.measurements.guestDisconnected = guestDisconnected

  const replacement = await guestApi.functions.invoke("issue-meeting-token", { body: { meetingId } })
  evidence.measurements.replacementDenied = Boolean(replacement.error) || !replacement.data?.token

  const reconnectAttempts = []
  let waited = 0
  for (const delayMs of [0, 2000, 8000, 12000]) {
    if (delayMs > waited) await guestPage.waitForTimeout(delayMs - waited)
    waited = delayMs
    const attemptPage = await freshReusePage(guestContext)
    const reuse = await connectReuse(attemptPage, capturedToken, capturedUrl)
    let removal = { removed: !reuse.connected, ms: 0, state: await reuseState(attemptPage) }
    if (reuse.connected) {
      removal = await waitReuseGone(attemptPage, 12000)
      if (!removal.removed) {
        const explicit = Date.now()
        reconcile()
        const afterExplicit = await waitReuseGone(attemptPage, 8000)
        removal = { ...afterExplicit, explicitReconcileMs: Date.now() - explicit }
      }
    }
    reconnectAttempts.push({
      delayMs,
      remainingTtlMs: Math.max(0, 60000 - (Date.now() - issuedAt)),
      ...reuse,
      removed: removal.removed,
      removalMs: removal.ms,
      exposureMs: reuse.connected ? reuse.connectMs + removal.ms : 0,
      stayedConnected: reuse.connected && !removal.removed,
    })
    await disconnectReuse(attemptPage)
    await attemptPage.close()
    if (reuse.connected) break
  }
  evidence.measurements.unauthorizedReconnectAttempts = reconnectAttempts
  evidence.measurements.webhookEventsAfterReconnect = Number(psql(`select count(*) from public.meeting_webhook_events where meeting_id='${meetingId}'`))
  const successful = reconnectAttempts.find((row) => row.connected)
  evidence.measurements.firstUnauthorizedExposureMs = successful ? successful.exposureMs : 0
  evidence.measurements.unauthorizedReconnectSucceeded = Boolean(successful)

  const repeats = []
  for (let attempt = 1; attempt <= 6; attempt += 1) {
    if (Date.now() - issuedAt >= 50000) break
    const attemptPage = await freshReusePage(guestContext)
    let reuse = await connectReuse(attemptPage, capturedToken, capturedUrl)
    if (!reuse.connected) {
      await disconnectReuse(attemptPage)
      await attemptPage.close()
      await guestPage.waitForTimeout(1500)
      const retryPage = await freshReusePage(guestContext)
      reuse = await connectReuse(retryPage, capturedToken, capturedUrl)
      const gone = await waitReuseGone(retryPage, 8000)
      if (!gone.removed) reconcile()
      const after = gone.removed ? gone : await waitReuseGone(retryPage, 5000)
      repeats.push({
        attempt,
        connected: reuse.connected,
        published: reuse.published,
        remoteCount: reuse.remoteCount,
        removed: reuse.connected ? after.removed : false,
        exposureMs: reuse.connected ? reuse.connectMs + after.ms : 0,
        remainingTtlMs: Math.max(0, 60000 - (Date.now() - issuedAt)),
      })
      await disconnectReuse(retryPage)
      await retryPage.close()
      if (!reuse.connected) break
      continue
    }
    const gone = await waitReuseGone(attemptPage, 8000)
    if (!gone.removed) reconcile()
    const after = gone.removed ? gone : await waitReuseGone(attemptPage, 5000)
    repeats.push({
      attempt,
      connected: reuse.connected,
      published: reuse.published,
      remoteCount: reuse.remoteCount,
      removed: reuse.connected ? after.removed : false,
      exposureMs: reuse.connected ? reuse.connectMs + after.ms : 0,
      remainingTtlMs: Math.max(0, 60000 - (Date.now() - issuedAt)),
    })
    await disconnectReuse(attemptPage)
    await attemptPage.close()
    if (!reuse.connected) break
  }
  evidence.measurements.repeatedReconnects = repeats
  evidence.measurements.repeatedReconnectSustained = repeats.some((row) => row.connected && !row.removed)

  const remainingBeforeNear = Math.max(0, 55000 - (Date.now() - issuedAt))
  if (remainingBeforeNear > 0) await guestPage.waitForTimeout(remainingBeforeNear)
  const nearPage = await freshReusePage(guestContext)
  const nearRemainingTtlMs = Math.max(0, 60000 - (Date.now() - issuedAt))
  const near = await connectReuse(nearPage, capturedToken, capturedUrl)
  const nearStarted = Date.now()
  let nearRemovedAt = null
  if (near.connected) {
    while (Date.now() - issuedAt < 65000) {
      const state = await reuseState(nearPage)
      if (!state.connected) {
        nearRemovedAt = Date.now()
        break
      }
      await nearPage.waitForTimeout(150)
    }
  }
  const nearEnd = await reuseState(nearPage)
  evidence.measurements.nearExpirationReconnect = {
    remainingTtlMsAtAttempt: nearRemainingTtlMs,
    connected: near.connected,
    published: near.published,
    remoteCount: near.remoteCount,
    removed: near.connected ? !nearEnd.connected : false,
    exposureMs: near.connected ? (nearRemovedAt ? nearRemovedAt - nearStarted : Date.now() - nearStarted) : 0,
    stillConnectedAfterTokenTtl: nearEnd.connected,
    publishedAfterTtl: nearEnd.published,
    tokenAgeMsAtEnd: Date.now() - issuedAt,
  }
  await disconnectReuse(nearPage)
  await nearPage.close()

  const waitPastExpiry = Math.max(0, 62000 - (Date.now() - issuedAt))
  if (waitPastExpiry > 0) await guestPage.waitForTimeout(waitPastExpiry)
  const expiredPage = await freshReusePage(guestContext)
  const expired = await connectReuse(expiredPage, capturedToken, capturedUrl)
  evidence.measurements.reconnectAfterExpiration = expired
  await disconnectReuse(expiredPage)
  await expiredPage.close()

  const hostStatusAfterMinute = await hostPage.locator(".meeting-stage [role='status']").textContent().catch(() => "")
  evidence.measurements.legitimateHostStillConnectedAfterTokenTtl = /Connected/.test(hostStatusAfterMinute || "")
  evidence.measurements.hostStatusBefore = hostStatusBeforeExpiryWait
  evidence.measurements.hostStatusAfter = hostStatusAfterMinute
  evidence.measurements.jwtExpiryDoesNotTerminateEstablishedConnection = evidence.measurements.legitimateHostStillConnectedAfterTokenTtl

  evidence.measurements.postExpiryStayAttempt = expired

  await hostApi.rpc("end_meeting_for_everyone", { p_meeting_id: meetingId })
  reconcile()

  capturedToken = ""
  capturedUrl = ""
  issuedAt = 0
  await hostPage.goto(`${ORIGIN}/portal/messages`)
  await guestPage.goto(`${ORIGIN}/work/messages`)
  await hostPage.getByRole("button", { name: new RegExp(marker) }).click({ timeout: 20000 })
  await guestPage.getByRole("button", { name: new RegExp(marker) }).click({ timeout: 20000 })
  await hostPage.getByRole("button", { name: "Start meeting" }).click({ timeout: 15000 })
  await hostPage.locator(".meeting-prejoin").getByRole("button", { name: "Join meeting" }).click({ timeout: 15000 })
  await hostPage.locator(".meeting-stage").waitFor({ timeout: 20000 })
  await guestPage.getByRole("button", { name: "Join meeting" }).click({ timeout: 15000 })
  const admit = hostPage.locator(".meeting-stage").getByRole("button", { name: "Admit" })
  await admit.waitFor({ timeout: 15000 }).catch(() => {})
  if (await admit.isVisible().catch(() => false)) await admit.click()
  const guestJoinButton = guestPage.getByRole("button", { name: "Join meeting" })
  if (await guestJoinButton.first().isVisible().catch(() => false)) await guestJoinButton.first().click()
  const guestPrejoinJoin = guestPage.locator(".meeting-prejoin").getByRole("button", { name: "Join meeting" })
  await guestPrejoinJoin.waitFor({ timeout: 15000 }).catch(() => {})
  if (await guestPrejoinJoin.isVisible().catch(() => false)) await guestPrejoinJoin.click()
  try {
    await guestPage.locator(".meeting-stage").waitFor({ timeout: 20000 })
  } catch (error) {
    evidence.measurements.holdMeetingJoinFailure = (await guestPage.locator("body").innerText()).slice(0, 500)
    throw error
  }
  await hostPage.locator(".meeting-stage [role='status']").filter({ hasText: /Connected/ }).waitFor({ timeout: 20000 })
  await guestPage.locator(".meeting-stage [role='status']").filter({ hasText: /Connected/ }).waitFor({ timeout: 20000 })
  evidence.measurements.holdTokenCaptured = Boolean(capturedToken && capturedUrl)
  const holdMeetingId = psql(`select id from public.meetings where created_by='${clientId}' and status in ('waiting','active') order by created_at desc limit 1`)
  await hostApi.rpc("remove_meeting_participant", { p_meeting_id: holdMeetingId, p_user_id: developerId })
  const holdSession = await hostApi.auth.getSession()
  await fetch(`${API}/functions/v1/reconcile-meeting-media`, {
    method: "POST",
    headers: {
      apikey: ANON,
      Authorization: `Bearer ${holdSession.data.session.access_token}`,
      "Content-Type": "application/json",
    },
    body: "{}",
  })
  let holdReuse = { attempted: false, connected: false, published: false, remoteCount: 0 }
  const holdRetryStarted = Date.now()
  await guestPage.waitForTimeout(10000)
  let holdPage = await freshReusePage(guestContext)
  while (!holdReuse.connected && Date.now() - holdRetryStarted < 25000 && Date.now() - issuedAt < 50000) {
    holdReuse = await connectReuse(holdPage, capturedToken, capturedUrl)
    if (!holdReuse.connected) {
      await disconnectReuse(holdPage)
      await holdPage.close()
      await guestPage.waitForTimeout(2000)
      holdPage = await freshReusePage(guestContext)
    }
  }
  evidence.measurements.holdReconnectAttemptsMs = Date.now() - holdRetryStarted
  const holdStarted = Date.now()
  let holdRemovedAt = null
  while (Date.now() - issuedAt < 65000) {
    const state = await reuseState(holdPage)
    if (holdReuse.connected && !state.connected && holdRemovedAt == null) holdRemovedAt = Date.now()
    if (!state.connected) break
    await guestPage.waitForTimeout(250)
  }
  const holdEnd = await reuseState(holdPage)
  evidence.measurements.holdPastExpiryWithoutExplicitReconcile = {
    connected: holdReuse.connected,
    published: holdReuse.published,
    remoteCount: holdReuse.remoteCount,
    stillConnectedAfterTokenTtl: holdEnd.connected,
    removedBeforeExpiry: Boolean(holdRemovedAt && issuedAt && holdRemovedAt - issuedAt < 60000),
    removalMs: holdRemovedAt ? holdRemovedAt - holdStarted : null,
    tokenAgeMsAtEnd: issuedAt ? Date.now() - issuedAt : null,
    publishedAfterTtl: holdEnd.published,
  }
  await disconnectReuse(holdPage)
  await holdPage.close()
  await hostApi.rpc("end_meeting_for_everyone", { p_meeting_id: holdMeetingId })
  reconcile()

  const recoveryHost = await hostApi.rpc("start_conversation_meeting", {
    p_conversation_id: psql(`select id from public.conversations where project_id=${project}`),
    p_media_mode: "video",
    p_waiting_room: false,
  })
  const recoveryId = recoveryHost.data?.id
  spawnSync("docker", ["stop", "freelance-crm-livekit-local"], { encoding: "utf8" })
  if (recoveryId) await hostApi.rpc("end_meeting_for_everyone", { p_meeting_id: recoveryId })
  const failedRun = reconcile()
  const pendingDuringOutage = recoveryId
    ? psql(`select count(*) from public.meeting_media_commands where meeting_id='${recoveryId}' and status in ('requested','pending','failed')`)
    : "0"
  spawnSync("docker", ["start", "freelance-crm-livekit-local"], { encoding: "utf8" })
  let healthy = false
  for (let i = 0; i < 25; i += 1) {
    const health = spawnSync("curl", ["-s", "-o", "/dev/null", "-w", "%{http_code}", "http://127.0.0.1:7880/"], { encoding: "utf8" })
    if (health.stdout === "200") {
      healthy = true
      break
    }
    spawnSync("sleep", ["1"])
  }
  const retry = reconcile()
  const remainingAfterRetry = recoveryId
    ? psql(`select count(*) from public.meeting_media_commands where meeting_id='${recoveryId}' and status in ('requested','pending','failed')`)
    : "0"
  evidence.measurements.mediaAdminFailure = {
    pendingDuringOutage,
    firstExit: failedRun.status,
    healthyAfterRestart: healthy,
    retryExit: retry.status,
    remainingAfterRetry,
  }

  capturedToken = ""
  capturedUrl = ""
  await hostContext.close()
  await guestContext.close()
} catch (error) {
  evidence.error = String(error?.message || error)
} finally {
  await browser.close()
  await cleanup()
}

evidence.originalUsers = psql("select count(*) from auth.users")
evidence.originalMeetings = psql("select count(*) from public.meetings")
evidence.originalMeetingPreserved = psql("select id from public.meetings where id='131c8ee7-11dd-4eda-9ef6-ff9c0c92d8d4'")
writeFileSync(OUT, JSON.stringify(evidence, null, 2))
console.log(JSON.stringify(evidence, null, 2))
