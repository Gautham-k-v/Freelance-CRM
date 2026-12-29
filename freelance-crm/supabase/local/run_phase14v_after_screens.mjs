#!/usr/bin/env node
/**
 * Capture after-correction Phase 14V screenshots with disposable fixtures.
 * Does not print tokens, passwords, or original account emails.
 */
import { chromium } from "playwright"
import { mkdirSync, writeFileSync } from "node:fs"
import { spawnSync } from "node:child_process"
import { randomUUID } from "node:crypto"
import { readFileSync } from "node:fs"

const APP = "/Users/gautham/Desktop/Freelance-CRM/freelance-crm"
const API = "http://127.0.0.1:54321"
const ORIGIN = "http://127.0.0.1:5173"
const PASSWORD = "Phase14Meet1"
const OUT = `${APP}/supabase/local/phase14v-screens/after`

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
  return result.stdout.trim().split("\n").filter((line) => line && !/^(INSERT|UPDATE|DELETE|ALTER) /.test(line)).join("\n")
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
  const userRows = psql("select id from public.profiles where email like 'phase14v-%@example.invalid'")
  const fixtureIds = userRows ? userRows.split("\n").filter(Boolean) : []
  const projectRows = psql("select id from public.projects where name like 'phase14v-%'")
  const projectIds = projectRows ? projectRows.split("\n").filter(Boolean) : []
  psql("alter table public.invoice_items disable trigger invoice_items_guard")
  psql("alter table public.invoices disable trigger invoices_guard_delete")
  try {
    if (fixtureIds.length) {
      const list = fixtureIds.map((id) => `'${id}'`).join(",")
      psql(`delete from public.invoice_items where invoice_id in (select id from public.invoices where client_user_id in (${list}) or notes = 'phase14v-invoice')`)
      psql(`delete from public.invoices where client_user_id in (${list}) or notes = 'phase14v-invoice'`)
      psql(`delete from public.salary_records where employee_user_id in (${list}) or notes = 'phase14v-salary'`)
      psql(`delete from public.meetings where host_user_id in (${list}) or created_by in (${list})`)
      psql(`delete from public.conversations where kind in ('direct','group') and (direct_user_low in (${list}) or direct_user_high in (${list}) or created_by in (${list}))`)
    }
  } finally {
    psql("alter table public.invoices enable trigger invoices_guard_delete")
    psql("alter table public.invoice_items enable trigger invoice_items_guard")
  }
  psql("delete from public.expenses where title like 'phase14v-%'")
  if (projectIds.length || fixtureIds.length) {
    const projectList = projectIds.length ? projectIds.join(",") : "null"
    const userList = fixtureIds.length ? fixtureIds.map((id) => `'${id}'`).join(",") : "null"
    const noticeFilter = `project_id in (${projectList}) or recipient_user_id in (${userList}) or actor_user_id in (${userList})`
    psql(`delete from public.email_outbox where notification_id in (select id from public.notifications where ${noticeFilter})`)
    psql(`delete from public.notification_email_status where notification_id in (select id from public.notifications where ${noticeFilter})`)
    psql(`delete from public.notifications where ${noticeFilter}`)
    psql(`delete from public.tasks where title like 'phase14v-%' or project_id in (${projectList})`)
  }
  if (projectIds.length) {
    psql(`delete from public.conversations where project_id in (${projectIds.join(",")})`)
    psql(`delete from public.projects where id in (${projectIds.join(",")})`)
  }
  psql("delete from public.leads where name like 'phase14v-%'")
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

async function shot(page, name, width = 1440) {
  await page.setViewportSize({ width, height: width <= 375 ? 812 : 900 })
  await page.waitForTimeout(250)
  await page.screenshot({ path: `${OUT}/${name}-${width}.png`, fullPage: true })
}

mkdirSync(OUT, { recursive: true })
const marker = `phase14v-${randomUUID().slice(0, 8)}`
const evidence = { marker, checks: {} }
const browser = await chromium.launch({
  headless: true,
  args: ["--use-fake-ui-for-media-stream", "--use-fake-device-for-media-stream"],
})

try {
  await cleanup()
  const ids = {}
  for (const role of ["admin", "developer", "client", "employer"]) {
    ids[role] = await createUser(`${marker}-${role}@example.invalid`)
    psql(`insert into public.invite_password_ready (user_id) values ('${ids[role]}') on conflict do nothing`)
    psql(`update public.profiles set role='${role}', status='active', full_name='Phase 14V ${role}' where id='${ids[role]}'`)
  }
  psql(`insert into public.clients (user_id, company_name) values ('${ids.client}', 'Phase 14V Client Co') on conflict do nothing`)
  psql(`insert into public.employees (user_id, employee_code) values ('${ids.developer}', 'P14VDEV') on conflict do nothing`)
  psql(`insert into public.employers (user_id, company_name) values ('${ids.employer}', 'Phase 14V Employer Co') on conflict do nothing`)
  const lead = psql(`insert into public.leads (name, email, status) values ('${marker}-lead', '${marker}@example.invalid', 'new') returning id`)
  const project = psql(`insert into public.projects (lead_id, name, budget, status, client_user_id, developer_user_id, employer_user_id) values (${lead}, '${marker}-project', 25000, 'in_progress', '${ids.client}', '${ids.developer}', '${ids.employer}') returning id`)
  psql(`insert into public.project_assignments (project_id, user_id, project_role) values (${project}, '${ids.developer}', 'lead') on conflict do nothing`)
  psql(`select public.ensure_project_conversation(${project})`)
  psql(`insert into public.salary_records (employee_user_id, pay_type, period_start, period_end, gross_amount, status, notes, created_by) values ('${ids.developer}', 'monthly', date_trunc('month', current_date)::date, (date_trunc('month', current_date) + interval '1 month - 1 day')::date, 50000, 'pending', 'phase14v-salary', '${ids.admin}')`)

  const adminContext = await browser.newContext({ viewport: { width: 1440, height: 900 } })
  const adminPage = await adminContext.newPage()
  await login(adminPage, "admin", `${marker}-admin@example.invalid`)
  await adminPage.goto(`${ORIGIN}/dashboard`)
  await adminPage.waitForTimeout(800)
  await shot(adminPage, "admin-dashboard")
  evidence.checks.recentClients = await adminPage.locator("text=Recent clients").locator("xpath=ancestor::article").innerText()
  await adminPage.goto(`${ORIGIN}/projects`)
  await adminPage.waitForTimeout(600)
  await shot(adminPage, "admin-projects")
  evidence.checks.projectFacts = await adminPage.locator(".record-card").first().innerText()
  await adminPage.goto(`${ORIGIN}/profile`)
  await adminPage.waitForTimeout(400)
  await shot(adminPage, "admin-profile")
  evidence.checks.profileH1 = await adminPage.locator("h1").allTextContents()
  await adminPage.goto(`${ORIGIN}/settings`)
  await adminPage.waitForTimeout(800)
  await shot(adminPage, "admin-settings")
  evidence.checks.teamSelect = await adminPage.locator(".team-list select").first().evaluate((node) => {
    const style = getComputedStyle(node)
    return { height: style.minHeight, border: style.borderTopWidth, appearance: style.appearance }
  })
  await adminPage.goto(`${ORIGIN}/payments`)
  await adminPage.waitForTimeout(700)
  await shot(adminPage, "admin-payments")
  evidence.checks.monthFilter = await adminPage.locator("#salary-month-filter").evaluate((node) => {
    const style = getComputedStyle(node)
    return { height: style.minHeight, border: style.borderTopWidth }
  })
  await adminPage.goto(`${ORIGIN}/messages`)
  await adminPage.getByRole("button", { name: new RegExp(`${marker}-project`) }).click({ timeout: 15000 })
  await adminPage.waitForTimeout(500)
  await shot(adminPage, "admin-messages-thread")
  await adminPage.getByRole("button", { name: /Schedule meeting/i }).click()
  await adminPage.waitForTimeout(300)
  await shot(adminPage, "admin-schedule")
  evidence.checks.scheduleInput = await adminPage.locator(".meeting-schedule input").first().evaluate((node) => {
    const style = getComputedStyle(node)
    return { height: style.minHeight, border: style.borderTopWidth }
  })
  await adminPage.getByRole("button", { name: /Start meeting/i }).click()
  await adminPage.waitForTimeout(700)
  await shot(adminPage, "admin-prejoin")
  evidence.checks.prejoinSelect = await adminPage.locator(".meeting-prejoin-devices select").first().evaluate((node) => {
    const style = getComputedStyle(node)
    return { height: style.minHeight, border: style.borderTopWidth, appearance: style.appearance }
  })
  await adminContext.close()

  const developerContext = await browser.newContext({ viewport: { width: 1440, height: 900 } })
  const developerPage = await developerContext.newPage()
  await login(developerPage, "developer", `${marker}-developer@example.invalid`)
  await developerPage.goto(`${ORIGIN}/work`)
  await developerPage.waitForTimeout(800)
  await shot(developerPage, "developer-work")
  evidence.checks.developerLogout = await developerPage.locator(".sidebar .sign-out").count()
  evidence.checks.developerFacts = await developerPage.locator(".record-card").first().innerText()
  await developerPage.setViewportSize({ width: 375, height: 812 })
  await developerPage.goto(`${ORIGIN}/settings`)
  await developerPage.waitForTimeout(400)
  await shot(developerPage, "developer-settings", 375)
  await developerContext.close()
} catch (error) {
  evidence.error = String(error?.message || error)
} finally {
  await browser.close()
  await cleanup()
  evidence.usersAfter = psql("select count(*) from auth.users")
  evidence.projectsAfter = psql("select count(*) from public.projects")
  writeFileSync(`${OUT}/after-audit.json`, JSON.stringify(evidence, null, 2))
  console.log(JSON.stringify(evidence, null, 2))
}
