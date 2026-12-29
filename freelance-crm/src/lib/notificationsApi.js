import { supabase } from "./supabase.js"

export const ACTIVITY_LIMIT = 100

const ACTIVITY_COLUMNS = "id, event_type, project_id, title, body, link_path, read_at, created_at"

const activityListeners = new Set()

export function subscribeActivityRefresh(listener) {
  activityListeners.add(listener)
  return () => activityListeners.delete(listener)
}

export function refreshActivity() {
  for (const listener of activityListeners) listener()
}

export async function fetchActivityNotifications() {
  if (!supabase) return { status: "error", rows: [], truncated: false, message: "Supabase is not connected." }
  const { data, error } = await supabase
    .from("notifications")
    .select(ACTIVITY_COLUMNS)
    .eq("in_app_visible", true)
    .order("created_at", { ascending: false })
    .order("id", { ascending: false })
    .limit(ACTIVITY_LIMIT)
  if (error) return { status: "error", rows: [], truncated: false, message: activityProblem(error) }
  const rows = data ?? []
  return { status: "ready", rows, truncated: rows.length >= ACTIVITY_LIMIT, message: "" }
}

export async function fetchActivityUnreadCount() {
  if (!supabase) return { status: "error", count: 0 }
  const { count, error } = await supabase
    .from("notifications")
    .select("id", { count: "exact", head: true })
    .eq("in_app_visible", true)
    .is("read_at", null)
  if (error) return { status: "error", count: 0 }
  return { status: "ready", count: count ?? 0 }
}

export async function markActivityRead(notificationId) {
  if (!supabase) return { ok: false, message: "Supabase is not connected." }
  if (!notificationId) return { ok: false, message: "This alert could not be marked read." }
  const { data, error } = await supabase
    .from("notifications")
    .update({ read_at: new Date().toISOString() })
    .eq("id", notificationId)
    .is("read_at", null)
    .select("id")
  if (error) return { ok: false, message: "This alert could not be marked read." }
  if (!data?.length) return { ok: false, message: "This alert is no longer unread." }
  refreshActivity()
  return { ok: true }
}

export async function markAllActivityRead() {
  if (!supabase) return { ok: false, message: "Supabase is not connected." }
  const { error } = await supabase
    .from("notifications")
    .update({ read_at: new Date().toISOString() })
    .eq("in_app_visible", true)
    .is("read_at", null)
    .select("id")
  if (error) return { ok: false, message: "The activity alerts could not be marked read." }
  refreshActivity()
  return { ok: true }
}

function activityProblem(error) {
  const text = `${error?.code || ""} ${error?.message || ""}`
  if (error?.code === "PGRST205" || error?.code === "42P01" || /could not find the table/i.test(text)) {
    return "Activity alerts are not ready. Run supabase/notifications_system.sql in the Supabase SQL Editor."
  }
  if (error?.code === "42501") return "This account cannot read its activity alerts."
  return "Activity alerts could not be loaded."
}
