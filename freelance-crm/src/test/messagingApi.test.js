import { describe, expect, it } from "vitest"
import { createMessageNonce, highlightSearch, mergeMessages } from "../lib/messagingApi.js"

describe("messaging helpers", () => {
  it("creates a canonical client nonce", () => {
    expect(createMessageNonce()).toMatch(/^[A-Za-z0-9_-]{8,80}$/)
  })

  it("highlights search text without interpreting HTML", () => {
    const parts = highlightSearch("<script>alert(1)</script> status", "status")
    expect(parts.some((part) => part.match && part.text === "status")).toBe(true)
    expect(parts.map((part) => part.text).join("")).toBe("<script>alert(1)</script> status")
  })

  it("deduplicates recovered messages by id", () => {
    const merged = mergeMessages(
      [{ id: "m1", created_at: "2026-12-28T00:00:00Z", body: "old" }],
      [{ id: "m1", created_at: "2026-12-28T00:00:00Z", body: "new" }, { id: "m2", created_at: "2026-12-28T00:01:00Z", body: "later" }],
    )
    expect(merged).toHaveLength(2)
    expect(merged[0].body).toBe("new")
  })
})
