import { accountStatusError, applyAccountStatus, storedAccountStatus } from "./accountStatus.js"
import { revokeProjectAccess } from "./projectAccess.js"
import { PROJECT_PORTAL_COLUMNS } from "./projectColumns.js"
import { isCompleteStatus, projectName, projectStatus } from "./projectFields.js"
import { supabase } from "./supabase.js"

const DEVELOPER_COLUMNS = `
  id, user_id, employee_code, designation, department, employment_type, skills, experience,
  date_joined, pay_rate, pay_type, notes, created_at, updated_at,
  profile:profiles!employees_user_id_fkey (id, full_name, email, phone, status, avatar_url, created_at, account_origin)
`

export async function fetchDevelopers() {
  if (!supabase) return { rows: [], status: "error", message: "Supabase is not connected." }
  const { data, error } = await supabase.from("employees").select(DEVELOPER_COLUMNS).order("created_at", { ascending: false }).limit(200)
  const problem = developerLoadProblem(error)
  if (problem) return { rows: [], ...problem }
  return { rows: data ?? [], status: "ready", message: "" }
}

export async function fetchDeveloper(developerId) {
  if (!supabase) return { row: null, status: "error" }
  const { data, error } = await supabase.from("employees").select(DEVELOPER_COLUMNS).eq("id", developerId).maybeSingle()
  if (error) return { row: null, status: "error" }
  if (!data) return { row: null, status: "missing" }
  return { row: data, status: "ready" }
}

export async function fetchDeveloperStats() {
  const list = await fetchDevelopers()
  if (list.status !== "ready") return { status: list.status, total: null, active: null, inactive: null, assigned: null }
  const assignments = await fetchAssignmentCounts()
  const assignedIds = new Set(Object.keys(assignments.counts))
  let active = 0
  let inactive = 0
  let assigned = 0
  for (const row of list.rows) {
    if (row.profile?.status === "inactive") inactive += 1
    else if (row.profile?.status === "active") active += 1
    if (assignments.connected && assignedIds.has(row.user_id)) assigned += 1
  }
  return {
    status: "ready",
    total: list.rows.length,
    active,
    inactive,
    assigned: assignments.connected ? assigned : null,
  }
}

export async function createDeveloperAccount(form) {
  return callDeveloperFunction({
    action: "create",
    fullName: form.fullName.trim(),
    email: form.email.trim(),
    phone: form.phone.trim(),
    avatarUrl: form.avatarUrl.trim(),
    designation: form.designation.trim(),
    department: form.department.trim(),
    employmentType: form.employmentType,
    skills: form.skills.trim(),
    experience: form.experience.trim(),
    dateJoined: form.dateJoined,
    payRate: form.payRate.trim(),
    payType: form.payType,
    notes: form.notes.trim(),
  })
}

export async function updateDeveloperEmail(userId, email) {
  return callDeveloperFunction({ action: "update-email", userId, email: email.trim() })
}

export async function resendDeveloperInvite(userId) {
  return callDeveloperFunction({ action: "resend", userId })
}

export async function saveDeveloperDetails(developer, form) {
  if (!supabase) return "Supabase is not connected."
  const profileFields = {
    full_name: form.fullName.trim(),
    phone: form.phone.trim() || null,
    avatar_url: form.avatarUrl.trim() || null,
  }
  const nextStatus = storedAccountStatus(developer.profile?.status, form.status)
  const profileUpdate = await supabase.from("profiles").update(profileFields).eq("id", developer.user_id)
  if (profileUpdate.error) return accountStatusError(profileUpdate.error) || "The profile could not be saved."
  if (nextStatus) {
    const statusMessage = await applyAccountStatus(developer.user_id, developer.profile?.status, nextStatus)
    if (statusMessage) return statusMessage
  }

  const employeeUpdate = await supabase
    .from("employees")
    .update({
      designation: form.designation.trim() || null,
      department: form.department.trim() || null,
      employment_type: form.employmentType || null,
      skills: form.skills.trim() || null,
      experience: form.experience.trim() || null,
      date_joined: form.dateJoined || null,
      pay_rate: form.payRate.trim() ? Number(form.payRate) : null,
      pay_type: form.payType || null,
      notes: form.notes.trim() || null,
    })
    .eq("id", developer.id)
  if (employeeUpdate.error) return "The employee details could not be saved."

  if (form.email.trim().toLowerCase() !== String(developer.profile?.email || "").toLowerCase()) {
    const emailResult = await updateDeveloperEmail(developer.user_id, form.email)
    if (!emailResult.ok) return emailResult.message
  }
  return ""
}

export async function setDeveloperStatus(userId, nextStatus, currentStatus, reason) {
  return applyAccountStatus(userId, currentStatus, nextStatus, reason)
}

export async function fetchAssignmentCounts() {
  if (!supabase) return { connected: false, counts: {} }
  const { data, error } = await supabase.from("project_assignments").select("user_id")
  if (error) return { connected: false, counts: {} }
  const counts = {}
  for (const row of data ?? []) {
    if (!row.user_id) continue
    counts[row.user_id] = (counts[row.user_id] || 0) + 1
  }
  return { connected: true, counts }
}

export async function fetchDeveloperAssignments(userId) {
  if (!supabase) return { connected: false, rows: [] }
  const { data, error } = await supabase
    .from("project_assignments")
    .select("id, project_id, project_role, responsibility, assigned_at")
    .eq("user_id", userId)
    .order("assigned_at", { ascending: false })
  if (error) return { connected: false, rows: [] }
  const ids = [...new Set((data ?? []).map((row) => row.project_id).filter((id) => id != null))]
  let projects = []
  if (ids.length) {
    const projectResult = await supabase.from("projects").select(PROJECT_PORTAL_COLUMNS).in("id", ids)
    projects = projectResult.error ? [] : projectResult.data ?? []
  }
  const byId = new Map(projects.map((project) => [String(project.id), project]))
  return {
    connected: true,
    rows: (data ?? []).map((row) => ({ ...row, project: byId.get(String(row.project_id)) || null })),
  }
}

export async function fetchAssignableProjects() {
  if (!supabase) return []
  const { data, error } = await supabase.from("projects").select(PROJECT_PORTAL_COLUMNS).limit(200)
  if (error) return []
  return data ?? []
}

export async function assignDeveloperToProject(userId, projectId, projectRole, responsibility) {
  if (!supabase) return "Supabase is not connected."
  const { error } = await supabase.from("project_assignments").insert({
    user_id: userId,
    project_id: projectId,
    project_role: projectRole || null,
    responsibility: responsibility.trim() || null,
  })
  if (error) {
    if (/duplicate|unique/i.test(error.message || "")) return "This employee is already assigned to that project."
    if (/PGRST205|42P01|could not find/i.test(`${error.code || ""} ${error.message || ""}`)) {
      return "Project assignments are not set up yet. Run supabase/developer_management.sql."
    }
    return "The assignment could not be saved."
  }
  return ""
}

export async function removeDeveloperAssignment(assignmentId) {
  if (!supabase) return "Supabase is not connected."
  const existing = await supabase
    .from("project_assignments")
    .select("id, project_id, user_id")
    .eq("id", assignmentId)
    .maybeSingle()
  if (existing.error || !existing.data?.project_id || !existing.data?.user_id) {
    return "The assignment could not be removed."
  }

  const revoked = await revokeProjectAccess(existing.data.project_id, existing.data.user_id, true)
  if (!revoked.ok) return "The assignment could not be removed."
  return ""
}

export async function fetchProjectTeam(projectId) {
  if (!supabase || projectId == null) return { connected: false, rows: [] }
  const { data, error } = await supabase
    .from("project_assignments")
    .select("id, project_id, user_id, project_role, responsibility, assigned_at")
    .eq("project_id", projectId)
    .order("assigned_at", { ascending: false })
  if (error) return { connected: false, rows: [] }
  const ids = [...new Set((data ?? []).map((row) => row.user_id).filter(Boolean))]
  const employees = ids.length ? await supabase.from("employees").select(DEVELOPER_COLUMNS).in("user_id", ids) : { data: [] }
  const byUser = new Map((employees.data ?? []).map((row) => [row.user_id, row]))
  const missing = ids.filter((id) => !byUser.has(id))
  const profiles = missing.length
    ? await supabase.rpc("profile_peer_names", { target_ids: missing })
    : { data: [] }
  const profileById = new Map((profiles.data ?? []).map((row) => [row.id, row]))
  return {
    connected: true,
    rows: (data ?? []).map((row) => ({
      ...row,
      employee: byUser.get(row.user_id) || null,
      profile: byUser.get(row.user_id)?.profile || profileById.get(row.user_id) || null,
    })),
  }
}

export async function assignDevelopersToProject(projectId, userIds, projectRole, responsibility) {
  if (!supabase) return "Supabase is not connected."
  const ids = [...new Set(userIds.filter(Boolean))]
  if (!ids.length) return "Choose at least one developer."
  const { error } = await supabase.from("project_assignments").insert(
    ids.map((userId) => ({
      user_id: userId,
      project_id: projectId,
      project_role: projectRole || null,
      responsibility: responsibility.trim() || null,
    })),
  )
  if (error) {
    if (/duplicate|unique/i.test(error.message || "")) return "One of these developers is already assigned to this project."
    if (/PGRST205|42P01|could not find/i.test(`${error.code || ""} ${error.message || ""}`)) {
      return "Project assignments are not set up yet. Run supabase/developer_management.sql."
    }
    return "The assignment could not be saved."
  }
  return ""
}

export async function fetchEmployeeTasks(userId) {
  if (!supabase) return { connected: false, rows: [] }
  const { data, error } = await supabase.from("tasks").select("*").limit(200)
  if (error) return { connected: false, rows: [] }
  const rows = (data ?? []).filter((row) => String(taskAssignee(row) || "") === String(userId))
  return { connected: true, rows }
}

export async function fetchSalaryPayments(userId) {
  if (!supabase) return { connected: false, rows: [] }
  const byEmployee = await supabase.from("payments").select("*").eq("employee_user_id", userId)
  if (!byEmployee.error) return { connected: true, rows: byEmployee.data ?? [] }
  const byDeveloper = await supabase.from("payments").select("*").eq("developer_user_id", userId)
  if (!byDeveloper.error) return { connected: true, rows: byDeveloper.data ?? [] }
  return { connected: false, rows: [] }
}

export function taskGroups(rows) {
  const today = new Date().toISOString().slice(0, 10)
  const completed = []
  const overdue = []
  const pending = []
  for (const row of rows) {
    const status = String(row.status || row.state || "")
    if (isCompleteStatus(status) || /done/i.test(status)) {
      completed.push(row)
      continue
    }
    const due = row.due_date || row.deadline || row.due_on
    if (due && String(due).slice(0, 10) < today) overdue.push(row)
    else pending.push(row)
  }
  return { completed, overdue, pending }
}

function taskAssignee(row) {
  return row.assignee_user_id || row.assignee_id || row.assigned_to || row.developer_user_id || row.employee_id || null
}

function developerLoadProblem(error) {
  if (!error) return null
  const text = `${error.code || ""} ${error.message || ""}`
  if (/PGRST204|PGRST205|PGRST200|42P01|42703|could not find|relationship|column/i.test(text)) {
    return { status: "missing", message: "Run supabase/developer_management.sql in the Supabase SQL Editor, then reload this page." }
  }
  if (error.code === "42501") {
    return { status: "error", message: "This admin account cannot read employees yet. Run supabase/developer_management.sql, then reload." }
  }
  return { status: "error", message: "The employee list could not be loaded." }
}

async function callDeveloperFunction(body) {
  if (!supabase) return { ok: false, message: "Supabase is not connected." }
  const { data, error } = await supabase.functions.invoke("create-developer", { body })
  if (!error && !data?.error) return { ok: true, message: "" }
  let message = data?.error || ""
  if (!message && error?.context?.json) {
    try {
      const payload = await error.context.json()
      message = payload?.error || ""
    } catch {
      message = ""
    }
  }
  if (!message || /failed to send|functionsrelay|404|not found/i.test(`${message} ${error?.message || ""}`)) {
    message = "The create-developer function is not deployed yet. No login or employee row was saved. Deploy supabase/functions/create-developer, then try again."
  }
  return { ok: false, message }
}

export function projectLabel(project, projectId) {
  if (!project) return `Project ${projectId}`
  return projectName(project)
}

export function completedAssignmentCount(rows) {
  return rows.filter((row) => row.project && isCompleteStatus(projectStatus(row.project))).length
}
