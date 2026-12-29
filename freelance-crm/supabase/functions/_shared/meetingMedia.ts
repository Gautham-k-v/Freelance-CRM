import { createClient } from "https://esm.sh/@supabase/supabase-js@2.49.1"
import { AccessToken } from "https://esm.sh/livekit-server-sdk@2.21.0"

type MediaCommand = {
  id?: string
  room_name?: string
  command_type?: string
  target_identity?: string | null
}

function livekitHttpUrl() {
  const raw = Deno.env.get("LIVEKIT_URL") ?? ""
  if (raw.startsWith("ws://")) return `http://${raw.slice(5)}`
  if (raw.startsWith("wss://")) return `https://${raw.slice(6)}`
  return raw.replace(/\/$/, "")
}

async function adminToken(apiKey: string, apiSecret: string, room?: string) {
  const access = new AccessToken(apiKey, apiSecret, { ttl: 60 })
  access.addGrant({
    roomAdmin: true,
    roomCreate: true,
    roomList: true,
    ...(room ? { room } : {}),
  })
  return await access.toJwt()
}

async function twirp(path: string, room: string, body: Record<string, unknown>) {
  const apiKey = Deno.env.get("LIVEKIT_API_KEY") ?? ""
  const apiSecret = Deno.env.get("LIVEKIT_API_SECRET") ?? ""
  const base = livekitHttpUrl()
  const response = await fetch(`${base}/twirp/livekit.RoomService/${path}`, {
    method: "POST",
    headers: {
      Authorization: `Bearer ${await adminToken(apiKey, apiSecret, path === "ListRooms" ? undefined : room)}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify(body),
    signal: AbortSignal.timeout(400),
  })
  return response
}

function absentRoomOrParticipant(status: number, payload: string) {
  return status === 404 && /not_found|does not exist/i.test(payload)
}

export async function reconcileMeetingMediaCommands() {
  const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? ""
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? ""
  const apiKey = Deno.env.get("LIVEKIT_API_KEY") ?? ""
  const apiSecret = Deno.env.get("LIVEKIT_API_SECRET") ?? ""
  if (!supabaseUrl || !serviceKey || !apiKey || !apiSecret || !livekitHttpUrl()) {
    throw new Error("Meeting media reconciliation is not configured.")
  }

  const admin = createClient(supabaseUrl, serviceKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  })
  await admin.rpc("touch_meeting_media_heartbeat", { p_role: "edge" })
  const pending = await admin.rpc("list_pending_meeting_media_commands", { p_limit: 20 })
  const commands = Array.isArray(pending.data) ? pending.data as MediaCommand[] : []
  let confirmed = 0
  let failed = 0

  for (const command of commands) {
    if (!command.id || !command.room_name) continue
    await admin.rpc("mark_meeting_media_command", {
      p_command_id: command.id,
      p_status: "pending",
      p_error: null,
    })
    try {
      let response: Response
      if (command.command_type === "delete_room") {
        response = await twirp("DeleteRoom", command.room_name, { room: command.room_name })
      } else if (command.command_type === "remove_participant" && command.target_identity) {
        response = await twirp("RemoveParticipant", command.room_name, {
          room: command.room_name,
          identity: command.target_identity,
          revokeTokenTs: Math.floor(Date.now() / 1000),
        })
      } else {
        throw new Error("unsupported")
      }
      const payload = await response.text()
      if (!response.ok && !absentRoomOrParticipant(response.status, payload)) {
        throw new Error("media")
      }
      await admin.rpc("mark_meeting_media_command", {
        p_command_id: command.id,
        p_status: "confirmed",
        p_error: null,
      })
      confirmed += 1
    } catch {
      await admin.rpc("mark_meeting_media_command", {
        p_command_id: command.id,
        p_status: "failed",
        p_error: "Media administration failed.",
      })
      failed += 1
    }
  }

  const openRooms = await admin.rpc("list_open_meeting_rooms")
  const allowed = await admin.rpc("list_allowed_meeting_identities")
  const open = new Set((Array.isArray(openRooms.data) ? openRooms.data : []).map((row: { room_name?: string }) => row.room_name).filter(Boolean))
  const allowedByRoom = new Map<string, Set<string>>()
  for (const row of (Array.isArray(allowed.data) ? allowed.data : []) as Array<{ room_name?: string; livekit_identity?: string }>) {
    if (!row.room_name || !row.livekit_identity) continue
    const current = allowedByRoom.get(row.room_name) ?? new Set<string>()
    current.add(row.livekit_identity)
    allowedByRoom.set(row.room_name, current)
  }

  for (const room of open) {
    try {
      const listed = await twirp("ListParticipants", room, { room })
      const payload = await listed.json().catch(() => ({})) as { participants?: Array<{ identity?: string }> }
      const permitted = allowedByRoom.get(room) ?? new Set<string>()
      for (const participant of payload.participants ?? []) {
        if (!participant.identity || permitted.has(participant.identity)) continue
        const removed = await twirp("RemoveParticipant", room, {
          room,
          identity: participant.identity,
          revokeTokenTs: Math.floor(Date.now() / 1000),
        })
        const detail = await removed.text()
        if (!removed.ok && !absentRoomOrParticipant(removed.status, detail)) failed += 1
        else confirmed += 1
      }
    } catch {
      failed += 1
    }
  }

  try {
    const listedRooms = await twirp("ListRooms", "reconcile", {})
    const roomPayload = await listedRooms.json().catch(() => ({})) as { rooms?: Array<{ name?: string }> }
    for (const room of roomPayload.rooms ?? []) {
      if (!room.name || !room.name.startsWith("mtg_") || open.has(room.name)) continue
      const deleted = await twirp("DeleteRoom", room.name, { room: room.name })
      const detail = await deleted.text()
      if (!deleted.ok && !absentRoomOrParticipant(deleted.status, detail)) failed += 1
      else confirmed += 1
    }
  } catch {
    failed += 1
  }

  if (failed === 0) {
    await admin.rpc("mark_meeting_media_reconcile_success", { p_role: "edge" })
  }

  return { confirmed, failed, examined: commands.length }
}
