import { describe, expect, it } from "vitest"
import { netCollectedPaise } from "../lib/invoicesApi.js"
import { paiseFromMoney } from "../lib/invoiceValidation.js"

describe("invoice payment money", () => {
  it("reads decimal strings as integer paise", () => {
    expect(paiseFromMoney("19.99")).toBe(1999)
    expect(paiseFromMoney("0.10")).toBe(10)
    expect(paiseFromMoney("100.00")).toBe(10000)
  })

  it("subtracts processed refunds from recorded collections", () => {
    expect(netCollectedPaise(
      [{ amount: "50.00", status: "recorded" }, { amount: "20.00", status: "recorded" }],
      [{ amount: "20.00", status: "processed" }, { amount: "20.00", status: "processed" }],
    )).toBe(3000)
  })
})
