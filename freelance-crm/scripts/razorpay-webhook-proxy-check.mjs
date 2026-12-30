#!/usr/bin/env node
/**
 * Local runtime checks for the restricted Razorpay webhook proxy.
 * Does not print secrets or request bodies.
 */
import http from "node:http"

const BASE = "http://127.0.0.1:8787"
const results = []

function record(name, ok, detail) {
  results.push({ name, ok, detail })
  console.log(`${ok ? "PASS" : "FAIL"} ${name}${detail ? ` ${detail}` : ""}`)
}

function request({ method = "GET", path = "/", headers = {}, body = null, chunked = false }) {
  return new Promise((resolve) => {
    const url = new URL(path, BASE)
    const req = http.request({
      hostname: "127.0.0.1",
      port: 8787,
      path: url.pathname + url.search,
      method,
      headers,
      agent: false,
    }, (res) => {
      const chunks = []
      res.on("data", (chunk) => chunks.push(chunk))
      res.on("end", () => {
        resolve({ status: res.statusCode, body: Buffer.concat(chunks).toString("utf8").slice(0, 180) })
      })
    })
    req.on("error", (error) => resolve({ status: 0, body: error.message }))
    req.setTimeout(8000, () => {
      req.destroy()
      resolve({ status: 0, body: "timeout" })
    })
    if (chunked && body) {
      req.write(body.slice(0, 20))
      req.write(body.slice(20))
      req.end()
      return
    }
    if (body) req.end(body)
    else req.end()
  })
}

const listen = await new Promise((resolve) => {
  const socket = http.get(BASE + "/", (res) => {
    res.resume()
    resolve(true)
  })
  socket.on("error", () => resolve(false))
})
if (!listen) {
  console.error("proxy is not listening on 127.0.0.1:8787")
  process.exit(1)
}

const blocked = [
  ["GET", "/razorpay-webhook"],
  ["PUT", "/razorpay-webhook"],
  ["POST", "/"],
  ["POST", "/auth/v1/health"],
  ["POST", "/rest/v1/invoices"],
  ["POST", "/storage/v1/object"],
  ["POST", "/functions/v1/razorpay-create-order"],
  ["POST", "/functions/v1/razorpay-webhook?x=1"],
  ["POST", "/razorpay-webhook/../auth/v1/health"],
  ["POST", "/razorpay-webhook/%2e%2e/auth"],
  ["POST", "/%72azorpay-webhook"],
  ["POST", "/razorpay-webhook/"],
]
for (const [method, path] of blocked) {
  const result = await request({ method, path, body: method === "POST" ? "{}" : null })
  record(`${method} ${path}`, result.status === 404, `status=${result.status}`)
}

const oversized = "x".repeat(100_001)
const tooBig = await request({
  method: "POST",
  path: "/razorpay-webhook",
  headers: { "Content-Type": "application/json" },
  body: oversized,
  chunked: true,
})
record("chunked oversized body", tooBig.status === 413, `status=${tooBig.status}`)

const unsigned = await request({
  method: "POST",
  path: "/functions/v1/razorpay-webhook",
  headers: {
    "Content-Type": "application/json",
    Authorization: "Bearer should-not-forward",
    apikey: "should-not-forward",
  },
  body: JSON.stringify({ event: "payment.captured", probe: "phase16bb" }),
})
record("unsigned allowed path reaches handler", unsigned.status === 400 || unsigned.status === 503, `status=${unsigned.status} ${unsigned.body}`)

const failed = results.filter((row) => !row.ok)
console.log(`summary ${results.length - failed.length}/${results.length}`)
process.exit(failed.length ? 1 : 0)
