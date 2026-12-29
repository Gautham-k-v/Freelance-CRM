#!/usr/bin/env node
/**
 * Fail-closed client signaling gate for local LiveKit.
 * Previously issued JWTs cannot reach LiveKit until restart identity is acknowledged
 * and admission is allowed. Admin Twirp stays on the internal admin port.
 * Does not print secrets, tokens, or meeting titles.
 */
import http from "node:http"
import net from "node:net"
import { spawnSync } from "node:child_process"
import {
  LIVEKIT_BACKEND_PORT,
  LIVEKIT_CLIENT_PORT,
  LIVEKIT_INTERNAL_PORT,
  OP_CAP_MS,
  livekitHealthy,
  serviceRpc,
} from "./meeting-media-local.mjs"
import { clientSignalingAllowed, isClientSignalingRequest } from "./meeting-media-deadline.mjs"

const LIVEKIT_CONTAINER = "freelance-crm-livekit-local"
const POLL_MS = 100
let cached = {
  allowed: false,
  checkedAt: 0,
}

function livekitStartedAt() {
  const result = spawnSync(
    "docker",
    ["inspect", "-f", "{{.State.Running}} {{.State.StartedAt}}", LIVEKIT_CONTAINER],
    { encoding: "utf8", timeout: OP_CAP_MS },
  )
  const text = (result.stdout || "").trim()
  if (!text.startsWith("true ")) return ""
  return text.slice(5).trim()
}

async function refreshAdmission() {
  try {
    const [health, backendHealthy] = await Promise.all([
      serviceRpc("get_meeting_media_authorization_health", {}, OP_CAP_MS),
      livekitHealthy(OP_CAP_MS),
    ])
    const decision = clientSignalingAllowed({
      health,
      nowMs: Date.now(),
      livekitStartedAt: livekitStartedAt(),
      backendHealthy,
      pendingCount: health?.pending_command_count || 0,
    })
    cached = { allowed: decision.allowed === true, checkedAt: Date.now() }
  } catch {
    cached = { allowed: false, checkedAt: Date.now() }
  }
}

function clientAllowed() {
  if (Date.now() - cached.checkedAt > 500) return false
  return cached.allowed === true
}

function deny(socket) {
  if (!socket.destroyed) {
    socket.write("HTTP/1.1 503 Service Unavailable\r\nConnection: close\r\nContent-Length: 0\r\nCache-Control: no-store\r\n\r\n")
    socket.destroy()
  }
}

function proxyHttp(req, res) {
  const upstream = http.request({
    hostname: "127.0.0.1",
    port: LIVEKIT_BACKEND_PORT,
    path: req.url,
    method: req.method,
    headers: req.headers,
  }, (response) => {
    res.writeHead(response.statusCode || 502, response.headers)
    response.pipe(res)
  })
  upstream.on("error", () => {
    if (!res.headersSent) res.writeHead(502)
    res.end()
  })
  req.pipe(upstream)
}

function proxyUpgrade(req, socket, head) {
  const upstream = net.connect(LIVEKIT_BACKEND_PORT, "127.0.0.1", () => {
    const lines = [`${req.method} ${req.url} HTTP/${req.httpVersion}`]
    for (let index = 0; index < req.rawHeaders.length; index += 2) {
      lines.push(`${req.rawHeaders[index]}: ${req.rawHeaders[index + 1]}`)
    }
    upstream.write(`${lines.join("\r\n")}\r\n\r\n`)
    if (head?.length) upstream.write(head)
    socket.pipe(upstream)
    upstream.pipe(socket)
  })
  upstream.on("error", () => socket.destroy())
  socket.on("error", () => upstream.destroy())
}

function createGate({ port, allowClientSignaling }) {
  const server = http.createServer((req, res) => {
    if (isClientSignalingRequest(req.url, false) && !allowClientSignaling()) {
      res.writeHead(503, { "Cache-Control": "no-store", "Content-Length": "0" })
      res.end()
      return
    }
    proxyHttp(req, res)
  })
  server.on("upgrade", (req, socket, head) => {
    if (isClientSignalingRequest(req.url, true) && !allowClientSignaling()) {
      deny(socket)
      return
    }
    proxyUpgrade(req, socket, head)
  })
  server.listen(port, "127.0.0.1")
  return server
}

createGate({ port: LIVEKIT_CLIENT_PORT, allowClientSignaling: clientAllowed })
createGate({ port: LIVEKIT_INTERNAL_PORT, allowClientSignaling: () => false })

console.log("Local meeting media client gate is running.")
await refreshAdmission()
setInterval(() => {
  refreshAdmission().catch(() => {
    cached = { allowed: false, checkedAt: Date.now() }
  })
}, POLL_MS)
