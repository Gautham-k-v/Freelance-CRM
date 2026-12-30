import { createClient } from "https://esm.sh/@supabase/supabase-js@2.49.1"
import { hmacSha256Hex, razorpayConfigured, razorpayRequest, sha256Hex, timingSafeEqual } from "../_shared/razorpay.ts"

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

Deno.serve(async (request) => {
  if (request.method !== "POST") return json({ error: "This webhook only accepts POST." }, 405)

  const webhookSecret = (Deno.env.get("RAZORPAY_WEBHOOK_SECRET") ?? "").trim()
  if (!webhookSecret) return json({ error: "Webhook verification is not configured." }, 503)

  const rawBody = await request.text()
  if (rawBody.length > 100_000) return json({ error: "The webhook payload is too large." }, 413)

  const signature = request.headers.get("X-Razorpay-Signature") ?? ""
  const expected = await hmacSha256Hex(webhookSecret, rawBody)
  if (!signature || !timingSafeEqual(expected, signature)) {
    return json({ error: "The webhook signature is invalid." }, 400)
  }

  let payload: Record<string, unknown> = {}
  try {
    payload = JSON.parse(rawBody || "{}")
  } catch {
    return json({ error: "The webhook payload is invalid." }, 400)
  }
  const eventType = typeof payload?.event === "string" ? payload.event : ""
  const nested = (payload?.payload ?? {}) as Record<string, { entity?: Record<string, unknown> }>
  const payment = nested.payment?.entity ?? {}
  const order = nested.order?.entity ?? {}
  const refund = nested.refund?.entity ?? {}
  const paymentId = typeof payment.id === "string" ? payment.id : null
  const orderId = typeof payment.order_id === "string" ? payment.order_id : (typeof order.id === "string" ? order.id : null)
  const digest = await sha256Hex(rawBody)
  const eventId = (request.headers.get("x-razorpay-event-id") ?? "").trim() || digest

  const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? ""
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? ""
  const admin = createClient(supabaseUrl, serviceKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  })

  const stored = await admin.rpc("record_razorpay_webhook_event", {
    p_provider_event_id: eventId,
    p_event_type: eventType || "unknown",
    p_razorpay_payment_id: paymentId,
    p_razorpay_order_id: orderId,
    p_payload_digest: digest,
  })
  if (stored.error) return json({ error: "The webhook could not be recorded." }, 500)
  if (stored.data?.processing_status === "processed" || stored.data?.processing_status === "ignored") {
    return json({ ok: true, duplicate: true })
  }

  try {
    const needsProviderApi = (
      ((eventType === "payment.captured" || eventType === "order.paid") && paymentId && orderId)
      || ((eventType === "refund.processed" || eventType === "refund.failed") && typeof refund.id === "string")
      || (eventType === "payment.failed" && paymentId && orderId)
    )
    if (needsProviderApi && !razorpayConfigured()) {
      await admin.rpc("finish_razorpay_webhook_event", { p_provider_event_id: eventId, p_processing_status: "failed" })
      return json({ error: "Payment processing is not configured." }, 503)
    }

    if ((eventType === "payment.captured" || eventType === "order.paid") && paymentId && orderId) {
      const fetched = await razorpayRequest(`/payments/${paymentId}`)
      if (!fetched.ok || fetched.body?.status !== "captured") {
        await admin.rpc("finish_razorpay_webhook_event", { p_provider_event_id: eventId, p_processing_status: "failed" })
        return json({ error: "The captured payment could not be confirmed." }, 500)
      }
      const recorded = await admin.rpc("record_verified_razorpay_payment", {
        p_razorpay_payment_id: paymentId,
        p_razorpay_order_id: orderId,
        p_amount_paise: fetched.body.amount,
        p_currency: fetched.body.currency,
        p_method: fetched.body.method ?? null,
        p_provider_status: "captured",
      })
      if (recorded.error) {
        await admin.rpc("finish_razorpay_webhook_event", { p_provider_event_id: eventId, p_processing_status: "failed" })
        return json({ error: "The webhook payment could not be recorded." }, 500)
      }
    } else if ((eventType === "refund.processed" || eventType === "refund.failed") && typeof refund.id === "string") {
      const local = await admin.from("payment_refunds").select("id").eq("razorpay_refund_id", refund.id).maybeSingle()
      if (local.data?.id) {
        await admin.rpc("complete_payment_refund", {
          p_refund_id: local.data.id,
          p_razorpay_refund_id: refund.id,
          p_provider_status: eventType === "refund.processed" ? "processed" : "failed",
        })
      }
    } else if (eventType === "payment.failed" && paymentId && orderId) {
      await admin.rpc("mark_razorpay_payment_failed", {
        p_razorpay_payment_id: paymentId,
        p_razorpay_order_id: orderId,
        p_amount_paise: payment.amount ?? null,
        p_error_code: payment.error_code ?? null,
        p_error_description: payment.error_description ?? null,
      })
    } else {
      await admin.rpc("finish_razorpay_webhook_event", { p_provider_event_id: eventId, p_processing_status: "ignored" })
      return json({ ok: true, ignored: true })
    }

    await admin.rpc("finish_razorpay_webhook_event", { p_provider_event_id: eventId, p_processing_status: "processed" })
    return json({ ok: true })
  } catch {
    await admin.rpc("finish_razorpay_webhook_event", { p_provider_event_id: eventId, p_processing_status: "failed" })
    return json({ error: "The webhook could not be processed." }, 500)
  }
})
