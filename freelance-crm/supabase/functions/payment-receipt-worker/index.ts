import { createClient } from "https://esm.sh/@supabase/supabase-js@2.49.1"
import { generatePaymentReceiptPdf, sha256Hex } from "../_shared/generatePaymentReceiptPdf.ts"

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      "Content-Type": "application/json",
      "Cache-Control": "no-store",
      "X-Content-Type-Options": "nosniff",
    },
  })
}

async function secretsMatch(left: string, right: string) {
  const encoder = new TextEncoder()
  const leftBytes = encoder.encode(left)
  const rightBytes = encoder.encode(right)
  if (leftBytes.length !== rightBytes.length) return false
  let diff = 0
  for (let index = 0; index < leftBytes.length; index += 1) diff |= leftBytes[index] ^ rightBytes[index]
  return diff === 0
}

Deno.serve(async (request) => {
  if (request.method !== "POST") return json({ error: "This worker only accepts POST." }, 405)

  const workerSecret = (Deno.env.get("payment_receipt_secret") ?? "").trim()
  const presented = (request.headers.get("x-payment-receipt-secret") ?? "").trim()
  if (!workerSecret || !presented || !(await secretsMatch(presented, workerSecret))) {
    return json({ error: "The receipt worker request was not authorized." }, 401)
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? ""
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? ""
  const admin = createClient(supabaseUrl, serviceKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  })

  const locked = await admin.rpc("try_payment_receipt_lock")
  if (locked.error) return json({ error: "The receipt worker lock could not be acquired." }, 500)
  if (!locked.data) return json({ skipped: "locked", claimed: 0, generated: 0 })

  let claimed = 0
  let generated = 0
  try {
    const jobs = await admin.rpc("claim_payment_receipt_jobs", { p_limit: 3 })
    if (jobs.error) throw new Error("claim_failed")
    const receipts = Array.isArray(jobs.data) ? jobs.data : []
    claimed = receipts.length

    for (const receipt of receipts) {
      try {
        const path = `receipts/${receipt.client_user_id}/${receipt.receipt_number}.pdf`
        const pdf = await generatePaymentReceiptPdf(receipt)
        const hash = await sha256Hex(pdf)
        const uploaded = await admin.storage.from("payment-receipts").upload(path, pdf, {
          contentType: "application/pdf",
          upsert: true,
        })
        if (uploaded.error) throw new Error("upload_failed")

        const downloaded = await admin.storage.from("payment-receipts").download(path)
        if (downloaded.error || !downloaded.data) throw new Error("verify_failed")
        const stored = new Uint8Array(await downloaded.data.arrayBuffer())
        if (stored.byteLength !== pdf.byteLength || (await sha256Hex(stored)) !== hash) {
          throw new Error("integrity_failed")
        }
        if (String.fromCharCode(...stored.slice(0, 4)) !== "%PDF") throw new Error("pdf_invalid")

        const finished = await admin.rpc("finish_payment_receipt", {
          p_receipt_id: receipt.id,
          p_storage_path: path,
          p_file_sha256: hash,
          p_file_byte_size: stored.byteLength,
        })
        if (finished.error) throw new Error("finalize_failed")
        generated += 1
      } catch (error) {
        await admin.rpc("fail_payment_receipt", {
          p_receipt_id: receipt.id,
          p_error: error instanceof Error ? error.message : "generation_failed",
        })
      }
    }
    return json({ skipped: "", claimed, generated })
  } catch {
    return json({ error: "The receipt worker could not finish this cycle." }, 500)
  } finally {
    await admin.rpc("release_payment_receipt_lock")
  }
})
