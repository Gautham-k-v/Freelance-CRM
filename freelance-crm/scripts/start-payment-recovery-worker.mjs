#!/usr/bin/env node
/**
 * Local payment recovery worker.
 * Independent of meeting-media workers and notification delivery.
 * Does not print secrets, provider payloads, or payment credentials.
 */
import { readFileSync } from "node:fs"
import { resolve } from "node:path"

const APP = resolve(new URL("..", import.meta.url).pathname)
const INTERVAL_MS = Number(process.env.PAYMENT_RECOVERY_INTERVAL_MS || 60000)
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
    console.info("payment recovery", { skipped: "overlap" })
    return { skipped: true }
  }
  cycleRunning = true
  try {
    const secret = envValue("payment_recovery_secret")
    const anon = envValue("SUPABASE_ANON_KEY")
    if (!secret) throw new Error("recovery secret missing")
    if (!anon) throw new Error("local anon key missing")
    const response = await fetch("http://127.0.0.1:54321/functions/v1/razorpay-reconcile", {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        Authorization: `Bearer ${anon}`,
        apikey: anon,
        "x-payment-recovery-secret": secret,
      },
      body: "{}",
    })
    const payload = await response.json().catch(() => ({}))
    if (!response.ok) throw new Error(`recovery worker failed (${response.status})`)
    const result = {
      skipped: payload.skipped || "",
      claimed: payload.claimed ?? 0,
    }
    console.info("payment recovery", result)
    return result
  } finally {
    cycleRunning = false
  }
}

console.info("payment recovery", { started: true, interval_ms: INTERVAL_MS })
const once = process.argv.includes("--once")
await cycle()
if (!once) {
  setInterval(() => {
    cycle().catch((error) => {
      console.error("payment recovery", error instanceof Error ? error.message : "cycle_failed")
    })
  }, INTERVAL_MS)
}

export { cycle }
