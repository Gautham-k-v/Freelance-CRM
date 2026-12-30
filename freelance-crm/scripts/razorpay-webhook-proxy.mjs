#!/usr/bin/env node
/**
 * Restricted local Razorpay webhook forwarder.
 * Exposes only POST of the exact webhook path to the local Edge Function.
 * Does not proxy Auth, REST, Storage, Mailpit, LiveKit, or Studio.
 */
import http from "node:http"

const LISTEN_HOST = "127.0.0.1"
const LISTEN_PORT = Number(process.env.RAZORPAY_WEBHOOK_PROXY_PORT || 8787)
const TARGET = "http://127.0.0.1:54321/functions/v1/razorpay-webhook"
const MAX_BODY = 100_000
const ALLOWED_PATHS = new Set(["/razorpay-webhook", "/functions/v1/razorpay-webhook"])

function send(res, status, body) {
  const payload = JSON.stringify(body)
  res.writeHead(status, {
    "Content-Type": "application/json",
    "Cache-Control": "no-store",
    "X-Content-Type-Options": "nosniff",
  })
  res.end(payload)
}

const server = http.createServer((req, res) => {
  const url = new URL(req.url || "/", `http://${LISTEN_HOST}`)
  if (req.method !== "POST" || !ALLOWED_PATHS.has(url.pathname) || url.search) {
    send(res, 404, { error: "This webhook path is unavailable." })
    return
  }

  const chunks = []
  let size = 0
  req.on("data", (chunk) => {
    size += chunk.length
    if (size > MAX_BODY) {
      send(res, 413, { error: "The webhook payload is too large." })
      req.destroy()
      return
    }
    chunks.push(chunk)
  })
  req.on("end", async () => {
    if (res.headersSent) return
    const rawBody = Buffer.concat(chunks)
    try {
      const forwarded = await fetch(TARGET, {
        method: "POST",
        headers: {
          "Content-Type": req.headers["content-type"] || "application/json",
          "X-Razorpay-Signature": req.headers["x-razorpay-signature"] || "",
          "x-razorpay-event-id": req.headers["x-razorpay-event-id"] || "",
        },
        body: rawBody,
      })
      const text = await forwarded.text()
      res.writeHead(forwarded.status, {
        "Content-Type": forwarded.headers.get("content-type") || "application/json",
        "Cache-Control": "no-store",
        "X-Content-Type-Options": "nosniff",
      })
      res.end(text)
    } catch {
      send(res, 502, { error: "The webhook could not be forwarded." })
    }
  })
})

server.listen(LISTEN_PORT, LISTEN_HOST, () => {
  console.log(`razorpay webhook proxy listening on http://${LISTEN_HOST}:${LISTEN_PORT}`)
})
