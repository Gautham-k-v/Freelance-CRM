/**
 * Server-side Razorpay payment-mode gate.
 * Browser configuration cannot enable Live Mode.
 * The production activation flag defaults to disabled.
 */
export function evaluateRazorpayPaymentGate({ keyId, keySecret, liveModeEnabled } = {}) {
  const id = String(keyId ?? "").trim()
  const secret = String(keySecret ?? "").trim()
  const liveEnabled = String(liveModeEnabled ?? "").trim() === "true"

  if (!id || !secret) {
    return { allowed: false, mode: null, reason: "missing_credentials" }
  }
  if (id.startsWith("rzp_test_")) {
    return { allowed: true, mode: "test", reason: "test_mode" }
  }
  if (id.startsWith("rzp_live_")) {
    if (!liveEnabled) {
      return { allowed: false, mode: "live", reason: "live_mode_disabled" }
    }
    return { allowed: true, mode: "live", reason: "live_mode_enabled" }
  }
  return { allowed: false, mode: null, reason: "unsupported_key" }
}

export function razorpayPaymentGateAllows(input) {
  return evaluateRazorpayPaymentGate(input).allowed
}
