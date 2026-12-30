import { describe, expect, it } from "vitest"
import { evaluateRazorpayPaymentGate } from "../../supabase/functions/_shared/razorpayPaymentGate.js"

describe("razorpay production payment activation gate", () => {
  it("keeps local Test Mode available when the live gate is disabled", () => {
    expect(evaluateRazorpayPaymentGate({
      keyId: "rzp_test_example",
      keySecret: "test_secret",
      liveModeEnabled: "false",
    })).toEqual({ allowed: true, mode: "test", reason: "test_mode" })
  })

  it("rejects Live Mode credentials unless the explicit gate is enabled", () => {
    expect(evaluateRazorpayPaymentGate({
      keyId: "rzp_live_example",
      keySecret: "live_secret",
    }).allowed).toBe(false)
    expect(evaluateRazorpayPaymentGate({
      keyId: "rzp_live_example",
      keySecret: "live_secret",
      liveModeEnabled: "false",
    })).toEqual({ allowed: false, mode: "live", reason: "live_mode_disabled" })
    expect(evaluateRazorpayPaymentGate({
      keyId: "rzp_live_example",
      keySecret: "live_secret",
      liveModeEnabled: "TRUE",
    }).allowed).toBe(false)
    expect(evaluateRazorpayPaymentGate({
      keyId: "rzp_live_example",
      keySecret: "live_secret",
      liveModeEnabled: "1",
    }).allowed).toBe(false)
  })

  it("allows Live Mode only when the server flag is exactly true", () => {
    expect(evaluateRazorpayPaymentGate({
      keyId: "rzp_live_example",
      keySecret: "live_secret",
      liveModeEnabled: "true",
    })).toEqual({ allowed: true, mode: "live", reason: "live_mode_enabled" })
  })

  it("fails closed for missing or unsupported credentials", () => {
    expect(evaluateRazorpayPaymentGate({}).allowed).toBe(false)
    expect(evaluateRazorpayPaymentGate({
      keyId: "rzp_test_example",
      keySecret: "",
    }).reason).toBe("missing_credentials")
    expect(evaluateRazorpayPaymentGate({
      keyId: "pk_live_example",
      keySecret: "secret",
      liveModeEnabled: "true",
    }).reason).toBe("unsupported_key")
  })
})
