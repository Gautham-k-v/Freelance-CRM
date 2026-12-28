import { createClient } from "https://esm.sh/@supabase/supabase-js@2.49.1"
import { withBrowserCors } from "../_shared/cors.ts"
import { reconcileMeetingMediaCommands } from "../_shared/meetingMedia.ts"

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
    const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? ""
    const anonKey = Deno.env.get("SUPABASE_ANON_KEY") ?? ""
    const authHeader = request.headers.get("Authorization") ?? ""
    const caller = createClient(supabaseUrl, anonKey, {
      auth: { persistSession: false, autoRefreshToken: false },
      global: { headers: { Authorization: authHeader } },
    })
    const token = authHeader.replace(/^Bearer\s+/i, "")
    const { data: userData, error: userError } = await caller.auth.getUser(token)
    if (userError || !userData.user) return json({ error: "Sign in before updating a meeting." }, 401)

    const ready = await caller.rpc("meeting_account_ready")
    if (ready.error || ready.data !== true) {
      return json({ error: "Meetings are not available for this account." }, 403)
    }

    const result = await reconcileMeetingMediaCommands()
    return json({ ok: result.failed === 0, confirmed: result.confirmed, failed: result.failed })
  } catch {
    return json({ error: "Meeting media administration could not be completed." }, 500)
  }
}
