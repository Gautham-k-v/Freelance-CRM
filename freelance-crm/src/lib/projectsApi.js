import { supabase } from "./supabase.js"
import { projectPayload } from "./projectValidation.js"

const CLIENT_COLUMNS = `
  id, user_id, company_name,
  profile:profiles!clients_user_id_fkey (id, full_name, email)
`

const EMPLOYER_COLUMNS = `
  id, user_id, company_name,
  profile:profiles!employers_user_id_fkey (id, full_name, email)
`

export async function fetchProjectChoices() {
  if (!supabase) return { leads: [], clients: [], employers: [], message: "Supabase is not connected." }
  const [leads, clients, employers] = await Promise.all([
    supabase.from("leads").select("id, name, company_name, email").order("name").limit(200),
    supabase.from("clients").select(CLIENT_COLUMNS).order("created_at", { ascending: false }).limit(200),
    supabase.from("employers").select(EMPLOYER_COLUMNS).order("created_at", { ascending: false }).limit(200),
  ])
  const message = choiceProblem(leads.error) || choiceProblem(clients.error) || choiceProblem(employers.error) || ""
  return {
    leads: leads.data ?? [],
    clients: (clients.data ?? []).filter((row) => row.user_id),
    employers: (employers.data ?? []).filter((row) => row.user_id),
    message,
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
  const { data, error } = await supabase.from("projects").insert(projectPayload(form)).select("id").single()
  if (error) return { ok: false, message: saveProblem(error) }
  return { ok: true, id: data.id, message: "" }
}

export async function updateProject(projectId, form) {
  if (!supabase) return { ok: false, message: "Supabase is not connected." }
  const { data, error } = await supabase.from("projects").update(projectPayload(form)).eq("id", projectId).select("id")
  if (error) return { ok: false, message: saveProblem(error) }
  if (!data?.length) return { ok: false, message: "The project could not be updated." }
  return { ok: true, id: data[0].id, message: "" }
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
