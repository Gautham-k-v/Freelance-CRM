/**
 * Shared local meeting-media helpers.
 * Reads gitignored local secrets. Does not print tokens, keys, or room names.
 */
import { createHmac } from "node:crypto"
import { readFileSync } from "node:fs"
import { dirname, resolve } from "node:path"
import { fileURLToPath } from "node:url"
import { LIVEKIT_BACKEND_PORT, OP_CAP_MS } from "./meeting-media-deadline.mjs"

export {
  COMMAND_OVERDUE_MS,
  EMERGENCY_RESERVE_MS,
  ENFORCED_BOUND_MS,
  LIVEKIT_CLIENT_PORT,
  LIVEKIT_BACKEND_PORT,
  LIVEKIT_INTERNAL_PORT,
  OP_CAP_MS,
  SUPERVISOR_INTERVAL_MS,
  TOKEN_RESTART_HOLD_MS,
  WATCHDOG_INTERVAL_MS,
  WATCHDOG_STALE_MS,
  WORKER_CYCLE_TIMEOUT_MS,
  WORKER_INTERVAL_MS,
  WORKER_STALE_MS,
  WORKER_SUCCESS_STALE_MS,
} from "./meeting-media-deadline.mjs"

export const APP_ROOT = resolve(dirname(fileURLToPath(import.meta.url)), "..")

export function loadEnv(path) {
  const values = {}
  for (const line of readFileSync(path, "utf8").split("\n")) {
    const trimmed = line.trim()
    if (!trimmed || trimmed.startsWith("#") || !trimmed.includes("=")) continue
    const index = trimmed.indexOf("=")
    values[trimmed.slice(0, index)] = trimmed.slice(index + 1)
  }
  return values
}

export function localMediaEnv() {
  const livekit = loadEnv(resolve(APP_ROOT, "supabase/local/livekit.local.env"))
  const functions = loadEnv(resolve(APP_ROOT, "supabase/functions/.env.local"))
  return {
    supabaseUrl: functions.SUPABASE_URL || "http://127.0.0.1:54321",
    serviceKey: functions.SUPABASE_SERVICE_ROLE_KEY || "",
    livekitUrl: (livekit.LIVEKIT_URL || "http://127.0.0.1:7880").replace(/\/$/, ""),
    livekitAdminUrl: (
      process.env.MEETING_MEDIA_ADMIN_URL
      || livekit.LIVEKIT_ADMIN_URL
      || "http://127.0.0.1:17890"
    ).replace(/\/$/, ""),
    apiKey: livekit.LIVEKIT_API_KEY || "",
    apiSecret: livekit.LIVEKIT_API_SECRET || "",
  }
}

function b64url(value) {
  return Buffer.from(value).toString("base64url")
}

export function livekitAdminToken(apiKey, apiSecret, room = "") {
  const header = b64url(JSON.stringify({ alg: "HS256", typ: "JWT" }))
  const now = Math.floor(Date.now() / 1000)
  const video = { roomAdmin: true, roomCreate: true, roomList: true }
  if (room) video.room = room
  const payload = b64url(JSON.stringify({
    iss: apiKey,
    nbf: now - 10,
    exp: now + 60,
    video,
  }))
  const signature = createHmac("sha256", apiSecret).update(`${header}.${payload}`).digest("base64url")
  return `${header}.${payload}.${signature}`
}

function boundedTimeout(timeoutMs) {
  const value = Number(timeoutMs)
  if (!Number.isFinite(value) || value <= 0) return 1
  return Math.max(1, Math.floor(value))
}

export async function livekitAdmin(path, body, room = "", timeoutMs = OP_CAP_MS) {
  const env = localMediaEnv()
  const response = await fetch(`${env.livekitAdminUrl}/twirp/livekit.RoomService/${path}`, {
    method: "POST",
    headers: {
      Authorization: `Bearer ${livekitAdminToken(env.apiKey, env.apiSecret, room)}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify(body),
    signal: AbortSignal.timeout(boundedTimeout(timeoutMs)),
  })
  const text = await response.text()
  if (!response.ok && !(response.status === 404 && /not_found|does not exist/i.test(text))) {
    throw new Error("media")
  }
  return text ? JSON.parse(text) : {}
}

export async function serviceRpc(name, body = {}, timeoutMs = OP_CAP_MS) {
  const env = localMediaEnv()
  const response = await fetch(`${env.supabaseUrl}/rest/v1/rpc/${name}`, {
    method: "POST",
    headers: {
      apikey: env.serviceKey,
      Authorization: `Bearer ${env.serviceKey}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify(body),
    signal: AbortSignal.timeout(boundedTimeout(timeoutMs)),
  })
  if (!response.ok) throw new Error("database")
  const text = await response.text()
  return text ? JSON.parse(text) : null
}

export async function livekitHealthy(timeoutMs = OP_CAP_MS) {
  try {
    const response = await fetch(`http://127.0.0.1:${LIVEKIT_BACKEND_PORT}/`, { signal: AbortSignal.timeout(boundedTimeout(timeoutMs)) })
    return response.ok
  } catch {
    return false
  }
}
