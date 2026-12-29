#!/usr/bin/env node
/**
 * Local supervisor for the meeting-media worker and independent watchdog.
 * Restarts crashed processes and replaces a hung watchdog.
 * Does not start LiveKit and does not print secrets.
 */
import { spawn, spawnSync } from "node:child_process"
import { APP_ROOT, WATCHDOG_INTERVAL_MS, serviceRpc } from "./meeting-media-local.mjs"

const WORKER = "scripts/start-meeting-media-reconciler.mjs"
const WATCHDOG = "scripts/start-meeting-media-watchdog.mjs"
const WATCHDOG_STALE_MS = 3000

function pids(pattern) {
  const result = spawnSync("pgrep", ["-f", pattern], { encoding: "utf8" })
  return (result.stdout || "").trim().split("\n").filter(Boolean)
}

function start(script) {
  const child = spawn("node", [script], {
    cwd: APP_ROOT,
    detached: true,
    stdio: "ignore",
  })
  child.unref()
}

async function runOnce() {
  if (!pids(WORKER).length) start(WORKER)
  const watchdogPids = pids(WATCHDOG)
  if (!watchdogPids.length) {
    start(WATCHDOG)
    return
  }
  try {
    const health = await serviceRpc("get_meeting_media_authorization_health")
    const beat = health?.watchdog_heartbeat_at ? Date.parse(health.watchdog_heartbeat_at) : 0
    if (!beat || Date.now() - beat > WATCHDOG_STALE_MS) {
      for (const pid of watchdogPids) spawnSync("kill", ["-KILL", pid])
      start(WATCHDOG)
    }
  } catch {
    // Database health is enforced by the watchdog. Do not start LiveKit here.
  }
}

console.log("Local meeting media supervisor is running.")
await runOnce()
setInterval(() => {
  runOnce().catch(() => {})
}, Math.max(1000, WATCHDOG_INTERVAL_MS * 2))
