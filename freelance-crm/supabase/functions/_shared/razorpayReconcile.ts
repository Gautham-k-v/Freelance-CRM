import { createClient } from "https://esm.sh/@supabase/supabase-js@2.49.1"
import { razorpayRequest } from "./razorpay.ts"

type AdminClient = ReturnType<typeof createClient>

type ProviderPayment = {
  id?: string
  status?: string
  amount?: number
  currency?: string
  order_id?: string
  method?: string
  error_code?: string
  error_description?: string
  error_reason?: string
}

function sanitizeReason(payment: ProviderPayment) {
  const parts = [payment.error_code, payment.error_reason, payment.error_description]
    .map((value) => (typeof value === "string" ? value.trim() : ""))
    .filter(Boolean)
  return parts.join(": ").slice(0, 200)
}

export async function reconcileStoredOrder(admin: AdminClient, requestId: string) {
  const requestRow = await admin
    .from("payment_requests")
    .select("id, status, client_user_id, invoice_id")
    .eq("id", requestId)
    .maybeSingle()
  if (requestRow.error || !requestRow.data) {
    return { ok: false, error: "This payment request is unavailable." }
  }

  const orderRow = await admin
    .from("payment_orders")
    .select("id, razorpay_order_id, amount_paise, currency, status, receipt, payment_request_id")
    .eq("payment_request_id", requestId)
    .order("created_at", { ascending: false })
    .limit(1)
    .maybeSingle()
  if (orderRow.error || !orderRow.data) {
    return { ok: false, error: "The stored payment order was not found." }
  }

  let razorpayOrderId = orderRow.data.razorpay_order_id
  if (!razorpayOrderId && orderRow.data.receipt) {
    const recovered = await razorpayRequest(`/orders?receipt=${encodeURIComponent(orderRow.data.receipt)}&count=1`)
    if (!recovered.ok) return { ok: false, retry: true, error: "The provider order could not be confirmed yet." }
    const items = Array.isArray(recovered.body?.items) ? recovered.body.items : []
    const match = items.find((item: { receipt?: string; id?: string }) => item.receipt === orderRow.data.receipt && item.id)
    razorpayOrderId = match?.id ?? null
  }
  if (!razorpayOrderId) {
    return { ok: false, retry: true, error: "The provider order is not available yet." }
  }

  const order = await razorpayRequest(`/orders/${razorpayOrderId}`)
  if (!order.ok) {
    return { ok: false, retry: order.status === 429 || order.status >= 500, error: "The provider order could not be confirmed yet." }
  }
  if (order.body?.id !== razorpayOrderId) {
    return { ok: false, error: "The provider order does not match the stored order." }
  }
  if (order.body?.currency !== "INR" || order.body?.amount !== orderRow.data.amount_paise) {
    return { ok: false, error: "The provider order amount or currency does not match." }
  }

  const payments = await razorpayRequest(`/orders/${razorpayOrderId}/payments`)
  if (!payments.ok) {
    return { ok: false, retry: payments.status === 429 || payments.status >= 500, error: "The provider payments could not be confirmed yet." }
  }
  const items: ProviderPayment[] = Array.isArray(payments.body?.items) ? payments.body.items : []
  const related = items.filter((item) => item.id && item.order_id === razorpayOrderId)

  let recorded = false
  let reconciliationRequired = false
  let failed = 0
  let authorized = 0
  let captured = 0

  for (const payment of related) {
    if (payment.currency && payment.currency !== "INR") continue
    if (typeof payment.amount === "number" && payment.amount !== orderRow.data.amount_paise) {
      await admin.from("payment_reconciliations").insert({
        kind: "amount_mismatch",
        payment_request_id: requestId,
        payment_order_id: orderRow.data.id,
        invoice_id: requestRow.data.invoice_id,
        detail: payment.id,
      })
      continue
    }

    if (payment.status === "failed") {
      const marked = await admin.rpc("mark_razorpay_payment_failed", {
        p_razorpay_payment_id: payment.id,
        p_razorpay_order_id: razorpayOrderId,
        p_amount_paise: orderRow.data.amount_paise,
        p_error_code: payment.error_code ?? payment.error_reason ?? null,
        p_error_description: sanitizeReason(payment) || null,
      })
      if (marked.error) return { ok: false, retry: true, error: "The failed payment attempt could not be stored." }
      failed += 1
      continue
    }

    if (payment.status === "created" || payment.status === "authorized") {
      const stored = await admin.rpc("record_razorpay_payment_attempt", {
        p_razorpay_payment_id: payment.id,
        p_razorpay_order_id: razorpayOrderId,
        p_amount_paise: orderRow.data.amount_paise,
        p_currency: "INR",
        p_method: payment.method ?? null,
        p_provider_status: payment.status,
      })
      if (stored.error) return { ok: false, retry: true, error: "The payment attempt could not be stored." }
      if (payment.status === "authorized") authorized += 1
      continue
    }

    if (payment.status === "captured") {
      const fetched = await razorpayRequest(`/payments/${payment.id}`)
      if (!fetched.ok || fetched.body?.status !== "captured") {
        return { ok: false, retry: true, error: "The captured payment could not be confirmed yet." }
      }
      if (fetched.body?.order_id !== razorpayOrderId || fetched.body?.amount !== orderRow.data.amount_paise || fetched.body?.currency !== "INR") {
        return { ok: false, error: "The captured payment does not match the stored order." }
      }
      const result = await admin.rpc("record_verified_razorpay_payment", {
        p_razorpay_payment_id: payment.id,
        p_razorpay_order_id: razorpayOrderId,
        p_amount_paise: orderRow.data.amount_paise,
        p_currency: "INR",
        p_method: fetched.body?.method ?? payment.method ?? null,
        p_provider_status: "captured",
      })
      if (result.error) return { ok: false, retry: true, error: "The captured payment could not be recorded yet." }
      captured += 1
      recorded = Boolean(result.data?.recorded) || recorded
      reconciliationRequired = Boolean(result.data?.reconciliation_required) || reconciliationRequired

      const refunds = await razorpayRequest(`/payments/${payment.id}/refunds`)
      if (refunds.ok && Array.isArray(refunds.body?.items)) {
        for (const refund of refunds.body.items as Array<{ id?: string; status?: string }>) {
          if (!refund.id) continue
          const local = await admin.from("payment_refunds").select("id, status").eq("razorpay_refund_id", refund.id).maybeSingle()
          if (!local.data?.id) continue
          if (refund.status === "processed" || refund.status === "failed" || refund.status === "pending") {
            await admin.rpc("complete_payment_refund", {
              p_refund_id: local.data.id,
              p_razorpay_refund_id: refund.id,
              p_provider_status: refund.status === "processed" ? "processed" : refund.status === "failed" ? "failed" : "pending",
            })
          }
        }
      }
    }
  }

  const pendingRefunds = await admin
    .from("payment_refunds")
    .select("id, razorpay_refund_id, status, payment_capture_id")
    .eq("invoice_id", requestRow.data.invoice_id)
    .eq("status", "pending")
  if (!pendingRefunds.error) {
    for (const refund of pendingRefunds.data ?? []) {
      if (!refund.razorpay_refund_id) continue
      const fetched = await razorpayRequest(`/refunds/${refund.razorpay_refund_id}`)
      if (!fetched.ok) continue
      if (fetched.body?.status === "processed" || fetched.body?.status === "failed") {
        await admin.rpc("complete_payment_refund", {
          p_refund_id: refund.id,
          p_razorpay_refund_id: refund.razorpay_refund_id,
          p_provider_status: fetched.body.status,
        })
      }
    }
  }

  const latest = await admin.from("payment_requests").select("status").eq("id", requestId).maybeSingle()
  return {
    ok: true,
    recorded,
    reconciliation_required: reconciliationRequired,
    request_status: latest.data?.status ?? requestRow.data.status,
    order_id: razorpayOrderId,
    attempts: { failed, authorized, captured, total: related.length },
    retry_eligible: ["pending", "order_created", "payment_attempted", "payment_authorized", "failed"].includes(latest.data?.status ?? ""),
  }
}
