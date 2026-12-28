#!/usr/bin/env node
/**
 * Two-session screen-share acceptance using headed Chromium capture.
 * Does not print tokens, identities, or secrets.
 */
import { chromium } from "playwright"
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
    psql(`delete from public.meeting_audit_events where actor_id in (${list})`)
  }
  psql("delete from public.email_outbox where notification_id in (select id from public.notifications where project_id in (select id from public.projects where name like 'phase14p-%'))")
  psql("delete from public.notification_email_status where notification_id in (select id from public.notifications where project_id in (select id from public.projects where name like 'phase14p-%'))")
  psql("delete from public.notifications where project_id in (select id from public.projects where name like 'phase14p-%')")
  psql("delete from public.conversations where project_id in (select id from public.projects where name like 'phase14p-%')")
  psql("delete from public.projects where name like 'phase14p-%'")
  psql("delete from public.leads where name like 'phase14p-%'")
  for (const id of ids) {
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

async function shareSnapshot(page) {
  return page.evaluate(() => {
    const videos = [...document.querySelectorAll(".meeting-share-video, video")].map((video) => ({
      share: video.classList.contains("meeting-share-video"),
      width: video.videoWidth,
      height: video.videoHeight,
      tracks: video.srcObject ? video.srcObject.getVideoTracks().map((track) => ({
        readyState: track.readyState,
        labelPresent: Boolean(track.label),
      })) : [],
    }))
    return {
      sharingButton: [...document.querySelectorAll("button")].some((button) => button.textContent === "Stop sharing"),
      shareVideos: videos.filter((video) => video.share && video.width > 0 && video.tracks.some((track) => track.readyState === "live")),
    }
  })
}

const marker = `phase14p-${randomUUID().slice(0, 8)}`
const evidence = { headed: true, syntheticCamera: true }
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
psql(`insert into public.employees (user_id, employee_code) values ('${developerId}', 'P14PSHR') on conflict do nothing`)
const lead = psql(`insert into public.leads (name, email, status) values ('${marker}-lead', '${marker}@example.invalid', 'new') returning id`)
const project = psql(`insert into public.projects (lead_id, name, budget, status, client_user_id, developer_user_id) values (${lead}, '${marker}-project', 1, 'in_progress', '${clientId}', '${developerId}') returning id`)
psql(`select public.ensure_project_conversation(${project})`)

const browser = await chromium.launch({
  headless: false,
  args: [
    "--use-fake-ui-for-media-stream",
    "--use-fake-device-for-media-stream",
    "--enable-usermedia-screen-capturing",
    "--allow-http-screen-capture",
    "--auto-select-desktop-capture-source=Entire screen",
    "--autoplay-policy=no-user-gesture-required",
  ],
})

try {
  const hostPage = await (await browser.newContext({ permissions: ["camera", "microphone"] })).newPage()
  const guestPage = await (await browser.newContext({ permissions: ["camera", "microphone"] })).newPage()
  await login(hostPage, "client", `${marker}-client@example.invalid`)
  await login(guestPage, "developer", `${marker}-developer@example.invalid`)
  await hostPage.goto(`${ORIGIN}/portal/messages`)
  await guestPage.goto(`${ORIGIN}/work/messages`)
  await hostPage.getByRole("button", { name: new RegExp(marker) }).click()
  await guestPage.getByRole("button", { name: new RegExp(marker) }).click()
  await hostPage.getByRole("button", { name: "Start meeting" }).click()
  await hostPage.locator(".meeting-prejoin").getByRole("button", { name: "Join meeting" }).click({ timeout: 15000 })
  await hostPage.locator(".meeting-stage").waitFor({ timeout: 20000 })
  await guestPage.getByRole("button", { name: "Join meeting" }).click()
  await guestPage.getByText("Waiting for admission").waitFor({ timeout: 15000 })
  const admit = hostPage.locator(".meeting-stage").getByRole("button", { name: "Admit" })
  await admit.waitFor({ timeout: 15000 })
  await admit.click()
  await guestPage.getByText("Waiting for admission").waitFor({ state: "hidden", timeout: 15000 })
  await guestPage.getByRole("button", { name: "Join meeting" }).click()
  await guestPage.locator(".meeting-prejoin").getByRole("button", { name: "Join meeting" }).click({ timeout: 15000 })
  await guestPage.locator(".meeting-stage").waitFor({ timeout: 20000 })
  await hostPage.locator(".meeting-stage [role='status']").filter({ hasText: /Connected/ }).waitFor({ timeout: 20000 })
  await guestPage.locator(".meeting-stage [role='status']").filter({ hasText: /Connected/ }).waitFor({ timeout: 20000 })
  await hostPage.getByRole("button", { name: "Share screen" }).click()
  await hostPage.locator(".meeting-controls").getByRole("button", { name: "Stop sharing" }).waitFor({ timeout: 15000 })
  await guestPage.waitForTimeout(3000)
  const hostShare = await shareSnapshot(hostPage)
  const guestShare = await shareSnapshot(guestPage)
  evidence.hostSharing = hostShare.sharingButton
  evidence.guestReceivedShare = guestShare.shareVideos.length > 0
  evidence.guestShareFrames = guestShare.shareVideos.map((video) => ({ width: video.width, height: video.height }))
  await hostPage.locator(".meeting-controls").getByRole("button", { name: "Stop sharing" }).click()
  await hostPage.getByRole("button", { name: "Share screen" }).waitFor({ timeout: 10000 })
  await guestPage.waitForTimeout(1500)
  const guestAfter = await shareSnapshot(guestPage)
  evidence.shareStopped = guestAfter.shareVideos.length === 0
} catch (error) {
  evidence.error = String(error?.message || error)
} finally {
  await browser.close()
  await cleanup()
}

evidence.originalUsers = psql("select count(*) from auth.users")
console.log(JSON.stringify(evidence, null, 2))
process.exit(evidence.hostSharing && evidence.guestReceivedShare && evidence.shareStopped && evidence.originalUsers === "8" ? 0 : 1)
