/**
 * Coordinated meeting-media enforcement deadlines.
 * Pure helpers for watchdog, admission, and deterministic tests.
 * Does not read secrets or print tokens.
 */

export const ENFORCED_BOUND_MS = 8000
export const EMERGENCY_RESERVE_MS = 1500
export const OP_CAP_MS = 400
export const WATCHDOG_INTERVAL_MS = 250
export const WORKER_INTERVAL_MS = 500
export const WORKER_CYCLE_TIMEOUT_MS = 1500
export const WORKER_STALE_MS = 2000
export const WORKER_SUCCESS_STALE_MS = 2500
export const COMMAND_OVERDUE_MS = 3500
export const SUPERVISOR_INTERVAL_MS = 500
export const WATCHDOG_STALE_MS = 1500
export const JOIN_TOKEN_TTL_MS = 60000
export const TOKEN_CLOCK_TOLERANCE_MS = 5000
export const TOKEN_RESTART_HOLD_MS = JOIN_TOKEN_TTL_MS + TOKEN_CLOCK_TOLERANCE_MS
export const LIVEKIT_INTERNAL_PORT = 17890
export const LIVEKIT_BACKEND_PORT = 17891
export const LIVEKIT_CLIENT_PORT = 7880
export const PREVIOUS_DB_RPC_TIMEOUT_MS = 1500
export const PREVIOUS_SEQUENTIAL_DB_RPCS = 3

export function monotonicNowMs(nowNs = process.hrtime.bigint()) {
  return Number(nowNs / 1000000n)
}

export function parseTimeMs(value) {
  if (value == null || value === "") return 0
  if (typeof value === "number" && Number.isFinite(value)) return value
  const parsed = Date.parse(String(value))
  return Number.isFinite(parsed) ? parsed : 0
}

export function isStale(timestampMs, nowMs, thresholdMs) {
  if (!timestampMs || !Number.isFinite(timestampMs) || !Number.isFinite(nowMs)) return true
  return nowMs - timestampMs > thresholdMs
}

export function remainingMs(deadlineMs, nowMs) {
  if (!Number.isFinite(deadlineMs) || !Number.isFinite(nowMs)) return 0
  return Math.max(0, deadlineMs - nowMs)
}

export function commandDeadlineMs(createdAtMs, boundMs = ENFORCED_BOUND_MS) {
  if (!createdAtMs) return 0
  return createdAtMs + boundMs
}

export function preserveDeadlineMs(existingDeadlineMs, candidateDeadlineMs) {
  if (!existingDeadlineMs) return candidateDeadlineMs || 0
  if (!candidateDeadlineMs) return existingDeadlineMs
  return Math.min(existingDeadlineMs, candidateDeadlineMs)
}

export function usableBudgetMs(remaining, reserveMs = EMERGENCY_RESERVE_MS) {
  return Math.max(0, remaining - reserveMs)
}

export function operationTimeoutMs(remaining, reserveMs = EMERGENCY_RESERVE_MS, capMs = OP_CAP_MS) {
  const usable = usableBudgetMs(remaining, reserveMs)
  if (usable <= 0) return 0
  return Math.min(capMs, usable)
}

export function shouldEmergencyTerminate(remaining, reserveMs = EMERGENCY_RESERVE_MS) {
  return remaining <= reserveMs
}

export function sequentialIndependentTimeoutMs(count, timeoutMs) {
  return count * timeoutMs
}

export function accumulateSharedTimeouts(remainingStartMs, attempts, reserveMs = EMERGENCY_RESERVE_MS, capMs = OP_CAP_MS) {
  let remaining = remainingStartMs
  const timeouts = []
  for (let index = 0; index < attempts; index += 1) {
    const timeout = operationTimeoutMs(remaining, reserveMs, capMs)
    timeouts.push(timeout)
    remaining = Math.max(0, remaining - timeout)
  }
  return { timeouts, remaining, emergency: shouldEmergencyTerminate(remaining, reserveMs) }
}

export function workerIsStale(health, nowMs, thresholdMs = WORKER_STALE_MS) {
  return isStale(parseTimeMs(health?.worker_heartbeat_at), nowMs, thresholdMs)
}

export function watchdogIsStale(health, nowMs, thresholdMs = WATCHDOG_STALE_MS) {
  return isStale(parseTimeMs(health?.watchdog_heartbeat_at), nowMs, thresholdMs)
}

export function workerSuccessIsStale(health, nowMs, thresholdMs = WORKER_SUCCESS_STALE_MS) {
  return isStale(parseTimeMs(health?.worker_success_at), nowMs, thresholdMs)
}

export function commandIsOverdue(createdAtMs, nowMs, thresholdMs = COMMAND_OVERDUE_MS) {
  if (!createdAtMs) return true
  return nowMs - createdAtMs >= thresholdMs
}

export function edgeHeartbeatMasksWorker(health, nowMs) {
  const workerStale = workerIsStale(health, nowMs)
  const edgeFresh = !isStale(parseTimeMs(health?.edge_heartbeat_at), nowMs, WORKER_STALE_MS)
  return workerStale && edgeFresh
}

export function admissionDecision(health, nowMs, pendingCount = 0) {
  if (!health || typeof health !== "object") {
    return { allowed: false, reason: "missing" }
  }
  if (health.fail_closed === true) return { allowed: false, reason: "fail_closed" }
  if (health.livekit_stopped === true) return { allowed: false, reason: "livekit_stopped" }
  if (health.startup_complete !== true) return { allowed: false, reason: "startup_incomplete" }
  if (health.recovery_complete !== true) return { allowed: false, reason: "recovery_incomplete" }
  if (health.admission_ready !== true) return { allowed: false, reason: "admission_not_ready" }
  if (health.restart_restore_complete !== true) return { allowed: false, reason: "restart_restore_incomplete" }
  if (!health.livekit_started_at) return { allowed: false, reason: "livekit_identity_missing" }
  if (workerIsStale(health, nowMs)) return { allowed: false, reason: "worker_stale" }
  if (watchdogIsStale(health, nowMs)) return { allowed: false, reason: "watchdog_stale" }
  if (workerSuccessIsStale(health, nowMs)) return { allowed: false, reason: "worker_success_stale" }
  const holdUntil = parseTimeMs(health.restart_hold_until)
  if (holdUntil && nowMs < holdUntil) return { allowed: false, reason: "restart_hold" }
  if ((Number(pendingCount) > 0 || Number(health.pending_command_count) > 0)
    && (health.fail_closed === true || health.recovery_complete !== true)) {
    return { allowed: false, reason: "pending_revocation" }
  }
  return { allowed: true, reason: null }
}

export function clientSignalingAllowed({
  health,
  nowMs,
  livekitStartedAt,
  backendHealthy,
  pendingCount = 0,
} = {}) {
  if (!backendHealthy) return { allowed: false, reason: "livekit_unavailable" }
  if (!livekitStartedAt) return { allowed: false, reason: "livekit_identity_missing" }
  if (!health || health.livekit_started_at !== livekitStartedAt) {
    return { allowed: false, reason: "livekit_restart_unacked" }
  }
  return admissionDecision(health, nowMs, pendingCount)
}

export function isClientSignalingRequest(url = "", upgrade = false) {
  if (upgrade) return true
  const path = String(url || "").split("?")[0]
  return path === "/rtc" || path.startsWith("/rtc/")
}

export function remainingFromDurableDeadline({
  durableDeadlineMs,
  firstObservedMonoMs,
  nowMonoMs,
  nowWallMs,
  boundMs = ENFORCED_BOUND_MS,
}) {
  const wallRemaining = durableDeadlineMs ? remainingMs(durableDeadlineMs, nowWallMs) : boundMs
  const monoElapsed = firstObservedMonoMs ? Math.max(0, nowMonoMs - firstObservedMonoMs) : 0
  const monoRemaining = Math.max(0, boundMs - monoElapsed)
  return Math.min(wallRemaining, monoRemaining)
}
