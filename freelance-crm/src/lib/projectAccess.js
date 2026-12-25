import { supabase } from "./supabase.js"

export async function revokeProjectAccess(projectId, userId, removeAssignment) {
  if (!supabase) return { ok: false, message: "Supabase is not connected." }
  const project = String(projectId ?? "").trim()
  if (!project || !userId) return { ok: false, message: "Project access could not be revoked." }
  const { error } = await supabase.rpc("revoke_project_access", {
    target_project_id: project,
    target_user_id: userId,
    remove_assignment: Boolean(removeAssignment),
  })
  if (error) return { ok: false, message: "Project access could not be revoked." }
  return { ok: true, message: "" }
}
