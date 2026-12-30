import { createClient } from "https://esm.sh/@supabase/supabase-js@2.49.1"
import { withBrowserCors } from "../_shared/cors.ts"
import { hmacSha256Hex, razorpayConfigured, razorpayRequest, timingSafeEqual } from "../_shared/razorpay.ts"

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

Deno.serve((request) => withBrowserCors(request, () => handleVerify(request)))

async function handleVerify(request: Request) {
  try {
    if (!razorpayConfigured()) return json({ error: "Razorpay Test Mode is not configured on the server yet." }, 503)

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
    if (userError || !userData.user) return json({ error: "Sign in before verifying a payment." }, 401)

    const body = await request.json().catch(() => ({}))
    const requestId = typeof body?.requestId === "string" ? body.requestId : ""
    const paymentId = typeof body?.razorpay_payment_id === "string" ? body.razorpay_payment_id : ""
    const signature = typeof body?.razorpay_signature === "string" ? body.razorpay_signature : ""
    if (!/^[0-9a-f-]{36}$/i.test(requestId) || !/^pay_[A-Za-z0-9]+$/.test(paymentId) || !signature) {
      return json({ error: "The payment could not be verified." }, 400)
    }

    const requestRow = await caller.from("payment_requests").select("id, client_user_id, status").eq("id", requestId).maybeSingle()
    if (requestRow.error || !requestRow.data || requestRow.data.client_user_id !== userData.user.id) {
      return json({ error: "This payment request is unavailable." }, 403)
    }

    const orderRow = await admin
      .from("payment_orders")
      .select("id, razorpay_order_id, amount_paise, currency, payment_request_id")
      .eq("payment_request_id", requestId)
      .not("razorpay_order_id", "is", null)
      .order("created_at", { ascending: false })
      .limit(1)
      .maybeSingle()
    if (orderRow.error || !orderRow.data?.razorpay_order_id) {
      return json({ error: "The stored payment order was not found." }, 409)
    }

    const expected = await hmacSha256Hex(
      (Deno.env.get("RAZORPAY_KEY_SECRET") ?? "").trim(),
      `${orderRow.data.razorpay_order_id}|${paymentId}`,
    )
    if (!timingSafeEqual(expected, signature)) {
      return json({ error: "The payment signature is invalid." }, 400)
    }

    const payment = await razorpayRequest(`/payments/${paymentId}`)
    if (!payment.ok) return json({ error: "The provider payment could not be confirmed." }, 502)
    if (payment.body?.order_id !== orderRow.data.razorpay_order_id) {
      return json({ error: "The payment does not belong to this order." }, 400)
    }
    if (payment.body?.currency !== "INR" || payment.body?.amount !== orderRow.data.amount_paise) {
      return json({ error: "The payment amount or currency does not match." }, 400)
    }
    if (payment.body?.status === "authorized") {
      await admin.rpc("record_razorpay_payment_attempt", {
        p_razorpay_payment_id: paymentId,
        p_razorpay_order_id: orderRow.data.razorpay_order_id,
        p_amount_paise: orderRow.data.amount_paise,
        p_currency: "INR",
        p_method: payment.body?.method ?? null,
        p_provider_status: "authorized",
      })
      await admin.rpc("enqueue_payment_recovery_job", { p_request_id: requestId, p_reason: "authorized_uncaptured" })
      return json({ recorded: false, error: "The payment is authorized but not captured yet." }, 409)
    }
    if (payment.body?.status !== "captured") {
      return json({ recorded: false, error: "The payment is not captured." }, 409)
    }

    const recorded = await admin.rpc("record_verified_razorpay_payment", {
      p_razorpay_payment_id: paymentId,
      p_razorpay_order_id: orderRow.data.razorpay_order_id,
      p_amount_paise: orderRow.data.amount_paise,
      p_currency: "INR",
      p_method: payment.body?.method ?? null,
      p_provider_status: "captured",
    })
    if (recorded.error) return json({ error: "The verified payment could not be recorded." }, 500)
    return json(recorded.data)
  } catch {
    return json({ error: "The payment could not be verified." }, 500)
  }
}
