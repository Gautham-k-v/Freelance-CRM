import { loadAllSelect } from "./crmAccess.js"
import { fetchDevelopers, fetchProjectTeam } from "./developersApi.js"
import { supabase } from "./supabase.js"
import { TASK_STATUSES, taskPayload } from "./taskValidation.js"

const TASK_COLUMNS = "id, title, description, project_id, assignee_user_id, status, priority, due_date, created_at, updated_at"

export function emptyTaskCount() {
  return { total: 0, todo: 0, in_progress: 0, review: 0, completed: 0, blocked: 0 }
}

export async function fetchTaskCounts() {
  if (!supabase) return { connected: false, counts: {}, message: "Supabase is not connected." }
  const { data, error } = await supabase.from("tasks").select("assignee_user_id, status").limit(1000)
  if (error) return { connected: false, counts: {}, message: taskCountProblem(error) }
  const counts = {}
  for (const row of data ?? []) {
    if (!row.assignee_user_id) continue
    const bucket = counts[row.assignee_user_id] || emptyTaskCount()
    addTaskStatus(bucket, row.status)
    counts[row.assignee_user_id] = bucket
  }
  return { connected: true, counts, message: "" }
}

export async function fetchAssigneeTaskCount(userId) {
  if (!supabase) return { connected: false, count: emptyTaskCount(), message: "Supabase is not connected." }
  if (!userId) return { connected: true, count: emptyTaskCount(), message: "" }
  const { data, error } = await supabase.from("tasks").select("status").eq("assignee_user_id", userId).limit(1000)
  if (error) return { connected: false, count: emptyTaskCount(), message: taskCountProblem(error) }
  const count = emptyTaskCount()
  for (const row of data ?? []) addTaskStatus(count, row.status)
  return { connected: true, count, message: "" }
}

export async function fetchMyTasks() {
  if (!supabase) return { rows: [], status: "error", message: "Supabase is not connected." }
  const userId = await currentUserId()
  if (!userId) return { rows: [], status: "error", message: "Your account could not be confirmed." }
  const loaded = await loadAllSelect("tasks", TASK_COLUMNS)
  if (loaded.status !== "ready") {
    if (!loaded.error) return { rows: [], status: "error", message: loaded.message || "Supabase is not connected." }
    if (loaded.error?.code === "42501") return { rows: [], status: "error", message: "This account cannot read its assigned tasks yet." }
    return { rows: [], ...taskLoadProblem(loaded.error) }
  }
  return attachTaskPeople(loaded.rows.filter((row) => row.assignee_user_id === userId))
}

export async function updateDeveloperTaskStatus(taskId, status) {
  if (!supabase) return { ok: false, message: "Supabase is not connected." }
  if (!taskId || !TASK_STATUSES.some(([value]) => value === status)) {
    return { ok: false, message: "Choose a valid status." }
  }
  const userId = await currentUserId()
  if (!userId) return { ok: false, message: "Your account could not be confirmed." }
  const { data, error } = await supabase
    .from("tasks")
    .update({ status })
    .eq("id", taskId)
    .eq("assignee_user_id", userId)
    .select("id")
  if (error) return { ok: false, message: statusUpdateProblem(error) }
  if (!data?.length) return { ok: false, message: "This task is not assigned to your account." }
  return { ok: true, id: data[0].id }
}

export async function fetchTasks() {
  if (!supabase) return { rows: [], status: "error", message: "Supabase is not connected." }
  const loaded = await loadAllSelect("tasks", TASK_COLUMNS)
  if (loaded.status !== "ready") {
    if (!loaded.error) return { rows: [], status: "error", message: loaded.message || "Supabase is not connected." }
    return { rows: [], ...taskLoadProblem(loaded.error) }
  }
  return attachTaskPeople(loaded.rows)
}

export async function fetchTasksForProject(projectId) {
  if (!supabase || projectId == null) return { rows: [], status: "error", message: "Supabase is not connected." }
  const loaded = await loadAllSelect("tasks", TASK_COLUMNS)
  if (loaded.status !== "ready") {
    if (!loaded.error) return { rows: [], status: "error", message: loaded.message || "Supabase is not connected." }
    return { rows: [], ...taskLoadProblem(loaded.error) }
  }
  return attachTaskPeople(loaded.rows.filter((row) => String(row.project_id) === String(projectId)))
}

export async function fetchProjectTaskChoices(project) {
  const projectOption = { id: project.id, name: project.name || `Project ${project.id}` }
  const team = await fetchProjectTeam(project.id)
  if (!team.connected) {
    return {
      projects: [projectOption],
      developers: [],
      lockProject: true,
      message: "The project team could not be loaded. You can still save this task as unassigned.",
    }
  }
  const developers = team.rows
    .filter((row) => row.user_id)
    .map((row) => ({ user_id: row.user_id, profile: row.profile || null }))
  return {
    projects: [projectOption],
    developers,
    lockProject: true,
    message: developers.length === 0 ? "No developers are assigned to this project yet." : "",
  }
}

export async function fetchTaskChoices() {
  if (!supabase) return { projects: [], developers: [], message: "Supabase is not connected." }
  const [projects, developers] = await Promise.all([
    supabase.from("projects").select("id, name").order("name").limit(200),
    fetchDevelopers(),
  ])
  const message = choiceProblem(projects.error) || (developers.status === "ready" ? "" : developers.message)
  return {
    projects: projects.data ?? [],
    developers: (developers.rows ?? []).filter((row) => row.user_id),
    message,
  }
}

export async function createTask(form) {
  if (!supabase) return { ok: false, message: "Supabase is not connected." }
  const { data, error } = await supabase.from("tasks").insert(taskPayload(form)).select("id").single()
  if (error) return { ok: false, message: saveProblem(error) }
  return { ok: true, id: data.id }
}

export async function updateTask(taskId, form) {
  if (!supabase) return { ok: false, message: "Supabase is not connected." }
  const { data, error } = await supabase.from("tasks").update(taskPayload(form)).eq("id", taskId).select("id")
  if (error) return { ok: false, message: saveProblem(error) }
  if (!data?.length) return { ok: false, message: "The task could not be updated." }
  return { ok: true, id: data[0].id }
}

export async function deleteTask(taskId) {
  if (!supabase) return { ok: false, message: "Supabase is not connected." }
  const { data, error } = await supabase.from("tasks").delete().eq("id", taskId).select("id")
  if (error) return { ok: false, message: deleteProblem(error) }
  if (!data?.length) return { ok: false, message: "The task could not be deleted." }
  return { ok: true, id: data[0].id }
}

async function attachTaskPeople(rows) {
  const projectIds = [...new Set(rows.map((row) => row.project_id).filter((id) => id != null))]
  const userIds = [...new Set(rows.map((row) => row.assignee_user_id).filter(Boolean))]
  const [projects, profiles] = await Promise.all([
    projectIds.length ? supabase.from("projects").select("id, name").in("id", projectIds) : Promise.resolve({ data: [], error: null }),
    userIds.length ? supabase.rpc("profile_peer_names", { target_ids: userIds }) : Promise.resolve({ data: [], error: null }),
  ])
  const projectMap = new Map((projects.data ?? []).map((project) => [project.id, project]))
  const profileMap = new Map((profiles.data ?? []).map((profile) => [profile.id, profile]))
  return {
    rows: rows.map((row) => ({
      ...row,
      project: projectMap.get(row.project_id) || null,
      assignee: row.assignee_user_id ? profileMap.get(row.assignee_user_id) || null : null,
    })),
    status: "ready",
    message: projects.error || profiles.error ? "Some project or developer names could not be loaded." : "",
  }
}

async function currentUserId() {
  const { data, error } = await supabase.auth.getUser()
  if (error || !data?.user?.id) return ""
  return data.user.id
}

function addTaskStatus(bucket, status) {
  bucket.total += 1
  if (Object.prototype.hasOwnProperty.call(bucket, status)) bucket[status] += 1
}

function taskCountProblem(error) {
  const text = `${error.code || ""} ${error.message || ""}`
  if (error.code === "PGRST205" || error.code === "42P01" || /could not find/i.test(text)) {
    return "Tasks are not set up yet. Run supabase/tasks_management.sql in the Supabase SQL Editor."
  }
  if (error.code === "42501") return "This admin account cannot read task counts yet."
  return "Task counts could not be loaded."
}

function statusUpdateProblem(error) {
  const text = `${error.code || ""} ${error.message || ""}`
  if (error.code === "23514") return "Choose a valid status."
  if (error.code === "42501" || /only the task status/i.test(text)) {
    return "This status could not be saved. You can update the status of your own tasks."
  }
  return "The status could not be saved."
}

function taskLoadProblem(error) {
  const text = `${error.code || ""} ${error.message || ""}`
  if (error.code === "PGRST205" || error.code === "42P01" || /could not find/i.test(text)) {
    return { status: "missing", message: "Tasks are not set up yet. Run supabase/tasks_management.sql in the Supabase SQL Editor." }
  }
  if (error.code === "42501") return { status: "error", message: "This admin account cannot read tasks yet." }
  return { status: "error", message: "The task list could not be loaded." }
}

function choiceProblem(error) {
  if (!error) return ""
  if (error.code === "42501") return "This admin account cannot read projects yet."
  return "The project list could not be loaded."
}

function saveProblem(error) {
  const text = `${error.code || ""} ${error.message || ""}`
  if (error.code === "23514" && /title/i.test(text)) return "Title must be 1 to 160 characters."
  if (error.code === "23514" && /description/i.test(text)) return "Description must be 2,000 characters or fewer."
  if (error.code === "23514" && /status/i.test(text)) return "Choose a valid status."
  if (error.code === "23514" && /priority/i.test(text)) return "Choose a valid priority."
  if (error.code === "23514") return "One of the task values is not allowed."
  if (error.code === "23503") return "The project or developer no longer matches a stored record."
  if (error.code === "42501") return "This admin account cannot save tasks."
  if (/only the task status/i.test(text)) return "Only an admin can change task details."
  return "The task could not be saved."
}

function deleteProblem(error) {
  if (error.code === "42501") return "This admin account cannot delete tasks."
  return "The task could not be deleted."
}
