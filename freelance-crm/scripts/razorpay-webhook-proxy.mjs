#!/usr/bin/env node
/**
 * Restricted local Razorpay webhook forwarder.
 * Binds only to 127.0.0.1:8787 and forwards exact POST webhook paths
 * to the local razorpay-webhook Edge Function.
 */
import http from "node:http"

const LISTEN_HOST = "127.0.0.1"
const LISTEN_PORT = 8787
const TARGET = "http://127.0.0.1:54321/functions/v1/razorpay-webhook"
const MAX_BODY = 100_000
const FORWARD_TIMEOUT_MS = 4_000
const ALLOWED_PATHS = new Set(["/razorpay-webhook", "/functions/v1/razorpay-webhook"])

function send(res, status, body) {
  if (res.headersSent) return
  const payload = JSON.stringify(body)
  res.writeHead(status, {
    "Content-Type": "application/json",
    "Cache-Control": "no-store",
    "X-Content-Type-Options": "nosniff",
  })
  res.end(payload)
}

function rawPath(req) {
  const raw = String(req.url || "/")
  const queryAt = raw.indexOf("?")
  return queryAt === -1 ? raw : raw.slice(0, queryAt)
}

function hasQuery(req) {
  return String(req.url || "").includes("?")
}

function pathAllowed(path) {
  if (!ALLOWED_PATHS.has(path)) return false
  if (path.includes("%") || path.includes("\\") || path.includes("..") || path.includes("//")) return false
  return true
}

const server = http.createServer((req, res) => {
  req.setTimeout(8_000, () => {
    send(res, 408, { error: "The webhook request timed out." })
    req.destroy()
  })

  const path = rawPath(req)
  if (req.method !== "POST" || hasQuery(req) || !pathAllowed(path)) {
    send(res, 404, { error: "This webhook path is unavailable." })
    req.resume()
    return
  }

  const chunks = []
  let size = 0
  let rejected = false

  req.on("data", (chunk) => {
    if (rejected) return
    size += chunk.length
    if (size > MAX_BODY) {
      rejected = true
      send(res, 413, { error: "The webhook payload is too large." })
      req.resume()
    }
    chunks.push(chunk)
  })

  req.on("end", async () => {
    if (rejected || res.headersSent) return
    const rawBody = Buffer.concat(chunks)
    const controller = new AbortController()
    const timer = setTimeout(() => controller.abort(), FORWARD_TIMEOUT_MS)
    try {
      const forwarded = await fetch(TARGET, {
        method: "POST",
        headers: {
          "Content-Type": req.headers["content-type"] || "application/json",
          "X-Razorpay-Signature": req.headers["x-razorpay-signature"] || "",
          "x-razorpay-event-id": req.headers["x-razorpay-event-id"] || "",
        },
        body: rawBody,
        signal: controller.signal,
        redirect: "error",
      })
      const text = await forwarded.text()
      if (res.headersSent) return
      res.writeHead(forwarded.status, {
        "Content-Type": forwarded.headers.get("content-type") || "application/json",
        "Cache-Control": "no-store",
        "X-Content-Type-Options": "nosniff",
      })
      res.end(text)
    } catch {
      send(res, 502, { error: "The webhook could not be forwarded." })
    } finally {
      clearTimeout(timer)
    }
  })

  req.on("error", () => {
    send(res, 400, { error: "The webhook request could not be read." })
  })
})

server.headersTimeout = 5_000
server.requestTimeout = 8_000
server.timeout = 10_000
server.keepAliveTimeout = 2_000
server.maxHeadersCount = 50

server.listen(LISTEN_PORT, LISTEN_HOST, () => {
  console.log(`razorpay webhook proxy listening on http://${LISTEN_HOST}:${LISTEN_PORT}`)
})
