import { parseGitHubRepositoryIdentity } from "./githubIdentity.js"
import { sanitizeGitHubError } from "./githubSanitize.js"
import { supabase } from "./supabase.js"

const CONNECTION_COLUMNS = `
  id, project_id, owner, repo_name, github_repo_id, html_url, status,
  connected_at, last_synced_at, last_sync_status, last_error_code, updated_at
`

const ACTIVITY_COLUMNS = `
  id, project_id, activity_type, github_id, title, author_name, activity_at,
  html_url, pull_request_state, client_visible, client_summary, updated_at
`

async function invokeGitHub(body) {
  if (!supabase) return { ok: false, message: "Supabase is not connected." }
  const { data, error } = await supabase.functions.invoke("github-project", { body })
  let payload = data
  if (error?.context && typeof error.context.json === "function") {
    try {
      payload = await error.context.json()
    } catch {
      payload = data
    }
  }
  if (error || payload?.error) {
    return {
      ok: false,
      message: payload?.error || sanitizeGitHubError(payload?.code) || "The GitHub request failed.",
      code: payload?.code || "",
    }
  }
  return { ok: true, data: payload }
}

export async function fetchProjectGitHubConnection(projectId) {
  if (!supabase) return { row: null, status: "error", message: "Supabase is not connected." }
  const { data, error } = await supabase
    .from("project_github_connections")
    .select(CONNECTION_COLUMNS)
    .eq("project_id", projectId)
    .maybeSingle()
  if (error) return { row: null, status: "error", message: "The GitHub connection could not be loaded." }
  return { row: data, status: "ready", message: "" }
}

export async function fetchProjectGitHubActivity(projectId) {
  if (!supabase) return { rows: [], status: "error", message: "Supabase is not connected." }
  const { data, error } = await supabase
    .from("project_github_activity")
    .select(ACTIVITY_COLUMNS)
    .eq("project_id", projectId)
    .order("activity_at", { ascending: false })
  if (error) return { rows: [], status: "error", message: "GitHub activity could not be loaded." }
  return { rows: data || [], status: "ready", message: "" }
}

export async function fetchPublishedGitHubActivity(projectId) {
  if (!supabase) return { rows: [], status: "error", message: "Supabase is not connected." }
  const { data, error } = await supabase
    .from("project_github_activity")
    .select("id, project_id, activity_type, title, activity_at, client_summary, pull_request_state")
    .eq("project_id", projectId)
    .eq("client_visible", true)
    .order("activity_at", { ascending: false })
  if (error) return { rows: [], status: "error", message: "Published development activity could not be loaded." }
  return { rows: data || [], status: "ready", message: "" }
}

export async function connectProjectRepository(projectId, repository) {
  const identity = parseGitHubRepositoryIdentity(repository)
  if (!identity.ok) return { ok: false, message: identity.message }
  return invokeGitHub({ action: "connect", projectId: Number(projectId), repository: identity.htmlUrl })
}

export async function verifyProjectRepository(projectId, repository) {
  const identity = parseGitHubRepositoryIdentity(repository)
  if (!identity.ok) return { ok: false, message: identity.message }
  return invokeGitHub({ action: "verify", projectId: Number(projectId), repository: identity.htmlUrl })
}

export async function disconnectProjectRepository(projectId) {
  return invokeGitHub({ action: "disconnect", projectId: Number(projectId) })
}

export async function syncProjectRepository(projectId) {
  return invokeGitHub({ action: "sync", projectId: Number(projectId) })
}

export async function publishGitHubActivity(activityId, summary) {
  if (!supabase) return { ok: false, message: "Supabase is not connected." }
  const { error } = await supabase.rpc("github_publish_activity", {
    p_activity_id: activityId,
    p_client_summary: summary || "",
  })
  if (error) return { ok: false, message: "The activity could not be published." }
  return { ok: true }
}

export async function unpublishGitHubActivity(activityId) {
  if (!supabase) return { ok: false, message: "Supabase is not connected." }
  const { error } = await supabase.rpc("github_unpublish_activity", { p_activity_id: activityId })
  if (error) return { ok: false, message: "The activity could not be unpublished." }
  return { ok: true }
}

export function githubSyncLabel(status) {
  if (status === "synchronizing") return "Synchronizing"
  if (status === "succeeded") return "Successful"
  if (status === "failed") return "Failed"
  if (status === "rate_limited") return "Rate limited"
  if (status === "authorization_required") return "Authorization required"
  if (status === "disconnected") return "Disconnected"
  return "Idle"
}
