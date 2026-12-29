#!/usr/bin/env node
/**
 * Independent fail-closed meeting-media watchdog.
 * Terminates affected rooms when authorization cannot be maintained.
 * Does not print secrets, tokens, or meeting titles.
 */
import { spawnSync } from "node:child_process"
import {
  COMMAND_OVERDUE_MS,
  EMERGENCY_RESERVE_MS,
  ENFORCED_BOUND_MS,
  OP_CAP_MS,
  TOKEN_RESTART_HOLD_MS,
  WATCHDOG_INTERVAL_MS,
  WORKER_STALE_MS,
  livekitAdmin,
  livekitHealthy,
  serviceRpc,
} from "./meeting-media-local.mjs"
import {
  commandDeadlineMs,
  commandIsOverdue,
  monotonicNowMs,
  operationTimeoutMs,
  parseTimeMs,
  preserveDeadlineMs,
  remainingFromDurableDeadline,
  shouldEmergencyTerminate,
  workerIsStale,
  workerSuccessIsStale,
} from "./meeting-media-deadline.mjs"

const LIVEKIT_CONTAINER = "freelance-crm-livekit-local"
let dbFailures = 0
let failClosedMemory = true
let cycleRunning = false
let firstPendingMonoMs = 0
let memoryDeadlineWallMs = 0
let lastLivekitStartedAt = ""

function dockerInspect(format, timeoutMs = OP_CAP_MS) {
  const result = spawnSync(
    "docker",
    ["inspect", "-f", format, LIVEKIT_CONTAINER],
    { encoding: "utf8", timeout: Math.max(1, timeoutMs) },
  )
  return (result.stdout || "").trim()
}

function livekitContainerRunning(timeoutMs = OP_CAP_MS) {
  return dockerInspect("{{.State.Running}}", timeoutMs) === "true"
}

function emergencyStopLivekit(timeoutMs) {
  const budget = Math.max(1, timeoutMs)
  const started = monotonicNowMs()
  spawnSync("docker", ["kill", "--signal", "KILL", LIVEKIT_CONTAINER], { encoding: "utf8", timeout: budget })
  while (monotonicNowMs() - started < budget) {
    const running = livekitContainerRunning(Math.min(OP_CAP_MS, budget))
    if (!running) return true
    spawnSync("docker", ["kill", "--signal", "KILL", LIVEKIT_CONTAINER], {
      encoding: "utf8",
      timeout: Math.min(OP_CAP_MS, budget),
    })
  }
  return !livekitContainerRunning(Math.min(OP_CAP_MS, budget))
}

function startLivekit() {
  spawnSync("docker", ["start", LIVEKIT_CONTAINER], { encoding: "utf8", timeout: 2000 })
}

async function deleteRoom(room, timeoutMs) {
  await livekitAdmin("DeleteRoom", { room }, room, timeoutMs)
}

async function listMeetingRooms(timeoutMs) {
  const payload = await livekitAdmin("ListRooms", {}, "", timeoutMs)
  return (payload.rooms || []).map((room) => room.name).filter((name) => String(name || "").startsWith("mtg_"))
}

async function setFailClosed(failClosed, reason, livekitStopped = null, timeoutMs = OP_CAP_MS) {
  failClosedMemory = failClosed
  try {
    await serviceRpc("set_meeting_media_fail_closed", {
      p_fail_closed: failClosed,
      p_reason: reason,
      p_livekit_stopped: livekitStopped,
    }, timeoutMs)
  } catch {
    // Database may be unavailable. In-memory latch still blocks this process from clearing enforcement.
  }
}

async function persistDeadline(deadlineWallMs, timeoutMs) {
  memoryDeadlineWallMs = preserveDeadlineMs(memoryDeadlineWallMs, deadlineWallMs)
  if (!deadlineWallMs) return
  try {
    await serviceRpc("set_meeting_media_enforcement_deadline", {
      p_deadline: new Date(deadlineWallMs).toISOString(),
    }, timeoutMs)
  } catch {
    // Durable deadline is best-effort while the database is unavailable.
  }
}

async function clearDeadline(timeoutMs) {
  memoryDeadlineWallMs = 0
  firstPendingMonoMs = 0
  try {
    await serviceRpc("set_meeting_media_enforcement_deadline", { p_deadline: null }, timeoutMs)
  } catch {
    // Ignore database errors while recovering.
  }
}

function currentRemaining(health, nowWallMs, nowMonoMs) {
  const durable = parseTimeMs(health?.enforcement_deadline_at) || memoryDeadlineWallMs
  if (!durable && !firstPendingMonoMs) return ENFORCED_BOUND_MS
  if (!firstPendingMonoMs) firstPendingMonoMs = nowMonoMs
  return remainingFromDurableDeadline({
    durableDeadlineMs: durable || (nowWallMs + ENFORCED_BOUND_MS),
    firstObservedMonoMs: firstPendingMonoMs,
    nowMonoMs,
    nowWallMs,
  })
}

async function enforceRooms(rooms, reason, remaining) {
  const unique = [...new Set(rooms.filter(Boolean))]
  if (shouldEmergencyTerminate(remaining) || !unique.length) {
    const stopped = emergencyStopLivekit(Math.max(EMERGENCY_RESERVE_MS, remaining || EMERGENCY_RESERVE_MS))
    await setFailClosed(true, stopped ? reason : "Media server termination could not be verified.", true)
    return
  }

  const timeoutMs = operationTimeoutMs(remaining)
  if (timeoutMs <= 0) {
    const stopped = emergencyStopLivekit(EMERGENCY_RESERVE_MS)
    await setFailClosed(true, stopped ? reason : "Media server termination could not be verified.", true)
    return
  }

  try {
    for (const room of unique) {
      const roomRemaining = remaining - (unique.indexOf(room) * timeoutMs)
      if (shouldEmergencyTerminate(roomRemaining)) {
        throw new Error("reserve")
      }
      await deleteRoom(room, operationTimeoutMs(roomRemaining) || timeoutMs)
    }
    await setFailClosed(true, reason, false)
  } catch {
    const stopped = emergencyStopLivekit(EMERGENCY_RESERVE_MS)
    await setFailClosed(true, stopped ? "Media administration failed." : "Media server termination could not be verified.", true)
  }
}

async function markStartup(complete, timeoutMs) {
  try {
    await serviceRpc("set_meeting_media_startup_state", {
      p_startup_complete: complete,
      p_recovery_complete: complete,
      p_admission_ready: complete,
    }, timeoutMs)
  } catch {
    // Admission remains denied if startup state cannot be written.
  }
}

async function persistLivekitIdentity(startedAt, restoreComplete, timeoutMs) {
  try {
    await serviceRpc("set_meeting_media_livekit_identity", {
      p_started_at: startedAt || "",
      p_restore_complete: restoreComplete,
    }, timeoutMs)
  } catch {
    failClosedMemory = true
  }
}

async function writeRestartHold(nowWallMs, timeoutMs) {
  try {
    await serviceRpc("set_meeting_media_restart_hold", {
      p_hold_until: new Date(nowWallMs + TOKEN_RESTART_HOLD_MS).toISOString(),
    }, timeoutMs)
    await setFailClosed(true, "Media server restart hold is active.", false)
  } catch {
    failClosedMemory = true
  }
}

async function runOnce() {
  const nowMonoMs = monotonicNowMs()
  const nowWallMs = Date.now()
  let health = null
  let pending = []
  let dbOk = true
  let snapshotTimeout = OP_CAP_MS

  const livekitUpPromise = livekitHealthy(OP_CAP_MS)

  try {
    await serviceRpc("touch_meeting_media_heartbeat", { p_role: "watchdog" }, snapshotTimeout)
    const snapshot = await serviceRpc("get_meeting_media_enforcement_snapshot", {}, snapshotTimeout)
    health = snapshot?.health || snapshot
    pending = Array.isArray(snapshot?.pending) ? snapshot.pending : []
    dbFailures = 0
  } catch {
    dbOk = false
    dbFailures += 1
  }

  const livekitUp = await livekitUpPromise
  const remaining = currentRemaining(health, nowWallMs, nowMonoMs)

  const startedAt = livekitContainerRunning() ? dockerInspect("{{.State.StartedAt}}") : ""
  const persistedStartedAt = health?.livekit_started_at || lastLivekitStartedAt
  if (!livekitUp) {
    const stopped = !livekitContainerRunning()
    if (health?.livekit_stopped !== true) {
      await writeRestartHold(nowWallMs, OP_CAP_MS)
    }
    await persistLivekitIdentity(persistedStartedAt, false, OP_CAP_MS)
    await setFailClosed(true, "Media server is unavailable.", stopped)
    await markStartup(false, OP_CAP_MS)
    if (stopped && dbOk && health && !workerIsStale(health, nowWallMs, WORKER_STALE_MS)) {
      startLivekit()
    }
    return
  }

  const restarted = Boolean(
    (startedAt && persistedStartedAt && startedAt !== persistedStartedAt)
    || (livekitUp && health?.livekit_stopped === true),
  )
  const holdUntil = parseTimeMs(health?.restart_hold_until)
  const holdActive = Boolean(holdUntil && nowWallMs < holdUntil)
  if (restarted) {
    await persistLivekitIdentity(startedAt, false, OP_CAP_MS)
    await writeRestartHold(nowWallMs, OP_CAP_MS)
  } else if (startedAt && health?.restart_restore_complete !== true) {
    if (!holdActive) await writeRestartHold(nowWallMs, OP_CAP_MS)
    else await persistLivekitIdentity(startedAt, true, OP_CAP_MS)
  } else if (startedAt) {
    await persistLivekitIdentity(startedAt, true, OP_CAP_MS)
  }
  if (startedAt) lastLivekitStartedAt = startedAt

  if (!dbOk && dbFailures >= 2) {
    if (!firstPendingMonoMs) firstPendingMonoMs = nowMonoMs
    if (!memoryDeadlineWallMs) memoryDeadlineWallMs = nowWallMs + ENFORCED_BOUND_MS
    const dbRemaining = currentRemaining(health, nowWallMs, nowMonoMs)
    try {
      const rooms = livekitUp ? await listMeetingRooms(operationTimeoutMs(dbRemaining) || OP_CAP_MS) : []
      await enforceRooms(rooms, "Authorization database is unavailable.", dbRemaining)
    } catch {
      const stopped = emergencyStopLivekit(EMERGENCY_RESERVE_MS)
      failClosedMemory = true
      await setFailClosed(true, "Authorization database is unavailable.", stopped)
    }
    return
  }

  if (!dbOk) {
    await setFailClosed(true, "Authorization database is unavailable.", false)
    return
  }

  const workerStale = workerIsStale(health, nowWallMs, WORKER_STALE_MS)
  const successStale = workerSuccessIsStale(health, nowWallMs)
  const overdue = pending.filter((row) => commandIsOverdue(parseTimeMs(row.oldest_created_at), nowWallMs, COMMAND_OVERDUE_MS))
  const oldestPending = pending.reduce((min, row) => {
    const created = parseTimeMs(row.oldest_created_at)
    return created && (!min || created < min) ? created : min
  }, 0)

  if (oldestPending) {
    const candidate = commandDeadlineMs(oldestPending, ENFORCED_BOUND_MS)
    const durable = preserveDeadlineMs(parseTimeMs(health?.enforcement_deadline_at), preserveDeadlineMs(memoryDeadlineWallMs, candidate))
    await persistDeadline(durable, operationTimeoutMs(remaining) || OP_CAP_MS)
    if (!firstPendingMonoMs) firstPendingMonoMs = nowMonoMs
  } else if (!failClosedMemory && health?.fail_closed !== true) {
    await clearDeadline(OP_CAP_MS)
  }

  const enforceRemaining = currentRemaining(health, nowWallMs, nowMonoMs)
  const affected = (workerStale || successStale ? pending : overdue).map((row) => row.room_name)

  if (failClosedMemory && health && health.fail_closed !== true) {
    await setFailClosed(true, health.reason || "Authorization health is recovering.", health.livekit_stopped)
  }

  if (pending.length && shouldEmergencyTerminate(enforceRemaining)) {
    await enforceRooms(pending.map((row) => row.room_name), "Revocation enforcement deadline is exhausted.", enforceRemaining)
    return
  }

  if (affected.length) {
    await enforceRooms(
      affected,
      workerStale || successStale ? "Reconciliation worker is unavailable." : "Revocation command processing is delayed.",
      enforceRemaining,
    )
    return
  }

  const recoveryHoldActive = restarted || holdActive
  const recovered = !workerStale && !successStale && dbOk && livekitUp && pending.length === 0 && !recoveryHoldActive

  if (health?.fail_closed || failClosedMemory || health?.startup_complete !== true) {
    if (health?.livekit_stopped) {
      if (!workerStale && dbOk) {
        startLivekit()
        await setFailClosed(true, "Media server is recovering.", false)
      }
      await markStartup(false, OP_CAP_MS)
      return
    }
    if (recovered) {
      await setFailClosed(false, null, false)
      await markStartup(true, OP_CAP_MS)
      failClosedMemory = false
      await clearDeadline(OP_CAP_MS)
      return
    }
    await markStartup(false, OP_CAP_MS)
  }
}

console.log("Local meeting media watchdog is running.")
await serviceRpc("set_meeting_media_fail_closed", {
  p_fail_closed: true,
  p_reason: "Media authorization startup is incomplete.",
  p_livekit_stopped: null,
}).catch(() => {})
await markStartup(false, OP_CAP_MS)
await runOnce()
setInterval(() => {
  if (cycleRunning) return
  cycleRunning = true
  runOnce().catch(() => {}).finally(() => {
    cycleRunning = false
  })
}, WATCHDOG_INTERVAL_MS)
