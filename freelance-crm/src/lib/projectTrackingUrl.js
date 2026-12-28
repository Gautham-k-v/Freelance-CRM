const TRACKING_ROUTE = "track"
const TOKEN_PATTERN = /^[A-Za-z0-9_-]{43}$/

export function isCanonicalTrackingToken(token) {
  return TOKEN_PATTERN.test(String(token || ""))
}

export function trackingBasePath(baseUrl = "/") {
  const trimmed = String(baseUrl || "/").trim() || "/"
  if (trimmed === "/") return "/"
  return trimmed.endsWith("/") ? trimmed : `${trimmed}/`
}

export function buildTrackingUrl(token, { origin, baseUrl } = {}) {
  if (!isCanonicalTrackingToken(token)) {
    throw new Error("The tracking token is not valid.")
  }
  const trustedOrigin = String(origin || "").replace(/\/$/, "")
  if (!/^https?:\/\/[^/]+$/i.test(trustedOrigin)) {
    throw new Error("The tracking origin is not valid.")
  }
  return `${trustedOrigin}${trackingBasePath(baseUrl)}${TRACKING_ROUTE}#${token}`
}

export function currentTrackingUrl(token) {
  return buildTrackingUrl(token, {
    origin: window.location.origin,
    baseUrl: import.meta.env.BASE_URL,
  })
}
