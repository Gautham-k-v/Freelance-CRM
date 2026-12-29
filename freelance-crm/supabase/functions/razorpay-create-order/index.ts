import { createClient } from "https://esm.sh/@supabase/supabase-js@2.49.1"
import { withBrowserCors } from "../_shared/cors.ts"
import { razorpayConfigured, razorpayKeyId, razorpayRequest } from "../_shared/razorpay.ts"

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
    const authHeader = request.headers.get("Authorization") ?? ""
    const caller = createClient(supabaseUrl, anonKey, {
      auth: { persistSession: false, autoRefreshToken: false },
      global: { headers: { Authorization: authHeader } },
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
      return json({
        keyId: razorpayKeyId(),
        orderId: local.razorpay_order_id,
        amount: local.amount_paise,
        currency: local.currency,
        requestNumber: local.request_number,
      })
    }

    if (local.status === "uncertain" || local.status === "creating") {
      const recovered = await razorpayRequest(`/orders?receipt=${encodeURIComponent(local.receipt)}&count=1`)
      const items = Array.isArray(recovered.body?.items) ? recovered.body.items : []
      const match = items.find((item: { receipt?: string; id?: string }) => item.receipt === local.receipt && item.id)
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
