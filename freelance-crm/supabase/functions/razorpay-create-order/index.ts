import { createClient } from "https://esm.sh/@supabase/supabase-js@2.49.1"
import { withBrowserCors } from "../_shared/cors.ts"
import { razorpayConfigured, razorpayKeyId, razorpayRequest } from "../_shared/razorpay.ts"
import { reconcileStoredOrder } from "../_shared/razorpayReconcile.ts"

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

Deno.serve((request) => withBrowserCors(request, () => handleCreate(request)))

async function handleCreate(request: Request) {
  try {
    if (!razorpayConfigured()) {
      return json({ error: "Razorpay Test Mode is not configured on the server yet." }, 503)
    }

    const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? ""
    const anonKey = Deno.env.get("SUPABASE_ANON_KEY") ?? ""
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? ""
    const authHeader = request.headers.get("Authorization") ?? ""
    const caller = createClient(supabaseUrl, anonKey, {
      auth: { persistSession: false, autoRefreshToken: false },
      global: { headers: { Authorization: authHeader } },
    })
    const admin = createClient(supabaseUrl, serviceKey, {
      auth: { persistSession: false, autoRefreshToken: false },
    })
    const sessionToken = authHeader.replace(/^Bearer\s+/i, "")
    const { data: userData, error: userError } = await caller.auth.getUser(sessionToken)
    if (userError || !userData.user) return json({ error: "Sign in before paying." }, 401)

    const body = await request.json().catch(() => ({}))
    const requestId = typeof body?.requestId === "string" ? body.requestId : ""
    if (!/^[0-9a-f-]{36}$/i.test(requestId)) return json({ error: "This payment request is unavailable." }, 400)

    const begun = await caller.rpc("begin_client_payment_order", { p_request_id: requestId })
    if (begun.error || !begun.data) {
      return json({ error: begun.error?.message || "This payment request cannot accept a new payment." }, 403)
    }

    const local = begun.data as {
      local_order_id: string
      receipt: string
      amount_paise: number
      currency: string
      razorpay_order_id: string | null
      status: string
      request_number: string
    }

    if (local.razorpay_order_id) {
      const recovered = await recoverCapturedOrder(admin, local.razorpay_order_id, local.amount_paise)
      if (recovered?.error) return json(recovered, 502)
      if (recovered) return json(recovered)
      await reconcileStoredOrder(admin, requestId)
      return json({
        keyId: razorpayKeyId(),
        orderId: local.razorpay_order_id,
        amount: local.amount_paise,
        currency: local.currency,
        requestNumber: local.request_number,
      })
    }

    if (local.status === "uncertain" || local.status === "creating") {
      let match: { receipt?: string; id?: string } | undefined
      for (let attempt = 0; attempt < 3; attempt += 1) {
        const recovered = await razorpayRequest(`/orders?receipt=${encodeURIComponent(local.receipt)}&count=1`)
        const items = Array.isArray(recovered.body?.items) ? recovered.body.items : []
        match = items.find((item: { receipt?: string; id?: string }) => item.receipt === local.receipt && item.id)
        if (match?.id) break
        await new Promise((resolve) => setTimeout(resolve, 400))
      }
      if (match?.id) {
        const attached = await caller.rpc("attach_client_payment_order", {
          p_local_order_id: local.local_order_id,
          p_razorpay_order_id: match.id,
        })
        if (!attached.error) {
          return json({
            keyId: razorpayKeyId(),
            orderId: match.id,
            amount: local.amount_paise,
            currency: local.currency,
            requestNumber: local.request_number,
          })
        }
      }
    }

    const created = await razorpayRequest("/orders", {
      method: "POST",
      body: JSON.stringify({
        amount: local.amount_paise,
        currency: local.currency,
        receipt: local.receipt,
        notes: { request_number: local.request_number },
      }),
    })

    if (!created.ok || !created.body?.id) {
      await caller.rpc("mark_payment_order_uncertain", { p_local_order_id: local.local_order_id })
      return json({ error: "The payment order could not be confirmed. Try again shortly." }, 502)
    }

    const attached = await caller.rpc("attach_client_payment_order", {
      p_local_order_id: local.local_order_id,
      p_razorpay_order_id: created.body.id,
    })
    if (attached.error) {
      await caller.rpc("mark_payment_order_uncertain", { p_local_order_id: local.local_order_id })
      return json({ error: "The payment order was created, but the CRM could not confirm it yet." }, 502)
    }

    return json({
      keyId: razorpayKeyId(),
      orderId: created.body.id,
      amount: local.amount_paise,
      currency: local.currency,
      requestNumber: local.request_number,
    })
  } catch {
    return json({ error: "The payment order could not be created." }, 500)
  }
}

async function recoverCapturedOrder(
  admin: ReturnType<typeof createClient>,
  orderId: string,
  amountPaise: number,
) {
  const order = await razorpayRequest(`/orders/${orderId}`)
  if (!order.ok || order.body?.status !== "paid") return null

  const payments = await razorpayRequest(`/orders/${orderId}/payments`)
  const items = Array.isArray(payments.body?.items) ? payments.body.items : []
  const captured = items.find((item: {
    id?: string
    status?: string
    amount?: number
    currency?: string
    order_id?: string
    method?: string
  }) => item.id && item.status === "captured" && item.amount === amountPaise && item.currency === "INR" && item.order_id === orderId)

  if (!captured?.id) {
    return { error: "The provider order is paid, but the captured payment could not be confirmed yet.", orderId }
  }

  const recorded = await admin.rpc("record_verified_razorpay_payment", {
    p_razorpay_payment_id: captured.id,
    p_razorpay_order_id: orderId,
    p_amount_paise: amountPaise,
    p_currency: "INR",
    p_method: captured.method ?? null,
    p_provider_status: "captured",
  })
  if (recorded.error) {
    return { error: "The captured payment could not be recorded yet.", orderId }
  }
  return {
    recorded: Boolean(recorded.data?.recorded) || Boolean(recorded.data?.reconciliation_required),
    reconciliation_required: Boolean(recorded.data?.reconciliation_required),
    orderId,
    keyId: razorpayKeyId(),
    amount: amountPaise,
    currency: "INR",
  }
}
