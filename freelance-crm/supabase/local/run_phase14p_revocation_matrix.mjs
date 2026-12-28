#!/usr/bin/env node
/**
 * Active media revocation matrix for connected meeting participants.
 * Does not print tokens, identities, emails, or secrets.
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
    psql(`delete from public.conversations where kind in ('direct','group') and (direct_user_low in (${list}) or direct_user_high in (${list}) or created_by in (${list}))`)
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
    psql(`delete from public.employers where user_id='${id}'`)
    psql(`delete from public.clients where user_id='${id}'`)
    psql(`delete from public.access_grants where user_id='${id}'`)
    psql(`delete from public.messaging_rate_limits where user_id='${id}'`)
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

async function mediaState(page) {
  return page.evaluate(() => {
    const videos = [...document.querySelectorAll("video")]
    const audios = [...document.querySelectorAll("audio")]
    return {
      liveVideo: videos.some((video) => video.videoWidth > 0 && video.srcObject),
      liveAudio: audios.some((audio) => audio.srcObject) || videos.some((video) => video.srcObject),
      videoCount: videos.length,
    }
  }).catch(() => ({ liveVideo: false, liveAudio: false, videoCount: 0 }))
}

async function reuseToken(page, token, url) {
  if (!token || !url) return { attempted: false, connected: false, received: false, published: false }
  return page.evaluate(async ({ token, url }) => {
    const livekit = await import("/node_modules/livekit-client/dist/livekit-client.esm.mjs").catch(() => null)
    if (!livekit?.Room) return { attempted: false, connected: false, received: false, published: false }
    const room = new livekit.Room()
    try {
      await room.connect(url, token)
      const connected = room.state === "connected"
      let published = false
      let received = false
      if (connected) {
        try {
          await room.localParticipant.setMicrophoneEnabled(true)
          published = room.localParticipant.isMicrophoneEnabled
        } catch {
          published = false
        }
        received = room.remoteParticipants.size > 0
        await new Promise((resolve) => setTimeout(resolve, 800))
        received = received || [...room.remoteParticipants.values()].some((person) => person.trackPublications.size > 0)
      }
      room.disconnect()
      return { attempted: true, connected, received, published, roomState: room.state }
    } catch {
      return { attempted: true, connected: false, received: false, published: false }
    }
  }, { token, url })
}

async function reuseAndReconcile(page, token, url) {
  if (!token || !url) return { attempted: false, connected: false, stayedAfterReconcile: false }
  const first = await page.evaluate(async ({ token, url }) => {
    const livekit = await import("/node_modules/livekit-client/dist/livekit-client.esm.mjs").catch(() => null)
    if (!livekit?.Room) return { attempted: false, connected: false }
    window.__reuseRoom = new livekit.Room()
    try {
      await window.__reuseRoom.connect(url, token)
      return { attempted: true, connected: window.__reuseRoom.state === "connected" }
    } catch {
      return { attempted: true, connected: false }
    }
  }, { token, url })
  reconcile()
  await page.waitForTimeout(1500)
  const stayed = await page.evaluate(() => window.__reuseRoom?.state === "connected")
  await page.evaluate(() => window.__reuseRoom?.disconnect())
  return { ...first, stayedAfterReconcile: stayed }
}

async function waitDisconnected(page, timeoutMs = 12000) {
  const started = Date.now()
  while (Date.now() - started < timeoutMs) {
    const status = await page.locator(".meeting-stage [role='status']").textContent().catch(() => "")
    const stageGone = await page.locator(".meeting-stage").count()
    if (/Disconnected|Failed/.test(status || "") || stageGone === 0) {
      return { disconnected: true, ms: Date.now() - started, status }
    }
    await page.waitForTimeout(200)
  }
  const status = await page.locator(".meeting-stage [role='status']").textContent().catch(() => "")
  return { disconnected: false, ms: Date.now() - started, status }
}

function reconcile() {
  return spawnSync("python3", [`${APP}/supabase/local/reconcile_meeting_media.py`], { encoding: "utf8" })
}

const marker = `phase14p-${randomUUID().slice(0, 8)}`
const evidence = { scenarios: {} }
await cleanup()

async function createUser(email, role, name) {
  const created = await admin("/auth/v1/admin/users", "POST", {
    email, password: PASSWORD, email_confirm: true, app_metadata: { crm_provisioned: "admin_fixture" },
  })
  const id = created.body.id
  psql(`insert into public.invite_password_ready (user_id) values ('${id}') on conflict do nothing`)
  psql(`update public.profiles set role='${role}', status='active', full_name='${name}' where id='${id}'`)
  if (role === "client") psql(`insert into public.clients (user_id, company_name) values ('${id}', 'Phase 14P') on conflict do nothing`)
  if (role === "developer") psql(`insert into public.employees (user_id, employee_code) values ('${id}', 'P14PREV') on conflict do nothing`)
  if (role === "admin") psql(`update public.profiles set role='admin' where id='${id}'`)
  return id
}

const ids = {
  admin: await createUser(`${marker}-admin@example.invalid`, "admin", "Phase 14P Admin"),
  client: await createUser(`${marker}-client@example.invalid`, "client", "Phase 14P Client"),
  developer: await createUser(`${marker}-developer@example.invalid`, "developer", "Phase 14P Developer"),
}
const lead = psql(`insert into public.leads (name, email, status) values ('${marker}-lead', '${marker}@example.invalid', 'new') returning id`)
const project = psql(`insert into public.projects (lead_id, name, budget, status, client_user_id, developer_user_id) values (${lead}, '${marker}-project', 1, 'in_progress', '${ids.client}', '${ids.developer}') returning id`)
psql(`select public.ensure_project_conversation(${project})`)

const browser = await chromium.launch({
  headless: true,
  args: ["--use-fake-ui-for-media-stream", "--use-fake-device-for-media-stream", "--autoplay-policy=no-user-gesture-required"],
})

async function connectProjectMeeting() {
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
  const leftoverPrejoin = hostPage.locator(".meeting-prejoin").getByRole("button", { name: /Cancel|Leave|Close/ })
  if (await leftoverPrejoin.first().isVisible().catch(() => false)) await leftoverPrejoin.first().click()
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
  const meetingId = psql(`select id from public.meetings where created_by='${ids.client}' and status in ('waiting','active') order by created_at desc limit 1`)
  return {
    hostContext, guestContext, hostPage, guestPage, meetingId,
    token: () => capturedToken,
    url: () => capturedUrl,
    clearToken: () => { capturedToken = ""; capturedUrl = "" },
  }
}

async function runScenario(name, revoke, options = {}) {
  const session = await connectProjectMeeting()
  const hostApi = createClient(API, ANON, { auth: { persistSession: false, autoRefreshToken: false } })
  await hostApi.auth.signInWithPassword({ email: `${marker}-client@example.invalid`, password: PASSWORD })
  const guestApi = createClient(API, ANON, { auth: { persistSession: false, autoRefreshToken: false } })
  await guestApi.auth.signInWithPassword({ email: `${marker}-developer@example.invalid`, password: PASSWORD })
  const before = await mediaState(session.guestPage)
  const issuedAt = Date.now()
  await revoke(session, hostApi, guestApi)
  const immediate = await reuseToken(session.guestPage, session.token(), session.url())
  reconcile()
  const disconnected = await waitDisconnected(session.guestPage)
  const after = await mediaState(session.guestPage)
  const metadata = await guestApi.rpc("get_meeting", { p_meeting_id: session.meetingId })
  const replacement = await guestApi.functions.invoke("issue-meeting-token", { body: { meetingId: session.meetingId } })
  await session.guestPage.waitForTimeout(8000)
  const mid = await reuseAndReconcile(session.guestPage, session.token(), session.url())
  let near = null
  if (options.nearExpiration) {
    const remaining = Math.max(0, 50000 - (Date.now() - issuedAt))
    await session.guestPage.waitForTimeout(remaining)
    near = await reuseAndReconcile(session.guestPage, session.token(), session.url())
  }
  const pending = psql(`select count(*) from public.meeting_media_commands where meeting_id='${session.meetingId}' and status in ('requested','pending','failed')`)
  const result = {
    connectedBefore: before.liveVideo || before.liveAudio,
    metadataDenied: Boolean(metadata.error),
    replacementDenied: Boolean(replacement.error) || !replacement.data?.token,
    disconnected: disconnected.disconnected,
    revocationMs: disconnected.ms,
    audioVideoStopped: !after.liveVideo,
    immediateReuseConnected: immediate.connected,
    immediateReusePublished: immediate.published,
    midLifetimeReuseConnected: mid.connected,
    midLifetimeStayedAfterReconcile: mid.stayedAfterReconcile,
    nearExpirationReuseConnected: near ? near.connected : null,
    nearExpirationStayedAfterReconcile: near ? near.stayedAfterReconcile : null,
    pendingCommands: pending,
  }
  session.clearToken()
  await session.hostContext.close()
  await session.guestContext.close()
  psql(`update public.meetings set status='completed', ended_at=timezone('utc', now()) where created_by='${ids.client}' and status in ('waiting','active','scheduled')`)
  reconcile()
  evidence.scenarios[name] = result
  return result
}

function closeFixtureMeetings() {
  psql(`update public.meetings set status='completed', ended_at=timezone('utc', now()) where created_by='${ids.client}' and status in ('waiting','active','scheduled')`)
  psql(`update public.call_sessions set status='ended', ended_at=timezone('utc', now()) where (caller_id='${ids.client}' or callee_id='${ids.client}' or caller_id='${ids.developer}' or callee_id='${ids.developer}') and status in ('ringing','accepted')`)
  reconcile()
}

try {
  await runScenario("participant_removal", async (session, hostApi) => {
    await hostApi.rpc("remove_meeting_participant", { p_meeting_id: session.meetingId, p_user_id: ids.developer })
  }, { nearExpiration: true })

  await runScenario("account_deactivation", async () => {
    psql(`update public.profiles set status='inactive' where id='${ids.developer}'`)
  })
  psql(`update public.profiles set status='active' where id='${ids.developer}'`)

  await runScenario("project_relationship_removal", async (_session, _hostApi) => {
    const adminApi = createClient(API, ANON, { auth: { persistSession: false, autoRefreshToken: false } })
    await adminApi.auth.signInWithPassword({ email: `${marker}-admin@example.invalid`, password: PASSWORD })
    await adminApi.rpc("revoke_project_access", {
      target_project_id: String(project),
      target_user_id: ids.developer,
      remove_assignment: true,
    })
  })
  psql(`update public.projects set developer_user_id='${ids.developer}' where id=${project}`)

  const groupHostApi = createClient(API, ANON, { auth: { persistSession: false, autoRefreshToken: false } })
  await groupHostApi.auth.signInWithPassword({ email: `${marker}-client@example.invalid`, password: PASSWORD })
  const group = await groupHostApi.rpc("create_group_conversation", {
    p_title: "Phase 14P revoke group",
    p_description: "fixture",
    p_member_ids: [ids.developer],
  })
  evidence.groupCreated = !group.error
  evidence.scenarios.group_membership_removal = { skipped: false }
  if (!group.error) {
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
    const started = await groupHostApi.rpc("start_conversation_meeting", {
      p_conversation_id: group.data,
      p_media_mode: "video",
      p_waiting_room: false,
    })
    if (started.error) throw new Error("group meeting start failed")
    await login(hostPage, "client", `${marker}-client@example.invalid`)
    await login(guestPage, "developer", `${marker}-developer@example.invalid`)
    await hostPage.goto(`${ORIGIN}/portal/messages`)
    await guestPage.goto(`${ORIGIN}/work/messages`)
    await hostPage.getByRole("button", { name: /Phase 14P revoke group/i }).click({ timeout: 20000 })
    await guestPage.getByRole("button", { name: /Phase 14P revoke group/i }).click({ timeout: 20000 })
    await hostPage.getByRole("button", { name: "Join meeting" }).click()
    await hostPage.locator(".meeting-prejoin").getByRole("button", { name: "Join meeting" }).click({ timeout: 15000 })
    await guestPage.getByRole("button", { name: "Join meeting" }).click()
    await guestPage.locator(".meeting-prejoin").getByRole("button", { name: "Join meeting" }).click({ timeout: 15000 })
    await guestPage.locator(".meeting-stage").waitFor({ timeout: 20000 })
    await guestPage.locator(".meeting-stage [role='status']").filter({ hasText: /Connected/ }).waitFor({ timeout: 20000 })
    const meetingId = psql(`select id from public.meetings where conversation_id='${group.data}' and status in ('waiting','active')`)
    await groupHostApi.rpc("remove_group_member", { p_conversation_id: group.data, p_user_id: ids.developer })
    const immediate = await reuseToken(guestPage, capturedToken, capturedUrl)
    reconcile()
    const disconnected = await waitDisconnected(guestPage)
    const guestApi = createClient(API, ANON, { auth: { persistSession: false, autoRefreshToken: false } })
    await guestApi.auth.signInWithPassword({ email: `${marker}-developer@example.invalid`, password: PASSWORD })
    const replacement = await guestApi.functions.invoke("issue-meeting-token", { body: { meetingId } })
    evidence.scenarios.group_membership_removal = {
      disconnected: disconnected.disconnected,
      revocationMs: disconnected.ms,
      replacementDenied: Boolean(replacement.error) || !replacement.data?.token,
      immediateReuseConnected: immediate.connected,
    }
    capturedToken = ""
    capturedUrl = ""
    await hostContext.close()
    await guestContext.close()
    closeFixtureMeetings()
  }

  const directHost = createClient(API, ANON, { auth: { persistSession: false, autoRefreshToken: false } })
  await directHost.auth.signInWithPassword({ email: `${marker}-client@example.invalid`, password: PASSWORD })
  const opened = await directHost.rpc("open_direct_conversation", { p_other: ids.developer })
  evidence.directOpened = !opened.error
  if (!opened.error) {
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
    await hostPage.getByRole("button", { name: /Phase 14P Developer/i }).click({ timeout: 15000 })
    await guestPage.getByRole("button", { name: /Phase 14P Client/i }).click({ timeout: 15000 })
    await hostPage.getByRole("button", { name: "Video call" }).click()
    await guestPage.getByRole("dialog", { name: /incoming video call/i }).waitFor({ timeout: 15000 })
    await guestPage.getByRole("button", { name: "Accept", exact: true }).click()
    await hostPage.locator(".meeting-prejoin").getByRole("button", { name: "Join meeting" }).click({ timeout: 15000 })
    await guestPage.locator(".meeting-prejoin").getByRole("button", { name: "Join meeting" }).click({ timeout: 15000 })
    await guestPage.locator(".meeting-stage").waitFor({ timeout: 20000 })
    await guestPage.locator(".meeting-stage [role='status']").filter({ hasText: /Connected/ }).waitFor({ timeout: 20000 })
    const meetingId = psql(`select id from public.meetings where kind='direct_call' and created_by='${ids.client}' and status in ('waiting','active') order by created_at desc limit 1`)
    const adminApi = createClient(API, ANON, { auth: { persistSession: false, autoRefreshToken: false } })
    await adminApi.auth.signInWithPassword({ email: `${marker}-admin@example.invalid`, password: PASSWORD })
    await adminApi.rpc("revoke_project_access", {
      target_project_id: String(project),
      target_user_id: ids.developer,
      remove_assignment: true,
    })
    psql(`update public.projects set developer_user_id=null where id=${project}`)
    const immediate = await reuseToken(guestPage, capturedToken, capturedUrl)
    reconcile()
    const disconnected = await waitDisconnected(guestPage)
    const guestApi = createClient(API, ANON, { auth: { persistSession: false, autoRefreshToken: false } })
    await guestApi.auth.signInWithPassword({ email: `${marker}-developer@example.invalid`, password: PASSWORD })
    const replacement = await guestApi.functions.invoke("issue-meeting-token", { body: { meetingId } })
    evidence.scenarios.direct_relationship_revocation = {
      disconnected: disconnected.disconnected,
      revocationMs: disconnected.ms,
      replacementDenied: Boolean(replacement.error) || !replacement.data?.token,
      immediateReuseConnected: immediate.connected,
    }
    capturedToken = ""
    capturedUrl = ""
    await hostContext.close()
    await guestContext.close()
    closeFixtureMeetings()
    psql(`update public.projects set developer_user_id='${ids.developer}' where id=${project}`)
  }

  await runScenario("meeting_termination", async (session, hostApi) => {
    await hostApi.rpc("end_meeting_for_everyone", { p_meeting_id: session.meetingId })
  })

  const start = new Date(Date.now() + 3600_000).toISOString()
  const end = new Date(Date.now() + 7200_000).toISOString()
  const hostApi = createClient(API, ANON, { auth: { persistSession: false, autoRefreshToken: false } })
  await hostApi.auth.signInWithPassword({ email: `${marker}-client@example.invalid`, password: PASSWORD })
  const conversationId = psql(`select id from public.conversations where project_id=${project}`)
  const scheduled = await hostApi.rpc("schedule_meeting", {
    p_conversation_id: conversationId,
    p_title: "Phase 14P fixture",
    p_agenda: "Disposable agenda",
    p_start: start,
    p_end: end,
    p_time_zone: "UTC",
    p_waiting_room: true,
    p_invitee_ids: [ids.developer],
  })
  if (!scheduled.error && scheduled.data?.id) {
    const cancelled = await hostApi.rpc("cancel_meeting", { p_meeting_id: scheduled.data.id })
    const guestApi = createClient(API, ANON, { auth: { persistSession: false, autoRefreshToken: false } })
    await guestApi.auth.signInWithPassword({ email: `${marker}-developer@example.invalid`, password: PASSWORD })
    const join = await guestApi.rpc("join_meeting", { p_meeting_id: scheduled.data.id })
    const token = await guestApi.functions.invoke("issue-meeting-token", { body: { meetingId: scheduled.data.id } })
    evidence.scenarios.meeting_cancellation = {
      cancelled: !cancelled.error,
      joinDenied: Boolean(join.error),
      tokenDenied: Boolean(token.error) || !token.data?.token,
    }
  }

  const recoveryMeeting = await hostApi.rpc("start_conversation_meeting", {
    p_conversation_id: conversationId,
    p_media_mode: "video",
    p_waiting_room: false,
  })
  const recoveryId = recoveryMeeting.data?.id
  spawnSync("docker", ["stop", "freelance-crm-livekit-local"], { encoding: "utf8" })
  await hostApi.rpc("end_meeting_for_everyone", { p_meeting_id: recoveryId })
  const failedRun = reconcile()
  const failedCount = psql(`select count(*) from public.meeting_media_commands where meeting_id='${recoveryId}' and status='failed'`)
  const pendingCount = psql(`select count(*) from public.meeting_media_commands where meeting_id='${recoveryId}' and status in ('requested','pending','failed')`)
  spawnSync("docker", ["start", "freelance-crm-livekit-local"], { encoding: "utf8" })
  let healthy = false
  for (let i = 0; i < 20; i += 1) {
    const health = spawnSync("curl", ["-s", "-o", "/dev/null", "-w", "%{http_code}", "http://127.0.0.1:7880/"], { encoding: "utf8" })
    if (health.stdout === "200") {
      healthy = true
      break
    }
    spawnSync("sleep", ["1"])
  }
  const retry = reconcile()
  const remaining = psql(`select count(*) from public.meeting_media_commands where meeting_id='${recoveryId}' and status in ('requested','pending','failed')`)
  const confirmed = psql(`select count(*) from public.meeting_media_commands where meeting_id='${recoveryId}' and status='confirmed'`)
  const duplicate = reconcile()
  evidence.mediaAdminRecovery = {
    livekitStopped: true,
    failedDuringOutage: failedCount,
    pendingDuringOutage: pendingCount,
    firstExit: failedRun.status,
    healthyAfterRestart: healthy,
    retryExit: retry.status,
    remainingAfterRetry: remaining,
    confirmedAfterRetry: confirmed,
    duplicateExit: duplicate.status,
  }
} catch (error) {
  evidence.error = String(error?.message || error)
} finally {
  await browser.close()
  await cleanup()
}

evidence.originalUsers = psql("select count(*) from auth.users")
evidence.originalMeetings = psql("select count(*) from public.meetings")
console.log(JSON.stringify(evidence, null, 2))

function scenarioOk(row) {
  if (!row) return false
  if (row.cancelled !== undefined) return row.cancelled && row.joinDenied && row.tokenDenied
  return row.disconnected && row.replacementDenied && row.immediateReuseConnected !== true && row.midLifetimeStayedAfterReconcile !== true && row.nearExpirationStayedAfterReconcile !== true
}

const required = [
  "participant_removal",
  "account_deactivation",
  "project_relationship_removal",
  "group_membership_removal",
  "direct_relationship_revocation",
  "meeting_termination",
  "meeting_cancellation",
]
const failed = required.filter((name) => !scenarioOk(evidence.scenarios[name]))
const recoveryOk = evidence.mediaAdminRecovery
  && Number(evidence.mediaAdminRecovery.pendingDuringOutage || 0) >= 1
  && evidence.mediaAdminRecovery.healthyAfterRestart
  && evidence.mediaAdminRecovery.remainingAfterRetry === "0"
  && evidence.originalUsers === "8"
process.exit(failed.length || evidence.error || !recoveryOk ? 1 : 0)
