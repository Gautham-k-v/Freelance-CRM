import { supabase } from "./supabase.js"

function portalMessage(error) {
  const code = String(error?.code || "")
  const text = String(error?.message || "")
  if (code === "PGRST202" || code === "42883" || /could not find the function|does not exist/i.test(text)) {
    return "The employer workspace is not available yet."
  }
  if (code === "42501") return "This account cannot open the employer workspace."
  return "The employer workspace could not be loaded."
}

async function callEmployerFunction(name, args) {
  if (!supabase) return { status: "error", rows: [], message: "The employer workspace could not be loaded." }
  const { data, error } = await supabase.rpc(name, args)
  if (error) return { status: "error", rows: [], message: portalMessage(error) }
  return { status: "ready", rows: Array.isArray(data) ? data : [], message: "" }
}

export async function fetchEmployerCompanyProfile() {
  const result = await callEmployerFunction("employer_company_profile")
  return { status: result.status, row: result.rows[0] || null, message: result.message }
}

export function fetchEmployerPortalProjects() {
  return callEmployerFunction("employer_project_list")
}

export async function fetchEmployerPortalProject(projectId) {
  const result = await callEmployerFunction("employer_project_detail", { target_project_id: projectId })
  return { status: result.status, row: result.rows[0] || null, message: result.message }
}

export function fetchEmployerPortalMilestones(projectId) {
  return callEmployerFunction("employer_project_milestones", { target_project_id: projectId })
}

export function fetchEmployerPortalTasks(projectId) {
  return callEmployerFunction("employer_project_tasks", { target_project_id: projectId })
}

export function fetchEmployerPortalDeveloperNames(projectId) {
  return callEmployerFunction("employer_project_developer_names", { target_project_id: projectId })
}
