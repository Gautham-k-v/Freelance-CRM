export const PROJECT_STATUSES = [
  ["pending", "Pending"],
  ["in_progress", "In progress"],
  ["completed", "Completed"],
  ["on_hold", "On hold"],
]

export function emptyProjectForm() {
  return {
    name: "",
    leadId: "",
    budget: "",
    description: "",
    status: "pending",
    startDate: "",
    deadline: "",
    clientUserId: "",
    employerUserId: "",
    scope: "",
    progress: "",
  }
}

export function formFromProject(project) {
  return {
    name: project?.name || "",
    leadId: project?.lead_id == null ? "" : String(project.lead_id),
    budget: project?.budget == null ? "" : String(project.budget),
    description: project?.description || "",
    status: project?.status || "pending",
    startDate: dateInput(project?.start_date),
    deadline: dateInput(project?.deadline),
    clientUserId: project?.client_user_id || "",
    employerUserId: project?.employer_user_id || "",
    scope: project?.scope || "",
    progress: project?.progress == null ? "" : String(project.progress),
  }
}

export function validateProjectForm(form, choices) {
  const errors = {}
  if (!String(form.name || "").trim()) errors.name = "Project name is required."
  if (!form.leadId) errors.leadId = "Project lead is required."
  else if (!choices.leads.some((lead) => String(lead.id) === String(form.leadId))) errors.leadId = "Choose a lead from the list."

  const budget = Number(String(form.budget ?? "").trim())
  if (String(form.budget ?? "").trim() === "" || !Number.isFinite(budget) || budget < 0) {
    errors.budget = "Budget is required and must be a valid number that is zero or greater."
  }

  const progressText = String(form.progress ?? "").trim()
  if (progressText) {
    const progress = Number(progressText)
    if (!Number.isInteger(progress) || progress < 0 || progress > 100) errors.progress = "Progress must be a whole number from 0 to 100."
  }

  if (form.startDate && form.deadline && form.deadline < form.startDate) {
    errors.deadline = "Deadline cannot be earlier than the start date."
  }

  if (form.clientUserId && !choices.clients.some((client) => client.user_id === form.clientUserId)) {
    errors.clientUserId = "Choose a client from the list."
  }
  if (form.employerUserId && !choices.employers.some((employer) => employer.user_id === form.employerUserId)) {
    errors.employerUserId = "Choose an employer from the list."
  }
  return errors
}

export function projectPayload(form) {
  const progressText = String(form.progress ?? "").trim()
  return {
    name: String(form.name || "").trim(),
    lead_id: Number(form.leadId),
    budget: Number(String(form.budget).trim()),
    description: String(form.description || "").trim() || null,
    status: String(form.status || "pending").trim() || "pending",
    start_date: form.startDate || null,
    deadline: form.deadline || null,
    client_user_id: form.clientUserId || null,
    employer_user_id: form.employerUserId || null,
    scope: String(form.scope || "").trim() || null,
    progress: progressText ? Number(progressText) : null,
  }
}

export function leadLabel(lead) {
  return [lead?.name, lead?.company_name].filter(Boolean).join(" · ") || `Lead ${lead?.id}`
}

export function accountLabel(row) {
  const profile = row?.profile || {}
  const name = profile.full_name || row?.company_name || "Unnamed account"
  const details = [profile.email, profile.full_name && row?.company_name ? row.company_name : ""].filter(Boolean)
  return details.length ? `${name} · ${details.join(" · ")}` : name
}

function dateInput(value) {
  if (!value) return ""
  return String(value).slice(0, 10)
}
