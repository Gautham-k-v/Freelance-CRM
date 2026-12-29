import { createClient } from "https://esm.sh/@supabase/supabase-js@2.49.1"
import { TrackSource } from "https://esm.sh/@livekit/protocol@1.56.0"
import { AccessToken } from "https://esm.sh/livekit-server-sdk@2.21.0"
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

Deno.serve((request) => withBrowserCors(request, () => handleIssue(request)))

async function handleIssue(request: Request) {
  try {
    const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? ""
    const anonKey = Deno.env.get("SUPABASE_ANON_KEY") ?? ""
    const livekitUrl = Deno.env.get("LIVEKIT_WS_URL") ?? Deno.env.get("LIVEKIT_URL") ?? ""
    const apiKey = Deno.env.get("LIVEKIT_API_KEY") ?? ""
    const apiSecret = Deno.env.get("LIVEKIT_API_SECRET") ?? ""
    const authHeader = request.headers.get("Authorization") ?? ""
    if (!apiKey || !apiSecret || !livekitUrl) {
      return json({ error: "Meeting media is not configured." }, 500)
    }

    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? ""
    const admin = createClient(supabaseUrl, serviceKey, {
      auth: { persistSession: false, autoRefreshToken: false },
    })
    const health = await admin.rpc("get_meeting_media_authorization_health")
    const healthRow = Array.isArray(health.data) ? health.data[0] : health.data
    if (health.error || healthRow?.fail_closed === true || healthRow?.livekit_stopped === true) {
      return json({ error: "Meeting media is temporarily unavailable." }, 503)
    }

    const caller = createClient(supabaseUrl, anonKey, {
      auth: { persistSession: false, autoRefreshToken: false },
      global: { headers: { Authorization: authHeader } },
    })
    const token = authHeader.replace(/^Bearer\s+/i, "")
    const { data: userData, error: userError } = await caller.auth.getUser(token)
    if (userError || !userData.user) return json({ error: "Sign in before joining a meeting." }, 401)

    const body = await request.json().catch(() => ({}))
    const meetingId = typeof body?.meetingId === "string" ? body.meetingId : ""
    if (!/^[0-9a-f-]{36}$/i.test(meetingId)) return json({ error: "The meeting is not valid." }, 400)

    const issued = await caller.rpc("issue_meeting_connection_session", { p_meeting_id: meetingId })
    if (issued.error || !issued.data) {
      return json({ error: "This meeting is not available." }, 403)
    }

    const meeting = await caller.rpc("get_meeting", { p_meeting_id: meetingId })
    if (meeting.error || !meeting.data) {
      return json({ error: "This meeting is not available." }, 403)
    }

    await reconcileMeetingMediaCommands().catch(() => ({ confirmed: 0, failed: 1, examined: 0 }))

    const session = issued.data as { livekit_identity?: string }
    const meetingRow = meeting.data as {
      room_name?: string
      media_mode?: string
      screen_share_policy?: string
      host_user_id?: string
      cohost_user_id?: string
    }
    if (!session.livekit_identity || !meetingRow.room_name) {
      return json({ error: "This meeting is not available." }, 403)
    }

    const sources = [TrackSource.MICROPHONE]
    if (meetingRow.media_mode !== "audio") sources.push(TrackSource.CAMERA)
    const isHost = meetingRow.host_user_id === userData.user.id
    const isCohost = meetingRow.cohost_user_id === userData.user.id
    if (
      meetingRow.screen_share_policy === "everyone"
      || (meetingRow.screen_share_policy === "host_only" && (isHost || isCohost))
    ) {
      sources.push(TrackSource.SCREEN_SHARE, TrackSource.SCREEN_SHARE_AUDIO)
    }

    const access = new AccessToken(apiKey, apiSecret, {
      identity: session.livekit_identity,
      ttl: 60,
    })
    access.addGrant({
      roomJoin: true,
      room: meetingRow.room_name,
      roomAdmin: false,
      roomCreate: false,
      roomRecord: false,
      canPublish: true,
      canSubscribe: true,
      canPublishData: true,
      canPublishSources: sources,
      canUpdateOwnMetadata: false,
    })

    return json({
      token: await access.toJwt(),
      url: livekitUrl.startsWith("ws") ? livekitUrl : livekitUrl.replace(/^http/, "ws"),
      identity: session.livekit_identity,
    })
  } catch {
    return json({ error: "The meeting token could not be issued." }, 500)
  }
}
