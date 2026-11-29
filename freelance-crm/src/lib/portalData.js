import { supabase } from "./supabase.js"

function missing(error) {
  return error?.code === "PGRST205" || error?.code === "42P01"
}

async function rows(table, projectRef, columns) {
  if (!supabase) return { rows: [], missing: false, unavailable: true }
  const { data, error } = await supabase
    .from(table)
    .select(columns)
    .eq("project_ref", String(projectRef))
    .order("created_at", { ascending: true })
  if (missing(error)) return { rows: [], missing: true, unavailable: false }
  if (error) return { rows: [], missing: false, unavailable: true }
  return { rows: data ?? [], missing: false, unavailable: false }
}

export function loadProjectStory(projectRef) {
  return Promise.all([
    rows("project_updates", projectRef, "id, body, created_at, author_id"),
    rows("project_milestones", projectRef, "id, title, detail, status, position, completed_at, created_at"),
    rows("task_updates", projectRef, "id, status, note, created_at, user_id"),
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
  const { data, error } = await supabase.from("profiles").select("id, full_name, email, avatar_url, role").in("id", unique)
  if (error) return []
  return data ?? []
}

export async function unreadByProject(userId) {
  if (!supabase || !userId) return { counts: {}, unavailable: false }
  const { data, error } = await supabase
    .from("project_messages")
    .select("id, project_ref, author_id, project_message_reads(user_id)")
    .neq("author_id", userId)
    .limit(300)
  if (error) return { counts: {}, unavailable: true }
  const counts = {}
  for (const row of data ?? []) {
    const seen = (row.project_message_reads ?? []).some((item) => item.user_id === userId)
    if (seen) continue
    counts[row.project_ref] = (counts[row.project_ref] || 0) + 1
  }
  return { counts, unavailable: false }
}

export async function rememberProjectMember(userId, role, recordId) {
  if (!supabase || role !== "client") return ""
  const { error } = await supabase.from("projects").update({ client_user_id: userId }).eq("id", recordId)
  if (!error) return ""
  if (error.code === "PGRST204" || /column|schema cache/i.test(error.message || "")) {
    return "Access was granted. Run supabase/client_portal.sql so the project stores which client belongs to it."
  }
  return ""
}
