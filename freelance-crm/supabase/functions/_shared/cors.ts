// Browser CORS for invitation Edge Functions.
// CORS is not authentication. JWT checks and active-admin authorization stay mandatory.
// Allowed origins come only from ALLOWED_ORIGINS. Missing or invalid configuration fails closed.
// Requests without an Origin header are treated as server-to-server and continue without
// Access-Control-Allow-Origin. Null and unapproved browser origins are rejected.

const ALLOWED_METHODS = "POST, OPTIONS"
const ALLOWED_HEADERS = "authorization, x-client-info, apikey, content-type"

function parseAllowedOrigins() {
  const raw = (Deno.env.get("ALLOWED_ORIGINS") ?? "").trim()
  if (!raw) return null
  const origins = []
  for (const part of raw.split(",")) {
    const value = part.trim()
    if (!value || value === "*" || value.toLowerCase() === "null") return null
    let url
    try {
      url = new URL(value)
    } catch {
      return null
    }
    if (url.protocol !== "http:" && url.protocol !== "https:") return null
    if (url.username || url.password || url.search || url.hash) return null
    if (url.pathname !== "/" && url.pathname !== "") return null
    if (!url.hostname || url.hostname.includes("*")) return null
    origins.push(url.origin)
  }
  return origins.length ? origins : null
}

function corsBaseHeaders() {
  return {
    Vary: "Origin",
    "Access-Control-Allow-Headers": ALLOWED_HEADERS,
    "Access-Control-Allow-Methods": ALLOWED_METHODS,
  }
}

export function inspectBrowserOrigin(request) {
  const allowed = parseAllowedOrigins()
  if (!allowed) {
    return { ok: false, status: 500, error: "Invitation CORS is not configured on the server yet.", headers: { Vary: "Origin" } }
  }

  const origin = request.headers.get("Origin")
  if (!origin) {
    return { ok: true, browser: false, origin: "", headers: {} }
  }
  if (origin === "null" || !allowed.includes(origin)) {
    return { ok: false, status: 403, error: "This browser origin is not allowed.", headers: { Vary: "Origin" } }
  }
  return {
    ok: true,
    browser: true,
    origin,
    headers: {
      ...corsBaseHeaders(),
      "Access-Control-Allow-Origin": origin,
    },
  }
}

export function corsPreflight(request) {
  if (request.method !== "OPTIONS") return null
  const inspected = inspectBrowserOrigin(request)
  if (!inspected.ok) {
    return new Response(JSON.stringify({ error: inspected.error }), {
      status: inspected.status,
      headers: { ...inspected.headers, "Content-Type": "application/json" },
    })
  }
  return new Response(null, { status: 204, headers: inspected.headers })
}

export function applyCors(request, response) {
  const inspected = inspectBrowserOrigin(request)
  const headers = new Headers(response.headers)
  headers.delete("Access-Control-Allow-Origin")
  if (!inspected.ok) {
    return new Response(JSON.stringify({ error: inspected.error }), {
      status: inspected.status,
      headers: { ...inspected.headers, "Content-Type": "application/json" },
    })
  }
  for (const [key, value] of Object.entries(inspected.headers)) headers.set(key, value)
  return new Response(response.body, { status: response.status, headers })
}

export async function withBrowserCors(request, handler) {
  const preflight = corsPreflight(request)
  if (preflight) return preflight

  const inspected = inspectBrowserOrigin(request)
  if (!inspected.ok) {
    return new Response(JSON.stringify({ error: inspected.error }), {
      status: inspected.status,
      headers: { ...inspected.headers, "Content-Type": "application/json" },
    })
  }

  if (request.method !== "POST") {
    return applyCors(request, new Response(JSON.stringify({ error: "This invitation function only accepts POST." }), {
      status: 405,
      headers: { "Content-Type": "application/json" },
    }))
  }

  const response = await handler()
  return applyCors(request, response)
}
