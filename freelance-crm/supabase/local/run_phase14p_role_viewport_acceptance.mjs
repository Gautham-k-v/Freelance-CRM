#!/usr/bin/env node
/**
 * Four-role meeting entry and viewport checks.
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
const SHOTS = `${APP}/supabase/local/phase14p-screens`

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

const marker = `phase14p-${randomUUID().slice(0, 8)}`
const results = {}
function record(name, ok, detail) {
  results[name] = { ok: Boolean(ok), detail }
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
    psql(`delete from public.employers where user_id='${id}'`)
    psql(`delete from public.clients where user_id='${id}'`)
    psql(`delete from public.account_lifecycle_audit where target_user_id='${id}' or actor_user_id='${id}'`)
    await admin(`/auth/v1/admin/users/${id}`, "DELETE")
  }
}

const routes = {
  admin: "/messages",
  developer: "/work/messages",
  client: "/portal/messages",
  employer: "/company/messages",
}

mkdirSync(SHOTS, { recursive: true })
const browser = await chromium.launch({ headless: true })
try {
  await cleanup()
  const ids = {}
  for (const role of ["admin", "developer", "client", "employer"]) {
    ids[role] = await createUser(`${marker}-${role}@example.invalid`)
    psql(`insert into public.invite_password_ready (user_id) values ('${ids[role]}') on conflict do nothing`)
    psql(`update public.profiles set role='${role}', status='active', full_name='Phase 14P ${role}' where id='${ids[role]}'`)
  }
  psql(`insert into public.clients (user_id, company_name) values ('${ids.client}', 'Phase 14P') on conflict do nothing`)
  psql(`insert into public.employees (user_id, employee_code) values ('${ids.developer}', 'P14PROLE') on conflict do nothing`)
  psql(`insert into public.employers (user_id, company_name) values ('${ids.employer}', 'Phase 14P') on conflict do nothing`)
  const lead = psql(`insert into public.leads (name, email, status) values ('${marker}-lead', '${marker}@example.invalid', 'new') returning id`)
  const project = psql(`insert into public.projects (lead_id, name, budget, status, client_user_id, developer_user_id, employer_user_id) values (${lead}, '${marker}-project', 1, 'in_progress', '${ids.client}', '${ids.developer}', '${ids.employer}') returning id`)
  psql(`select public.ensure_project_conversation(${project})`)

  for (const role of ["admin", "developer", "client", "employer"]) {
    const context = await browser.newContext({ viewport: { width: 1440, height: 900 } })
    const page = await context.newPage()
    await login(page, role, `${marker}-${role}@example.invalid`)
    await page.goto(`${ORIGIN}${routes[role]}`)
    await page.getByRole("button", { name: new RegExp(`${marker}-project`) }).click({ timeout: 20000 })
    const startVisible = await page.getByRole("button", { name: "Start meeting" }).isVisible()
    record(`${role}_meeting_entry`, startVisible, startVisible ? "Start meeting visible" : "missing")
    await context.close()
  }

  const context = await browser.newContext({ viewport: { width: 1920, height: 1080 } })
  const page = await context.newPage()
  await login(page, "client", `${marker}-client@example.invalid`)
  await page.goto(`${ORIGIN}/portal/messages`)
  await page.getByRole("button", { name: new RegExp(`${marker}-project`) }).click({ timeout: 20000 })
  for (const width of [1920, 1440, 1024, 768, 375, 320]) {
    await page.setViewportSize({ width, height: 900 })
    await page.waitForTimeout(300)
    const overflow = await page.evaluate(() => document.documentElement.scrollWidth > document.documentElement.clientWidth + 1)
    record(`viewport_${width}`, !overflow, overflow ? "horizontal overflow" : "no document overflow")
    if (width === 1440 || width === 375) {
      await page.screenshot({ path: `${SHOTS}/meeting-panel-${width}.png`, fullPage: true })
    }
  }
  await context.close()
} catch (error) {
  record("role_viewport_run", false, String(error?.message || error))
} finally {
  await browser.close()
  await cleanup()
}

const failed = Object.entries(results).filter(([, item]) => !item.ok).map(([name]) => name)
console.log(JSON.stringify({
  passed: Object.keys(results).length - failed.length,
  failed,
  results,
  originalUsers: psql("select count(*) from auth.users"),
}, null, 2))
process.exit(failed.length || psql("select count(*) from auth.users") !== "8" ? 1 : 0)
