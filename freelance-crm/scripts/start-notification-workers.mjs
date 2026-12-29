#!/usr/bin/env node
/**
 * Local notification reminder and email workers.
 * Independent of the meeting-media watchdog, supervisor, and reconciler.
 * Does not print secrets, recipient addresses, or message bodies.
 */
import { readFileSync } from "node:fs"
import { resolve } from "node:path"

const APP = resolve(new URL("..", import.meta.url).pathname)
const INTERVAL_MS = Number(process.env.NOTIFICATION_WORKER_INTERVAL_MS || 30000)
let cycleRunning = false

function envValue(key) {
  const text = readFileSync(resolve(APP, "supabase/functions/.env.local"), "utf8")
  for (const line of text.split(/\r?\n/)) {
    if (line.startsWith(`${key}=`)) return line.slice(key.length + 1).trim()
  }
  return ""
}

async function rpc(name, body = {}) {
  const service = envValue("SUPABASE_SERVICE_ROLE_KEY")
  const response = await fetch(`http://127.0.0.1:54321/rest/v1/rpc/${name}`, {
    method: "POST",
    headers: {
      apikey: service,
      Authorization: `Bearer ${service}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify(body),
  })
  const text = await response.text()
  if (!response.ok) throw new Error(`${name} failed`)
  return text ? JSON.parse(text) : null
}

async function runEmailWorker() {
  const secret = envValue("email_worker_secret")
  const response = await fetch("http://127.0.0.1:54321/functions/v1/send-notification-email", {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      "x-email-worker-secret": secret,
    },
    body: "{}",
  })
  const payload = await response.json().catch(() => ({}))
  if (!response.ok) throw new Error("email worker failed")
  return payload
}

async function cycle() {
  if (cycleRunning) {
    console.info("notification workers", { skipped: "overlap" })
    return { skipped: true }
  }
  cycleRunning = true
  let locked = false
  try {
    locked = (await rpc("try_notification_scheduler_lock")) === true
    if (!locked) {
      console.info("notification workers", { skipped: "locked" })
      return { skipped: true }
    }
    const reminders = await rpc("run_notification_reminders")
    const email = await runEmailWorker()
    const result = {
      reminders,
      claimed: email.claimed ?? 0,
      sent: email.sent ?? 0,
      failed: email.failed ?? 0,
      mode: email.mode ?? "",
    }
    console.info("notification workers", result)
    return result
  } finally {
    if (locked) {
      try {
        await rpc("release_notification_scheduler_lock")
      } catch {
        console.error("notification workers", "unlock_failed")
      }
    }
    cycleRunning = false
  }
}

console.info("notification workers", { started: true, interval_ms: INTERVAL_MS })
const once = process.argv.includes("--once")
await cycle()
if (!once) {
  setInterval(() => {
    cycle().catch((error) => {
      console.error("notification workers", error instanceof Error ? error.message : "cycle_failed")
    })
  }, INTERVAL_MS)
}

export { cycle }
