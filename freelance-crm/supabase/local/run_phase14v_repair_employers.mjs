#!/usr/bin/env node
/**
 * Phase 14V-REPAIR Employers layout recapture.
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
const AFTER = `${OUT}/after`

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

async function cleanup(id) {
  if (!id) return
  psql(`delete from public.invite_password_ready where user_id='${id}'`)
  psql(`delete from public.account_lifecycle_audit where target_user_id='${id}' or actor_user_id='${id}'`)
  await admin(`/auth/v1/admin/users/${id}`, "DELETE")
}

function geometry() {
  const table = document.querySelector("table.data")
  const region = document.querySelector(".only-table")
  const headers = [...(table?.querySelectorAll("thead th") || [])].map((th) => ({
    text: th.textContent.trim(),
    width: Math.round(th.getBoundingClientRect().width),
    clipped: th.scrollWidth > th.clientWidth + 1,
  }))
  const rows = [...(table?.querySelectorAll("tbody tr") || [])].map((tr) => Math.round(tr.getBoundingClientRect().height))
  const readinessItems = [...document.querySelectorAll(".readiness-compact .readiness-list li")].map((li) => {
    const label = li.querySelector("span")
    const value = li.querySelector("strong")
    const lr = label?.getBoundingClientRect()
    const vr = value?.getBoundingClientRect()
    const overlap = Boolean(lr && vr && !(lr.right <= vr.left + 1 || vr.right <= lr.left + 1 || lr.bottom <= vr.top + 1 || vr.bottom <= lr.top + 1))
    return {
      liW: Math.round(li.getBoundingClientRect().width),
      labelW: Math.round(lr?.width || 0),
      valueW: Math.round(vr?.width || 0),
      overlap,
    }
  })
  const created = [...(table?.querySelectorAll("thead th") || [])].find((th) => th.textContent.trim() === "Created")
  return {
    viewport: window.innerWidth,
    contentWidth: Math.round(document.querySelector(".content")?.getBoundingClientRect().width || 0),
    tableWidth: Math.round(table?.getBoundingClientRect().width || 0),
    regionClient: region?.clientWidth || 0,
    regionScroll: region?.scrollWidth || 0,
    documentOverflow: document.documentElement.scrollWidth > document.documentElement.clientWidth + 1,
    headers,
    rowHeights: rows,
    readinessItems,
    createdClipped: created ? created.scrollWidth > created.clientWidth + 1 : null,
    createdText: created?.textContent.trim() || "",
    activeReasonVisible: document.body.innerText.includes("That account is not waiting for approval."),
    compactCount: document.querySelectorAll(".readiness-compact").length,
  }
}

mkdirSync(AFTER, { recursive: true })
const marker = `phase14v-repair-${randomUUID().slice(0, 8)}`
const evidence = { marker, originalUsers: psql("select count(*) from auth.users"), widths: {} }
let fixtureId = null
const browser = await chromium.launch({ headless: true })

try {
  fixtureId = await createUser(`${marker}-admin@example.invalid`)
  psql(`insert into public.invite_password_ready (user_id) values ('${fixtureId}') on conflict do nothing`)
  psql(`update public.profiles set role='admin', status='active', full_name='Phase 14V Repair Admin' where id='${fixtureId}'`)
  const context = await browser.newContext({ viewport: { width: 1440, height: 900 } })
  const page = await context.newPage()
  await page.goto(`${ORIGIN}/login/admin`)
  await page.fill("#login-email", `${marker}-admin@example.invalid`)
  await page.fill("#login-password", PASSWORD)
  await page.getByRole("button", { name: "Sign in" }).click()
  await page.waitForURL((url) => !url.pathname.startsWith("/login"), { timeout: 15000 })
  await page.goto(`${ORIGIN}/employers`, { waitUntil: "domcontentloaded" })
  await page.getByRole("heading", { name: "Employers" }).waitFor({ timeout: 15000 })
  await page.waitForTimeout(800)

  for (const width of [1920, 1600, 1440, 1366, 1280, 1024, 768, 600, 430, 390, 375, 320]) {
    await page.setViewportSize({ width, height: width <= 430 ? 812 : 900 })
    await page.waitForTimeout(250)
    await page.screenshot({ path: `${AFTER}/employers-${width}.png`, fullPage: true })
    evidence.widths[width] = await page.evaluate(geometry)
  }

  await page.setViewportSize({ width: 1440, height: 900 })
  await page.goto(`${ORIGIN}/developers`, { waitUntil: "domcontentloaded" })
  await page.waitForTimeout(800)
  await page.screenshot({ path: `${AFTER}/developers-1440.png`, fullPage: true })
  evidence.developers1440 = await page.evaluate(geometry)

  await context.close()
} catch (error) {
  evidence.error = String(error?.message || error)
} finally {
  await browser.close()
  await cleanup(fixtureId)
  evidence.usersAfter = psql("select count(*) from auth.users")
  evidence.fixturesAfter = psql("select count(*) from public.profiles where email like 'phase14v-repair-%'")
  writeFileSync(`${OUT}/after-employers.json`, JSON.stringify(evidence, null, 2))
  const summary = {
    error: evidence.error || null,
    usersAfter: evidence.usersAfter,
    fixturesAfter: evidence.fixturesAfter,
    employers1440: evidence.widths[1440] || null,
    employers1366: evidence.widths[1366] || null,
    employers375: evidence.widths[375] || null,
    developers1440: evidence.developers1440 || null,
  }
  console.log(JSON.stringify(summary, null, 2))
}
