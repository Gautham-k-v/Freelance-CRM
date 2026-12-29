#!/usr/bin/env node
/**
 * Phase 15A notification UI and accessibility checks for four roles.
 * Uses disposable example.invalid accounts. Does not print emails or secrets.
 */
import { chromium } from "playwright"
import { randomBytes } from "node:crypto"
import { execFileSync } from "node:child_process"
import { readFileSync } from "node:fs"
import { resolve } from "node:path"

const APP = resolve(new URL("../..", import.meta.url).pathname)
const API = "http://127.0.0.1:54321"
const ORIGIN = "http://127.0.0.1:5173"

function envValue(file, key) {
  for (const line of readFileSync(resolve(APP, file), "utf8").split(/\r?\n/)) {
    if (line.startsWith(`${key}=`)) return line.slice(key.length + 1).trim()
  }
  throw new Error(`missing ${key}`)
}

const SERVICE = envValue("supabase/functions/.env.local", "SUPABASE_SERVICE_ROLE_KEY")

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
    body: body === undefined ? undefined : JSON.stringify(body),
  })
  return { status: response.status, body: await response.json().catch(() => null) }
}

function fail(message) {
  throw new Error(message)
}

const suffix = randomBytes(3).toString("hex")
const password = `P15AUi-${randomBytes(5).toString("hex")}9`
const users = {}

async function createUser(role) {
  const email = `phase15aui-${role}-${suffix}@example.invalid`
  const created = await call(
    "POST",
    `${API}/auth/v1/admin/users`,
    { apikey: SERVICE, Authorization: `Bearer ${SERVICE}`, "Content-Type": "application/json" },
    {
      email,
      password,
      email_confirm: true,
      user_metadata: { full_name: `Phase 15A UI ${role}` },
      app_metadata: { crm_provisioned: "admin_fixture" },
    },
  )
  if (created.status >= 300 || !created.body?.id) fail(`fixture ${role} was not created`)
  const id = created.body.id
  psql(`insert into public.invite_password_ready(user_id) values ('${id}') on conflict do nothing;`)
  psql(`update public.profiles set role='${role}', status='active', full_name='Phase 15A UI ${role}', email='${email}' where id='${id}';`)
  if (role === "client") psql(`insert into public.clients(user_id) values ('${id}') on conflict do nothing;`)
  if (role === "developer") psql(`insert into public.employees(user_id, employee_code) values ('${id}', 'P15U-${id.slice(0, 8).toUpperCase()}') on conflict do nothing;`)
  if (role === "employer") psql(`insert into public.employers(user_id) values ('${id}') on conflict do nothing;`)
  users[role] = { id, email }
}

async function cleanup() {
  for (const user of Object.values(users)) {
    psql(`delete from public.email_outbox where recipient_user_id='${user.id}';`)
    psql(`delete from public.notification_email_status where notification_id in (select id from public.notifications where recipient_user_id='${user.id}');`)
    psql(`delete from public.notifications where recipient_user_id='${user.id}';`)
    psql(`delete from public.notification_preferences where user_id='${user.id}';`)
    psql(`delete from public.employees where user_id='${user.id}';`)
    psql(`delete from public.clients where user_id='${user.id}';`)
    psql(`delete from public.employers where user_id='${user.id}';`)
    psql(`delete from public.invite_password_ready where user_id='${user.id}';`)
    psql(`delete from public.account_lifecycle_audit where target_user_id='${user.id}' or actor_user_id='${user.id}';`)
    await call("DELETE", `${API}/auth/v1/admin/users/${user.id}`, {
      apikey: SERVICE,
      Authorization: `Bearer ${SERVICE}`,
    })
    psql(`delete from auth.users where id='${user.id}';`)
    psql(`delete from public.profiles where id='${user.id}' and id not in (select id from auth.users);`)
  }
}

const routes = {
  admin: { login: "/login/admin", notices: "/notifications", prefs: "/settings" },
  client: { login: "/login/client", notices: "/portal/notifications", prefs: "/settings" },
  developer: { login: "/login/developer", notices: "/work/notifications", prefs: "/settings" },
  employer: { login: "/login/employer", notices: "/company/notifications", prefs: "/company/security" },
}

async function inspect(page, role, viewport) {
  await page.setViewportSize(viewport)
  await page.goto(`${ORIGIN}${routes[role].notices}`, { waitUntil: "networkidle" })
  const bell = page.getByRole("link", { name: /Notifications\./ })
  await bell.waitFor()
  const unnamed = await page.locator("button, a, input, select").evaluateAll((nodes) =>
    nodes.filter((node) => {
      const name = (node.getAttribute("aria-label") || node.textContent || node.getAttribute("id") || "").trim()
      return !name && node.tagName !== "INPUT"
    }).length,
  )
  if (unnamed > 0) fail(`${role} has unnamed controls`)
  await page.getByRole("heading", { name: "Activity" }).waitFor()
  await page.getByLabel("Read state").waitFor()
  await page.getByLabel("Category").waitFor()
  const markAll = page.getByRole("button", { name: "Mark all activity read" })
  await markAll.waitFor()
  const overflow = await page.evaluate(() => {
    const doc = document.documentElement
    return {
      pageOverflow: doc.scrollWidth > doc.clientWidth + 1,
      clipped: [...document.querySelectorAll(".notice-list, .card, .section-toolbar")].some((node) => node.scrollWidth > node.clientWidth + 2),
    }
  })
  if (overflow.pageOverflow) fail(`${role} ${viewport.width}px page overflow`)
  await page.keyboard.press("Tab")
  const focused = await page.evaluate(() => document.activeElement && document.activeElement.tagName)
  if (!focused) fail(`${role} keyboard focus did not move`)
  if (await page.getByRole("button", { name: "Mark read" }).count()) {
    await page.getByRole("button", { name: "Mark read" }).first().click()
  }
  if (await markAll.isEnabled()) await markAll.click()
  await page.goto(`${ORIGIN}${routes[role].prefs}`, { waitUntil: "networkidle" })
  await page.getByRole("heading", { name: "Notification preferences" }).waitFor()
  if (role === "admin") {
    await page.getByRole("heading", { name: "Notification email delivery" }).waitFor()
  }
}

const results = { roles: {}, viewports: ["1280x800", "390x844"] }

try {
  for (const role of ["admin", "client", "developer", "employer"]) {
    await createUser(role)
    psql(`select public.create_notification('${users[role].id}'::uuid, null, 'task.assigned', null, 'tasks', 'ui${role}', 'Phase 15A UI ${role}', 'Disposable UI notice.', '${routes[role].notices}', 'phase15a:ui:${suffix}:${role}');`)
  }
  const browser = await chromium.launch({ headless: true })
  for (const role of ["admin", "client", "developer", "employer"]) {
    const page = await browser.newPage()
    await page.goto(`${ORIGIN}${routes[role].login}`, { waitUntil: "networkidle" })
    await page.locator("#login-email").fill(users[role].email)
    await page.locator("#login-password").fill(password)
    await page.getByRole("button", { name: "Sign in" }).click()
    await page.getByRole("link", { name: /Notifications\./ }).waitFor({ timeout: 15000 })
    await inspect(page, role, { width: 1280, height: 800 })
    await inspect(page, role, { width: 390, height: 844 })
    results.roles[role] = { populated: true, keyboard: true, prefs: true }
    await page.close()
  }
  await browser.close()
} catch (error) {
  await cleanup()
  throw error
}

await cleanup()
if (psql("select count(*) from auth.users;") !== "8") fail("auth users were not restored")
if (psql("select count(*) from public.notifications;") !== "6") fail("notifications were not restored")
console.log(JSON.stringify({ ok: true, results, screen_reader: "Manual VoiceOver pass was not run in this phase." }))
