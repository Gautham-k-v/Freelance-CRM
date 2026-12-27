import { describe, expect, it } from "vitest"
import { isPublicTrackingPath } from "../lib/publicTrackingPath.js"
import { readTrackingFragment, readTrackingRequest, trackingQueryHasCredential } from "../lib/trackingFragment.js"
import { buildTrackingUrl } from "../lib/projectTrackingUrl.js"

const TOKEN = "A".repeat(43)

describe("public tracking fragment parsing", () => {
  it("accepts only a canonical 43-character fragment token", () => {
    expect(readTrackingFragment(`#${TOKEN}`)).toEqual({ ok: true, token: TOKEN })
    expect(readTrackingFragment("")).toEqual({ ok: false, reason: "missing" })
    expect(readTrackingFragment("#")).toEqual({ ok: false, reason: "missing" })
    expect(readTrackingFragment("#short")).toEqual({ ok: false, reason: "malformed" })
    expect(readTrackingFragment(`#${"A".repeat(42)}+`)).toEqual({ ok: false, reason: "malformed" })
    expect(readTrackingFragment(`#${TOKEN}&extra=1`)).toEqual({ ok: false, reason: "malformed" })
    expect(readTrackingFragment(`#token=${TOKEN}`)).toEqual({ ok: false, reason: "malformed" })
  })

  it("rejects query-string credentials even when a fragment is present", () => {
    expect(trackingQueryHasCredential("?token=abc")).toBe(true)
    expect(trackingQueryHasCredential("?project_id=1")).toBe(true)
    expect(readTrackingRequest({ hash: `#${TOKEN}`, search: `?token=${TOKEN}` })).toEqual({
      ok: false,
      reason: "query",
    })
    expect(readTrackingRequest({ hash: `#${TOKEN}`, search: "" })).toEqual({ ok: true, token: TOKEN })
  })

  it("recognizes local and production-base tracking paths", () => {
    expect(isPublicTrackingPath("/track", "/")).toBe(true)
    expect(isPublicTrackingPath("/track/", "/")).toBe(true)
    expect(isPublicTrackingPath("/Freelance-CRM/track", "/Freelance-CRM/")).toBe(true)
    expect(isPublicTrackingPath("/dashboard", "/")).toBe(false)
    expect(buildTrackingUrl(TOKEN, { origin: "http://127.0.0.1:5173", baseUrl: "/" })).toBe(
      `http://127.0.0.1:5173/track#${TOKEN}`,
    )
    expect(buildTrackingUrl(TOKEN, {
      origin: "https://gautham-k-v.github.io",
      baseUrl: "/Freelance-CRM/",
    })).toBe(`https://gautham-k-v.github.io/Freelance-CRM/track#${TOKEN}`)
  })
})
