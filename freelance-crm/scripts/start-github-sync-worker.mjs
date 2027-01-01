#!/usr/bin/env node
/**
 * Local GitHub synchronization worker.
 * Independent of meeting-media, payment, receipt, and notification workers.
 * Default interval is 15 minutes. Does not print secrets, tokens, or GitHub payloads.
 */
import { readFileSync } from "node:fs"
import { resolve } from "node:path"

const APP = resolve(new URL("..", import.meta.url).pathname)
const INTERVAL_MS = Number(process.env.GITHUB_SYNC_INTERVAL_MS || 900000)
let cycleRunning = false

function envValue(key) {
  const text = readFileSync(resolve(APP, "supabase/functions/.env.local"), "utf8")
  for (const line of text.split(/\r?\n/)) {
    if (line.startsWith(`${key}=`)) return line.slice(key.length + 1).trim()
  }
  return ""
}

async function cycle() {
  if (cycleRunning) {
    console.info("github sync", { skipped: "overlap" })
    return { skipped: true }
  }
  cycleRunning = true
  try {
    const url = envValue("SUPABASE_URL") || "http://127.0.0.1:54321"
    const secret = envValue("github_sync_secret")
    if (!secret) {
      console.info("github sync", { skipped: "not_configured" })
      return { skipped: true }
    }
    const response = await fetch(`${url}/functions/v1/github-sync-worker`, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "x-github-sync-secret": secret,
      },
      body: "{}",
    })
    const text = await response.text()
    let body = {}
    try {
      body = text ? JSON.parse(text) : {}
    } catch {
      body = {}
    }
    console.info("github sync", { status: response.status, claimed: body.claimed ?? 0, synchronized: body.synchronized ?? 0 })
    return body
  } finally {
    cycleRunning = false
  }
}

console.info("github sync", { started: true, interval_ms: INTERVAL_MS })
const once = process.argv.includes("--once")
await cycle()
if (!once) {
  setInterval(() => {
    cycle().catch(() => {
      console.error("github sync", "cycle_failed")
    })
  }, INTERVAL_MS)
}

export { cycle }
