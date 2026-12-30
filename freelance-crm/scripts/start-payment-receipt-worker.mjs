#!/usr/bin/env node
/**
 * Local payment receipt worker.
 * Independent of meeting-media workers, notification delivery, and payment recovery.
 * Generates PDFs in the trusted Node runtime because the local Edge compiler does not bundle font files.
 * Does not print secrets, provider payloads, or receipt file bytes.
 */
import { readFileSync } from "node:fs"
import { resolve } from "node:path"
import { generatePaymentReceiptPdf, sha256Hex } from "./lib/generatePaymentReceiptPdf.mjs"

const APP = resolve(new URL("..", import.meta.url).pathname)
const INTERVAL_MS = Number(process.env.PAYMENT_RECEIPT_INTERVAL_MS || 15000)
let cycleRunning = false

function envValue(key) {
  const text = readFileSync(resolve(APP, "supabase/functions/.env.local"), "utf8")
  for (const line of text.split(/\r?\n/)) {
    if (line.startsWith(`${key}=`)) return line.slice(key.length + 1).trim()
  }
  return ""
}

async function rpc(name, body = {}) {
  const service = envValue("SUPABASE_SERVICE_ROLE_KEY")
  const url = envValue("SUPABASE_URL") || "http://127.0.0.1:54321"
  const response = await fetch(`${url}/rest/v1/rpc/${name}`, {
    method: "POST",
    headers: {
      apikey: service,
      Authorization: `Bearer ${service}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify(body),
  })
  const text = await response.text()
  if (!response.ok) throw new Error(`${name} failed`)
  return text ? JSON.parse(text) : null
}

async function uploadReceipt(path, bytes) {
  const service = envValue("SUPABASE_SERVICE_ROLE_KEY")
  const url = envValue("SUPABASE_URL") || "http://127.0.0.1:54321"
  const response = await fetch(`${url}/storage/v1/object/payment-receipts/${path}`, {
    method: "POST",
    headers: {
      apikey: service,
      Authorization: `Bearer ${service}`,
      "Content-Type": "application/pdf",
      "x-upsert": "true",
    },
    body: bytes,
  })
  if (!response.ok) throw new Error("upload_failed")
}

async function downloadReceipt(path) {
  const service = envValue("SUPABASE_SERVICE_ROLE_KEY")
  const url = envValue("SUPABASE_URL") || "http://127.0.0.1:54321"
  const response = await fetch(`${url}/storage/v1/object/payment-receipts/${path}`, {
    headers: {
      apikey: service,
      Authorization: `Bearer ${service}`,
    },
  })
  if (!response.ok) throw new Error("verify_failed")
  return new Uint8Array(await response.arrayBuffer())
}

async function cycle() {
  if (cycleRunning) {
    console.info("payment receipt", { skipped: "overlap" })
    return { skipped: true }
  }
  cycleRunning = true
  let locked = false
  try {
    locked = (await rpc("try_payment_receipt_lock")) === true
    if (!locked) {
      console.info("payment receipt", { skipped: "locked" })
      return { skipped: true, claimed: 0, generated: 0 }
    }
    const receipts = await rpc("claim_payment_receipt_jobs", { p_limit: 3 })
    const claimedRows = Array.isArray(receipts) ? receipts : []
    let generated = 0
    for (const receipt of claimedRows) {
      try {
        const path = `receipts/${receipt.client_user_id}/${receipt.receipt_number}.pdf`
        const pdf = await generatePaymentReceiptPdf(receipt)
        const hash = await sha256Hex(pdf)
        await uploadReceipt(path, pdf)
        const stored = await downloadReceipt(path)
        if (stored.byteLength !== pdf.byteLength || (await sha256Hex(stored)) !== hash) {
          throw new Error("integrity_failed")
        }
        if (String.fromCharCode(...stored.slice(0, 4)) !== "%PDF") throw new Error("pdf_invalid")
        await rpc("finish_payment_receipt", {
          p_receipt_id: receipt.id,
          p_storage_path: path,
          p_file_sha256: hash,
          p_file_byte_size: stored.byteLength,
        })
        generated += 1
      } catch (error) {
        await rpc("fail_payment_receipt", {
          p_receipt_id: receipt.id,
          p_error: error instanceof Error ? error.message : "generation_failed",
        })
      }
    }
    const result = { skipped: "", claimed: claimedRows.length, generated }
    console.info("payment receipt", result)
    return result
  } finally {
    if (locked) {
      try {
        await rpc("release_payment_receipt_lock")
      } catch {
        // The lease expires if release fails.
      }
    }
    cycleRunning = false
  }
}

console.info("payment receipt", { started: true, interval_ms: INTERVAL_MS })
const once = process.argv.includes("--once")
await cycle()
if (!once) {
  setInterval(() => {
    cycle().catch((error) => {
      console.error("payment receipt", error instanceof Error ? error.message : "cycle_failed")
    })
  }, INTERVAL_MS)
}

export { cycle }
