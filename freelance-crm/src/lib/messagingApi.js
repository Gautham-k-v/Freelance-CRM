import { supabase } from "./supabase.js"

const PAGE_SIZE = 50
const ATTACHMENT_TYPES = ["image/jpeg", "image/png", "image/webp", "image/gif", "application/pdf"]

export function createMessageNonce() {
  if (typeof crypto !== "undefined" && crypto.randomUUID) {
    return crypto.randomUUID().replace(/-/g, "").slice(0, 24)
  }
  return `nonce${Date.now().toString(36)}`
}

export function highlightSearch(text, query) {
  const source = String(text ?? "")
  const needle = String(query ?? "").trim()
  if (needle.length < 2) return [{ text: source, match: false }]
  const lower = source.toLowerCase()
  const target = needle.toLowerCase()
  const parts = []
  let cursor = 0
  let index = lower.indexOf(target)
  while (index !== -1) {
    if (index > cursor) parts.push({ text: source.slice(cursor, index), match: false })
    parts.push({ text: source.slice(index, index + needle.length), match: true })
    cursor = index + needle.length
    index = lower.indexOf(target, cursor)
  }
  if (cursor < source.length) parts.push({ text: source.slice(cursor), match: false })
  return parts.length > 0 ? parts : [{ text: source, match: false }]
}

export function mergeMessages(current, incoming) {
  const rows = new Map()
  for (const item of [...current, ...incoming]) {
    if (!item?.id) continue
    rows.set(item.id, { ...rows.get(item.id), ...item })
  }
  return [...rows.values()].sort((left, right) => {
    const time = String(left.created_at || "").localeCompare(String(right.created_at || ""))
    if (time !== 0) return time
    return String(left.id).localeCompare(String(right.id))
  })
}

export async function detectAttachmentType(file) {
  const bytes = new Uint8Array(await file.slice(0, 16).arrayBuffer())
  if (bytes.length >= 3 && bytes[0] === 0xff && bytes[1] === 0xd8 && bytes[2] === 0xff) return "image/jpeg"
  if (bytes.length >= 8 && bytes[0] === 0x89 && bytes[1] === 0x50 && bytes[2] === 0x4e && bytes[3] === 0x47) return "image/png"
  if (bytes.length >= 6 && bytes[0] === 0x47 && bytes[1] === 0x49 && bytes[2] === 0x46 && bytes[3] === 0x38) return "image/gif"
  if (bytes.length >= 12 && bytes[0] === 0x52 && bytes[1] === 0x49 && bytes[2] === 0x46 && bytes[3] === 0x46 && bytes[8] === 0x57 && bytes[9] === 0x45 && bytes[10] === 0x42 && bytes[11] === 0x50) return "image/webp"
  if (bytes.length >= 4 && bytes[0] === 0x25 && bytes[1] === 0x50 && bytes[2] === 0x44 && bytes[3] === 0x46) return "application/pdf"
  return ""
}

function fail(error, fallback) {
  return { ok: false, message: error?.message || fallback }
}

export async function loadInbox() {
  const { data, error } = await supabase.rpc("list_messaging_inbox")
  if (error) return { ok: false, rows: [], message: "Conversations could not be loaded." }
  return { ok: true, rows: data ?? [] }
}

export async function recoverConversationMessages(conversationId, knownIds = []) {
  const known = new Set(knownIds)
  let cursor = null
  let collected = []
  let hasOlder = false
  for (let page = 0; page < 20; page += 1) {
    const result = await loadMessages(conversationId, cursor)
    if (!result.ok) return result
    collected = mergeMessages(result.rows, collected)
    hasOlder = result.hasOlder
    const oldest = result.rows[0]
    const overlap = result.rows.some((row) => known.has(row.id))
    if (!result.hasOlder || overlap || !oldest) break
    cursor = { createdAt: oldest.created_at, id: oldest.id }
  }
  return { ok: true, rows: collected, hasOlder }
}

export async function loadMessages(conversationId, cursor = null) {
  const { data, error } = await supabase.rpc("list_conversation_messages", {
    p_conversation_id: conversationId,
    p_before_created_at: cursor?.createdAt ?? null,
    p_before_id: cursor?.id ?? null,
    p_limit: PAGE_SIZE,
  })
  if (error) return { ok: false, rows: [], message: "Messages could not be loaded." }
  const rows = [...(data ?? [])].reverse()
  return { ok: true, rows, hasOlder: (data ?? []).length === PAGE_SIZE }
}

export async function sendMessage({ conversation, body, replyToId, nonce }) {
  const payload = conversation.kind === "project"
    ? {
        fn: "send_project_message",
        args: {
          p_project_id: conversation.project_id,
          p_body: body,
          p_reply_to_id: replyToId,
          p_client_nonce: nonce,
        },
      }
    : {
        fn: "send_conversation_message",
        args: {
          p_conversation_id: conversation.conversation_id,
          p_body: body,
          p_reply_to_id: replyToId,
          p_client_nonce: nonce,
        },
      }
  const { data, error } = await supabase.rpc(payload.fn, payload.args)
  if (error) return fail(error, "The message was not sent.")
  return { ok: true, message: data }
}

export async function markConversationRead(conversationId) {
  const { error } = await supabase.rpc("mark_conversation_read", { p_conversation_id: conversationId })
  return { ok: !error }
}

export async function messagingUnreadTotal() {
  const { data, error } = await supabase.rpc("messaging_unread_total")
  if (error) return { ok: false, count: 0 }
  return { ok: true, count: Number(data || 0) }
}

export async function searchMessaging(query, kind = null, unreadOnly = false) {
  const { data, error } = await supabase.rpc("search_messaging", {
    p_query: query,
    p_kind: kind,
    p_unread_only: unreadOnly,
  })
  if (error) return { ok: false, rows: [], message: "Search could not be completed." }
  return { ok: true, rows: data ?? [] }
}

export async function setConversationPreference(conversationId, changes) {
  const { error } = await supabase.rpc("set_conversation_preference", {
    p_conversation_id: conversationId,
    p_archived: changes.archived ?? null,
    p_muted: changes.muted ?? null,
    p_pinned: changes.pinned ?? null,
    p_marked_unread: changes.markedUnread ?? null,
    p_presence_hidden: changes.presenceHidden ?? null,
  })
  return { ok: !error, message: error ? "That preference could not be saved." : "" }
}

export async function openDirectConversation(userId) {
  const { data, error } = await supabase.rpc("open_direct_conversation", { p_other: userId })
  if (error) return { ok: false, message: "That direct conversation is not authorized." }
  return { ok: true, conversationId: data }
}

export async function createGroupConversation(title, description, memberIds) {
  const { data, error } = await supabase.rpc("create_group_conversation", {
    p_title: title,
    p_description: description,
    p_member_ids: memberIds,
  })
  if (error) return { ok: false, message: "The group could not be created." }
  return { ok: true, conversationId: data }
}

export async function listDirectCandidates() {
  const { data, error } = await supabase.rpc("list_direct_candidates")
  if (error) return { ok: false, rows: [] }
  return { ok: true, rows: data ?? [] }
}

export async function listConversationParticipants(conversationId) {
  const { data, error } = await supabase.rpc("list_conversation_participants", { p_conversation_id: conversationId })
  if (error) return { ok: false, rows: [] }
  return { ok: true, rows: data ?? [] }
}

export async function listConversationPresence(conversationId) {
  const { data, error } = await supabase.rpc("list_conversation_presence", { p_conversation_id: conversationId })
  if (error) return { ok: false, rows: [] }
  return { ok: true, rows: data ?? [] }
}

export async function touchMessagingPresence(conversationId) {
  const { data, error } = await supabase.rpc("touch_messaging_presence", { p_conversation_id: conversationId })
  return !error && data === true
}

export async function clearMessagingPresence(conversationId) {
  await supabase.rpc("clear_messaging_presence", { p_conversation_id: conversationId })
}

export async function addGroupMembers(conversationId, memberIds) {
  const { error } = await supabase.rpc("add_group_members", {
    p_conversation_id: conversationId,
    p_member_ids: memberIds,
  })
  return { ok: !error, message: error ? "Those members could not be added." : "" }
}

export async function removeGroupMember(conversationId, userId) {
  const { error } = await supabase.rpc("remove_group_member", {
    p_conversation_id: conversationId,
    p_user_id: userId,
  })
  return { ok: !error, message: error ? "That member could not be removed." : "" }
}

export async function leaveGroupConversation(conversationId) {
  const { error } = await supabase.rpc("leave_group_conversation", { p_conversation_id: conversationId })
  return { ok: !error, message: error ? "The group could not be left." : "" }
}

export async function transferGroupOwnership(conversationId, userId) {
  const { error } = await supabase.rpc("transfer_group_ownership", {
    p_conversation_id: conversationId,
    p_user_id: userId,
  })
  return { ok: !error, message: error ? "Ownership could not be transferred." : "" }
}

export async function archiveGroupConversation(conversationId) {
  const { error } = await supabase.rpc("archive_group_conversation", { p_conversation_id: conversationId })
  return { ok: !error, message: error ? "The group could not be archived." : "" }
}

export async function setGroupMemberRole(conversationId, userId, memberRole) {
  const { error } = await supabase.rpc("set_group_member_role", {
    p_conversation_id: conversationId,
    p_user_id: userId,
    p_member_role: memberRole,
  })
  return { ok: !error, message: error ? "That member role could not be changed." : "" }
}

export async function authorizeMessagingRealtime(conversationId) {
  const { data, error } = await supabase.rpc("authorize_messaging_realtime", { p_conversation_id: conversationId })
  return !error && data === true
}

export async function editOwnMessage(source, messageId, body) {
  const { error } = await supabase.rpc("edit_own_message", {
    p_source: source,
    p_message_id: messageId,
    p_body: body,
  })
  return { ok: !error, message: error ? "The message could not be edited." : "" }
}

export async function deleteOwnMessage(source, messageId) {
  const { error } = await supabase.rpc("delete_own_message", {
    p_source: source,
    p_message_id: messageId,
  })
  return { ok: !error, message: error ? "The message could not be deleted." : "" }
}

export async function listConversationReceipts(conversationId, messageId) {
  const { data, error } = await supabase.rpc("list_conversation_receipts", {
    p_conversation_id: conversationId,
    p_message_id: messageId,
  })
  if (error) return { ok: false, rows: [] }
  return { ok: true, rows: data ?? [] }
}

export async function listMessageAttachments(conversationId) {
  const { data, error } = await supabase.rpc("list_message_attachments", { p_conversation_id: conversationId })
  if (error) return { ok: false, rows: [] }
  return { ok: true, rows: data ?? [] }
}

export async function uploadMessageAttachment(conversationId, file, onProgress) {
  if (!file || file.size < 1 || file.size > 10485760) {
    return { ok: false, message: "The file size is not valid." }
  }
  const detectedType = await detectAttachmentType(file)
  if (!ATTACHMENT_TYPES.includes(detectedType)) {
    return { ok: false, message: "That file type is not allowed." }
  }
  const displayName = String(file.name || "attachment").replace(/[\\/]+/g, "").trim().slice(0, 120)
  const { data: prepared, error: prepareError } = await supabase.rpc("prepare_message_attachment", {
    p_conversation_id: conversationId,
    p_display_name: displayName || "attachment",
    p_byte_size: file.size,
    p_detected_type: detectedType,
  })
  if (prepareError || !prepared?.id) return fail(prepareError, "The attachment could not be prepared.")
  onProgress?.(20)
  const uploaded = await supabase.storage.from("message-attachments").upload(prepared.object_name, file, {
    contentType: detectedType,
    upsert: false,
  })
  if (uploaded.error) {
    await supabase.rpc("cancel_message_attachment", { p_attachment_id: prepared.id })
    return fail(uploaded.error, "The attachment could not be uploaded.")
  }
  onProgress?.(70)
  const verified = await supabase.functions.invoke("verify-message-attachment", {
    body: { attachmentId: prepared.id },
  })
  if (verified.error || verified.data?.error) {
    await supabase.storage.from("message-attachments").remove([prepared.object_name])
    await supabase.rpc("cancel_message_attachment", { p_attachment_id: prepared.id })
    return { ok: false, message: verified.data?.error || "The attachment could not be verified." }
  }
  onProgress?.(100)
  return { ok: true, attachment: prepared }
}

export async function bindMessageAttachment(attachmentId, source, messageId) {
  const { error } = await supabase.rpc("bind_message_attachment", {
    p_attachment_id: attachmentId,
    p_source: source,
    p_message_id: messageId,
  })
  return { ok: !error }
}

export async function cancelMessageAttachment(attachmentId, objectName) {
  if (objectName) await supabase.storage.from("message-attachments").remove([objectName])
  await supabase.rpc("cancel_message_attachment", { p_attachment_id: attachmentId })
}

export async function downloadMessageAttachment(attachment) {
  const { data, error } = await supabase.storage
    .from("message-attachments")
    .createSignedUrl(attachment.object_name, 60)
  if (error || !data?.signedUrl) return { ok: false, message: "The attachment could not be downloaded." }
  const response = await fetch(data.signedUrl)
  if (!response.ok) return { ok: false, message: "The attachment could not be downloaded." }
  const blob = await response.blob()
  const url = URL.createObjectURL(blob)
  const link = document.createElement("a")
  link.href = url
  link.download = attachment.display_name || "attachment"
  link.rel = "noopener"
  link.click()
  URL.revokeObjectURL(url)
  return { ok: true }
}

export async function authorizeTyping(conversationId) {
  const { data, error } = await supabase.rpc("authorize_messaging_typing", { p_conversation_id: conversationId })
  return !error && data === true
}

export function subscribeConversation(conversation, handlers) {
  if (!supabase || !conversation?.conversation_id) return { stop() {}, sendTyping() {}, trackPresence() {} }
  const id = conversation.conversation_id
  const channel = supabase.channel(`messaging:${id}`, {
    config: { private: true, broadcast: { self: false } },
  })
  const table = conversation.kind === "project" ? "project_messages" : "conversation_messages"
  const receiptTable = conversation.kind === "project" ? "project_message_reads" : "conversation_message_reads"
  channel.on(
    "postgres_changes",
    { event: "*", schema: "public", table, filter: `conversation_id=eq.${id}` },
    (payload) => handlers.onMessage?.(payload),
  )
  channel.on(
    "postgres_changes",
    { event: "*", schema: "public", table: receiptTable },
    (payload) => handlers.onReceipt?.(payload),
  )
  channel.on(
    "postgres_changes",
    { event: "*", schema: "public", table: "messaging_typing", filter: `conversation_id=eq.${id}` },
    (payload) => {
      if (payload?.new?.user_id && payload.new.user_id === handlers.userId) return
      handlers.onTyping?.({ payload: { active: Boolean(payload?.new?.active) } })
    },
  )
  const refreshPresence = async () => {
    const listed = await listConversationPresence(id)
    if (!listed.ok) return
    const next = {}
    listed.rows.forEach((row) => {
      if (row.online && !row.presence_hidden) next[row.user_id] = true
    })
    handlers.onPresence?.(next)
  }
  const heartbeat = setInterval(async () => {
    if (handlers.presenceHidden !== true) await touchMessagingPresence(id)
    await refreshPresence()
  }, 15000)
  const reauth = setInterval(async () => {
    const allowed = await authorizeMessagingRealtime(id)
    if (!allowed) handlers.onRevoked?.()
  }, 5000)
  channel.subscribe(async (status) => {
    handlers.onStatus?.(status)
    if (status === "SUBSCRIBED") {
      handlers.onRecover?.()
      if (handlers.presenceHidden !== true) await touchMessagingPresence(id)
      await refreshPresence()
    }
  })
  return {
    stop() {
      clearInterval(reauth)
      clearInterval(heartbeat)
      clearMessagingPresence(id)
      supabase.removeChannel(channel)
    },
    sendTyping(_userId, active) {
      void supabase.rpc("publish_messaging_typing", {
        p_conversation_id: id,
        p_active: Boolean(active),
      }).then(() => {}, () => {})
    },
  }
}
