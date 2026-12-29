import { describe, expect, it } from "vitest"
import { dateOnlyReminderKind, isIanaTimeZone, localCalendarDate, supportedTimeZones } from "../lib/timezoneApi.js"

describe("timezone helpers", () => {
  it("accepts IANA identifiers and rejects invalid names", () => {
    expect(isIanaTimeZone("Asia/Kolkata")).toBe(true)
    expect(isIanaTimeZone("America/Los_Angeles")).toBe(true)
    expect(isIanaTimeZone("Pacific/Auckland")).toBe(true)
    expect(isIanaTimeZone("Not/AZone")).toBe(false)
    expect(supportedTimeZones()).toContain("Asia/Kolkata")
  })

  it("keeps date-only deadlines on the stored calendar date across offsets", () => {
    const kolkataMidnight = new Date("2026-12-29T18:30:00.000Z")
    expect(localCalendarDate("UTC", kolkataMidnight)).toBe("2026-12-29")
    expect(localCalendarDate("Asia/Kolkata", kolkataMidnight)).toBe("2026-12-30")
    expect(localCalendarDate("America/Los_Angeles", new Date("2026-12-30T07:30:00.000Z"))).toBe("2026-12-29")
    expect(localCalendarDate("Pacific/Auckland", new Date("2026-12-29T12:00:00.000Z"))).toBe("2026-12-30")
    expect(dateOnlyReminderKind("2026-12-30", "UTC", kolkataMidnight)).toBe("due_soon")
    expect(dateOnlyReminderKind("2026-12-30", "Asia/Kolkata", kolkataMidnight)).toBe(null)
    expect(dateOnlyReminderKind("2026-12-31", "Asia/Kolkata", kolkataMidnight)).toBe("due_soon")
    expect(dateOnlyReminderKind("2026-12-29", "Asia/Kolkata", kolkataMidnight)).toBe("overdue")
  })

  it("keeps the New York local date across the spring DST jump", () => {
    expect(localCalendarDate("America/New_York", new Date("2026-03-08T06:30:00.000Z"))).toBe("2026-03-08")
    expect(localCalendarDate("America/New_York", new Date("2026-03-08T07:30:00.000Z"))).toBe("2026-03-08")
  })
})
