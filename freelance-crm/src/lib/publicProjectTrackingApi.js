import { isCanonicalTrackingToken } from "./projectTrackingUrl.js"
import { publicTrackingProjection } from "./publicTrackingProjection.js"

export const PUBLIC_TRACKING_UNAVAILABLE = "This tracking link is unavailable."
export const PUBLIC_TRACKING_UNAVAILABLE_HELP =
  "Please contact the person who shared this link if you need an updated tracking link."
export const PUBLIC_TRACKING_RATE_LIMITED = "Too many tracking requests. Try again later."
export const PUBLIC_TRACKING_TEMPORARY = "Tracking is temporarily unavailable."
export const PUBLIC_TRACKING_NETWORK = "The tracking page could not reach the server."
export const PUBLIC_TRACKING_UNEXPECTED = "The tracking response was not valid."

const ALLOWED_KEYS = [
  "public_title",
  "public_status",
  "progress",
  "deadline",
  "milestones",
  "updates",
  "last_public_update_at",
]
const PUBLIC_STATUSES = ["planning", "in_progress", "on_hold", "completed", "cancelled"]

function functionsUrl() {
  const base = String(import.meta.env.VITE_SUPABASE_URL || "").trim().replace(/\/$/, "")
  if (!/^https?:\/\/[^/]+$/i.test(base)) return ""
  return `${base}/functions/v1/read-project-tracking`
}

function anonKey() {
  return String(import.meta.env.VITE_SUPABASE_ANON_KEY || "").trim()
}

function isPlainObject(value) {
  return Boolean(value) && typeof value === "object" && !Array.isArray(value)
}

function validStatus(value) {
  return value == null || PUBLIC_STATUSES.includes(value)
}

export function validatePublicTrackingProjection(value) {
  if (!isPlainObject(value)) return null
  const keys = Object.keys(value)
  if (keys.length !== ALLOWED_KEYS.length || ALLOWED_KEYS.some((key) => !Object.hasOwn(value, key))) {
    return null
  }
  if (typeof value.public_title !== "string" || !value.public_title.trim()) return null
  if (!validStatus(value.public_status)) return null
  if (!(value.progress == null || (Number.isInteger(value.progress) && value.progress >= 0 && value.progress <= 100))) {
    return null
  }
  if (!(value.deadline == null || typeof value.deadline === "string")) return null
  if (!(value.last_public_update_at == null || typeof value.last_public_update_at === "string")) return null
  if (!Array.isArray(value.milestones) || !Array.isArray(value.updates)) return null
  if (value.milestones.length > 50 || value.updates.length > 20) return null
  for (const item of value.milestones) {
    if (!isPlainObject(item)) return null
    const itemKeys = Object.keys(item)
    if (itemKeys.length !== 2 || !Object.hasOwn(item, "public_title") || !Object.hasOwn(item, "status")) return null
    if (typeof item.public_title !== "string" || !item.public_title.trim()) return null
    if (!(item.status == null || typeof item.status === "string")) return null
  }
  for (const item of value.updates) {
    if (!isPlainObject(item)) return null
    const itemKeys = Object.keys(item)
    if (itemKeys.length !== 2 || !Object.hasOwn(item, "public_body") || !Object.hasOwn(item, "created_at")) return null
    if (typeof item.public_body !== "string" || !item.public_body.trim()) return null
    if (!(item.created_at == null || typeof item.created_at === "string")) return null
  }
  return publicTrackingProjection(value)
}

function unavailable() {
  return { ok: false, kind: "unavailable", retry: false, message: PUBLIC_TRACKING_UNAVAILABLE }
}

export async function readPublicProjectTracking(token, { signal } = {}) {
  if (!isCanonicalTrackingToken(token)) return unavailable()
  const endpoint = functionsUrl()
  const key = anonKey()
  if (!endpoint || !key) {
    return { ok: false, kind: "temporary", retry: true, message: PUBLIC_TRACKING_TEMPORARY }
  }

  let response
  try {
    response = await fetch(endpoint, {
      method: "POST",
      headers: {
        apikey: key,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({ token }),
      cache: "no-store",
      credentials: "omit",
      referrerPolicy: "no-referrer",
      signal,
    })
  } catch (error) {
    if (error?.name === "AbortError") {
      return { ok: false, kind: "aborted", retry: false, message: "" }
    }
    return { ok: false, kind: "network", retry: true, message: PUBLIC_TRACKING_NETWORK }
  }

  let payload
  try {
    payload = await response.json()
  } catch {
    payload = null
  }

  if (response.status === 200) {
    const projection = validatePublicTrackingProjection(payload)
    if (!projection) {
      return { ok: false, kind: "unexpected", retry: true, message: PUBLIC_TRACKING_UNEXPECTED }
    }
    return { ok: true, kind: "ready", projection }
  }
  if (response.status === 404) return unavailable()
  if (response.status === 429) {
    return { ok: false, kind: "rate_limited", retry: false, message: PUBLIC_TRACKING_RATE_LIMITED }
  }
  if (response.status === 503) {
    return { ok: false, kind: "temporary", retry: true, message: PUBLIC_TRACKING_TEMPORARY }
  }
  return { ok: false, kind: "unexpected", retry: true, message: PUBLIC_TRACKING_UNEXPECTED }
}
