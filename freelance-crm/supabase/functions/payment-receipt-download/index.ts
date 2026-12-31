import { createClient } from "https://esm.sh/@supabase/supabase-js@2.49.1"
import { withBrowserCors } from "../_shared/cors.ts"
import { rewritePaymentReceiptSignedUrl } from "../_shared/publicSignedUrl.js"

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

Deno.serve((request) => withBrowserCors(request, () => handleDownload(request)))

async function handleDownload(request: Request) {
  try {
    if (request.method !== "POST") return json({ error: "This download only accepts POST." }, 405)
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
    if (userError || !userData.user) return json({ error: "Sign in before downloading a receipt." }, 401)

    const body = await request.json().catch(() => ({}))
    const receiptId = typeof body?.receiptId === "string" ? body.receiptId : ""
    if (!receiptId) return json({ error: "A receipt identifier is required." }, 400)

    const authorized = await caller.rpc("authorize_payment_receipt_download", { p_receipt_id: receiptId })
    if (authorized.error || !authorized.data?.storage_path) {
      return json({ error: "This account cannot download that receipt." }, 403)
    }

    const signed = await admin.storage
      .from("payment-receipts")
      .createSignedUrl(authorized.data.storage_path, 60, { download: authorized.data.filename })
    if (signed.error || !signed.data?.signedUrl) {
      return json({ error: "The receipt download could not be prepared." }, 500)
    }

    const rewritten = rewritePaymentReceiptSignedUrl(signed.data.signedUrl, {
      internalUrl: supabaseUrl,
      publicUrl: Deno.env.get("PUBLIC_SUPABASE_URL") ?? "",
    })
    if (!rewritten.ok || !rewritten.url) {
      return json({ error: "The receipt download could not be prepared." }, 500)
    }

    return json({
      receiptId,
      receiptNumber: authorized.data.receipt_number,
      filename: authorized.data.filename,
      expiresIn: 60,
      url: rewritten.url,
      sha256: authorized.data.file_sha256,
      byteSize: authorized.data.file_byte_size,
    })
  } catch {
    return json({ error: "The receipt download could not be prepared." }, 500)
  }
}
