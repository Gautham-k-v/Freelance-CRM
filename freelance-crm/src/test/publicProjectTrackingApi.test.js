import { afterEach, beforeEach, describe, expect, it, vi } from "vitest"
import {
  PUBLIC_TRACKING_NETWORK,
  PUBLIC_TRACKING_RATE_LIMITED,
  PUBLIC_TRACKING_TEMPORARY,
  PUBLIC_TRACKING_UNAVAILABLE,
  PUBLIC_TRACKING_UNEXPECTED,
  readPublicProjectTracking,
  validatePublicTrackingProjection,
} from "../lib/publicProjectTrackingApi.js"

const TOKEN = "B".repeat(43)
const projection = {
  public_title: "Public rebuild",
  public_status: "in_progress",
  progress: null,
  deadline: null,
  milestones: [{ public_title: "Approved milestone", status: "pending" }],
  updates: [{ public_body: "Approved update", created_at: "2026-12-27T01:00:00Z" }],
  last_public_update_at: "2026-12-27T01:00:00Z",
}

describe("public project tracking API", () => {
  beforeEach(() => {
    vi.stubEnv("VITE_SUPABASE_URL", "http://127.0.0.1:54321")
    vi.stubEnv("VITE_SUPABASE_ANON_KEY", "anon-test-key")
    vi.stubGlobal("fetch", vi.fn())
  })

  afterEach(() => {
    vi.unstubAllEnvs()
    vi.unstubAllGlobals()
  })

  it("posts only the token to the public Edge Function", async () => {
    fetch.mockResolvedValue({
      status: 200,
      json: async () => projection,
    })
    const result = await readPublicProjectTracking(TOKEN)
    expect(result).toEqual({ ok: true, kind: "ready", projection })
    expect(fetch).toHaveBeenCalledTimes(1)
    const [url, options] = fetch.mock.calls[0]
    expect(url).toBe("http://127.0.0.1:54321/functions/v1/read-project-tracking")
    expect(url).not.toContain(TOKEN)
    expect(options.method).toBe("POST")
    expect(options.cache).toBe("no-store")
    expect(options.credentials).toBe("omit")
    expect(options.referrerPolicy).toBe("no-referrer")
    expect(options.headers).toEqual({
      apikey: "anon-test-key",
      "Content-Type": "application/json",
    })
    expect(options.headers.Authorization).toBeUndefined()
    expect(JSON.parse(options.body)).toEqual({ token: TOKEN })
    expect(JSON.stringify(options)).not.toMatch(/service.role/i)
  })

  it("fails closed on unexpected projection structures", () => {
    expect(validatePublicTrackingProjection(projection)).toEqual(projection)
    expect(validatePublicTrackingProjection({ ...projection, name: "Internal" })).toBeNull()
    expect(validatePublicTrackingProjection({ public_title: "Public rebuild" })).toBeNull()
    expect(validatePublicTrackingProjection([{ public_title: "Public rebuild" }])).toBeNull()
  })

  it("maps unavailable, rate-limit, temporary, network, and unexpected responses", async () => {
    fetch.mockResolvedValueOnce({ status: 404, json: async () => ({ error: "This tracking link is unavailable." }) })
    await expect(readPublicProjectTracking(TOKEN)).resolves.toMatchObject({
      ok: false,
      kind: "unavailable",
      message: PUBLIC_TRACKING_UNAVAILABLE,
    })

    fetch.mockResolvedValueOnce({ status: 429, json: async () => ({ error: "Too many tracking requests. Try again later." }) })
    await expect(readPublicProjectTracking(TOKEN)).resolves.toMatchObject({
      ok: false,
      kind: "rate_limited",
      retry: false,
      message: PUBLIC_TRACKING_RATE_LIMITED,
    })

    fetch.mockResolvedValueOnce({ status: 503, json: async () => ({ error: "Tracking is temporarily unavailable." }) })
    await expect(readPublicProjectTracking(TOKEN)).resolves.toMatchObject({
      ok: false,
      kind: "temporary",
      retry: true,
      message: PUBLIC_TRACKING_TEMPORARY,
    })

    fetch.mockRejectedValueOnce(new TypeError("Failed to fetch"))
    await expect(readPublicProjectTracking(TOKEN)).resolves.toMatchObject({
      ok: false,
      kind: "network",
      retry: true,
      message: PUBLIC_TRACKING_NETWORK,
    })

    fetch.mockResolvedValueOnce({ status: 200, json: async () => ({ public_title: "Public rebuild", secret: true }) })
    await expect(readPublicProjectTracking(TOKEN)).resolves.toMatchObject({
      ok: false,
      kind: "unexpected",
      message: PUBLIC_TRACKING_UNEXPECTED,
    })
  })

  it("does not send malformed tokens or put them in error results", async () => {
    const result = await readPublicProjectTracking("short")
    expect(fetch).not.toHaveBeenCalled()
    expect(result.message).toBe(PUBLIC_TRACKING_UNAVAILABLE)
    expect(JSON.stringify(result)).not.toContain("short")
  })
})
