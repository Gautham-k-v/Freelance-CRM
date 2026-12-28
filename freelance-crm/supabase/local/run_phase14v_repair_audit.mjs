#!/usr/bin/env node
/**
 * Phase 14V-REPAIR populated layout audit.
 * Screenshots stay gitignored. Does not print tokens, passwords, or original emails.
 */
import { chromium } from "playwright"
import { mkdirSync, writeFileSync, readFileSync } from "node:fs"
import { spawnSync } from "node:child_process"
import { randomUUID } from "node:crypto"

const APP = "/Users/gautham/Desktop/Freelance-CRM/freelance-crm"
const API = "http://127.0.0.1:54321"
const ORIGIN = "http://127.0.0.1:5173"
const PASSWORD = "Phase14Meet1"
const OUT = `${APP}/supabase/local/phase14v-repair-screens`
const SHOTS = `${OUT}/audit`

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
    active: psql("select count(*) from public.profiles where status='active'"),
    pending: psql("select count(*) from public.profiles where status='pending_approval'"),
  }
}

async function cleanup() {
  const userRows = psql("select id from public.profiles where email like 'phase14v-repair-%@example.invalid'")
  const fixtureIds = userRows ? userRows.split("\n").filter(Boolean) : []
  const projectRows = psql("select id from public.projects where name like 'phase14v-repair-%'")
  const projectIds = projectRows ? projectRows.split("\n").filter(Boolean) : []
  if (fixtureIds.length) {
    const list = fixtureIds.map((id) => `'${id}'`).join(",")
    psql(`delete from public.meetings where host_user_id in (${list}) or created_by in (${list})`)
    psql(`delete from public.conversations where kind in ('direct','group') and (direct_user_low in (${list}) or direct_user_high in (${list}) or created_by in (${list}))`)
    psql("alter table public.invoice_items disable trigger invoice_items_guard")
    psql("alter table public.invoices disable trigger invoices_guard_delete")
    try {
      psql(`delete from public.invoice_items where invoice_id in (select id from public.invoices where client_user_id in (${list}) or notes like 'phase14v-repair-%')`)
      psql(`delete from public.invoices where client_user_id in (${list}) or notes like 'phase14v-repair-%'`)
    } finally {
      psql("alter table public.invoices enable trigger invoices_guard_delete")
      psql("alter table public.invoice_items enable trigger invoice_items_guard")
    }
    psql(`delete from public.salary_records where employee_user_id in (${list}) or notes like 'phase14v-repair-%'`)
    psql(`delete from public.expenses where title like 'phase14v-repair-%' or created_by in (${list})`)
  }
  if (projectIds.length || fixtureIds.length) {
    const projectList = projectIds.length ? projectIds.join(",") : "null"
    const userList = fixtureIds.length ? fixtureIds.map((id) => `'${id}'`).join(",") : "null"
    const noticeFilter = `project_id in (${projectList}) or recipient_user_id in (${userList}) or actor_user_id in (${userList})`
    psql(`delete from public.email_outbox where notification_id in (select id from public.notifications where ${noticeFilter})`)
    psql(`delete from public.notification_email_status where notification_id in (select id from public.notifications where ${noticeFilter})`)
    psql(`delete from public.notifications where ${noticeFilter}`)
    psql(`delete from public.tasks where title like 'phase14v-repair-%' or project_id in (${projectList})`)
  }
  if (projectIds.length) {
    psql(`delete from public.conversations where project_id in (${projectIds.join(",")})`)
    psql(`delete from public.projects where id in (${projectIds.join(",")})`)
  }
  psql("delete from public.leads where name like 'phase14v-repair-%'")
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

function layoutProbe() {
  const issues = []
  const content = document.querySelector(".content") || document.body
  const contentWidth = Math.round(content.getBoundingClientRect().width)
  const visible = (node) => {
    const style = getComputedStyle(node)
    const rect = node.getBoundingClientRect()
    return style.display !== "none" && style.visibility !== "hidden" && rect.width > 0 && rect.height > 0
  }
  for (const th of document.querySelectorAll("table.data thead th")) {
    if (!visible(th)) continue
    if (th.scrollWidth > th.clientWidth + 1) {
      issues.push({ kind: "clipped-heading", text: th.textContent.trim() })
    }
  }
  for (const row of document.querySelectorAll("table.data tbody tr")) {
    if (!visible(row)) continue
    const actions = row.querySelector("td.col-actions")
    if (!actions || !visible(actions)) continue
    const actionRect = actions.getBoundingClientRect()
    for (const cell of row.querySelectorAll("td")) {
      if (cell === actions || !visible(cell)) continue
      const rect = cell.getBoundingClientRect()
      const overlap = !(rect.right <= actionRect.left + 1 || actionRect.right <= rect.left + 1 || rect.bottom <= actionRect.top + 1 || actionRect.bottom <= rect.top + 1)
      if (overlap && rect.right > actionRect.left + 2) {
        issues.push({ kind: "sticky-overlap", text: cell.textContent.trim().slice(0, 60) })
      }
    }
  }
  for (const item of document.querySelectorAll(".readiness-list li")) {
    if (!visible(item)) continue
    const label = item.querySelector("span")
    const value = item.querySelector("strong")
    if (!label || !value) continue
    const lr = label.getBoundingClientRect()
    const vr = value.getBoundingClientRect()
    const overlap = !(lr.right <= vr.left + 1 || vr.right <= lr.left + 1 || lr.bottom <= vr.top + 1 || vr.bottom <= lr.top + 1)
    if (overlap) issues.push({ kind: "readiness-overlap", text: item.textContent.trim() })
    if (label.scrollWidth > label.clientWidth + 1 || value.scrollWidth > value.clientWidth + 1) {
      issues.push({ kind: "readiness-clip", text: item.textContent.trim() })
    }
  }
  for (const dialog of document.querySelectorAll(".modal, [role=dialog]")) {
    if (!visible(dialog)) continue
    const rect = dialog.getBoundingClientRect()
    if (rect.left < -1 || rect.right > window.innerWidth + 1 || rect.top < -1 || rect.bottom > window.innerHeight + 1) {
      issues.push({ kind: "dialog-outside-viewport", text: dialog.getAttribute("aria-label") || dialog.textContent.trim().slice(0, 40) })
    }
  }
  const controls = [...document.querySelectorAll("button, a.btn, input, select, textarea")].filter(visible)
  for (let i = 0; i < controls.length; i += 1) {
    const a = controls[i].getBoundingClientRect()
    for (let j = i + 1; j < controls.length; j += 1) {
      const b = controls[j].getBoundingClientRect()
      const overlap = !(a.right <= b.left + 1 || b.right <= a.left + 1 || a.bottom <= b.top + 1 || b.bottom <= a.top + 1)
      if (!overlap) continue
      const nested = controls[i].contains(controls[j]) || controls[j].contains(controls[i])
      if (nested) continue
      issues.push({
        kind: "control-overlap",
        a: (controls[i].innerText || controls[i].getAttribute("aria-label") || controls[i].id || "").trim().slice(0, 40),
        b: (controls[j].innerText || controls[j].getAttribute("aria-label") || controls[j].id || "").trim().slice(0, 40),
      })
    }
  }
  return {
    title: document.title,
    h1s: [...document.querySelectorAll("h1")].map((node) => node.textContent.trim()),
    contentWidth,
    documentOverflow: document.documentElement.scrollWidth > document.documentElement.clientWidth + 1,
    issues,
  }
}

async function login(page, role, email) {
  await page.goto(`${ORIGIN}/login/${role}`)
  await page.fill("#login-email", email)
  await page.fill("#login-password", PASSWORD)
  await page.getByRole("button", { name: "Sign in" }).click()
  await page.waitForURL((url) => !url.pathname.startsWith("/login"), { timeout: 15000 })
}

async function visit(page, name, path, evidence, widths) {
  await page.goto(`${ORIGIN}${path}`, { waitUntil: "domcontentloaded" })
  await page.waitForTimeout(700)
  const result = { path, widths: {} }
  for (const width of widths) {
    await page.setViewportSize({ width, height: width <= 430 ? 812 : 900 })
    await page.waitForTimeout(180)
    await page.screenshot({ path: `${SHOTS}/${name}-${width}.png`, fullPage: true })
    result.widths[width] = await page.evaluate(layoutProbe)
  }
  evidence.routes[name] = result
}

mkdirSync(SHOTS, { recursive: true })
const marker = `phase14v-repair-${randomUUID().slice(0, 8)}`
const evidence = {
  marker,
  originalBefore: originalCounts(),
  routes: {},
  extras: {},
  originalAfter: null,
}
const highRisk = [1920, 1600, 1440, 1366, 1280, 1024, 768, 600, 430, 390, 375, 320]
const representative = [1440, 375]
const browser = await chromium.launch({ headless: true, args: ["--use-fake-ui-for-media-stream", "--use-fake-device-for-media-stream"] })

try {
  await cleanup()
  const ids = {}
  for (const role of ["admin", "developer", "client", "employer"]) {
    ids[role] = await createUser(`${marker}-${role}@example.invalid`)
    psql(`insert into public.invite_password_ready (user_id) values ('${ids[role]}') on conflict do nothing`)
    psql(`update public.profiles set role='${role}', status='active', full_name='Phase 14V Repair ${role} With A Very Long Display Name' where id='${ids[role]}'`)
  }
  ids.pendingEmployer = await createUser(`${marker}-pending-employer-with-a-very-long-local-part@example.invalid`)
  ids.pendingDeveloper = await createUser(`${marker}-pending-developer-with-a-very-long-local-part@example.invalid`)
  psql(`update public.profiles set role='employer', status='pending_approval', full_name='Pending Employer With An Exceptionally Long Legal Name', account_origin='public' where id='${ids.pendingEmployer}'`)
  psql(`update public.profiles set role='developer', status='pending_approval', full_name='Pending Developer With An Exceptionally Long Legal Name', account_origin='public' where id='${ids.pendingDeveloper}'`)
  psql(`insert into public.clients (user_id, company_name) values ('${ids.client}', 'Phase 14V Repair Client Company With A Very Long Trading Name') on conflict do nothing`)
  psql(`insert into public.employees (user_id, employee_code, designation) values ('${ids.developer}', 'P14VRDEV', 'Principal Solutions Architect') on conflict do nothing`)
  psql(`insert into public.employees (user_id, employee_code, designation) values ('${ids.pendingDeveloper}', 'P14VRPDV', 'Pending Engineer') on conflict do nothing`)
  psql(`insert into public.employers (user_id, company_name) values ('${ids.employer}', 'Phase 14V Repair Employer Company With A Very Long Trading Name') on conflict do nothing`)
  psql(`insert into public.employers (user_id, company_name) values ('${ids.pendingEmployer}', 'Pending Employer Company With A Very Long Trading Name') on conflict do nothing`)
  const clientRow = psql(`select id from public.clients where user_id='${ids.client}'`)
  const employeeRow = psql(`select id from public.employees where user_id='${ids.developer}'`)
  const employerRow = psql(`select id from public.employers where user_id='${ids.employer}'`)
  const lead = psql(`insert into public.leads (name, email, phone, service_required, budget, status) values ('phase14v-repair-lead-with-a-very-long-organization-name', '${marker}-lead-with-a-very-long-local-part@example.invalid', '9999999999', 'Enterprise CRM implementation and migration', 12500000, 'new') returning id`)
  const project = psql(`insert into public.projects (lead_id, name, budget, status, client_user_id, developer_user_id, employer_user_id) values (${lead}, 'phase14v-repair-project-with-an-exceptionally-long-delivery-title', 12500000, 'in_progress', '${ids.client}', '${ids.developer}', '${ids.employer}') returning id`)
  psql(`insert into public.project_assignments (project_id, user_id, project_role) values (${project}, '${ids.developer}', 'lead') on conflict do nothing`)
  psql(`select public.ensure_project_conversation(${project})`)
  psql(`insert into public.tasks (title, description, project_id, assignee_user_id, status, priority) values ('phase14v-repair-task-with-an-exceptionally-long-implementation-title', 'Long fixture description used to verify wrapping, clipping, and card layout on populated task records.', ${project}, '${ids.developer}', 'todo', 'high')`)
  psql(`insert into public.expenses (title, amount, category, expense_date, created_by) values ('phase14v-repair-expense-with-a-very-long-vendor-and-purpose-title', 9876543.21, 'software', current_date, '${ids.admin}')`)
  psql(`insert into public.salary_records (employee_user_id, pay_type, period_start, period_end, gross_amount, status, notes, created_by) values ('${ids.developer}', 'monthly', date_trunc('month', current_date)::date, (date_trunc('month', current_date) + interval '1 month - 1 day')::date, 9876543.21, 'pending', 'phase14v-repair-salary', '${ids.admin}')`)
  const invoice = psql(`insert into public.invoices (invoice_number, client_user_id, project_id, due_date, subtotal, tax_rate, tax_amount, total_amount, status, notes) values ('P14VR-${marker.slice(-8)}', '${ids.client}', ${project}, current_date + 14, 9876543.21, 18, 1777777.78, 11654321.00, 'draft', 'phase14v-repair-invoice') returning id`)
  psql(`insert into public.invoice_items (invoice_id, description, quantity, unit_price) values ('${invoice}', 'phase14v-repair invoice line with a very long professional services description', 1, 9876543.21)`)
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
    await visit(publicPage, name, path, evidence, representative)
  }
  await publicContext.close()

  const adminContext = await browser.newContext({ viewport: { width: 1440, height: 900 } })
  const adminPage = await adminContext.newPage()
  await login(adminPage, "admin", `${marker}-admin@example.invalid`)
  const adminRoutes = [
    ["admin-dashboard", "/dashboard", representative],
    ["admin-clients", "/clients", highRisk],
    ["admin-client-detail", `/clients/${clientRow}`, representative],
    ["admin-leads", "/leads", highRisk],
    ["admin-projects", "/projects", highRisk],
    ["admin-project-detail", `/projects/${project}`, representative],
    ["admin-developers", "/developers", highRisk],
    ["admin-developer-detail", `/developers/${employeeRow}`, representative],
    ["admin-employers", "/employers", highRisk],
    ["admin-employer-detail", `/employers/${employerRow}`, representative],
    ["admin-tasks", "/tasks", highRisk],
    ["admin-messages", "/messages", representative],
    ["admin-notifications", "/notifications", representative],
    ["admin-invoices", "/invoices", highRisk],
    ["admin-invoice-detail", `/invoices/${invoice}`, representative],
    ["admin-invoice-edit", `/invoices/${invoice}/edit`, representative],
    ["admin-invoice-print", `/invoices/${invoice}/print`, representative],
    ["admin-expenses", "/expenses", highRisk],
    ["admin-payments", "/payments", highRisk],
    ["admin-reports", "/reports", representative],
    ["admin-settings", "/settings", representative],
    ["admin-profile", "/profile", representative],
  ]
  for (const [name, path, widths] of adminRoutes) {
    await visit(adminPage, name, path, evidence, widths)
  }

  await adminPage.setViewportSize({ width: 1440, height: 900 })
  await adminPage.goto(`${ORIGIN}/employers`)
  await adminPage.getByRole("button", { name: "Add employer" }).click()
  await adminPage.waitForTimeout(300)
  await adminPage.screenshot({ path: `${SHOTS}/admin-employer-dialog-1440.png`, fullPage: true })
  evidence.extras.employerDialog = await adminPage.evaluate(layoutProbe)
  await adminPage.keyboard.press("Escape")

  await adminPage.goto(`${ORIGIN}/employers`)
  await adminPage.getByRole("button", { name: "More" }).first().click()
  await adminPage.waitForTimeout(200)
  await adminPage.screenshot({ path: `${SHOTS}/admin-employer-more-1440.png`, fullPage: true })
  evidence.extras.employerMore = await adminPage.evaluate(layoutProbe)

  await adminPage.goto(`${ORIGIN}/messages`)
  await adminPage.getByRole("button", { name: new RegExp("phase14v-repair-project") }).click({ timeout: 15000 }).catch(() => {})
  await adminPage.waitForTimeout(600)
  await adminPage.screenshot({ path: `${SHOTS}/admin-messages-thread-1440.png`, fullPage: true })
  evidence.extras.messagesThread = await adminPage.evaluate(layoutProbe)
  const schedule = adminPage.getByRole("button", { name: /Schedule meeting/i })
  if (await schedule.count()) {
    await schedule.first().click()
    await adminPage.waitForTimeout(400)
    await adminPage.screenshot({ path: `${SHOTS}/admin-schedule-1440.png`, fullPage: true })
    evidence.extras.scheduleForm = await adminPage.evaluate(layoutProbe)
    await adminPage.keyboard.press("Escape")
  }

  await adminPage.setViewportSize({ width: 1440, height: 900 })
  await adminPage.goto(`${ORIGIN}/employers`)
  await adminPage.evaluate(() => { document.body.style.zoom = "1.25" })
  await adminPage.waitForTimeout(250)
  await adminPage.screenshot({ path: `${SHOTS}/admin-employers-zoom-125.png`, fullPage: true })
  evidence.extras.employersZoom125 = await adminPage.evaluate(layoutProbe)
  await adminPage.evaluate(() => { document.body.style.zoom = "2" })
  await adminPage.waitForTimeout(250)
  await adminPage.screenshot({ path: `${SHOTS}/admin-employers-zoom-200.png`, fullPage: true })
  evidence.extras.employersZoom200 = await adminPage.evaluate(layoutProbe)
  await adminPage.evaluate(() => { document.body.style.zoom = "1" })

  await adminPage.setViewportSize({ width: 375, height: 812 })
  await adminPage.goto(`${ORIGIN}/dashboard`)
  await adminPage.getByRole("button", { name: "Open menu" }).click()
  await adminPage.waitForTimeout(300)
  await adminPage.screenshot({ path: `${SHOTS}/admin-mobile-nav-375.png`, fullPage: true })
  evidence.extras.mobileNav = await adminPage.evaluate(layoutProbe)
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
    await visit(developerPage, name, path, evidence, representative)
  }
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
    await visit(clientPage, name, path, evidence, representative)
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
    await visit(employerPage, name, path, evidence, representative)
  }
  await employerContext.close()
} catch (error) {
  evidence.error = String(error?.message || error)
} finally {
  await browser.close()
  await cleanup()
  evidence.originalAfter = originalCounts()
  writeFileSync(`${OUT}/audit.json`, JSON.stringify(evidence, null, 2))
  const findings = []
  for (const [name, route] of Object.entries(evidence.routes)) {
    for (const [width, probe] of Object.entries(route.widths)) {
      if (probe.documentOverflow || probe.issues.length) {
        findings.push({ name, width, overflow: probe.documentOverflow, issues: probe.issues.slice(0, 12), h1s: probe.h1s, contentWidth: probe.contentWidth })
      }
    }
  }
  for (const [name, probe] of Object.entries(evidence.extras)) {
    if (probe?.documentOverflow || probe?.issues?.length) {
      findings.push({ name, overflow: probe.documentOverflow, issues: (probe.issues || []).slice(0, 12) })
    }
  }
  console.log(JSON.stringify({
    routes: Object.keys(evidence.routes).length,
    findings: findings.length,
    sample: findings.slice(0, 40),
    originalBefore: evidence.originalBefore,
    originalAfter: evidence.originalAfter,
    error: evidence.error || null,
  }, null, 2))
}
