import { supabase } from "./supabase.js"
import { atomicSaveArguments, projectPayload } from "./projectValidation.js"

export async function fetchAdminProjects(limit = null) {
  if (!supabase) return { rows: [], status: "unavailable", code: "" }
  const { data, error } = await supabase.rpc("admin_read_projects")
  if (error) return { rows: [], status: "unavailable", code: error.code || "" }
  const rows = data ?? []
  return { rows: limit == null ? rows : rows.slice(0, limit), count: rows.length, status: "ready", code: "" }
}

export async function fetchAdminProject(projectId) {
  if (!supabase) return { row: null, status: "unavailable" }
  const id = Number(projectId)
  if (!Number.isInteger(id)) return { row: null, status: "missing" }
  const { data, error } = await supabase.rpc("admin_read_projects", { target_id: id })
  if (error) return { row: null, status: "unavailable" }
  return { row: data?.[0] ?? null, status: data?.[0] ? "ready" : "missing" }
}

const CLIENT_COLUMNS = `
  id, user_id, company_name,
  profile:profiles!clients_user_id_fkey (id, full_name, email)
`

const EMPLOYER_COLUMNS = `
  id, user_id, company_name,
  profile:profiles!employers_user_id_fkey (id, full_name, email)
`

const LEAD_CHOICE_LIMIT = 1000
const LEAD_CHOICE_COLUMNS = "id, name, company_name, email, client_user_id"

export async function fetchProjectChoices(selectedLeadId) {
  if (!supabase) return { leads: [], clients: [], employers: [], message: "Supabase is not connected.", leadListTruncated: false }
  const [leads, clients, employers] = await Promise.all([
    supabase.from("leads").select(LEAD_CHOICE_COLUMNS).order("name").limit(LEAD_CHOICE_LIMIT),
    supabase.from("clients").select(CLIENT_COLUMNS).order("created_at", { ascending: false }).limit(200),
    supabase.from("employers").select(EMPLOYER_COLUMNS).order("created_at", { ascending: false }).limit(200),
  ])
  let message = choiceProblem(leads.error) || choiceProblem(clients.error) || choiceProblem(employers.error) || ""
  let leadRows = leads.data ?? []
  const leadListTruncated = !leads.error && leadRows.length >= LEAD_CHOICE_LIMIT
  const selectedId = selectedLeadId == null || selectedLeadId === "" ? null : Number(selectedLeadId)
  if (Number.isInteger(selectedId) && !leadRows.some((lead) => Number(lead.id) === selectedId)) {
    const extra = await supabase.from("leads").select(LEAD_CHOICE_COLUMNS).eq("id", selectedId).maybeSingle()
    if (extra.data) leadRows = [...leadRows, extra.data]
  }
  let clientRows = (clients.data ?? []).filter((row) => row.user_id)
  const linkedIds = [...new Set(leadRows.map((lead) => lead.client_user_id).filter(Boolean))]
  const missingIds = linkedIds.filter((id) => !clientRows.some((client) => client.user_id === id))
  if (!clients.error && missingIds.length) {
    const extraClients = await supabase.from("clients").select(CLIENT_COLUMNS).in("user_id", missingIds)
    if (extraClients.error) message = message || choiceProblem(extraClients.error)
    else clientRows = [...clientRows, ...(extraClients.data ?? []).filter((row) => row.user_id)]
  }
  return {
    leads: leadRows,
    clients: clientRows,
    employers: (employers.data ?? []).filter((row) => row.user_id),
    message,
    leadListTruncated,
  }
}

export async function fetchLeadLabel(leadId) {
  if (!supabase || leadId == null) return ""
  const { data } = await supabase.from("leads").select("id, name, company_name").eq("id", leadId).maybeSingle()
  if (!data) return ""
  return [data.name, data.company_name].filter(Boolean).join(" · ")
}

export async function createProject(form) {
  if (!supabase) return { ok: false, message: "Supabase is not connected." }
  const payload = projectPayload(form)
  const { data, error } = await supabase.rpc("create_project_atomic", {
    project_name: payload.name,
    project_lead_id: payload.lead_id,
    project_budget: payload.budget,
    project_description: payload.description,
    project_status: payload.status,
    project_start_date: payload.start_date,
    project_deadline: payload.deadline,
    project_scope: payload.scope,
    target_client_id: payload.client_user_id,
    target_employer_id: payload.employer_user_id,
  })
  if (error) return { ok: false, message: createProblem(error) }
  const createdId = Number(data)
  if (!Number.isInteger(createdId)) return { ok: false, message: "The project could not be saved." }
  return { ok: true, id: createdId, message: "" }
}

export async function updateProject(projectId, form, snapshot) {
  if (!supabase) return { ok: false, message: "Supabase is not connected." }
  if (!snapshot || snapshot.projectId == null || String(snapshot.projectId) !== String(projectId)) {
    return { ok: false, message: "The project editor snapshot is missing. Refresh the project and try again." }
  }

  const rpcArguments = atomicSaveArguments(projectId, form, snapshot)
  const { data, error } = await supabase.rpc("save_project_atomic", rpcArguments)
  if (error) return { ok: false, message: atomicSaveProblem(error) }
  const savedId = Number(data)
  if (!Number.isInteger(savedId)) return { ok: false, message: "The project could not be updated." }
  return { ok: true, id: savedId, message: "" }
}

function choiceProblem(error) {
  if (!error) return ""
  if (error.code === "42501") return "This admin account cannot read one of the project lists yet."
  return "The lead, client, or employer list could not be loaded."
}

function saveProblem(error) {
  const text = `${error.code || ""} ${error.message || ""}`
  if (error.code === "23503") return "The lead, client, or employer no longer matches a stored record."
  if (error.code === "23514" || /progress/i.test(text)) return "Progress must be a whole number from 0 to 100."
  if (error.code === "42501") return "This admin account cannot save projects."
  return "The project could not be saved."
}

function createProblem(error) {
  const message = String(error?.message || "")
  if (/could not find the function|schema cache/i.test(message)) {
    return "Atomic project creation is not installed yet."
  }
  if (/active admin|sign in before creating/i.test(message)) return "This admin account cannot save projects."
  if (/Choose a client account|active client|client association/i.test(message)) {
    return "The selected client cannot be linked to this project."
  }
  if (/employer account/i.test(message)) return message
  return atomicSaveProblem(error)
}

function atomicSaveProblem(error) {
  const code = String(error?.code || "")
  const message = String(error?.message || "")
  const text = `${code} ${message}`

  if (
    code === "PGRST202"
    || code === "42883"
    || /could not find the function/i.test(message)
    || (/save_project_atomic/i.test(message) && /does not exist|not find|schema cache/i.test(message))
  ) {
    return "The required atomic project save database function is unavailable."
  }
  if (code === "40P01" || code === "40001" || /deadlock detected|could not serialize/i.test(text)) {
    return "The project could not be saved because of a concurrent operation. Refresh the project and retry manually."
  }
  if (/client association has changed/i.test(message)) {
    return "Another operation changed the project's client association. Preserve any important unsaved changes, close the editor, reload the project page, and reopen the editor before retrying."
  }
  if (/employer association has changed/i.test(message)) {
    return "Another operation changed the project's employer association. Preserve any important unsaved changes, close the editor, reload the project page, and reopen the editor before retrying."
  }
  if (code === "42501" || /active admin is required|sign in before saving/i.test(message)) {
    return "This admin account cannot save projects."
  }
  if (
    /project name is required|project lead is required|budget is required|deadline cannot be earlier|choose a valid project status|client change is incomplete|employer change is incomplete|choose a client account|choose an employer account|project was not found|project could not be saved/i.test(message)
  ) {
    return message
  }
  return saveProblem(error)
}
