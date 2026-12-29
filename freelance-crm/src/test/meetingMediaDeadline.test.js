// @vitest-environment node
import { describe, expect, it } from "vitest"
import {
  COMMAND_OVERDUE_MS,
  EMERGENCY_RESERVE_MS,
  ENFORCED_BOUND_MS,
  OP_CAP_MS,
  PREVIOUS_DB_RPC_TIMEOUT_MS,
  PREVIOUS_SEQUENTIAL_DB_RPCS,
  JOIN_TOKEN_TTL_MS,
  TOKEN_CLOCK_TOLERANCE_MS,
  TOKEN_RESTART_HOLD_MS,
  WATCHDOG_STALE_MS,
  WORKER_STALE_MS,
  WORKER_SUCCESS_STALE_MS,
  accumulateSharedTimeouts,
  admissionDecision,
  clientSignalingAllowed,
  isClientSignalingRequest,
  commandDeadlineMs,
  commandIsOverdue,
  edgeHeartbeatMasksWorker,
  isStale,
  operationTimeoutMs,
  preserveDeadlineMs,
  remainingFromDurableDeadline,
  remainingMs,
  sequentialIndependentTimeoutMs,
  shouldEmergencyTerminate,
  watchdogIsStale,
  workerIsStale,
} from "../../scripts/meeting-media-deadline.mjs"

const NOW = 1_000_000

function healthy(overrides = {}) {
  return {
    fail_closed: false,
    livekit_stopped: false,
    startup_complete: true,
    recovery_complete: true,
    admission_ready: true,
    worker_heartbeat_at: NOW - 100,
    watchdog_heartbeat_at: NOW - 100,
    worker_success_at: NOW - 100,
    edge_heartbeat_at: NOW - 100,
    pending_command_count: 0,
    restart_hold_until: null,
    restart_restore_complete: true,
    livekit_started_at: "started-1",
    ...overrides,
  }
}

describe("meeting media deadline enforcement", () => {
  it("shows previous sequential database timeouts could accumulate past one operation", () => {
    expect(sequentialIndependentTimeoutMs(PREVIOUS_SEQUENTIAL_DB_RPCS, PREVIOUS_DB_RPC_TIMEOUT_MS)).toBe(4500)
    expect(sequentialIndependentTimeoutMs(PREVIOUS_SEQUENTIAL_DB_RPCS, PREVIOUS_DB_RPC_TIMEOUT_MS)).toBeGreaterThan(OP_CAP_MS)
  })

  it("caps shared operation timeouts and preserves the emergency reserve", () => {
    const shared = accumulateSharedTimeouts(ENFORCED_BOUND_MS, 3)
    expect(shared.timeouts).toEqual([OP_CAP_MS, OP_CAP_MS, OP_CAP_MS])
    expect(shared.remaining).toBe(ENFORCED_BOUND_MS - (OP_CAP_MS * 3))
    expect(shared.remaining).toBeGreaterThan(EMERGENCY_RESERVE_MS)
    expect(shared.emergency).toBe(false)
  })

  it("exhausts the shared deadline without consuming the reserve", () => {
    expect(operationTimeoutMs(EMERGENCY_RESERVE_MS + OP_CAP_MS)).toBe(OP_CAP_MS)
    expect(operationTimeoutMs(EMERGENCY_RESERVE_MS + 1)).toBe(1)
    expect(operationTimeoutMs(EMERGENCY_RESERVE_MS)).toBe(0)
    expect(operationTimeoutMs(EMERGENCY_RESERVE_MS - 1)).toBe(0)
    expect(shouldEmergencyTerminate(EMERGENCY_RESERVE_MS)).toBe(true)
    expect(shouldEmergencyTerminate(EMERGENCY_RESERVE_MS + 1)).toBe(false)
  })

  it("detects stale worker heartbeats on both sides of the threshold", () => {
    expect(isStale(NOW - WORKER_STALE_MS, NOW, WORKER_STALE_MS)).toBe(false)
    expect(isStale(NOW - WORKER_STALE_MS - 1, NOW, WORKER_STALE_MS)).toBe(true)
    expect(workerIsStale({ worker_heartbeat_at: NOW - WORKER_STALE_MS }, NOW)).toBe(false)
    expect(workerIsStale({ worker_heartbeat_at: NOW - WORKER_STALE_MS - 1 }, NOW)).toBe(true)
    expect(workerIsStale({}, NOW)).toBe(true)
  })

  it("detects stale watchdog heartbeats on both sides of the threshold", () => {
    expect(watchdogIsStale({ watchdog_heartbeat_at: NOW - WATCHDOG_STALE_MS }, NOW)).toBe(false)
    expect(watchdogIsStale({ watchdog_heartbeat_at: NOW - WATCHDOG_STALE_MS - 1 }, NOW)).toBe(true)
    expect(watchdogIsStale({ watchdog_heartbeat_at: "malformed" }, NOW)).toBe(true)
  })

  it("keeps supervisor recovery inside the bound after watchdog stale detection", () => {
    const detection = WATCHDOG_STALE_MS + 500
    const enforcement = OP_CAP_MS + OP_CAP_MS + EMERGENCY_RESERVE_MS
    expect(detection + enforcement).toBeLessThan(ENFORCED_BOUND_MS)
  })

  it("preserves an outstanding revocation deadline across process restart", () => {
    const created = NOW
    const original = commandDeadlineMs(created)
    const restartedCandidate = commandDeadlineMs(NOW + 4000)
    expect(preserveDeadlineMs(original, restartedCandidate)).toBe(original)
    expect(preserveDeadlineMs(0, original)).toBe(original)
    const remaining = remainingFromDurableDeadline({
      durableDeadlineMs: original,
      firstObservedMonoMs: 50,
      nowMonoMs: 50,
      nowWallMs: NOW + 4000,
    })
    expect(remaining).toBe(ENFORCED_BOUND_MS - 4000)
  })

  it("does not let a restarted observer reset remaining enforcement time", () => {
    const remaining = remainingFromDurableDeadline({
      durableDeadlineMs: NOW + ENFORCED_BOUND_MS,
      firstObservedMonoMs: 10,
      nowMonoMs: 7010,
      nowWallMs: NOW + 1000,
    })
    expect(remaining).toBe(1000)
    expect(shouldEmergencyTerminate(remaining)).toBe(true)
  })

  it("bounds stalled database and media-administration operations", () => {
    expect(operationTimeoutMs(ENFORCED_BOUND_MS)).toBe(OP_CAP_MS)
    expect(OP_CAP_MS).toBeLessThan(PREVIOUS_DB_RPC_TIMEOUT_MS)
    const afterStall = remainingMs(NOW + ENFORCED_BOUND_MS, NOW + OP_CAP_MS)
    expect(afterStall).toBe(ENFORCED_BOUND_MS - OP_CAP_MS)
    expect(afterStall).toBeGreaterThan(EMERGENCY_RESERVE_MS)
  })

  it("does not treat a fresh edge heartbeat as worker health", () => {
    const masked = healthy({
      worker_heartbeat_at: NOW - WORKER_STALE_MS - 1,
      edge_heartbeat_at: NOW - 10,
    })
    expect(edgeHeartbeatMasksWorker(masked, NOW)).toBe(true)
    expect(admissionDecision(masked, NOW).allowed).toBe(false)
    expect(admissionDecision(masked, NOW).reason).toBe("worker_stale")
  })

  it("denies startup stale-open health", () => {
    expect(admissionDecision(healthy({
      fail_closed: false,
      startup_complete: false,
      admission_ready: false,
      recovery_complete: false,
    }), NOW).allowed).toBe(false)
    expect(admissionDecision(healthy({ startup_complete: false }), NOW).reason).toBe("startup_incomplete")
  })

  it("denies token admission when health is missing, stale, or unreadable", () => {
    expect(admissionDecision(null, NOW).allowed).toBe(false)
    expect(admissionDecision(healthy({ worker_heartbeat_at: null }), NOW).reason).toBe("worker_stale")
    expect(admissionDecision(healthy({ watchdog_heartbeat_at: NOW - WATCHDOG_STALE_MS - 1 }), NOW).reason).toBe("watchdog_stale")
    expect(admissionDecision(healthy({ worker_success_at: NOW - WORKER_SUCCESS_STALE_MS - 1 }), NOW).reason).toBe("worker_success_stale")
    expect(admissionDecision(healthy({ fail_closed: true }), NOW).reason).toBe("fail_closed")
    expect(admissionDecision(healthy({ livekit_stopped: true }), NOW).reason).toBe("livekit_stopped")
    expect(admissionDecision(healthy(), NOW).allowed).toBe(true)
  })

  it("denies recovery admission while restart hold or pending commands remain", () => {
    expect(admissionDecision(healthy({ restart_hold_until: NOW + TOKEN_RESTART_HOLD_MS }), NOW).reason).toBe("restart_hold")
    expect(admissionDecision(healthy({ restart_hold_until: NOW }), NOW).allowed).toBe(true)
    expect(admissionDecision(healthy({ pending_command_count: 1, recovery_complete: false, fail_closed: true }), NOW).allowed).toBe(false)
    expect(admissionDecision(healthy({ pending_command_count: 1 }), NOW).allowed).toBe(true)
    expect(admissionDecision(healthy({ recovery_complete: false }), NOW).reason).toBe("recovery_incomplete")
  })

  it("treats previously issued tokens as unsafe during restart hold", () => {
    const duringHold = admissionDecision(healthy({
      fail_closed: true,
      restart_hold_until: NOW + 1000,
    }), NOW)
    expect(duringHold.allowed).toBe(false)
    const afterHold = admissionDecision(healthy({ restart_hold_until: NOW - 1 }), NOW)
    expect(afterHold.allowed).toBe(true)
    expect(TOKEN_RESTART_HOLD_MS).toBe(JOIN_TOKEN_TTL_MS + TOKEN_CLOCK_TOLERANCE_MS)
    expect(TOKEN_RESTART_HOLD_MS).toBeGreaterThan(JOIN_TOKEN_TTL_MS)
  })

  it("denies client signaling until LiveKit restart identity is acknowledged", () => {
    expect(isClientSignalingRequest("/rtc", false)).toBe(true)
    expect(isClientSignalingRequest("/rtc/v1", false)).toBe(true)
    expect(isClientSignalingRequest("/", true)).toBe(true)
    expect(isClientSignalingRequest("/", false)).toBe(false)
    expect(clientSignalingAllowed({
      health: healthy(),
      nowMs: NOW,
      livekitStartedAt: "started-2",
      backendHealthy: true,
    }).reason).toBe("livekit_restart_unacked")
    expect(clientSignalingAllowed({
      health: healthy({ restart_restore_complete: false }),
      nowMs: NOW,
      livekitStartedAt: "started-1",
      backendHealthy: true,
    }).allowed).toBe(false)
    expect(clientSignalingAllowed({
      health: healthy(),
      nowMs: NOW,
      livekitStartedAt: "started-1",
      backendHealthy: true,
    }).allowed).toBe(true)
  })

  it("marks commands overdue immediately before and after the threshold", () => {
    expect(commandIsOverdue(NOW - COMMAND_OVERDUE_MS + 1, NOW)).toBe(false)
    expect(commandIsOverdue(NOW - COMMAND_OVERDUE_MS, NOW)).toBe(true)
  })
})
