/**
 * Separate internal Edge/Storage connectivity from browser-reachable signed URLs.
 * Origins come only from configured environment values, never from request headers.
 */

const RECEIPT_PATH = /^\/storage\/v1\/object\/sign\/payment-receipts\/receipts\/[0-9a-f-]{36}\/RCT-[0-9]{4}-[0-9]{4,}\.pdf$/

export function parseTrustedOrigin(value) {
  const raw = String(value ?? "").trim()
  if (!raw) return null
  let url
  try {
    url = new URL(raw)
  } catch {
    return null
  }
  if (url.protocol !== "http:" && url.protocol !== "https:") return null
  if (url.username || url.password || url.search || url.hash) return null
  if (url.pathname !== "/" && url.pathname !== "") return null
  if (!url.hostname || url.hostname.includes("*")) return null
  return url.origin
}

export function isInternalServiceHostname(hostname) {
  const host = String(hostname ?? "").trim().toLowerCase()
  if (!host) return true
  if (host === "kong") return true
  if (host === "host.docker.internal") return true
  if (host.endsWith(".internal")) return true
  if (host.startsWith("supabase_")) return true
  return false
}

export function resolvePublicSupabaseOrigin({ internalUrl, publicUrl } = {}) {
  const configuredRaw = String(publicUrl ?? "").trim()
  if (configuredRaw) {
    const configured = parseTrustedOrigin(configuredRaw)
    if (!configured) return { ok: false, origin: "", reason: "invalid_public_origin" }
    if (isInternalServiceHostname(new URL(configured).hostname)) {
      return { ok: false, origin: "", reason: "internal_public_origin" }
    }
    return { ok: true, origin: configured, reason: "configured_public_origin" }
  }

  const internal = parseTrustedOrigin(internalUrl)
  if (!internal) return { ok: false, origin: "", reason: "invalid_internal_origin" }
  if (isInternalServiceHostname(new URL(internal).hostname)) {
    return { ok: false, origin: "", reason: "public_origin_required" }
  }
  return { ok: true, origin: internal, reason: "internal_url_already_public" }
}

function originOf(value) {
  try {
    return new URL(String(value ?? "")).origin
  } catch {
    return ""
  }
}

function signedUrlRemainder(raw, origin) {
  if (raw.startsWith(origin)) return raw.slice(origin.length)
  try {
    const parsed = new URL(raw)
    return `${parsed.pathname}${parsed.search}`
  } catch {
    return ""
  }
}

export function rewriteSignedStorageUrl(signedUrl, { internalUrl, publicOrigin, bucket, pathPattern } = {}) {
  const raw = String(signedUrl ?? "")
  let parsed
  try {
    parsed = new URL(raw)
  } catch {
    return { ok: false, url: "", reason: "invalid_signed_url" }
  }
  if (parsed.username || parsed.password || parsed.hash) {
    return { ok: false, url: "", reason: "unsafe_signed_url" }
  }
  if (!publicOrigin) return { ok: false, url: "", reason: "missing_public_origin" }

  const internalOrigin = originOf(internalUrl)
  if (parsed.origin !== internalOrigin && parsed.origin !== publicOrigin) {
    return { ok: false, url: "", reason: "unexpected_signed_origin" }
  }
  if (parsed.pathname.includes("..") || parsed.pathname.includes("//") || parsed.pathname.includes("\\")) {
    return { ok: false, url: "", reason: "unsafe_signed_path" }
  }
  const prefix = `/storage/v1/object/sign/${bucket}/`
  if (!parsed.pathname.startsWith(prefix)) {
    return { ok: false, url: "", reason: "unexpected_signed_path" }
  }
  if (pathPattern && !pathPattern.test(parsed.pathname)) {
    return { ok: false, url: "", reason: "unexpected_signed_path" }
  }
  if (!parsed.searchParams.get("token")) {
    return { ok: false, url: "", reason: "missing_signed_token" }
  }

  const rest = signedUrlRemainder(raw, parsed.origin)
  if (!rest.startsWith("/storage/v1/object/sign/")) {
    return { ok: false, url: "", reason: "unsafe_signed_path" }
  }
  return { ok: true, url: `${publicOrigin}${rest}`, reason: "rewritten" }
}

export function rewritePaymentReceiptSignedUrl(signedUrl, env = {}) {
  const resolved = resolvePublicSupabaseOrigin(env)
  if (!resolved.ok) return { ok: false, url: "", reason: resolved.reason }
  return rewriteSignedStorageUrl(signedUrl, {
    internalUrl: env.internalUrl,
    publicOrigin: resolved.origin,
    bucket: "payment-receipts",
    pathPattern: RECEIPT_PATH,
  })
}

export function inspectBrowserReceiptSignedUrl(signedUrl, trustedOrigin) {
  const origin = parseTrustedOrigin(trustedOrigin)
  if (!origin) return { ok: false, reason: "invalid_trusted_origin" }
  return rewriteSignedStorageUrl(signedUrl, {
    internalUrl: origin,
    publicOrigin: origin,
    bucket: "payment-receipts",
    pathPattern: RECEIPT_PATH,
  })
}
