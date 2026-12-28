import { describe, expect, it } from "vitest"
import { createMessageNonce, highlightSearch } from "../lib/messagingApi.js"

describe("messaging helpers", () => {
  it("creates a canonical client nonce", () => {
    expect(createMessageNonce()).toMatch(/^[A-Za-z0-9_-]{8,80}$/)
  })

  it("highlights search text without interpreting HTML", () => {
    const parts = highlightSearch("<script>alert(1)</script> status", "status")
    expect(parts.some((part) => part.match && part.text === "status")).toBe(true)
    expect(parts.map((part) => part.text).join("")).toBe("<script>alert(1)</script> status")
  })
})
