import { supabase } from "./supabase.js"

function missing(error) {
  return error?.code === "PGRST205" || error?.code === "42P01"
}

const emptyRows = { rows: [], missing: false, unavailable: false }

async function rows(table, projectRef, columns, ownerId) {
  if (!supabase) return { rows: [], missing: false, unavailable: true }
  let query = supabase.from(table).select(columns).eq("project_ref", String(projectRef))
  if (ownerId) query = query.eq("user_id", ownerId)
  const { data, error } = await query.order("created_at", { ascending: true })
  if (missing(error)) return { rows: [], missing: true, unavailable: false }
  if (error) return { rows: [], missing: false, unavailable: true }
  return { rows: data ?? [], missing: false, unavailable: false }
}

export function taskNoteScope(role, status, userId) {
  if (status !== "active" || !userId) return { mode: "none" }
  if (role === "admin") return { mode: "all" }
  if (role === "developer") return { mode: "own", userId }
  return { mode: "none" }
}

export function loadProjectStory(projectRef, taskNotes = { mode: "none" }) {
  const taskRequest = taskNotes.mode === "all"
    ? rows("task_updates", projectRef, "id, status, note, created_at, user_id")
    : taskNotes.mode === "own" && taskNotes.userId
      ? rows("task_updates", projectRef, "id, status, note, created_at, user_id", taskNotes.userId)
      : Promise.resolve(emptyRows)
  return Promise.all([
    rows("project_updates", projectRef, "id, body, created_at, author_id"),
    rows("project_milestones", projectRef, "id, title, detail, status, position, completed_at, created_at"),
    taskRequest,
  ]).then(([updates, milestones, tasks]) => ({ updates, milestones, tasks }))
}

export async function fetchClientProjectTeam(projectId) {
  if (!supabase || projectId == null) return { status: "error", rows: [] }
  const [assignments, names] = await Promise.all([
    supabase
      .from("project_assignments")
      .select("id, user_id, project_role")
      .eq("project_id", projectId)
      .order("assigned_at", { ascending: false }),
    supabase.rpc("project_assignee_names", { target_project_id: String(projectId) }),
  ])
  if (assignments.error || names.error) return { status: "error", rows: [] }
  const nameById = new Map((names.data ?? []).map((row) => [row.user_id, row.full_name || ""]))
  return {
    status: "ready",
    rows: (assignments.data ?? []).map((row) => ({
      id: row.id,
      role: row.project_role || "",
      name: nameById.get(row.user_id) || "",
    })),
  }
}

export async function loadPeople(ids) {
  const unique = [...new Set(ids.filter(Boolean).map(String))]
  if (!supabase || unique.length === 0) return []
  const { data, error } = await supabase.rpc("profile_peer_names", { target_ids: unique })
  if (error) return []
  return data ?? []
}

export const UNREAD_MESSAGE_LIMIT = 300

const unreadListeners = new Set()

export function subscribeUnreadRefresh(listener) {
  unreadListeners.add(listener)
  return () => unreadListeners.delete(listener)
}

export function refreshUnreadCounts() {
  for (const listener of unreadListeners) listener()
}

export async function loadUnreadMessages(userId) {
  if (!supabase || !userId) return { status: "ready", messages: [], counts: {}, truncated: false }
  const { data, error } = await supabase
    .from("project_messages")
    .select("id, project_ref, author_id, body, created_at, project_message_reads(user_id)")
    .neq("author_id", userId)
    .order("created_at", { ascending: false })
    .order("id", { ascending: false })
    .limit(UNREAD_MESSAGE_LIMIT)
  if (error) return { status: "error", messages: [], counts: {}, truncated: false }
  const messages = []
  const counts = {}
  for (const row of data ?? []) {
    if (!row?.id || row.author_id === userId) continue
    const seen = (row.project_message_reads ?? []).some((item) => item.user_id === userId)
    if (seen) continue
    const projectRef = String(row.project_ref)
    messages.push({
      id: row.id,
      projectRef,
      authorId: row.author_id,
      body: row.body || "",
      createdAt: row.created_at,
    })
    counts[projectRef] = (counts[projectRef] || 0) + 1
  }
  return {
    status: "ready",
    messages,
    counts,
    truncated: (data ?? []).length >= UNREAD_MESSAGE_LIMIT,
  }
}

export function unreadTotal(counts) {
  return Object.values(counts).reduce((sum, count) => sum + count, 0)
}

export async function unreadByProject(userId) {
  const result = await loadUnreadMessages(userId)
  return {
    counts: result.counts,
    unavailable: result.status !== "ready",
    truncated: result.truncated,
  }
}

export async function markMessagesRead(userId, messageIds) {
  if (!supabase || !userId) return { ok: false, message: "Those messages could not be marked read." }
  const ids = [...new Set(messageIds.filter(Boolean).map(String))]
  if (ids.length === 0) return { ok: true }
  const { error } = await supabase.from("project_message_reads").upsert(
    ids.map((messageId) => ({ message_id: messageId, user_id: userId })),
    { onConflict: "message_id,user_id", ignoreDuplicates: true },
  )
  if (error) return { ok: false, message: "Those messages could not be marked read." }
  refreshUnreadCounts()
  return { ok: true }
}
