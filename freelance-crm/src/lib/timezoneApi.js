import { supabase } from "./supabase.js"

export function isIanaTimeZone(value) {
  const zone = String(value || "").trim()
  if (!zone) return false
  try {
    Intl.DateTimeFormat("en-US", { timeZone: zone }).format(new Date())
    return true
  } catch {
    return false
  }
}

const REQUIRED_TIME_ZONES = [
  "UTC",
  "Asia/Kolkata",
  "Asia/Calcutta",
  "America/Los_Angeles",
  "America/New_York",
  "Pacific/Auckland",
]

export function supportedTimeZones() {
  const zones = typeof Intl.supportedValuesOf === "function" ? Intl.supportedValuesOf("timeZone") : []
  return [...new Set([...REQUIRED_TIME_ZONES, ...zones])].filter((zone) => isIanaTimeZone(zone))
}

export function localCalendarDate(timeZone, at = new Date()) {
  const zone = isIanaTimeZone(timeZone) ? timeZone : "UTC"
  const parts = new Intl.DateTimeFormat("en-CA", {
    timeZone: zone,
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
  }).formatToParts(at)
  const year = parts.find((part) => part.type === "year")?.value
  const month = parts.find((part) => part.type === "month")?.value
  const day = parts.find((part) => part.type === "day")?.value
  return `${year}-${month}-${day}`
}

export function dateOnlyReminderKind(deadline, timeZone, at = new Date()) {
  if (!deadline) return null
  const today = localCalendarDate(timeZone, at)
  if (deadline === addCalendarDays(today, 1)) return "due_soon"
  if (deadline < today) return "overdue"
  return null
}

function addCalendarDays(isoDate, days) {
  const [year, month, day] = isoDate.split("-").map(Number)
  const next = new Date(Date.UTC(year, month - 1, day + days))
  return next.toISOString().slice(0, 10)
}

export async function updateAccountTimezone(userId, timeZone) {
  if (!supabase) return { ok: false, message: "Supabase is not connected." }
  if (!userId) return { ok: false, message: "Your account is not available." }
  if (!isIanaTimeZone(timeZone)) return { ok: false, message: "Choose a valid IANA timezone." }
  const { error } = await supabase.from("profiles").update({ timezone: timeZone }).eq("id", userId)
  if (error) return { ok: false, message: "The timezone could not be saved." }
  return { ok: true, timezone: timeZone, message: "" }
}
