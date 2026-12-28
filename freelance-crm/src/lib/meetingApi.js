import { supabase } from "./supabase.js"

async function reconcileMeetingMedia() {
  await supabase.functions.invoke("reconcile-meeting-media", { body: {} })
}

export async function startDirectCall(conversationId, mediaMode) {
  const { data, error } = await supabase.rpc("start_direct_call", {
    p_conversation_id: conversationId,
    p_media_mode: mediaMode,
  })
  if (error) return { ok: false, error: error.message }
  return { ok: true, call: data }
}

export async function acceptDirectCall(callId) {
  const { data, error } = await supabase.rpc("accept_direct_call", {
    p_call_id: callId,
    p_session_key: crypto.randomUUID().replace(/-/g, "").slice(0, 24),
  })
  if (error) return { ok: false, error: error.message }
  return { ok: true, call: data }
}

export async function declineDirectCall(callId) {
  const { data, error } = await supabase.rpc("decline_direct_call", { p_call_id: callId })
  if (error) return { ok: false, error: error.message }
  await reconcileMeetingMedia()
  return { ok: true, call: data }
}

export async function cancelDirectCall(callId) {
  const { data, error } = await supabase.rpc("cancel_direct_call", { p_call_id: callId })
  if (error) return { ok: false, error: error.message }
  await reconcileMeetingMedia()
  return { ok: true, call: data }
}

export async function endDirectCall(callId) {
  const { data, error } = await supabase.rpc("end_direct_call", { p_call_id: callId })
  if (error) return { ok: false, error: error.message }
  await reconcileMeetingMedia()
  return { ok: true, call: data }
}

export async function startConversationMeeting(conversationId, mediaMode, waitingRoom = true) {
  const { data, error } = await supabase.rpc("start_conversation_meeting", {
    p_conversation_id: conversationId,
    p_media_mode: mediaMode,
    p_waiting_room: waitingRoom,
  })
  if (error) return { ok: false, error: error.message }
  return { ok: true, meeting: data }
}

export async function joinMeeting(meetingId) {
  const { data, error } = await supabase.rpc("join_meeting", { p_meeting_id: meetingId })
  if (error) return { ok: false, error: error.message }
  return { ok: true, participant: data }
}

export async function leaveMeeting(meetingId) {
  const { data, error } = await supabase.rpc("leave_meeting", { p_meeting_id: meetingId })
  if (error) return { ok: false, error: error.message }
  return { ok: true, participant: data }
}

export async function admitMeetingParticipant(meetingId, userId) {
  const { data, error } = await supabase.rpc("admit_meeting_participant", {
    p_meeting_id: meetingId,
    p_user_id: userId,
  })
  if (error) return { ok: false, error: error.message }
  return { ok: true, participant: data }
}

export async function rejectMeetingParticipant(meetingId, userId) {
  const { data, error } = await supabase.rpc("reject_meeting_participant", {
    p_meeting_id: meetingId,
    p_user_id: userId,
  })
  if (error) return { ok: false, error: error.message }
  return { ok: true, participant: data }
}

export async function endMeetingForEveryone(meetingId) {
  const { data, error } = await supabase.rpc("end_meeting_for_everyone", { p_meeting_id: meetingId })
  if (error) return { ok: false, error: error.message }
  await reconcileMeetingMedia()
  return { ok: true, meeting: data }
}

export async function setMeetingLock(meetingId, locked) {
  const { data, error } = await supabase.rpc("set_meeting_lock", {
    p_meeting_id: meetingId,
    p_locked: locked,
  })
  if (error) return { ok: false, error: error.message }
  return { ok: true, meeting: data }
}

export async function cancelMeetingAdmission(meetingId) {
  const { data, error } = await supabase.rpc("cancel_meeting_admission", { p_meeting_id: meetingId })
  if (error) return { ok: false, error: error.message }
  return { ok: true, participant: data }
}

export async function setMeetingScreenSharePolicy(meetingId, policy) {
  const { data, error } = await supabase.rpc("set_meeting_screen_share_policy", {
    p_meeting_id: meetingId,
    p_policy: policy,
  })
  if (error) return { ok: false, error: error.message }
  return { ok: true, meeting: data }
}

export async function updateScheduledMeeting({ meetingId, title, agenda, start, end, timeZone, waitingRoom }) {
  const { data, error } = await supabase.rpc("update_scheduled_meeting", {
    p_meeting_id: meetingId,
    p_title: title,
    p_agenda: agenda || null,
    p_start: start,
    p_end: end,
    p_time_zone: timeZone,
    p_waiting_room: waitingRoom,
  })
  if (error) return { ok: false, error: error.message }
  return { ok: true, meeting: data }
}

export async function cancelMeeting(meetingId) {
  const { data, error } = await supabase.rpc("cancel_meeting", { p_meeting_id: meetingId })
  if (error) return { ok: false, error: error.message }
  await reconcileMeetingMedia()
  return { ok: true, meeting: data }
}

export async function respondMeetingInvitation(meetingId, accept) {
  const { data, error } = await supabase.rpc("respond_meeting_invitation", {
    p_meeting_id: meetingId,
    p_accept: accept,
  })
  if (error) return { ok: false, error: error.message }
  return { ok: true, invitation: data }
}

export async function removeMeetingParticipant(meetingId, userId) {
  const { data, error } = await supabase.rpc("remove_meeting_participant", {
    p_meeting_id: meetingId,
    p_user_id: userId,
  })
  if (error) return { ok: false, error: error.message }
  await reconcileMeetingMedia()
  return { ok: true, participant: data }
}

export async function transferMeetingHost(meetingId, userId) {
  const { data, error } = await supabase.rpc("transfer_meeting_host", {
    p_meeting_id: meetingId,
    p_user_id: userId,
  })
  if (error) return { ok: false, error: error.message }
  return { ok: true, meeting: data }
}

export async function setMeetingCohost(meetingId, userId, enabled) {
  const { data, error } = await supabase.rpc("set_meeting_cohost", {
    p_meeting_id: meetingId,
    p_user_id: userId,
    p_enabled: enabled,
  })
  if (error) return { ok: false, error: error.message }
  return { ok: true, meeting: data }
}

export async function getMeeting(meetingId) {
  const { data, error } = await supabase.rpc("get_meeting", { p_meeting_id: meetingId })
  if (error) return { ok: false, error: error.message }
  return { ok: true, meeting: data }
}

export async function listMeetingInvitations(meetingId) {
  const { data, error } = await supabase
    .from("meeting_invitations")
    .select("id, meeting_id, invitee_id, status, responded_at")
    .eq("meeting_id", meetingId)
  if (error) return { ok: false, error: error.message, invitations: [] }
  return { ok: true, invitations: data || [] }
}

export async function listCallHistory(conversationId) {
  const { data, error } = await supabase
    .from("call_sessions")
    .select("id, meeting_id, conversation_id, caller_id, callee_id, status, media_mode, started_at, ended_at, created_at")
    .eq("conversation_id", conversationId)
    .order("created_at", { ascending: false })
    .limit(20)
  if (error) return { ok: false, error: error.message, calls: [] }
  return { ok: true, calls: data || [] }
}

export async function setRaiseHand(meetingId, raised) {
  const { data, error } = await supabase.rpc("set_raise_hand", {
    p_meeting_id: meetingId,
    p_raised: raised,
  })
  if (error) return { ok: false, error: error.message }
  return { ok: true, participant: data }
}

export async function scheduleMeeting({ conversationId, title, agenda, start, end, timeZone, inviteeIds = [] }) {
  const { data, error } = await supabase.rpc("schedule_meeting", {
    p_conversation_id: conversationId,
    p_title: title,
    p_agenda: agenda || null,
    p_start: start,
    p_end: end,
    p_time_zone: timeZone,
    p_waiting_room: true,
    p_invitee_ids: inviteeIds,
  })
  if (error) return { ok: false, error: error.message }
  return { ok: true, meeting: data }
}

export async function listMeetings(conversationId) {
  const { data, error } = await supabase.rpc("list_meetings", {
    p_conversation_id: conversationId,
    p_limit: 20,
  })
  if (error) return { ok: false, error: error.message, meetings: [] }
  return { ok: true, meetings: data || [] }
}

export async function listOpenCalls() {
  const { data, error } = await supabase
    .from("call_sessions")
    .select("id, meeting_id, conversation_id, caller_id, callee_id, status, media_mode, timeout_at, started_at")
    .in("status", ["ringing", "accepted"])
  if (error) return { ok: false, error: error.message, calls: [] }
  return { ok: true, calls: data || [] }
}

export async function listWaitingParticipants(meetingId) {
  const { data, error } = await supabase
    .from("meeting_participants")
    .select("user_id, admission_state, participant_role, hand_raised")
    .eq("meeting_id", meetingId)
  if (error) return { ok: false, error: error.message, participants: [] }
  return { ok: true, participants: data || [] }
}

export async function issueMeetingToken(meetingId) {
  const { data, error } = await supabase.functions.invoke("issue-meeting-token", {
    body: { meetingId },
  })
  if (error || !data?.token || !data?.url) {
    return { ok: false, error: data?.error || error?.message || "The meeting token could not be issued." }
  }
  await reconcileMeetingMedia()
  return { ok: true, token: data.token, url: data.url, identity: data.identity }
}

export async function reconcileMeetingTimeouts() {
  await supabase.rpc("reconcile_meeting_timeouts")
}

export function subscribeCalls(onChange) {
  const channel = supabase
    .channel("meeting-calls")
    .on("postgres_changes", { event: "*", schema: "public", table: "call_sessions" }, onChange)
    .on("postgres_changes", { event: "*", schema: "public", table: "meetings" }, onChange)
    .subscribe()
  return () => {
    supabase.removeChannel(channel)
  }
}
