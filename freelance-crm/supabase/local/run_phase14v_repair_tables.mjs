#!/usr/bin/env node
/**
 * Recapture high-risk admin tables after long-content wrapping.
 * Screenshots stay gitignored. Does not print secrets or original emails.
 */
import { chromium } from "playwright"
import { mkdirSync, writeFileSync, readFileSync } from "node:fs"
import { spawnSync } from "node:child_process"
import { randomUUID } from "node:crypto"

const APP = "/Users/gautham/Desktop/Freelance-CRM/freelance-crm"
const API = "http://127.0.0.1:54321"
const ORIGIN = "http://127.0.0.1:5173"
const PASSWORD = "Phase14Meet1"
const OUT = `${APP}/supabase/local/phase14v-repair-screens/tables`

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

async function cleanup() {
  const userRows = psql("select id from public.profiles where email like 'phase14v-repair-%@example.invalid'")
  const fixtureIds = userRows ? userRows.split("\n").filter(Boolean) : []
  const projectRows = psql("select id from public.projects where name like 'phase14v-repair-%'")
  const projectIds = projectRows ? projectRows.split("\n").filter(Boolean) : []
  if (fixtureIds.length) {
    const list = fixtureIds.map((id) => `'${id}'`).join(",")
    psql(`delete from public.salary_records where employee_user_id in (${list}) or notes like 'phase14v-repair-%'`)
    psql(`delete from public.expenses where title like 'phase14v-repair-%' or created_by in (${list})`)
    psql("alter table public.invoice_items disable trigger invoice_items_guard")
    psql("alter table public.invoices disable trigger invoices_guard_delete")
    try {
      psql(`delete from public.invoice_items where invoice_id in (select id from public.invoices where client_user_id in (${list}) or notes like 'phase14v-repair-%')`)
      psql(`delete from public.invoices where client_user_id in (${list}) or notes like 'phase14v-repair-%'`)
    } finally {
      psql("alter table public.invoices enable trigger invoices_guard_delete")
      psql("alter table public.invoice_items enable trigger invoice_items_guard")
    }
  }
  if (projectIds.length || fixtureIds.length) {
    const projectList = projectIds.length ? projectIds.join(",") : "null"
    const userList = fixtureIds.length ? fixtureIds.map((id) => `'${id}'`).join(",") : "null"
    psql(`delete from public.tasks where title like 'phase14v-repair-%' or project_id in (${projectList})`)
    psql(`delete from public.conversations where project_id in (${projectList})`)
    psql(`delete from public.projects where id in (${projectList})`)
    void userList
  }
  psql("delete from public.leads where name like 'phase14v-repair-%'")
  for (const id of fixtureIds) {
    psql(`delete from public.invite_password_ready where user_id='${id}'`)
    psql(`delete from public.employees where user_id='${id}'`)
    psql(`delete from public.clients where user_id='${id}'`)
    psql(`delete from public.employers where user_id='${id}'`)
    psql(`delete from public.account_lifecycle_audit where target_user_id='${id}' or actor_user_id='${id}'`)
    await admin(`/auth/v1/admin/users/${id}`, "DELETE")
  }
}

mkdirSync(OUT, { recursive: true })
const marker = `phase14v-repair-${randomUUID().slice(0, 8)}`
const evidence = { marker, usersBefore: psql("select count(*) from auth.users") }
const browser = await chromium.launch({ headless: true })
try {
  await cleanup()
  const ids = {}
  for (const role of ["admin", "developer", "client", "employer"]) {
    const created = await admin("/auth/v1/admin/users", "POST", {
      email: `${marker}-${role}@example.invalid`, password: PASSWORD, email_confirm: true, app_metadata: { crm_provisioned: "admin_fixture" },
    })
    ids[role] = created.body.id
    psql(`insert into public.invite_password_ready (user_id) values ('${ids[role]}') on conflict do nothing`)
    psql(`update public.profiles set role='${role}', status='active', full_name='Phase 14V Repair ${role} With A Very Long Display Name' where id='${ids[role]}'`)
  }
  const pending = await admin("/auth/v1/admin/users", "POST", {
    email: `${marker}-pending-employer-with-a-very-long-local-part@example.invalid`, password: PASSWORD, email_confirm: true, app_metadata: { crm_provisioned: "admin_fixture" },
  })
  ids.pending = pending.body.id
  psql(`update public.profiles set role='employer', status='pending_approval', full_name='Pending Employer With An Exceptionally Long Legal Name', account_origin='public' where id='${ids.pending}'`)
  psql(`insert into public.clients (user_id, company_name) values ('${ids.client}', 'Phase 14V Repair Client Company With A Very Long Trading Name')`)
  psql(`insert into public.employees (user_id, employee_code, designation) values ('${ids.developer}', 'P14VRDEV', 'Principal Solutions Architect')`)
  psql(`insert into public.employers (user_id, company_name) values ('${ids.employer}', 'Phase 14V Repair Employer Company With A Very Long Trading Name')`)
  psql(`insert into public.employers (user_id, company_name) values ('${ids.pending}', 'Pending Employer Company With A Very Long Trading Name')`)
  const lead = psql(`insert into public.leads (name, email, phone, service_required, budget, status) values ('phase14v-repair-lead-with-a-very-long-organization-name', '${marker}-lead-with-a-very-long-local-part@example.invalid', '9999999999', 'Enterprise CRM implementation and migration', 12500000, 'new') returning id`)
  const project = psql(`insert into public.projects (lead_id, name, budget, status, client_user_id, developer_user_id, employer_user_id) values (${lead}, 'phase14v-repair-project-with-an-exceptionally-long-delivery-title', 12500000, 'in_progress', '${ids.client}', '${ids.developer}', '${ids.employer}') returning id`)
  psql(`insert into public.project_assignments (project_id, user_id, project_role) values (${project}, '${ids.developer}', 'lead') on conflict do nothing`)
  psql(`insert into public.tasks (title, description, project_id, assignee_user_id, status, priority) values ('phase14v-repair-task-with-an-exceptionally-long-implementation-title', 'Long fixture description used to verify wrapping.', ${project}, '${ids.developer}', 'todo', 'high')`)
  psql(`insert into public.expenses (title, amount, category, expense_date, created_by) values ('phase14v-repair-expense-with-a-very-long-vendor-and-purpose-title', 9876543.21, 'software', current_date, '${ids.admin}')`)
  psql(`insert into public.salary_records (employee_user_id, pay_type, period_start, period_end, gross_amount, status, notes, created_by) values ('${ids.developer}', 'monthly', date_trunc('month', current_date)::date, (date_trunc('month', current_date) + interval '1 month - 1 day')::date, 9876543.21, 'pending', 'phase14v-repair-salary', '${ids.admin}')`)
  const invoice = psql(`insert into public.invoices (invoice_number, client_user_id, project_id, due_date, subtotal, tax_rate, tax_amount, total_amount, status, notes) values ('P14VR-${marker.slice(-8)}', '${ids.client}', ${project}, current_date + 14, 9876543.21, 18, 1777777.78, 11654321.00, 'draft', 'phase14v-repair-invoice') returning id`)
  psql(`insert into public.invoice_items (invoice_id, description, quantity, unit_price) values ('${invoice}', 'phase14v-repair invoice line with a very long professional services description', 1, 9876543.21)`)
  psql(`update public.invoices set status='sent' where id='${invoice}'`)

  const context = await browser.newContext({ viewport: { width: 1440, height: 900 } })
  const page = await context.newPage()
  await page.goto(`${ORIGIN}/login/admin`)
  await page.fill("#login-email", `${marker}-admin@example.invalid`)
  await page.fill("#login-password", PASSWORD)
  await page.getByRole("button", { name: "Sign in" }).click()
  await page.waitForURL((url) => !url.pathname.startsWith("/login"), { timeout: 15000 })

  const shots = {}
  for (const [name, path] of [
    ["employers", "/employers"],
    ["developers", "/developers"],
    ["clients", "/clients"],
    ["leads", "/leads"],
    ["tasks", "/tasks"],
    ["invoices", "/invoices"],
    ["payments", "/payments"],
    ["expenses", "/expenses"],
    ["dashboard", "/dashboard"],
  ]) {
    await page.goto(`${ORIGIN}${path}`, { waitUntil: "domcontentloaded" })
    await page.waitForTimeout(1400)
    for (const width of [1920, 1440, 1366, 1280]) {
      await page.setViewportSize({ width, height: 900 })
      await page.waitForTimeout(200)
      await page.screenshot({ path: `${OUT}/${name}-${width}.png`, fullPage: false })
      shots[`${name}-${width}`] = await page.evaluate(() => {
        const headers = [...document.querySelectorAll("table.data thead th")].filter((th) => th.getBoundingClientRect().width > 0).map((th) => th.textContent.trim())
        const region = document.querySelector(".only-table")
        return {
          headers,
          regionClient: region?.clientWidth || 0,
          regionScroll: region?.scrollWidth || 0,
          overflow: document.documentElement.scrollWidth > document.documentElement.clientWidth + 1,
        }
      })
    }
  }
  evidence.shots = shots
  await context.close()
} catch (error) {
  evidence.error = String(error?.message || error)
} finally {
  await browser.close()
  await cleanup()
  evidence.usersAfter = psql("select count(*) from auth.users")
  writeFileSync(`${OUT}/tables.json`, JSON.stringify(evidence, null, 2))
  console.log(JSON.stringify({ error: evidence.error || null, usersAfter: evidence.usersAfter, shots: evidence.shots }, null, 2))
}
