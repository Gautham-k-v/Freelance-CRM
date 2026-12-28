import { createClient } from "https://esm.sh/@supabase/supabase-js@2.49.1"
import { WebhookReceiver } from "https://esm.sh/livekit-server-sdk@2.21.0"
import { reconcileMeetingMediaCommands } from "../_shared/meetingMedia.ts"

const MAX_BYTES = 64 * 1024

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      "Content-Type": "application/json",
      "Cache-Control": "no-store",
    },
  })
}

Deno.serve(async (request) => {
  if (request.method !== "POST") return json({ error: "Method not allowed." }, 405)

  const apiKey = Deno.env.get("LIVEKIT_API_KEY") ?? ""
  const apiSecret = Deno.env.get("LIVEKIT_API_SECRET") ?? ""
  const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? ""
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? ""
  if (!apiKey || !apiSecret || !serviceKey) return json({ error: "Webhook is not configured." }, 500)

  const raw = await request.text()
  if (raw.length > MAX_BYTES) return json({ error: "Webhook payload is too large." }, 413)

  try {
    const receiver = new WebhookReceiver(apiKey, apiSecret)
    const event = await receiver.receive(raw, request.headers.get("Authorization") ?? "")
    const admin = createClient(supabaseUrl, serviceKey, {
      auth: { persistSession: false, autoRefreshToken: false },
    })
    const recorded = await admin.rpc("record_meeting_webhook_event", {
      p_event_id: event.id,
      p_event_type: event.event,
      p_room_name: event.room?.name ?? null,
      p_identity: event.participant?.identity ?? null,
    })
    if (recorded.error) return json({ error: "Webhook could not be recorded." }, 500)
    await reconcileMeetingMediaCommands().catch(() => ({ confirmed: 0, failed: 1, examined: 0 }))
    return json({ ok: true, duplicate: recorded.data === false })
  } catch {
    return json({ error: "Webhook signature is not valid." }, 401)
  }
})
