#!/usr/bin/env node
/**
 * Phase 14V genuine browser visual audit with disposable fixtures.
 * Screenshots stay in a gitignored local directory.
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
const OUT = `${APP}/supabase/local/phase14v-screens`
const BEFORE = `${OUT}/before`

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

function originalCounts() {
  return {
    users: psql("select count(*) from auth.users"),
    google: psql("select count(*) from auth.identities where provider='google'"),
    leads: psql("select count(*) from public.leads"),
    projects: psql("select count(*) from public.projects"),
    conversations: psql("select count(*) from public.conversations"),
    messages: psql("select count(*) from public.project_messages"),
    notifications: psql("select count(*) from public.notifications"),
    outbox: psql("select count(*) from public.email_outbox"),
    meetings: psql("select count(*) from public.meetings"),
    assignments: psql("select count(*) from public.project_assignments"),
  }
}

async function cleanup() {
  const userRows = psql("select id from public.profiles where email like 'phase14v-%@example.invalid'")
  const fixtureIds = userRows ? userRows.split("\n").filter(Boolean) : []
  const projectRows = psql("select id from public.projects where name like 'phase14v-%'")
  const projectIds = projectRows ? projectRows.split("\n").filter(Boolean) : []
  if (fixtureIds.length) {
    const list = fixtureIds.map((id) => `'${id}'`).join(",")
    psql(`delete from public.meetings where host_user_id in (${list}) or created_by in (${list})`)
    psql(`delete from public.conversations where kind in ('direct','group') and (direct_user_low in (${list}) or direct_user_high in (${list}) or created_by in (${list}))`)
    psql("alter table public.invoice_items disable trigger invoice_items_guard")
    psql("alter table public.invoices disable trigger invoices_guard_delete")
    try {
      psql(`delete from public.invoice_items where invoice_id in (select id from public.invoices where client_user_id in (${list}) or notes = 'phase14v-invoice')`)
      psql(`delete from public.invoices where client_user_id in (${list}) or notes = 'phase14v-invoice'`)
    } finally {
      psql("alter table public.invoices enable trigger invoices_guard_delete")
      psql("alter table public.invoice_items enable trigger invoice_items_guard")
    }
    psql(`delete from public.salary_records where employee_user_id in (${list}) or notes like 'phase14v-%'`)
    psql(`delete from public.expenses where title like 'phase14v-%' or created_by in (${list})`)
  }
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

async function overflow(page) {
  return page.evaluate(() => document.documentElement.scrollWidth > document.documentElement.clientWidth + 1)
}

async function inspect(page) {
  return page.evaluate(() => {
    const issues = []
    const h1s = [...document.querySelectorAll("h1")].map((node) => node.textContent.trim())
    const buttons = [...document.querySelectorAll("button")]
    for (const button of buttons) {
      const style = getComputedStyle(button)
      const cls = button.className || ""
      const named = /btn|icon-btn|nav-link|user-chip|record-card|meeting-control|action-menu-item|desk-item|search-clear|nav-backdrop|sign-out/.test(cls)
        || button.closest(".messaging-inbox, .messaging-search-results, .account-menu, .segments, .meeting-more-menu, .filter-dropdown")
      if (!named && style.borderTopStyle === "outset") {
        issues.push({ kind: "unstyled-button", text: (button.textContent || button.getAttribute("aria-label") || "").trim().slice(0, 80) })
      }
    }
    for (const control of document.querySelectorAll("select, input:not([type=hidden]):not([type=checkbox]):not([type=radio]):not([type=file]), textarea")) {
      const style = getComputedStyle(control)
      const parentStyled = control.closest(".field, .filter, .search, .chat-composer, .meeting-chat-composer, .messaging-composer, .auth-screen")
      const height = Number.parseFloat(style.minHeight) || Number.parseFloat(style.height) || 0
      if (!parentStyled && (style.borderTopWidth === "2px" || style.appearance === "auto" || height < 32)) {
        issues.push({
          kind: "unstyled-control",
          tag: control.tagName.toLowerCase(),
          type: control.getAttribute("type") || "",
          name: control.getAttribute("id") || control.getAttribute("name") || control.getAttribute("aria-label") || "",
          border: style.borderTopWidth,
          appearance: style.appearance,
          height,
        })
      }
    }
    return {
      title: document.title,
      h1s,
      overflowX: document.documentElement.scrollWidth > document.documentElement.clientWidth + 1,
      issues,
    }
  })
}

async function runAxe(page) {
  try {
    await page.addScriptTag({ path: "/tmp/axe.min.js" })
    return await page.evaluate(async () => {
      const result = await window.axe.run(document, { resultTypes: ["violations"] })
      return result.violations.map((item) => ({ id: item.id, impact: item.impact, nodes: item.nodes.length }))
    })
  } catch (error) {
    return [{ id: "axe-unavailable", impact: "n/a", nodes: 0 }]
  }
}

async function visit(page, name, path, evidence) {
  await page.goto(`${ORIGIN}${path}`, { waitUntil: "domcontentloaded" })
  await page.waitForTimeout(700)
  const shot1440 = `${BEFORE}/${name}-1440.png`
  await page.setViewportSize({ width: 1440, height: 900 })
  await page.waitForTimeout(200)
  await page.screenshot({ path: shot1440, fullPage: true })
  const desktop = await inspect(page)
  const widths = {}
  for (const width of [1920, 1440, 1024, 768, 375, 320]) {
    await page.setViewportSize({ width, height: width <= 375 ? 812 : 900 })
    await page.waitForTimeout(150)
    widths[width] = await overflow(page)
  }
  await page.setViewportSize({ width: 375, height: 812 })
  await page.waitForTimeout(200)
  await page.screenshot({ path: `${BEFORE}/${name}-375.png`, fullPage: true })
  evidence.routes[name] = { path, desktop, widths, overflowAny: Object.values(widths).some(Boolean) }
}

mkdirSync(BEFORE, { recursive: true })
const marker = `phase14v-${randomUUID().slice(0, 8)}`
const evidence = {
  marker,
  originalBefore: originalCounts(),
  routes: {},
  extras: {},
  axe: {},
  originalAfter: null,
}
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
  const clientRow = psql(`select id from public.clients where user_id='${ids.client}'`)
  const employeeRow = psql(`select id from public.employees where user_id='${ids.developer}'`)
  const employerRow = psql(`select id from public.employers where user_id='${ids.employer}'`)
  const lead = psql(`insert into public.leads (name, email, status) values ('${marker}-lead', '${marker}@example.invalid', 'new') returning id`)
  const project = psql(`insert into public.projects (lead_id, name, budget, status, client_user_id, developer_user_id, employer_user_id) values (${lead}, '${marker}-project', 25000, 'in_progress', '${ids.client}', '${ids.developer}', '${ids.employer}') returning id`)
  psql(`insert into public.project_assignments (project_id, user_id, project_role) values (${project}, '${ids.developer}', 'lead') on conflict do nothing`)
  psql(`select public.ensure_project_conversation(${project})`)
  psql(`insert into public.tasks (title, description, project_id, assignee_user_id, status, priority) values ('phase14v-task', 'Fixture task for visual audit', ${project}, '${ids.developer}', 'todo', 'medium')`)
  psql(`insert into public.expenses (title, amount, category, expense_date, created_by) values ('phase14v-expense', 1200, 'software', current_date, '${ids.admin}')`)
  psql(`insert into public.salary_records (employee_user_id, pay_type, period_start, period_end, gross_amount, status, notes, created_by) values ('${ids.developer}', 'monthly', date_trunc('month', current_date)::date, (date_trunc('month', current_date) + interval '1 month - 1 day')::date, 50000, 'pending', 'phase14v-salary', '${ids.admin}')`)
  const invoice = psql(`insert into public.invoices (invoice_number, client_user_id, project_id, due_date, subtotal, tax_rate, tax_amount, total_amount, status, notes) values ('P14V-${marker.slice(-8)}', '${ids.client}', ${project}, current_date + 14, 10000, 18, 1800, 11800, 'draft', 'phase14v-invoice') returning id`)
  psql(`insert into public.invoice_items (invoice_id, description, quantity, unit_price) values ('${invoice}', 'Phase 14V fixture line', 1, 10000)`)
  psql(`update public.invoices set status='sent' where id='${invoice}'`)

  const publicContext = await browser.newContext({ viewport: { width: 1440, height: 900 } })
  const publicPage = await publicContext.newPage()
  for (const [name, path] of [
    ["login", "/login"],
    ["login-admin", "/login/admin"],
    ["login-developer", "/login/developer"],
    ["login-client", "/login/client"],
    ["login-employer", "/login/employer"],
    ["signup-developer", "/signup/developer"],
    ["signup-employer", "/signup/employer"],
    ["verify-developer", "/signup/developer/verify"],
    ["verify-employer", "/signup/employer/verify"],
    ["password-developer", "/signup/developer/password"],
    ["password-employer", "/signup/employer/password"],
    ["forgot-password", "/forgot-password"],
    ["reset-password", "/reset-password"],
    ["accept-invite", "/accept-invite"],
    ["track-invalid", "/track#invalid-token"],
  ]) {
    await visit(publicPage, name, path, evidence)
  }
  evidence.axe.login = await runAxe(publicPage)
  await publicContext.close()

  const adminContext = await browser.newContext({ viewport: { width: 1440, height: 900 } })
  const adminPage = await adminContext.newPage()
  await login(adminPage, "admin", `${marker}-admin@example.invalid`)
  for (const [name, path] of [
    ["admin-dashboard", "/dashboard"],
    ["admin-clients", "/clients"],
    ["admin-client-detail", `/clients/${clientRow}`],
    ["admin-leads", "/leads"],
    ["admin-projects", "/projects"],
    ["admin-project-detail", `/projects/${project}`],
    ["admin-developers", "/developers"],
    ["admin-developer-detail", `/developers/${employeeRow}`],
    ["admin-employers", "/employers"],
    ["admin-employer-detail", `/employers/${employerRow}`],
    ["admin-tasks", "/tasks"],
    ["admin-messages", "/messages"],
    ["admin-notifications", "/notifications"],
    ["admin-invoices", "/invoices"],
    ["admin-invoice-detail", `/invoices/${invoice}`],
    ["admin-invoice-edit", `/invoices/${invoice}/edit`],
    ["admin-invoice-print", `/invoices/${invoice}/print`],
    ["admin-expenses", "/expenses"],
    ["admin-payments", "/payments"],
    ["admin-reports", "/reports"],
    ["admin-settings", "/settings"],
    ["admin-profile", "/profile"],
  ]) {
    await visit(adminPage, name, path, evidence)
  }
  await adminPage.goto(`${ORIGIN}/clients`)
  await adminPage.getByRole("button", { name: /Add client|Invite client|Create client/i }).first().click({ timeout: 8000 }).catch(() => {})
  await adminPage.waitForTimeout(400)
  await adminPage.screenshot({ path: `${BEFORE}/admin-client-dialog-1440.png`, fullPage: true })
  evidence.extras.adminClientDialog = await inspect(adminPage)
  await adminPage.goto(`${ORIGIN}/messages`)
  await adminPage.getByRole("button", { name: new RegExp(`${marker}-project`) }).click({ timeout: 15000 }).catch(() => {})
  await adminPage.waitForTimeout(600)
  await adminPage.screenshot({ path: `${BEFORE}/admin-messages-thread-1440.png`, fullPage: true })
  const schedule = adminPage.getByRole("button", { name: /Schedule meeting/i })
  if (await schedule.count()) {
    await schedule.first().click()
    await adminPage.waitForTimeout(400)
    await adminPage.screenshot({ path: `${BEFORE}/admin-schedule-1440.png`, fullPage: true })
    evidence.extras.scheduleForm = await inspect(adminPage)
  }
  const start = adminPage.getByRole("button", { name: /Start meeting/i })
  if (await start.count()) {
    await start.first().click()
    await adminPage.waitForTimeout(800)
    await adminPage.screenshot({ path: `${BEFORE}/admin-prejoin-1440.png`, fullPage: true })
    evidence.extras.prejoin = await inspect(adminPage)
  }
  await adminPage.setViewportSize({ width: 375, height: 812 })
  await adminPage.goto(`${ORIGIN}/dashboard`)
  await adminPage.getByRole("button", { name: "Open menu" }).click()
  await adminPage.waitForTimeout(300)
  await adminPage.screenshot({ path: `${BEFORE}/admin-mobile-nav-375.png`, fullPage: true })
  evidence.axe.adminDashboard = await runAxe(adminPage)
  await adminContext.close()

  const developerContext = await browser.newContext({ viewport: { width: 1440, height: 900 } })
  const developerPage = await developerContext.newPage()
  await login(developerPage, "developer", `${marker}-developer@example.invalid`)
  for (const [name, path] of [
    ["developer-work", "/work"],
    ["developer-tasks", "/work/tasks"],
    ["developer-salary", "/work/salary"],
    ["developer-messages", "/work/messages"],
    ["developer-notifications", "/work/notifications"],
    ["developer-settings", "/settings"],
  ]) {
    await visit(developerPage, name, path, evidence)
  }
  evidence.extras.developerLogout = await developerPage.locator(".sidebar .sign-out").count()
  await developerContext.close()

  const clientContext = await browser.newContext({ viewport: { width: 1440, height: 900 } })
  const clientPage = await clientContext.newPage()
  await login(clientPage, "client", `${marker}-client@example.invalid`)
  for (const [name, path] of [
    ["client-portal", "/portal"],
    ["client-projects", "/portal/projects"],
    ["client-project-detail", `/portal/projects/${project}`],
    ["client-documents", "/portal/documents"],
    ["client-invoices", "/portal/invoices"],
    ["client-invoice-detail", `/portal/invoices/${invoice}`],
    ["client-invoice-print", `/portal/invoices/${invoice}/print`],
    ["client-messages", "/portal/messages"],
    ["client-notifications", "/portal/notifications"],
    ["client-profile", "/portal/profile"],
    ["client-settings", "/settings"],
  ]) {
    await visit(clientPage, name, path, evidence)
  }
  await clientContext.close()

  const employerContext = await browser.newContext({ viewport: { width: 1440, height: 900 } })
  const employerPage = await employerContext.newPage()
  await login(employerPage, "employer", `${marker}-employer@example.invalid`)
  for (const [name, path] of [
    ["employer-company", "/company"],
    ["employer-project-detail", `/company/projects/${project}`],
    ["employer-messages", "/company/messages"],
    ["employer-security", "/company/security"],
    ["employer-settings-redirect", "/settings"],
  ]) {
    await visit(employerPage, name, path, evidence)
  }
  evidence.axe.employerCompany = await runAxe(employerPage)
  await employerContext.close()
} catch (error) {
  evidence.error = String(error?.message || error)
} finally {
  await browser.close()
  await cleanup()
  evidence.originalAfter = originalCounts()
  writeFileSync(`${OUT}/before-audit.json`, JSON.stringify(evidence, null, 2))
  const failed = Object.entries(evidence.routes).filter(([, value]) => value.overflowAny || value.desktop.issues.length)
  console.log(JSON.stringify({
    routes: Object.keys(evidence.routes).length,
    overflowOrIssues: failed.map(([name, value]) => ({ name, overflow: value.overflowAny, issues: value.desktop.issues, h1s: value.desktop.h1s })),
    extras: evidence.extras,
    originalBefore: evidence.originalBefore,
    originalAfter: evidence.originalAfter,
    error: evidence.error || null,
  }, null, 2))
}
