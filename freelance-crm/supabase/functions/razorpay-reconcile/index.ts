import { createClient } from "https://esm.sh/@supabase/supabase-js@2.49.1"
import { withBrowserCors } from "../_shared/cors.ts"
import { razorpayConfigured } from "../_shared/razorpay.ts"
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

Deno.serve((request) => withBrowserCors(request, () => handleReconcile(request)))

async function handleReconcile(request: Request) {
  try {
    if (!razorpayConfigured()) {
      return json({ error: "Razorpay Test Mode is not configured on the server yet." }, 503)
    }

    const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? ""
    const anonKey = Deno.env.get("SUPABASE_ANON_KEY") ?? ""
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? ""
    const authHeader = request.headers.get("Authorization") ?? ""
    const workerSecret = (Deno.env.get("payment_recovery_secret") ?? "").trim()
    const presentedSecret = (request.headers.get("x-payment-recovery-secret") ?? "").trim()
    const admin = createClient(supabaseUrl, serviceKey, {
      auth: { persistSession: false, autoRefreshToken: false },
    })

    if (workerSecret && presentedSecret && presentedSecret === workerSecret) {
      return json(await runWorker(admin))
    }

    const caller = createClient(supabaseUrl, anonKey, {
      auth: { persistSession: false, autoRefreshToken: false },
      global: { headers: { Authorization: authHeader } },
    })
    const sessionToken = authHeader.replace(/^Bearer\s+/i, "")
    const { data: userData, error: userError } = await caller.auth.getUser(sessionToken)
    if (userError || !userData.user) return json({ error: "Sign in before reconciling a payment." }, 401)

    const body = await request.json().catch(() => ({}))
    const requestId = typeof body?.requestId === "string" ? body.requestId : ""
    if (!/^[0-9a-f-]{36}$/i.test(requestId)) return json({ error: "This payment request is unavailable." }, 400)

    const visible = await caller.from("payment_requests").select("id, client_user_id, status").eq("id", requestId).maybeSingle()
    if (visible.error || !visible.data) return json({ error: "This payment request is unavailable." }, 403)

    const profile = await caller.from("profiles").select("role, status").eq("id", userData.user.id).maybeSingle()
    if (profile.error || profile.data?.status !== "active") {
      return json({ error: "This payment request is unavailable." }, 403)
    }
    const isAdmin = profile.data?.role === "admin"
    const isOwner = profile.data?.role === "client" && visible.data.client_user_id === userData.user.id
    if (!isAdmin && !isOwner) return json({ error: "This payment request is unavailable." }, 403)

    const reason = typeof body?.reason === "string" ? body.reason : "lost_callback"
    await admin.rpc("enqueue_payment_recovery_job", { p_request_id: requestId, p_reason: reason })
    const result = await reconcileStoredOrder(admin, requestId)
    const openJobs = await admin
      .from("payment_recovery_jobs")
      .select("id")
      .eq("payment_request_id", requestId)
      .in("status", ["pending", "running"])
    for (const job of openJobs.data ?? []) {
      await admin.rpc("finish_payment_recovery_job", {
        p_job_id: job.id,
        p_succeeded: Boolean(result.ok),
        p_error: result.ok ? null : result.error,
      })
    }
    if (!result.ok) return json({ error: result.error, retry: Boolean(result.retry) }, result.retry ? 502 : 409)
    return json(result)
  } catch {
    return json({ error: "The payment could not be reconciled." }, 500)
  }
}

async function runWorker(admin: ReturnType<typeof createClient>) {
  const locked = await admin.rpc("try_payment_recovery_lock")
  if (locked.data !== true) return { ok: true, skipped: "locked" }
  try {
    await admin.rpc("enqueue_stale_payment_recovery_jobs")
    const claimed = await admin.rpc("claim_payment_recovery_jobs", { p_limit: 5 })
    const jobs = Array.isArray(claimed.data) ? claimed.data : []
    const results = []
    for (const job of jobs) {
      const result = await reconcileStoredOrder(admin, job.payment_request_id)
      await admin.rpc("finish_payment_recovery_job", {
        p_job_id: job.id,
        p_succeeded: Boolean(result.ok),
        p_error: result.ok ? null : result.error,
      })
      results.push({ request_id: job.payment_request_id, ok: Boolean(result.ok) })
    }
    return { ok: true, claimed: jobs.length, results }
  } finally {
    await admin.rpc("release_payment_recovery_lock")
  }
}
