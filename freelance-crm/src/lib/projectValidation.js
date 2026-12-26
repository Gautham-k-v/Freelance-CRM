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
  }
}

export function normalizeAssociationId(value) {
  if (value == null) return null
  const text = String(value).trim()
  return text === "" ? null : text
}

export function editorAssociationSnapshot(project) {
  if (!project || project.id == null || project.id === "") return null
  return {
    projectId: project.id,
    clientUserId: normalizeAssociationId(project.client_user_id),
    employerUserId: normalizeAssociationId(project.employer_user_id),
  }
}

export function clientSaveIntent(originalClient, finalClient) {
  const original = normalizeAssociationId(originalClient)
  const next = normalizeAssociationId(finalClient)
  if (original === next) {
    return { intent: "unchanged", expected: original, target: null }
  }
  if (original == null) {
    return { intent: "assign", expected: null, target: next }
  }
  if (next == null) {
    return { intent: "clear", expected: original, target: null }
  }
  return { intent: "replace", expected: original, target: next }
}

export function employerSaveIntent(originalEmployer, finalEmployer) {
  const original = normalizeAssociationId(originalEmployer)
  const next = normalizeAssociationId(finalEmployer)
  if (original === next) {
    return { intent: "unchanged", expected: original, target: null }
  }
  return { intent: "set", expected: original, target: next }
}

export function atomicSaveArguments(projectId, form, snapshot) {
  const payload = projectPayload(form)
  const client = clientSaveIntent(snapshot?.clientUserId, form?.clientUserId)
  const employer = employerSaveIntent(snapshot?.employerUserId, form?.employerUserId)
  return {
    target_project_id: String(projectId),
    expected_client_id: client.expected,
    client_intent: client.intent,
    target_client_id: client.target,
    expected_employer_id: employer.expected,
    employer_intent: employer.intent,
    target_employer_id: employer.target,
    project_name: payload.name,
    project_lead_id: payload.lead_id,
    project_budget: payload.budget,
    project_description: payload.description,
    project_status: payload.status,
    project_start_date: payload.start_date,
    project_deadline: payload.deadline,
    project_scope: payload.scope,
  }
}

export function suggestedLeadClientId(lead) {
  return lead?.client_user_id || ""
}

export function projectClientDecision({ mode, originalClientUserId, originalLeadId, form, lead }) {
  const selectedClient = normalizeAssociationId(form?.clientUserId)
  const suggestedClient = normalizeAssociationId(suggestedLeadClientId(lead))
  const originalClient = normalizeAssociationId(originalClientUserId)
  const selectedLeadId = form?.leadId == null || form.leadId === "" ? null : String(form.leadId)
  const previousLeadId = originalLeadId == null || originalLeadId === "" ? null : String(originalLeadId)
  const leadChanged = mode === "edit" && selectedLeadId !== previousLeadId
  const clientChanged = selectedClient !== originalClient
  const introducesMismatch = Boolean(suggestedClient) && selectedClient !== suggestedClient
  const previouslyMismatched = Boolean(suggestedClient) && originalClient !== suggestedClient && !leadChanged
  const newlyIntroducedMismatch = introducesMismatch && (mode === "create" || clientChanged || leadChanged) && !previouslyMismatched

  if (mode === "create" && selectedClient) {
    return {
      needsConfirmation: true,
      kind: selectedClient === suggestedClient ? "link_suggested" : "link_selected",
      suggestedClient,
      selectedClient,
    }
  }

  if (newlyIntroducedMismatch) {
    return {
      needsConfirmation: true,
      kind: "mismatch",
      suggestedClient,
      selectedClient,
    }
  }

  if (mode === "edit" && clientChanged && selectedClient) {
    return {
      needsConfirmation: true,
      kind: "reassign",
      suggestedClient,
      selectedClient,
    }
  }

  return {
    needsConfirmation: false,
    kind: selectedClient ? "unchanged_or_allowed" : "unlinked",
    suggestedClient,
    selectedClient,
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
