import { supabase } from "./supabase.js"

const PAGE_SIZE = 50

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

function fail(error, fallback) {
  return { ok: false, message: error?.message || fallback }
}

export async function loadInbox() {
  const { data, error } = await supabase.rpc("list_messaging_inbox")
  if (error) return { ok: false, rows: [], message: "Conversations could not be loaded." }
  return { ok: true, rows: data ?? [] }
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

export function subscribeConversation(conversation, handlers) {
  if (!supabase || !conversation?.conversation_id) return () => {}
  const id = conversation.conversation_id
  const channel = supabase.channel(`messaging-${id}`)
  const table = conversation.kind === "project" ? "project_messages" : "conversation_messages"
  channel.on(
    "postgres_changes",
    { event: "*", schema: "public", table, filter: `conversation_id=eq.${id}` },
    (payload) => handlers.onMessage?.(payload),
  )
  channel.on(
    "postgres_changes",
    {
      event: "*",
      schema: "public",
      table: conversation.kind === "project" ? "project_message_reads" : "conversation_message_reads",
    },
    (payload) => handlers.onReceipt?.(payload),
  )
  channel.on("broadcast", { event: "typing" }, (payload) => handlers.onTyping?.(payload))
  channel.subscribe((status) => handlers.onStatus?.(status))
  return () => {
    supabase.removeChannel(channel)
  }
}

export function broadcastTyping(conversationId, userId, active) {
  if (!supabase) return
  const channel = supabase.channel(`messaging-${conversationId}`)
  channel.send({
    type: "broadcast",
    event: "typing",
    payload: { userId, active, expiresAt: Date.now() + 4000 },
  })
}
