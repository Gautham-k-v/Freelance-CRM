#!/usr/bin/env node
/**
 * Local supervisor for the meeting-media worker and independent watchdog.
 * Restarts crashed processes and replaces a hung watchdog or worker.
 * Does not start LiveKit and does not print secrets.
 */
import { spawn, spawnSync } from "node:child_process"
import {
  APP_ROOT,
  OP_CAP_MS,
  SUPERVISOR_INTERVAL_MS,
  WATCHDOG_STALE_MS,
  WORKER_STALE_MS,
  serviceRpc,
} from "./meeting-media-local.mjs"
import { parseTimeMs, watchdogIsStale, workerIsStale } from "./meeting-media-deadline.mjs"

const WORKER = "scripts/start-meeting-media-reconciler.mjs"
const WATCHDOG = "scripts/start-meeting-media-watchdog.mjs"
const GATE = "scripts/start-meeting-media-gate.mjs"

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

function killPids(values) {
  for (const pid of values) spawnSync("kill", ["-KILL", pid])
}

async function runOnce() {
  try {
    await serviceRpc("touch_meeting_media_heartbeat", { p_role: "supervisor" }, OP_CAP_MS)
  } catch {
    // Supervisor liveness is advisory. Watchdog enforcement does not depend on this write.
  }

  if (!pids(WORKER).length && !pids("reconcile_meeting_media.py").length) start(WORKER)
  const watchdogPids = pids(WATCHDOG)
  if (!watchdogPids.length) start(WATCHDOG)
  if (!pids(GATE).length) start(GATE)

  try {
    const health = await serviceRpc("get_meeting_media_authorization_health", {}, OP_CAP_MS)
    const now = Date.now()
    if (watchdogPids.length && watchdogIsStale(health, now, WATCHDOG_STALE_MS)) {
      killPids(watchdogPids)
      start(WATCHDOG)
    }
    const workerPids = pids(WORKER)
    if (workerPids.length && workerIsStale(health, now, WORKER_STALE_MS) && parseTimeMs(health?.worker_heartbeat_at)) {
      killPids(workerPids)
      spawnSync("pkill", ["-KILL", "-f", "reconcile_meeting_media.py"], { encoding: "utf8" })
      start(WORKER)
    }
  } catch {
    // Database health is enforced by the watchdog. Do not start LiveKit here.
  }
}

console.log("Local meeting media supervisor is running.")
await runOnce()
setInterval(() => {
  runOnce().catch(() => {})
}, SUPERVISOR_INTERVAL_MS)
