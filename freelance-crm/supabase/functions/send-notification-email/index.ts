import { createClient } from "https://esm.sh/@supabase/supabase-js@2.49.1"

const BATCH_SIZE = 5
const RESEND_TIMEOUT_MS = 10000
const RESEND_URL = "https://api.resend.com/emails"
const WORKER_SECRET_HEADER = "x-email-worker-secret"

Deno.serve(async (request) => {
  if (request.method !== "POST") {
    return json({ error: "This worker only accepts POST." }, 405)
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? ""
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? ""
  const resendKey = Deno.env.get("resend_api_key") ?? ""
  const emailFrom = Deno.env.get("email_from") ?? ""
  const workerSecret = Deno.env.get("email_worker_secret") ?? ""
  if (!workerSecret || workerSecret.length > 1024) {
    console.error("notification email worker missing configuration", "email_worker_secret")
    return json({ error: "The email worker is not configured." }, 500)
  }

  const providedSecret = request.headers.get(WORKER_SECRET_HEADER) ?? ""
  if (providedSecret.length === 0 || providedSecret.length > 1024 || !(await secretsMatch(providedSecret, workerSecret))) {
    console.error("notification email worker", "unauthorized")
    return json({ error: "The email worker request was not authorized." }, 401)
  }

  const missing = []
  if (!supabaseUrl) missing.push("SUPABASE_URL")
  if (!serviceKey) missing.push("SUPABASE_SERVICE_ROLE_KEY")
  if (!resendKey) missing.push("resend_api_key")
  if (!emailFrom) missing.push("email_from")
  if (missing.length > 0) {
    console.error("notification email worker missing configuration", missing.join(", "))
    return json({ error: "The email worker is not configured." }, 500)
  }

  const supabase = createClient(supabaseUrl, serviceKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  })

  const { data, error } = await supabase.rpc("claim_email_outbox", { p_batch_size: BATCH_SIZE })
  if (error) {
    console.error("notification email worker", "claim_failed")
    return json({ error: "The email queue could not be claimed." }, 500)
  }

  const rows = Array.isArray(data) ? data : []
  let sent = 0
  let failed = 0

  for (const row of rows) {
    const prepared = prepareRow(row)
    if (!prepared) {
      console.error("notification email worker", "invalid_row")
      failed += 1
      continue
    }

    const delivery = prepared.canSend
      ? await deliver(prepared, resendKey, emailFrom)
      : { ok: false, category: "invalid_queue_row" }
    const recorded = await recordResult(supabase, prepared, delivery)
    if (delivery.ok && recorded) sent += 1
    else failed += 1
  }

  console.info("notification email worker", { claimed: rows.length, sent, failed })
  return json({ claimed: rows.length, sent, failed })
})

function prepareRow(row) {
  const id = typeof row?.id === "string" ? row.id : ""
  const attemptCount = Number.isInteger(row?.attempt_count) ? row.attempt_count : null
  const recipient = typeof row?.recipient_email === "string" ? row.recipient_email : ""
  const subject = typeof row?.subject === "string" ? row.subject : ""
  const body = typeof row?.body === "string" ? row.body : ""
  const dedupeKey = typeof row?.dedupe_key === "string" ? row.dedupe_key : ""
  if (!id || attemptCount === null || attemptCount < 1) return null
  const canSend = Boolean(recipient && subject && body && dedupeKey)
  return { id, attemptCount, recipient, subject, body, dedupeKey, canSend }
}

async function deliver(row, resendKey, emailFrom) {
  const controller = new AbortController()
  const timer = setTimeout(() => controller.abort(), RESEND_TIMEOUT_MS)
  try {
    const response = await fetch(RESEND_URL, {
      method: "POST",
      signal: controller.signal,
      headers: {
        Authorization: `Bearer ${resendKey}`,
        "Content-Type": "application/json",
        "Idempotency-Key": row.dedupeKey,
      },
      body: JSON.stringify({
        from: emailFrom,
        to: [row.recipient],
        subject: row.subject,
        text: row.body,
      }),
    })
    if (response.ok) {
      await response.body?.cancel()
      return { ok: true, category: "" }
    }
    const category = await rejectionCategory(response)
    return { ok: false, category, status: response.status }
  } catch (error) {
    const name = error && typeof error === "object" && "name" in error ? error.name : ""
    return { ok: false, category: name === "AbortError" ? "timeout" : "network" }
  } finally {
    clearTimeout(timer)
  }
}

async function recordResult(supabase, row, delivery) {
  const { data, error } = await supabase.rpc("complete_email_outbox", {
    p_id: row.id,
    p_attempt_count: row.attemptCount,
    p_outcome: delivery.ok ? "sent" : "failed",
    p_error: delivery.ok ? null : delivery.category,
  })
  if (error || data !== true) {
    console.error("notification email worker", error ? "complete_failed" : "complete_rejected")
    return false
  }
  if (!delivery.ok) {
    if (Number.isInteger(delivery.status)) {
      console.error("notification email worker", delivery.status, delivery.category)
    } else {
      console.error("notification email worker", delivery.category)
    }
  }
  return true
}

async function rejectionCategory(response) {
  let sample = ""
  try {
    sample = (await response.text()).slice(0, 500).toLowerCase()
  } catch {
    sample = ""
  }
  if (response.status === 401 || sample.includes("api key is invalid") || sample.includes("invalid api key") || sample.includes("missing api key")) {
    return "invalid_api_key"
  }
  if (response.status === 429) return "provider_rate_limited"
  if (response.status >= 500) return "provider_unavailable"
  if (sample.includes("domain is not verified")) return "sender_not_verified"
  if (sample.includes("only send testing emails to your own email address")) return "recipient_restricted"
  if (response.status === 400 || response.status === 422) return "invalid_request"
  return "provider_rejected"
}

async function secretsMatch(provided, expected) {
  const encoder = new TextEncoder()
  const [left, right] = await Promise.all([
    crypto.subtle.digest("SHA-256", encoder.encode(provided)),
    crypto.subtle.digest("SHA-256", encoder.encode(expected)),
  ])
  const leftBytes = new Uint8Array(left)
  const rightBytes = new Uint8Array(right)
  let mismatch = leftBytes.length === rightBytes.length ? 0 : 1
  for (let index = 0; index < leftBytes.length; index += 1) {
    mismatch |= leftBytes[index] ^ rightBytes[index]
  }
  return mismatch === 0
}

function json(body, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json", "Cache-Control": "no-store" },
  })
}
