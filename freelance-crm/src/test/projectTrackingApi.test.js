import { beforeEach, describe, expect, it, vi } from "vitest"

const rpc = vi.fn()

vi.mock("../lib/supabase.js", () => ({
  supabase: {
    rpc: (...args) => rpc(...args),
  },
}))

const {
  classifyTrackingError,
  generateProjectTrackingLink,
  readProjectPublicProfile,
  saveProjectPublicProfile,
  setProjectPublicSharing,
  validateExpiryDays,
  validatePublicStatus,
  validatePublicTitle,
} = await import("../lib/projectTrackingApi.js")
const { buildTrackingUrl } = await import("../lib/projectTrackingUrl.js")

describe("project tracking API contracts", () => {
  beforeEach(() => {
    rpc.mockReset()
  })

  it("loads the administrator public profile through the installed RPC", async () => {
    rpc.mockResolvedValue({
      data: [{
        project_id: 9,
        sharing_enabled: false,
        public_title: null,
        public_status: null,
        show_progress: false,
        show_deadline: false,
        updated_at: null,
      }],
      error: null,
    })
    const result = await readProjectPublicProfile(9)
    expect(rpc).toHaveBeenCalledWith("admin_read_project_public_profile", { target_project_id: 9 })
    expect(result.ok).toBe(true)
    expect(result.profile.sharing_enabled).toBe(false)
    expect(result.profile.public_title).toBeNull()
  })

  it("saves configuration with the expected updated_at value", async () => {
    rpc.mockResolvedValue({ data: null, error: null })
    await saveProjectPublicProfile(9, {
      publicTitle: "Public site",
      publicStatus: "planning",
      showProgress: false,
      showDeadline: true,
    }, "2026-12-27T00:00:00Z")
    expect(rpc).toHaveBeenCalledWith("admin_save_project_public_profile", {
      target_project_id: 9,
      next_public_title: "Public site",
      next_public_status: "planning",
      next_show_progress: false,
      next_show_deadline: true,
      expected_updated_at: "2026-12-27T00:00:00Z",
    })
  })

  it("enables sharing with the confirmed sharing flag", async () => {
    rpc.mockResolvedValue({ data: null, error: null })
    await setProjectPublicSharing(9, true, false)
    expect(rpc).toHaveBeenCalledWith("admin_set_project_public_sharing", {
      target_project_id: 9,
      next_sharing_enabled: true,
      expected_sharing_enabled: false,
    })
  })

  it("classifies stale, permission, validation, and network failures", () => {
    expect(classifyTrackingError({ message: "The public configuration has changed. Reload and try again." }).kind).toBe("stale")
    expect(classifyTrackingError({ message: "An active administrator is required." }).kind).toBe("permission")
    expect(classifyTrackingError({ message: "The public title is not valid." }).kind).toBe("validation")
    expect(classifyTrackingError({ message: "Failed to fetch" }).kind).toBe("network")
  })

  it("validates public title, status, and expiration against the backend contract", () => {
    expect(validatePublicTitle("   ", { required: true })).toMatch(/required/)
    expect(validatePublicTitle("A".repeat(81))).toMatch(/80/)
    expect(validatePublicStatus("pending")).toMatch(/not valid/)
    expect(validatePublicStatus("in_progress")).toBe("")
    expect(validateExpiryDays(90)).toBe("")
    expect(validateExpiryDays(0)).toMatch(/1 to 365/)
    expect(validateExpiryDays(366)).toMatch(/1 to 365/)
  })

  it("does not put a raw tracking token into a classified error", async () => {
    const token = "A".repeat(43)
    rpc.mockResolvedValue({ data: null, error: { message: `failed ${token}` } })
    const result = await generateProjectTrackingLink(9, 90)
    expect(result.ok).toBe(false)
    expect(JSON.stringify(result)).not.toContain(token)
  })

  it("builds local and GitHub Pages fragment URLs from the trusted origin", () => {
    const token = "B".repeat(43)
    expect(buildTrackingUrl(token, { origin: "http://127.0.0.1:5173", baseUrl: "/" }))
      .toBe(`http://127.0.0.1:5173/track#${token}`)
    expect(buildTrackingUrl(token, { origin: "http://localhost:5173", baseUrl: "/" }))
      .toBe(`http://localhost:5173/track#${token}`)
    expect(buildTrackingUrl(token, { origin: "https://gautham-k-v.github.io", baseUrl: "/Freelance-CRM/" }))
      .toBe(`https://gautham-k-v.github.io/Freelance-CRM/track#${token}`)
  })
})
