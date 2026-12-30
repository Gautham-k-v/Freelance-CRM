import { createClient } from "https://esm.sh/@supabase/supabase-js@2.49.1"

const BATCH_SIZE = 5
const DEFAULT_PROVIDER_TIMEOUT_MS = 10000
const LOCAL_FAULTS = new Set(["drop_after_accept"])
const RESEND_URL = "https://api.resend.com/emails"
const WORKER_SECRET_HEADER = "x-email-worker-secret"
const LOCAL_API_HOSTS = new Set(["127.0.0.1", "localhost", "kong", "supabase_kong_freelance-crm-local"])
const LOCAL_MAILPIT_HOSTS = new Set([
  "127.0.0.1",
  "localhost",
  "host.docker.internal",
  "supabase_inbucket_freelance-crm-local",
  "inbucket",
  "mailpit",
])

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

  const deliveryMode = localMailpitRequested() ? "mailpit" : "resend"
  const localFault = deliveryMode === "mailpit" ? localFaultRequested(request) : ""
  const localProvider = deliveryMode === "mailpit" ? localProviderOverride(request) : ""
  const localTimeout = deliveryMode === "mailpit" ? localTimeoutOverride(request) : 0
  const missing = []
  if (!supabaseUrl) missing.push("SUPABASE_URL")
  if (!serviceKey) missing.push("SUPABASE_SERVICE_ROLE_KEY")
  if (!emailFrom) missing.push("email_from")
  if (deliveryMode === "resend" && !resendKey) missing.push("resend_api_key")
  if (deliveryMode === "mailpit" && (!localApiConfigured(supabaseUrl) || !mailpitEndpoint())) missing.push("MAILPIT_URL")
  if (missing.length > 0) {
    console.error("notification email worker missing configuration", missing.join(", "))
    return json({ error: "The email worker is not configured." }, 500)
  }

  const supabase = createClient(supabaseUrl, serviceKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  })

  const claim =
    deliveryMode === "mailpit"
      ? await supabase.rpc("claim_email_outbox_for_domain", {
          p_batch_size: BATCH_SIZE,
          p_domain: isolatedDomain(),
        })
      : await supabase.rpc("claim_email_outbox", { p_batch_size: BATCH_SIZE })
  if (claim.error) {
    console.error("notification email worker", "claim_failed")
    await recordHealth(supabase, 0, 0, 0, "claim_failed")
    return json({ error: "The email queue could not be claimed." }, 500)
  }

  const rows = Array.isArray(claim.data) ? claim.data : []
  let sent = 0
  let failed = 0

  for (const row of rows) {
    const prepared = prepareRow(row)
    if (!prepared) {
      console.error("notification email worker", "invalid_row")
      failed += 1
      continue
    }

    let attachments: Array<{ filename: string; contentType: string; content: string }> = []
    if (prepared.canSend && prepared.templateKey === "payment.receipt") {
      const loaded = await loadReceiptAttachment(supabase, prepared.id)
      if (!loaded.ok) {
        await recordResult(supabase, prepared, { ok: false, category: loaded.category })
        failed += 1
        continue
      }
      attachments = [loaded.attachment]
    }
    const delivery = prepared.canSend
      ? await deliver(prepared, deliveryMode, resendKey, emailFrom, localFault, localProvider, localTimeout, attachments)
      : { ok: false, category: "invalid_queue_row" }
    const recorded = await recordResult(supabase, prepared, delivery)
    if (delivery.ok && recorded) sent += 1
    else failed += 1
  }

  await recordHealth(supabase, rows.length, sent, failed, failed > 0 ? "delivery_failed" : null)
  console.info("notification email worker", { claimed: rows.length, sent, failed, mode: deliveryMode })
  return json({ claimed: rows.length, sent, failed, mode: deliveryMode })
})

function providerTimeoutMs(overrideMs = 0) {
  if (Number.isInteger(overrideMs) && overrideMs >= 200 && overrideMs <= 10000) return overrideMs
  const raw = Number(Deno.env.get("NOTIFICATION_PROVIDER_TIMEOUT_MS") ?? DEFAULT_PROVIDER_TIMEOUT_MS)
  if (!Number.isInteger(raw) || raw < 200 || raw > 10000) return DEFAULT_PROVIDER_TIMEOUT_MS
  return raw
}

function localFaultRequested(request) {
  if (!localMailpitRequested()) return ""
  const fault = (request.headers.get("x-notification-fault") ?? "").trim().toLowerCase()
  return LOCAL_FAULTS.has(fault) ? fault : ""
}

function localProviderOverride(request) {
  if (!localMailpitRequested()) return ""
  const value = (request.headers.get("x-notification-provider-url") ?? "").trim()
  if (!value) return ""
  try {
    const url = new URL(value)
    if (url.protocol !== "http:") return ""
    if (url.username || url.password || url.search || url.hash) return ""
    if (url.pathname !== "/" && url.pathname !== "") return ""
    if (url.hostname !== "127.0.0.1" && url.hostname !== "localhost" && url.hostname !== "host.docker.internal") return ""
    return url.origin
  } catch {
    return ""
  }
}

function localTimeoutOverride(request) {
  if (!localMailpitRequested()) return 0
  const raw = Number(request.headers.get("x-notification-timeout-ms") ?? "")
  if (!Number.isInteger(raw) || raw < 200 || raw > 10000) return 0
  return raw
}

function localMailpitRequested() {
  const notificationMode = (Deno.env.get("NOTIFICATION_DELIVERY") ?? "").trim().toLowerCase()
  const inviteMode = (Deno.env.get("INVITE_DELIVERY") ?? "").trim().toLowerCase()
  return notificationMode === "mailpit" || (!notificationMode && inviteMode === "mailpit")
}

function isolatedDomain() {
  const value = (Deno.env.get("NOTIFICATION_CLAIM_DOMAIN") ?? "example.invalid").trim().toLowerCase()
  return /^[a-z0-9.-]{1,80}$/.test(value) ? value : "example.invalid"
}

function localApiConfigured(value) {
  try {
    const url = new URL(value)
    return (url.protocol === "http:" || url.protocol === "https:") && LOCAL_API_HOSTS.has(url.hostname)
  } catch {
    return false
  }
}

function mailpitEndpoint() {
  const value = Deno.env.get("MAILPIT_URL") ?? ""
  try {
    const url = new URL(value)
    if (url.protocol !== "http:") return ""
    if (url.username || url.password || url.search || url.hash) return ""
    if (url.pathname !== "/" && url.pathname !== "") return ""
    if (!LOCAL_MAILPIT_HOSTS.has(url.hostname)) return ""
    return url.origin
  } catch {
    return ""
  }
}

function prepareRow(row) {
  const id = typeof row?.id === "string" ? row.id : ""
  const attemptCount = Number.isInteger(row?.attempt_count) ? row.attempt_count : null
  const recipient = typeof row?.recipient_email === "string" ? row.recipient_email.trim() : ""
  const subject = sanitizeHeader(typeof row?.subject === "string" ? row.subject : "")
  const body = typeof row?.body === "string" ? row.body : ""
  const dedupeKey = typeof row?.dedupe_key === "string" ? row.dedupe_key : ""
  const templateKey = typeof row?.template_key === "string" ? row.template_key : ""
  if (!id || attemptCount === null || attemptCount < 1) return null
  const canSend = Boolean(isSafeEmailAddress(recipient) && subject && body && dedupeKey)
  return { id, attemptCount, recipient, subject, body, dedupeKey, templateKey, canSend }
}

function isSafeEmailAddress(value) {
  if (value.length < 3 || value.length > 320) return false
  if (/[\s\r\n]/.test(value)) return false
  const at = value.indexOf("@")
  return at > 0 && at < value.length - 1 && value.indexOf("@", at + 1) === -1
}

function sanitizeHeader(value) {
  return value.replace(/[\r\n]+/g, " ").trim()
}

function escapeHtml(value) {
  return String(value ?? "")
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;")
    .replaceAll("'", "&#39;")
}

function renderEmail(row) {
  const subject = row.subject || "Freelance CRM notification"
  const text = `${subject}\n\n${row.body}\n\nThis message does not include private conversation text.`
  const html = `<!doctype html><html lang="en"><body style="margin:0;padding:24px;background:#f6f4ef;color:#1f1a17;font-family:Inter,Arial,sans-serif;"><table role="presentation" width="100%" cellspacing="0" cellpadding="0" style="max-width:560px;margin:0 auto;background:#ffffff;border:1px solid #e4ddd2;border-radius:16px;"><tr><td style="padding:24px;"><p style="margin:0 0 8px;color:#6b625b;font-size:13px;">Freelance CRM</p><h1 style="margin:0 0 16px;font-size:22px;line-height:1.3;">${escapeHtml(subject)}</h1><p style="margin:0;white-space:pre-wrap;font-size:15px;line-height:1.5;">${escapeHtml(row.body)}</p><p style="margin:20px 0 0;color:#6b625b;font-size:13px;">This message does not include private conversation text.</p></td></tr></table></body></html>`
  return { subject, text, html }
}

async function loadReceiptAttachment(supabase: ReturnType<typeof createClient>, outboxId: string) {
  const prepared = await supabase.rpc("get_email_outbox_receipt_attachment", { p_outbox_id: outboxId })
  if (prepared.error) return { ok: false as const, category: "attachment_unavailable" }
  const meta = prepared.data
  if (!meta?.storage_path || !meta?.filename) return { ok: false as const, category: "attachment_missing" }
  const downloaded = await supabase.storage.from("payment-receipts").download(meta.storage_path)
  if (downloaded.error || !downloaded.data) return { ok: false as const, category: "attachment_unavailable" }
  const bytes = new Uint8Array(await downloaded.data.arrayBuffer())
  if (bytes.byteLength < 5 || String.fromCharCode(...bytes.slice(0, 4)) !== "%PDF") {
    return { ok: false as const, category: "attachment_invalid" }
  }
  if (bytes.byteLength > 5242880 || (meta.byte_size && bytes.byteLength !== meta.byte_size)) {
    return { ok: false as const, category: "attachment_invalid" }
  }
  let binary = ""
  for (const value of bytes) binary += String.fromCharCode(value)
  return {
    ok: true as const,
    attachment: {
      filename: meta.filename,
      contentType: "application/pdf",
      content: btoa(binary),
    },
  }
}

async function deliver(row, mode, resendKey, emailFrom, localFault, localProvider, localTimeout, attachments = []) {
  const rendered = renderEmail(row)
  if (mode === "mailpit") return deliverMailpit(row, rendered, emailFrom, localFault, localProvider, localTimeout, attachments)
  return deliverResend(row, rendered, resendKey, emailFrom, attachments)
}

async function deliverMailpit(row, rendered, emailFrom, localFault, localProvider, localTimeout, attachments = []) {
  const mailpitUrl = localProvider || mailpitEndpoint()
  if (!mailpitUrl) return { ok: false, category: "invalid_request" }
  const controller = new AbortController()
  const timer = setTimeout(() => controller.abort(), providerTimeoutMs(localTimeout))
  try {
    const response = await fetch(`${mailpitUrl}/api/v1/send`, {
      method: "POST",
      signal: controller.signal,
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        From: { Email: emailFrom, Name: "Freelance CRM" },
        To: [{ Email: row.recipient }],
        Subject: rendered.subject,
        Text: rendered.text,
        HTML: rendered.html,
        Attachments: attachments.map((item) => ({
          Filename: item.filename,
          ContentType: item.contentType,
          Content: item.content,
        })),
      }),
    })
    await response.body?.cancel()
    if (response.ok && localFault === "drop_after_accept") return { ok: false, category: "network" }
    if (response.ok) return { ok: true, category: "" }
    if (response.status === 429) return { ok: false, category: "provider_rate_limited", status: response.status }
    if (response.status >= 500) return { ok: false, category: "provider_unavailable", status: response.status }
    return { ok: false, category: "provider_rejected", status: response.status }
  } catch (error) {
    const name = error && typeof error === "object" && "name" in error ? String(error.name) : ""
    const message = error && typeof error === "object" && "message" in error ? String(error.message).toLowerCase() : ""
    const timedOut = name === "AbortError" || name === "TimeoutError" || message.includes("abort")
    return { ok: false, category: timedOut ? "timeout" : "network" }
  } finally {
    clearTimeout(timer)
  }
}

async function deliverResend(row, rendered, resendKey, emailFrom, attachments = []) {
  const controller = new AbortController()
  const timer = setTimeout(() => controller.abort(), providerTimeoutMs())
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
        subject: rendered.subject,
        text: rendered.text,
        html: rendered.html,
        attachments: attachments.map((item) => ({
          filename: item.filename,
          content: item.content,
        })),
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
    if (Number.isInteger(delivery.status)) console.error("notification email worker", delivery.status, delivery.category)
    else console.error("notification email worker", delivery.category)
  }
  return true
}

async function recordHealth(supabase, claimed, sent, failed, error) {
  await supabase.rpc("record_notification_worker_health", {
    p_worker_name: "email_worker",
    p_claimed: claimed,
    p_sent: sent,
    p_failed: failed,
    p_error: error,
  })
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
