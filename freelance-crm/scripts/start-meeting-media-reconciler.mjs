#!/usr/bin/env node
/**
 * Local independent meeting-media reconciler.
 * Retries pending LiveKit administration without a browser timer.
 * Does not print secrets, tokens, or meeting titles.
 */
import { spawnSync } from "node:child_process"
import { dirname, resolve } from "node:path"
import { fileURLToPath } from "node:url"
import { WORKER_CYCLE_TIMEOUT_MS, WORKER_INTERVAL_MS } from "./meeting-media-deadline.mjs"

const root = resolve(dirname(fileURLToPath(import.meta.url)), "..")
const script = resolve(root, "supabase/local/reconcile_meeting_media.py")

function runOnce() {
  const result = spawnSync("python3", [script], { encoding: "utf8", timeout: WORKER_CYCLE_TIMEOUT_MS })
  if (result.status !== 0) {
    const detail = (result.stderr || result.stdout || "reconcile failed").trim().split("\n")[0]
    console.error(`Meeting media reconciliation failed: ${detail.slice(0, 160)}`)
  }
}

console.log("Local meeting media reconciler is running.")
runOnce()
setInterval(runOnce, WORKER_INTERVAL_MS)
