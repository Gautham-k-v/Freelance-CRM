import { describe, expect, it } from "vitest"
import { sanitizeSearchQuery } from "../lib/searchApi.js"

describe("sanitizeSearchQuery", () => {
  it("strips wildcard characters and bounds length", () => {
    expect(sanitizeSearchQuery("  acme%_(client)  ")).toBe("acme client")
    expect(sanitizeSearchQuery("x".repeat(100)).length).toBe(80)
  })
})
