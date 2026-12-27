import { createClient } from "https://esm.sh/@supabase/supabase-js@2.49.1"
import { withBrowserCors } from "../_shared/cors.ts"

const MAX_BODY_BYTES = 1024
const TOKEN_PATTERN = /^[A-Za-z0-9_-]{43}$/
const READ_LIMIT = 120
const READ_WINDOW = 60
const BAD_LIMIT = 40
const BAD_WINDOW = 60
const UNAVAILABLE = { error: "This tracking link is unavailable." }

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

async function sha256Hex(token: string) {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(token))
  return [...new Uint8Array(digest)].map((byte) => byte.toString(16).padStart(2, "0")).join("")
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

Deno.serve((request) =>
  withBrowserCors(request, async () => {
    try {
      const contentType = request.headers.get("content-type") || ""
      if (!contentType.toLowerCase().startsWith("application/json")) {
        return json({ error: "The tracking request is not valid." }, 400)
      }

      const raw = await request.text()
      if (raw.length > MAX_BODY_BYTES) {
        return json({ error: "The tracking request is not valid." }, 413)
      }

      let body: unknown
      try {
        body = JSON.parse(raw)
      } catch {
        return json({ error: "The tracking request is not valid." }, 400)
      }

      if (!body || typeof body !== "object" || Array.isArray(body)) {
        return json({ error: "The tracking request is not valid." }, 400)
      }

      const keys = Object.keys(body as Record<string, unknown>)
      if (keys.length !== 1 || keys[0] !== "token") {
        return json({ error: "The tracking request is not valid." }, 400)
      }

      const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? ""
      const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? ""
      if (!supabaseUrl || !serviceKey) {
        return json({ error: "Tracking is temporarily unavailable." }, 503)
      }

      const admin = createClient(supabaseUrl, serviceKey, {
        auth: { persistSession: false, autoRefreshToken: false },
      })

      const token = canonicalToken((body as { token?: unknown }).token)
      if (!token) {
        const limited = await consumeLimit(admin, "track_bad", "global-bad", BAD_LIMIT, BAD_WINDOW)
        if (!limited.ok) return json({ error: limited.error }, limited.status)
        return json(UNAVAILABLE, 404)
      }

      const limited = await consumeLimit(admin, "track_read", "global-read", READ_LIMIT, READ_WINDOW)
      if (!limited.ok) return json({ error: limited.error }, limited.status)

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
