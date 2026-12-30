import { createClient } from "https://esm.sh/@supabase/supabase-js@2.49.1"
import { withBrowserCors } from "../_shared/cors.ts"
import { razorpayConfigured, razorpayRequest } from "../_shared/razorpay.ts"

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

Deno.serve((request) => withBrowserCors(request, () => handleRefund(request)))

async function handleRefund(request: Request) {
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
    if (userError || !userData.user) return json({ error: "Sign in before refunding a payment." }, 401)

    const body = await request.json().catch(() => ({}))
    const captureId = typeof body?.captureId === "string" ? body.captureId : ""
    const amount = body?.amount
    const idempotencyKey = typeof body?.idempotencyKey === "string" ? body.idempotencyKey : crypto.randomUUID()
    const begun = await caller.rpc("begin_payment_refund", {
      p_capture_id: captureId,
      p_amount: amount,
      p_idempotency_key: idempotencyKey,
    })
    if (begun.error || !begun.data?.id) {
      return json({ error: begun.error?.message || "The refund could not be started." }, 403)
    }

    const capture = await admin
      .from("payment_captures")
      .select("razorpay_payment_id")
      .eq("id", captureId)
      .maybeSingle()
    if (!capture.data?.razorpay_payment_id) return json({ error: "The captured payment was not found." }, 404)

    let refundId = typeof begun.data.razorpay_refund_id === "string" ? begun.data.razorpay_refund_id : ""
    let providerStatus = typeof begun.data.status === "string" ? begun.data.status : "pending"
    if (!refundId) {
      const refund = await razorpayRequest(`/payments/${capture.data.razorpay_payment_id}/refund`, {
        method: "POST",
        headers: { "X-Refund-Idempotency": idempotencyKey },
        body: JSON.stringify({ amount: begun.data.amount_paise }),
      })
      if (!refund.ok || !refund.body?.id) {
        return json({ error: "The refund was started, but Razorpay has not confirmed it yet.", refundId: begun.data.id }, 502)
      }
      refundId = refund.body.id
      providerStatus = refund.body.status
    }

    if (providerStatus !== "processed" && providerStatus !== "failed") {
      for (let attempt = 0; attempt < 4; attempt += 1) {
        const fetched = await razorpayRequest(`/refunds/${refundId}`)
        if (fetched.ok && (fetched.body?.status === "processed" || fetched.body?.status === "failed")) {
          providerStatus = fetched.body.status
          break
        }
        await new Promise((resolve) => setTimeout(resolve, 400))
      }
    }

    const completed = await admin.rpc("complete_payment_refund", {
      p_refund_id: begun.data.id,
      p_razorpay_refund_id: refundId,
      p_provider_status: providerStatus === "processed" ? "processed" : providerStatus === "failed" ? "failed" : "pending",
    })
    if (completed.error) return json({ error: "The refund confirmation could not be stored." }, 500)
    return json({ ok: true, refund: completed.data })
  } catch {
    return json({ error: "The refund could not be completed." }, 500)
  }
}
