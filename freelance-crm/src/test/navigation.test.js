import { describe, expect, it } from "vitest"
import { navForRole } from "../components/navigation.js"

describe("role navigation", () => {
  it("gives developers and clients a settings path", () => {
    expect(navForRole("developer").some((item) => item.to === "/settings")).toBe(true)
    expect(navForRole("client").some((item) => item.to === "/settings")).toBe(true)
  })

  it("keeps employer settings on account security", () => {
    expect(navForRole("employer").some((item) => item.to === "/company/security")).toBe(true)
    expect(navForRole("employer").some((item) => item.to === "/invoices")).toBe(false)
  })

  it("gives clients a receipts path", () => {
    expect(navForRole("client").some((item) => item.to === "/portal/receipts")).toBe(true)
  })
})
