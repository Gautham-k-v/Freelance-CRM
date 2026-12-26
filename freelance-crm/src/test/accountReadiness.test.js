import { beforeEach, describe, expect, it, vi } from "vitest"
import {
  accountOriginLabel,
  approvalBlockReason,
  canResendInvite,
  chunkAccountIds,
  fetchAccountReadiness,
} from "../lib/accountReadiness.js"

const rpc = vi.fn()

vi.mock("../lib/supabase.js", () => ({
  supabase: {
    rpc: (...args) => rpc(...args),
  },
}))

describe("account readiness helpers", () => {
  beforeEach(() => {
    rpc.mockReset()
  })

  it("labels public and invited origins", () => {
    expect(accountOriginLabel("public")).toBe("Public registration")
    expect(accountOriginLabel(null)).toBe("Administrator invitation")
  })

  it("shows invite resend only for verified invited pending accounts", () => {
    expect(canResendInvite({ status: "pending_approval", account_origin: null })).toBe(true)
    expect(canResendInvite({ status: "pending_approval", account_origin: "public" })).toBe(false)
    expect(canResendInvite({ status: "pending_approval" })).toBe(false)
    expect(canResendInvite({ status: "active", account_origin: null })).toBe(false)
  })

  it("batches readiness requests at the RPC maximum of 200 IDs", async () => {
    const ids = Array.from({ length: 201 }, (_, index) => `00000000-0000-4000-8000-${String(index).padStart(12, "0")}`)
    expect(chunkAccountIds(ids)).toHaveLength(2)
    rpc
      .mockResolvedValueOnce({ data: [{ user_id: ids[0], approval_eligible: true }], error: null })
      .mockResolvedValueOnce({ data: [{ user_id: ids[200], approval_eligible: false }], error: null })

    const result = await fetchAccountReadiness(ids)
    expect(rpc).toHaveBeenCalledTimes(2)
    expect(rpc.mock.calls[0][0]).toBe("admin_list_account_readiness")
    expect(rpc.mock.calls[0][1].p_user_ids).toHaveLength(200)
    expect(rpc.mock.calls[1][1].p_user_ids).toHaveLength(1)
    expect(result.status).toBe("ready")
    expect(result.byId[ids[0]].approval_eligible).toBe(true)
  })

  it("treats Google-only readiness as eligible when the backend says so", () => {
    const state = {
      status: "ready",
      byId: {
        google: {
          user_id: "google",
          password_ready: false,
          google_ready: true,
          approval_eligible: true,
        },
      },
    }
    expect(approvalBlockReason(state, "google")).toBe("")
  })

  it("fails closed when readiness cannot be verified", () => {
    expect(approvalBlockReason({ status: "error", byId: {} }, "missing")).toBe("Account readiness could not be verified.")
    expect(approvalBlockReason({ status: "ready", byId: {} }, "missing")).toBe("Account readiness could not be verified.")
    expect(approvalBlockReason({
      status: "ready",
      byId: { incomplete: { approval_eligible: false, ineligible_reason: "A password or verified Google credential must be ready before this account can become active." } },
    }, "incomplete")).toMatch(/password or verified Google credential/)
  })
})
