import { isCanonicalTrackingToken } from "./projectTrackingUrl.js"

const QUERY_CREDENTIAL_KEYS = ["token", "project_id", "projectId", "id"]

export function trackingQueryHasCredential(search = "") {
  const raw = String(search || "")
  const params = new URLSearchParams(raw.startsWith("?") ? raw.slice(1) : raw)
  return QUERY_CREDENTIAL_KEYS.some((key) => params.has(key))
}

export function readTrackingFragment(hash = "") {
  const raw = String(hash || "")
  if (!raw || raw === "#") return { ok: false, reason: "missing" }
  const value = raw.startsWith("#") ? raw.slice(1) : raw
  if (!value) return { ok: false, reason: "missing" }
  if (/[&=?/#]/.test(value)) return { ok: false, reason: "malformed" }
  if (!isCanonicalTrackingToken(value)) return { ok: false, reason: "malformed" }
  return { ok: true, token: value }
}

export function readTrackingRequest({ hash = "", search = "" } = {}) {
  if (trackingQueryHasCredential(search)) return { ok: false, reason: "query" }
  return readTrackingFragment(hash)
}
