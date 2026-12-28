import { beforeEach, describe, expect, it, vi } from "vitest"
import { supabase } from "../lib/supabase.js"
import { createMessageNonce, highlightSearch, mergeMessages, recoverConversationMessages } from "../lib/messagingApi.js"

vi.mock("../lib/supabase.js", () => ({
  supabase: {
    rpc: vi.fn(),
  },
}))

describe("messaging helpers", () => {
  beforeEach(() => {
    supabase.rpc.mockReset()
  })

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

  it("pages backward until recovered history overlaps known messages", async () => {
    const newest = Array.from({ length: 50 }, (_, index) => ({
      id: `n${index}`,
      created_at: `2026-12-28T01:${String(index).padStart(2, "0")}:00Z`,
      body: `new ${index}`,
    }))
    supabase.rpc
      .mockResolvedValueOnce({ data: [...newest].reverse(), error: null })
      .mockResolvedValueOnce({
        data: [{ id: "known", created_at: "2026-12-28T00:00:00Z", body: "known" }],
        error: null,
      })

    const result = await recoverConversationMessages("c1", ["known"])
    expect(result.ok).toBe(true)
    expect(result.rows.some((row) => row.id === "known")).toBe(true)
    expect(result.rows).toHaveLength(51)
    expect(supabase.rpc).toHaveBeenCalledTimes(2)
  })
})
