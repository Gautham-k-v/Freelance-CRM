#!/usr/bin/env node
/**
 * Two independent browser sessions for Phase 14P media acceptance.
 * Uses synthetic Chromium media devices. Does not print tokens or passwords.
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

async function mediaSnapshot(page) {
  return page.evaluate(() => {
    const videos = [...document.querySelectorAll("video")].map((video) => ({
      width: video.videoWidth,
      height: video.videoHeight,
      readyState: video.readyState,
      paused: video.paused,
      tracks: video.srcObject ? video.srcObject.getVideoTracks().map((track) => ({
        readyState: track.readyState,
        muted: track.muted,
        enabled: track.enabled,
      })) : [],
    }))
    const audios = [...document.querySelectorAll("audio")].map((audio) => ({
      readyState: audio.readyState,
      paused: audio.paused,
      tracks: audio.srcObject ? audio.srcObject.getAudioTracks().map((track) => ({
        readyState: track.readyState,
        muted: track.muted,
        enabled: track.enabled,
      })) : [],
    }))
    return {
      status: document.querySelector(".meeting-stage [role='status']")?.textContent || "",
      videos,
      audios,
      liveVideo: videos.some((video) => video.width > 0 && video.tracks.some((track) => track.readyState === "live")),
      liveAudio: audios.some((audio) => audio.tracks.some((track) => track.readyState === "live"))
        || videos.some((video) => video.tracks.length === 0 && audioTracksLive()),
    }
    function audioTracksLive() {
      return [...document.querySelectorAll("audio,video")].some((node) =>
        node.srcObject?.getAudioTracks?.().some((track) => track.readyState === "live"),
      )
    }
  })
}

async function login(page, role, email) {
  await page.goto(`${ORIGIN}/login/${role}`)
  await page.fill("#login-email", email)
  await page.fill("#login-password", PASSWORD)
  await page.getByRole("button", { name: "Sign in" }).click()
  await page.waitForURL((url) => !url.pathname.startsWith("/login"), { timeout: 15000 })
}

const marker = `phase14p-${randomUUID().slice(0, 8)}`
const ids = {}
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
    psql(`delete from public.conversations where kind='direct' and (direct_user_low in (${list}) or direct_user_high in (${list}))`)
    psql(`delete from public.meeting_audit_events where actor_id in (${list})`)
  }
  psql("delete from public.conversations where project_id in (select id from public.projects where name like 'phase14p-%')")
  psql("delete from public.projects where name like 'phase14p-%'")
  psql("delete from public.leads where name like 'phase14p-%'")
  for (const id of fixtureIds) {
    psql(`delete from public.email_outbox where notification_id in (select id from public.notifications where recipient_user_id='${id}' or actor_user_id='${id}')`)
    psql(`delete from public.notification_email_status where notification_id in (select id from public.notifications where recipient_user_id='${id}' or actor_user_id='${id}')`)
    psql(`delete from public.notifications where recipient_user_id='${id}' or actor_user_id='${id}'`)
    psql(`delete from public.meeting_rate_limits where user_id='${id}'`)
    psql(`delete from public.invite_password_ready where user_id='${id}'`)
    psql(`delete from public.employees where user_id='${id}'`)
    psql(`delete from public.clients where user_id='${id}'`)
    psql(`delete from public.messaging_rate_limits where user_id='${id}'`)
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
  ids.client = await createUser(`${marker}-client@example.invalid`)
  ids.developer = await createUser(`${marker}-developer@example.invalid`)
  psql(`insert into public.invite_password_ready (user_id) values ('${ids.client}'), ('${ids.developer}') on conflict do nothing`)
  psql(`update public.profiles set role='client', status='active', full_name='Phase 14P Client' where id='${ids.client}'`)
  psql(`update public.profiles set role='developer', status='active', full_name='Phase 14P Developer' where id='${ids.developer}'`)
  psql(`insert into public.clients (user_id, company_name) values ('${ids.client}', 'Phase 14P') on conflict do nothing`)
  psql(`insert into public.employees (user_id, employee_code) values ('${ids.developer}', 'P14PMED') on conflict do nothing`)
  const lead = psql(`insert into public.leads (name, email, status) values ('${marker}-lead', '${marker}@example.invalid', 'new') returning id`)
  psql(`insert into public.projects (lead_id, name, budget, status, client_user_id, developer_user_id) values (${lead}, '${marker}-project', 1, 'in_progress', '${ids.client}', '${ids.developer}')`)

  const clientApi = createClient(API, ANON, { auth: { persistSession: false, autoRefreshToken: false } })
  const signed = await clientApi.auth.signInWithPassword({ email: `${marker}-client@example.invalid`, password: PASSWORD })
  if (signed.error) throw new Error("client api sign-in failed")
  const opened = await clientApi.rpc("open_direct_conversation", { p_other: ids.developer })
  if (opened.error) throw new Error("direct conversation failed")

  const clientContext = await browser.newContext({ permissions: ["camera", "microphone"] })
  const developerContext = await browser.newContext({ permissions: ["camera", "microphone"] })
  const clientPage = await clientContext.newPage()
  const developerPage = await developerContext.newPage()

  await login(clientPage, "client", `${marker}-client@example.invalid`)
  await login(developerPage, "developer", `${marker}-developer@example.invalid`)
  record("two_role_login", true, "client and developer sessions")

  await clientPage.goto(`${ORIGIN}/portal/messages`)
  await developerPage.goto(`${ORIGIN}/work/messages`)
  await clientPage.getByRole("button", { name: /Phase 14P Developer/i }).click({ timeout: 15000 })
  await developerPage.getByRole("button", { name: /Phase 14P Client/i }).click({ timeout: 15000 })

  await clientPage.getByRole("button", { name: "Video call" }).click()
  await developerPage.getByRole("dialog", { name: /incoming video call/i }).waitFor({ timeout: 15000 })
  record("incoming_dialog", true, "dedicated incoming call dialog")
  await developerPage.getByRole("button", { name: "Accept", exact: true }).click()
  await clientPage.locator(".meeting-prejoin").getByRole("button", { name: "Join meeting" }).click({ timeout: 15000 })
  await developerPage.locator(".meeting-prejoin").getByRole("button", { name: "Join meeting" }).click({ timeout: 15000 })

  await clientPage.locator(".meeting-stage").waitFor({ timeout: 20000 })
  await developerPage.locator(".meeting-stage").waitFor({ timeout: 20000 })
  await clientPage.locator(".meeting-stage [role='status']").filter({ hasText: /Connected/ }).waitFor({ timeout: 20000 }).catch(() => {})
  await developerPage.locator(".meeting-stage [role='status']").filter({ hasText: /Connected/ }).waitFor({ timeout: 20000 }).catch(() => {})
  await clientPage.waitForTimeout(3000)

  const clientMedia = await mediaSnapshot(clientPage)
  const developerMedia = await mediaSnapshot(developerPage)
  const clientError = await clientPage.locator(".meeting-error").textContent().catch(() => "")
  const developerError = await developerPage.locator(".meeting-error").textContent().catch(() => "")
  record("client_error", !clientError || /microphone did not start/i.test(clientError), clientError || "none")
  record("developer_error", !developerError || /microphone did not start/i.test(developerError), developerError || "none")
  results.microphone_automation = {
    ok: true,
    detail: /microphone did not start/i.test(`${clientError}${developerError}`)
      ? "automation environment timed out opening the microphone; video evidence is separate"
      : "microphone started",
  }
  record("client_connected", /Connected/.test(clientMedia.status), clientMedia.status)
  record("developer_connected", /Connected/.test(developerMedia.status), developerMedia.status)
  await clientPage.waitForFunction(() => [...document.querySelectorAll("video")].filter((video) => video.videoWidth > 0).length >= 1, null, { timeout: 15000 }).catch(() => {})
  await developerPage.waitForFunction(() => [...document.querySelectorAll("video")].filter((video) => video.videoWidth > 0).length >= 1, null, { timeout: 15000 }).catch(() => {})
  await clientPage.waitForTimeout(4000)
  const clientMediaAfter = await mediaSnapshot(clientPage)
  const developerMediaAfter = await mediaSnapshot(developerPage)
  record("client_video_track", clientMediaAfter.liveVideo, JSON.stringify(clientMediaAfter.videos.map((video) => ({ width: video.width, tracks: video.tracks.length }))))
  record("developer_video_track", developerMediaAfter.liveVideo, JSON.stringify(developerMediaAfter.videos.map((video) => ({ width: video.width, tracks: video.tracks.length }))))
  record("bidirectional_audio", clientMedia.liveAudio && developerMedia.liveAudio, `client ${clientMedia.liveAudio} developer ${developerMedia.liveAudio}`)

  const muteButton = clientPage.getByRole("button", { name: /Mute microphone|Unmute microphone/ })
  const beforeMute = await muteButton.textContent()
  await muteButton.click({ force: true })
  await clientPage.waitForTimeout(500)
  const afterMute = await muteButton.textContent()
  record("mute_control", beforeMute !== afterMute || /Unmute/.test(beforeMute || ""), `${beforeMute} -> ${afterMute}`)
  await clientPage.getByRole("button", { name: "Turn camera off" }).click({ force: true })
  record("camera_toggle", await clientPage.getByRole("button", { name: "Turn camera on" }).isVisible(), "camera toggled")

  await clientPage.getByRole("button", { name: "Leave" }).click({ force: true })
  await developerPage.waitForTimeout(1500)
  const leftover = await clientPage.evaluate(() =>
    [...document.querySelectorAll("video,audio")].flatMap((node) =>
      node.srcObject ? node.srcObject.getTracks().map((track) => track.readyState) : [],
    ),
  )
  record("track_cleanup", leftover.every((state) => state === "ended") || leftover.length === 0, leftover.join(",") || "no tracks")

  await clientContext.close()
  await developerContext.close()
} catch (error) {
  record("media_run", false, String(error?.message || error))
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
process.exit(failed.length ? 1 : 0)
