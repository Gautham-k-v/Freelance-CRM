import { supabase } from "./supabase.js"
import { accountStatusLabel } from "./accountStatus.js"

export const AUDIT_PAGE_SIZE = 10

export function lifecycleActionLabel(previousStatus, newStatus) {
  if (previousStatus === "pending_approval" && newStatus === "active") return "Approved"
  if (newStatus === "rejected") return "Rejected"
  if (previousStatus === "active" && newStatus === "inactive") return "Deactivated"
  if (previousStatus === "inactive" && newStatus === "active") return "Reactivated"
  if (previousStatus === "rejected" && newStatus === "pending_approval") return "Returned to approval"
  return `${accountStatusLabel(previousStatus)} to ${accountStatusLabel(newStatus)}`
}

export async function fetchAccountAuditHistory(userId, page = 0) {
  if (!supabase) {
    return { status: "error", rows: [], total: 0, message: "Supabase is not connected." }
  }
  if (!userId) {
    return { status: "error", rows: [], total: 0, message: "That account could not be reviewed." }
  }

  const from = Math.max(0, page) * AUDIT_PAGE_SIZE
  const to = from + AUDIT_PAGE_SIZE - 1
  const { data, error, count } = await supabase
    .from("account_lifecycle_audit")
    .select("id, target_user_id, actor_user_id, previous_status, new_status, account_role, reason, created_at", { count: "exact" })
    .eq("target_user_id", userId)
    .order("created_at", { ascending: false })
    .order("id", { ascending: false })
    .range(from, to)

  if (error) {
    return { status: "error", rows: [], total: 0, message: auditProblem(error) }
  }

  const rows = data ?? []
  const actorIds = [...new Set(rows.map((row) => row.actor_user_id).filter(Boolean))]
  const actors = await fetchActorNames(actorIds)
  return {
    status: "ready",
    rows: rows.map((row) => ({
      ...row,
      actor_name: row.actor_user_id ? actors[row.actor_user_id] || "Administrator" : "System",
    })),
    total: count ?? rows.length,
    message: "",
  }
}

async function fetchActorNames(actorIds) {
  if (!actorIds.length) return {}
  const { data, error } = await supabase
    .from("profiles")
    .select("id, full_name, email")
    .in("id", actorIds)
  if (error) return {}
  const names = {}
  for (const row of data ?? []) {
    names[row.id] = row.full_name || row.email || "Administrator"
  }
  return names
}

function auditProblem(error) {
  const text = `${error?.code || ""} ${error?.message || ""}`
  if (error?.code === "PGRST205" || error?.code === "42P01" || /could not find the table/i.test(text)) {
    return "Account audit history is not installed yet. Run supabase/local/auth_phase11_admin_approval.sql, then reload."
  }
  if (error?.code === "42501") return "This account cannot read audit history."
  return "Account audit history could not be loaded."
}
