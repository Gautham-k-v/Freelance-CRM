import { evaluateRazorpayPaymentGate } from "./razorpayPaymentGate.js"

const RAZORPAY_API = "https://api.razorpay.com/v1"

export function razorpayPaymentGate() {
  return evaluateRazorpayPaymentGate({
    keyId: Deno.env.get("RAZORPAY_KEY_ID"),
    keySecret: Deno.env.get("RAZORPAY_KEY_SECRET"),
    liveModeEnabled: Deno.env.get("RAZORPAY_LIVE_MODE_ENABLED"),
  })
}

export function razorpayConfigured() {
  return razorpayPaymentGate().allowed
}

export function razorpayKeyId() {
  return (Deno.env.get("RAZORPAY_KEY_ID") ?? "").trim()
}

function razorpayAuthHeader() {
  const keyId = (Deno.env.get("RAZORPAY_KEY_ID") ?? "").trim()
  const keySecret = (Deno.env.get("RAZORPAY_KEY_SECRET") ?? "").trim()
  return `Basic ${btoa(`${keyId}:${keySecret}`)}`
}

export async function razorpayRequest(path: string, init: RequestInit = {}) {
  const response = await fetch(`${RAZORPAY_API}${path}`, {
    ...init,
    headers: {
      Authorization: razorpayAuthHeader(),
      "Content-Type": "application/json",
      ...(init.headers ?? {}),
    },
  })
  const body = await response.json().catch(() => ({}))
  return { ok: response.ok, status: response.status, body }
}

export async function hmacSha256Hex(secret: string, payload: string) {
  const key = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(secret),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  )
  const signature = await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(payload))
  return [...new Uint8Array(signature)].map((byte) => byte.toString(16).padStart(2, "0")).join("")
}

export function timingSafeEqual(left: string, right: string) {
  const a = new TextEncoder().encode(left)
  const b = new TextEncoder().encode(right)
  if (a.length !== b.length) return false
  let diff = 0
  for (let index = 0; index < a.length; index += 1) diff |= a[index] ^ b[index]
  return diff === 0
}

export async function sha256Hex(payload: string) {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(payload))
  return [...new Uint8Array(digest)].map((byte) => byte.toString(16).padStart(2, "0")).join("")
}
