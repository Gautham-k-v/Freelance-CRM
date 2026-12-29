#!/usr/bin/env node
/**
 * Independent fail-closed meeting-media watchdog.
 * Terminates affected rooms when authorization cannot be maintained.
 * Does not print secrets, tokens, or meeting titles.
 */
import { spawnSync } from "node:child_process"
import {
  COMMAND_OVERDUE_MS,
  WATCHDOG_INTERVAL_MS,
  WORKER_STALE_MS,
  livekitAdmin,
  livekitHealthy,
  serviceRpc,
} from "./meeting-media-local.mjs"

const LIVEKIT_CONTAINER = "freelance-crm-livekit-local"
let dbFailures = 0
let failClosedMemory = false

function stopLivekit() {
  spawnSync("docker", ["stop", LIVEKIT_CONTAINER], { encoding: "utf8" })
}

function startLivekit() {
  spawnSync("docker", ["start", LIVEKIT_CONTAINER], { encoding: "utf8" })
}

async function deleteRoom(room) {
  await livekitAdmin("DeleteRoom", { room }, room)
}

async function listMeetingRooms() {
  const payload = await livekitAdmin("ListRooms", {})
  return (payload.rooms || []).map((room) => room.name).filter((name) => String(name || "").startsWith("mtg_"))
}

async function setFailClosed(failClosed, reason, livekitStopped = null) {
  failClosedMemory = failClosed
  try {
    await serviceRpc("set_meeting_media_fail_closed", {
      p_fail_closed: failClosed,
      p_reason: reason,
      p_livekit_stopped: livekitStopped,
    })
  } catch {
    // Database may be unavailable. In-memory latch still blocks this process from clearing enforcement.
  }
}

async function enforceRooms(rooms, reason) {
  const unique = [...new Set(rooms.filter(Boolean))]
  if (!unique.length) {
    await setFailClosed(true, reason)
    return
  }
  try {
    for (const room of unique) await deleteRoom(room)
    await setFailClosed(true, reason, false)
  } catch {
    stopLivekit()
    await setFailClosed(true, "Media administration failed.", true)
  }
}

async function runOnce() {
  let health = null
  let pending = []
  let dbOk = true
  try {
    await serviceRpc("touch_meeting_media_heartbeat", { p_role: "watchdog" })
    health = await serviceRpc("get_meeting_media_authorization_health")
    pending = await serviceRpc("list_pending_meeting_media_rooms")
    if (!Array.isArray(pending)) pending = []
    dbFailures = 0
  } catch {
    dbOk = false
    dbFailures += 1
  }

  const livekitUp = await livekitHealthy()

  if (!dbOk && dbFailures >= 2) {
    try {
      const rooms = livekitUp ? await listMeetingRooms() : []
      await enforceRooms(rooms, "Authorization database is unavailable.")
    } catch {
      stopLivekit()
      failClosedMemory = true
    }
    return
  }

  if (!livekitUp) {
    if (health?.livekit_stopped) {
      await setFailClosed(true, "Media server is unavailable.", true)
      return
    }
    await setFailClosed(true, "Media server is unavailable.", false)
    return
  }

  const workerBeat = health?.worker_heartbeat_at ? Date.parse(health.worker_heartbeat_at) : 0
  const workerStale = !workerBeat || Date.now() - workerBeat > WORKER_STALE_MS
  const overdue = pending.filter((row) => Date.now() - Date.parse(row.oldest_created_at) >= COMMAND_OVERDUE_MS)
  const affected = (workerStale ? pending : overdue).map((row) => row.room_name)

  if (failClosedMemory && health && health.fail_closed !== true) {
    await setFailClosed(true, health.reason || "Authorization health is recovering.", health.livekit_stopped)
  }

  if (affected.length) {
    await enforceRooms(affected, workerStale ? "Reconciliation worker is unavailable." : "Revocation command processing is delayed.")
    return
  }

  if (health?.fail_closed || failClosedMemory) {
    if (health?.livekit_stopped) {
      if (!workerStale && dbOk) {
        startLivekit()
        await setFailClosed(true, "Media server is recovering.", false)
      }
      return
    }
    if (!workerStale && dbOk && livekitUp && pending.length === 0) {
      await setFailClosed(false, null, false)
      failClosedMemory = false
    }
  }
}

console.log("Local meeting media watchdog is running.")
await runOnce()
setInterval(() => {
  runOnce().catch(() => {})
}, WATCHDOG_INTERVAL_MS)
