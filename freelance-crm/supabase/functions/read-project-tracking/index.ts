import { createClient } from "https://esm.sh/@supabase/supabase-js@2.49.1"
import { withBrowserCors } from "../_shared/cors.ts"

const MAX_BODY_BYTES = 1024
const TOKEN_PATTERN = /^[A-Za-z0-9_-]{43}$/
const READ_LIMIT = 120
const READ_WINDOW = 60
const BAD_LIMIT = 40
const BAD_WINDOW = 60
const GLOBAL_READ_LIMIT = 600
const GLOBAL_READ_WINDOW = 60
const UNAVAILABLE = { error: "This tracking link is unavailable." }
const INVALID = { error: "The tracking request is not valid." }

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      "Content-Type": "application/json",
      "Cache-Control": "no-store",
      "Referrer-Policy": "no-referrer",
      "X-Content-Type-Options": "nosniff",
    },
  })
}

function canonicalToken(value: unknown) {
  if (typeof value !== "string" || !TOKEN_PATTERN.test(value)) return ""
  return value
}

function ipv4Literal(value: string) {
  const parts = value.split(".")
  if (parts.length !== 4) return false
  return parts.every((part) => /^(0|[1-9]\d{0,2})$/.test(part) && Number(part) <= 255)
}

function ipv6Literal(value: string) {
  return value.includes(":") && value.length <= 45 && /^[0-9a-fA-F:]+$/.test(value)
}

function networkIdentity(request: Request) {
  const realIp = (request.headers.get("x-real-ip") || "").trim()
  if (ipv4Literal(realIp) || ipv6Literal(realIp)) return realIp
  return ""
}

async function sha256Hex(value: string) {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value))
  return [...new Uint8Array(digest)].map((byte) => byte.toString(16).padStart(2, "0")).join("")
}

async function readBoundedBody(request: Request) {
  const declared = request.headers.get("content-length")
  if (declared !== null && declared !== "") {
    if (!/^[0-9]+$/.test(declared) || Number(declared) > MAX_BODY_BYTES) {
      return { ok: false as const, status: 413 }
    }
  }
  if (!request.body) return { ok: true as const, text: "" }

  const reader = request.body.getReader()
  const chunks: Uint8Array[] = []
  let total = 0
  try {
    while (true) {
      const { done, value } = await reader.read()
      if (done) break
      total += value.byteLength
      if (total > MAX_BODY_BYTES) {
        await reader.cancel()
        return { ok: false as const, status: 413 }
      }
      chunks.push(value)
    }
  } catch {
    return { ok: false as const, status: 400 }
  }

  const bytes = new Uint8Array(total)
  let offset = 0
  for (const chunk of chunks) {
    bytes.set(chunk, offset)
    offset += chunk.byteLength
  }
  return { ok: true as const, text: new TextDecoder().decode(bytes) }
}

async function consumeLimit(admin: ReturnType<typeof createClient>, bucket: string, key: string, limit: number, windowSeconds: number) {
  const { data, error } = await admin.rpc("consume_project_tracking_limit", {
    p_bucket: bucket,
    p_actor_key: key,
    p_limit: limit,
    p_window_seconds: windowSeconds,
  })
  if (error) return { ok: false, status: 503, error: "Tracking is temporarily unavailable." }
  if (data !== true) return { ok: false, status: 429, error: "Too many tracking requests. Try again later." }
  return { ok: true }
}

async function rejectInvalid(admin: ReturnType<typeof createClient>, actorKey: string, status: number) {
  const limited = await consumeLimit(admin, "track_bad", actorKey, BAD_LIMIT, BAD_WINDOW)
  if (!limited.ok) return json({ error: limited.error }, limited.status)
  return json(INVALID, status)
}

Deno.serve((request) =>
  withBrowserCors(request, async () => {
    try {
      const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? ""
      const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? ""
      if (!supabaseUrl || !serviceKey) {
        return json({ error: "Tracking is temporarily unavailable." }, 503)
      }

      const admin = createClient(supabaseUrl, serviceKey, {
        auth: { persistSession: false, autoRefreshToken: false },
      })

      const identity = networkIdentity(request)
      const actorKey = identity ? await sha256Hex(`ip:${identity}`) : "fallback-net"

      const contentType = request.headers.get("content-type") || ""
      if (!contentType.toLowerCase().startsWith("application/json")) {
        return await rejectInvalid(admin, actorKey, 400)
      }

      const bounded = await readBoundedBody(request)
      if (!bounded.ok) {
        return await rejectInvalid(admin, actorKey, bounded.status)
      }

      let body: unknown
      try {
        body = JSON.parse(bounded.text)
      } catch {
        return await rejectInvalid(admin, actorKey, 400)
      }

      if (!body || typeof body !== "object" || Array.isArray(body)) {
        return await rejectInvalid(admin, actorKey, 400)
      }

      const keys = Object.keys(body as Record<string, unknown>)
      if (keys.length !== 1 || keys[0] !== "token") {
        return await rejectInvalid(admin, actorKey, 400)
      }

      const token = canonicalToken((body as { token?: unknown }).token)
      if (!token) {
        const limited = await consumeLimit(admin, "track_bad", actorKey, BAD_LIMIT, BAD_WINDOW)
        if (!limited.ok) return json({ error: limited.error }, limited.status)
        return json(UNAVAILABLE, 404)
      }

      const limited = await consumeLimit(admin, "track_read", actorKey, READ_LIMIT, READ_WINDOW)
      if (!limited.ok) return json({ error: limited.error }, limited.status)
      const globalLimited = await consumeLimit(admin, "track_read", "global-read", GLOBAL_READ_LIMIT, GLOBAL_READ_WINDOW)
      if (!globalLimited.ok) return json({ error: globalLimited.error }, globalLimited.status)

      const tokenHash = await sha256Hex(token)
      const { data, error } = await admin.rpc("read_public_project_tracking", {
        p_token_hash: `\\x${tokenHash}`,
      })
      if (error) return json({ error: "Tracking is temporarily unavailable." }, 503)
      if (!data) return json(UNAVAILABLE, 404)
      return json(data, 200)
    } catch {
      return json({ error: "Tracking is temporarily unavailable." }, 503)
    }
  })
)
