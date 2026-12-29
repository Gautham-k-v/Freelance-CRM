import { createHmac } from "node:crypto"
import { describe, expect, it } from "vitest"

function checkoutSignature(secret, orderId, paymentId) {
  return createHmac("sha256", secret).update(`${orderId}|${paymentId}`).digest("hex")
}

function webhookSignature(secret, rawBody) {
  return createHmac("sha256", secret).update(rawBody).digest("hex")
}

describe("razorpay signatures", () => {
  it("signs Checkout payloads with the stored order id and payment id", () => {
    const signature = checkoutSignature("test_secret", "order_123", "pay_456")
    expect(signature).toHaveLength(64)
    expect(signature).not.toBe(checkoutSignature("test_secret", "order_other", "pay_456"))
  })

  it("signs webhook payloads from the exact raw body", () => {
    const body = '{"event":"payment.captured"}'
    expect(webhookSignature("hook_secret", body)).not.toBe(webhookSignature("hook_secret", `${body} `))
  })
})
