import { leadPayload } from "./leadValidation.js"
import { supabase } from "./supabase.js"

const LEAD_COLUMNS = "id, name, company_name, email, phone, source, service_required, budget, status, client_user_id, converted_at, created_at, updated_at"
const LEAD_LIST_LIMIT = 1000

export async function fetchLeads() {
  if (!supabase) return { rows: [], status: "error", message: "Supabase is not connected.", truncated: false }
  const { data, error } = await supabase
    .from("leads")
    .select(LEAD_COLUMNS)
    .order("created_at", { ascending: false })
    .limit(LEAD_LIST_LIMIT)
  if (error) return { rows: [], truncated: false, ...leadProblem(error, "load") }
  const rows = data ?? []
  return { rows, status: "ready", message: "", truncated: rows.length >= LEAD_LIST_LIMIT }
}

export async function fetchLeadById(leadId) {
  if (!supabase) return { row: null, status: "error", message: "Supabase is not connected." }
  const id = Number(leadId)
  if (!Number.isInteger(id)) return { row: null, status: "missing", message: "That lead could not be found." }
  const { data, error } = await supabase.from("leads").select(LEAD_COLUMNS).eq("id", id).maybeSingle()
  if (error) return { row: null, ...leadProblem(error, "load") }
  if (!data) return { row: null, status: "missing", message: "That lead could not be found." }
  return { row: data, status: "ready", message: "" }
}

export async function createLead(form) {
  if (!supabase) return { ok: false, message: "Supabase is not connected." }
  const { data, error } = await supabase.from("leads").insert(leadPayload(form)).select("id").maybeSingle()
  if (error || !data?.id) return { ok: false, message: leadProblem(error, "save").message }
  return { ok: true, id: data.id }
}

export async function updateLead(leadId, form) {
  if (!supabase) return { ok: false, message: "Supabase is not connected." }
  const id = Number(leadId)
  if (!Number.isInteger(id)) return { ok: false, message: "That lead could not be found." }
  const { data, error } = await supabase.from("leads").update(leadPayload(form)).eq("id", id).select("id")
  if (error) return { ok: false, message: leadProblem(error, "save").message }
  if (!data?.length) return { ok: false, message: "The lead could not be saved." }
  return { ok: true, id: data[0].id }
}

export async function convertLead(leadId) {
  if (!supabase) return { ok: false, tone: "error", message: "Supabase is not connected." }
  const id = Number(leadId)
  if (!Number.isInteger(id)) return { ok: false, tone: "error", message: "That lead could not be found." }
  const { data, error } = await supabase.functions.invoke("create-client", {
    body: { action: "convert", leadId: id },
  })
  const message = await functionMessage(data, error)
  if (!error && data?.linked && data?.delivery === "uncertain") {
    return { ok: true, tone: "warning", message: data.error || "The lead was linked, but the invitation email was not confirmed." }
  }
  if (!error && data?.ok && data?.linked) {
    return { ok: true, tone: "success", message: data.message || "Lead linked to a client." }
  }
  return { ok: false, tone: "error", message: message || "The lead could not be converted." }
}

export async function unlinkLead(leadId) {
  if (!supabase) return { ok: false, message: "Supabase is not connected." }
  const id = Number(leadId)
  if (!Number.isInteger(id)) return { ok: false, message: "That lead could not be found." }
  const { data, error } = await supabase
    .from("leads")
    .update({ client_user_id: null, converted_at: null })
    .eq("id", id)
    .select("id")
  if (error?.code === "23514") return { ok: false, message: "The lead link could not be cleared." }
  if (error) return { ok: false, message: leadProblem(error, "save").message }
  if (!data?.length) return { ok: false, message: "The lead could not be unlinked." }
  return { ok: true }
}

export async function deleteLead(leadId) {
  if (!supabase) return { ok: false, message: "Supabase is not connected." }
  const id = Number(leadId)
  if (!Number.isInteger(id)) return { ok: false, message: "That lead could not be found." }
  const { data, error } = await supabase.from("leads").delete().eq("id", id).select("id")
  if (error) return { ok: false, message: leadProblem(error, "delete").message }
  if (!data?.length) return { ok: false, message: "The lead could not be deleted." }
  return { ok: true }
}

async function functionMessage(data, error) {
  let message = data?.error || ""
  if (!message && error?.context?.json) {
    try {
      const payload = await error.context.json()
      message = payload?.error || ""
    } catch {
      message = ""
    }
  }
  if (message) return message
  if (error && /failed to send|functionsrelay|404|not found/i.test(error.message || "")) {
    return "The create-client function is not deployed yet. No login or client row was saved. Deploy supabase/functions/create-client, then try again."
  }
  return ""
}

function leadProblem(error, action) {
  const text = `${error?.code || ""} ${error?.message || ""}`
  if (error?.code === "PGRST205" || error?.code === "42P01" || /could not find the table/i.test(text)) {
    return { status: "missing", message: "Leads are not set up yet. The leads table was not found." }
  }
  if (error?.code === "42501") {
    const message = action === "load"
      ? "This account cannot read leads."
      : action === "delete"
        ? "This account cannot delete leads."
        : "This account cannot save leads."
    return { status: "error", message }
  }
  if (error?.code === "23503") {
    return {
      status: "error",
      message: "This lead is still used by a project. Reassign or remove that project before deleting the lead.",
    }
  }
  if (error?.code === "23514" || /leads_status_check/i.test(text)) {
    return { status: "error", message: "Choose a status from the list." }
  }
  const message = action === "load"
    ? "The lead list could not be loaded."
    : action === "delete"
      ? "The lead could not be deleted."
      : "The lead could not be saved."
  return { status: "error", message }
}
