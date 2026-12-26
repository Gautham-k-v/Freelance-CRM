import { accountStatusError, applyAccountStatus, storedAccountStatus } from "./accountStatus.js"
import { PROJECT_PORTAL_COLUMNS } from "./projectColumns.js"
import { isActiveStatus, isCompleteStatus, projectStatus } from "./projectFields.js"
import { supabase } from "./supabase.js"

const CLIENT_COLUMNS = `
  id, user_id, company_name, website, address, notes, created_at, updated_at,
  profile:profiles!clients_user_id_fkey (id, full_name, email, phone, status, avatar_url, created_at, account_origin)
`

export async function fetchClients() {
  if (!supabase) return { rows: [], status: "error", message: "Supabase is not connected." }
  const { data, error } = await supabase.from("clients").select(CLIENT_COLUMNS).order("created_at", { ascending: false }).limit(200)
  const problem = clientLoadProblem(error)
  if (problem) return { rows: [], ...problem }
  return { rows: data ?? [], status: "ready", message: "" }
}

export async function fetchClient(clientId) {
  if (!supabase) return { row: null, status: "error" }
  const { data, error } = await supabase.from("clients").select(CLIENT_COLUMNS).eq("id", clientId).maybeSingle()
  if (error) return { row: null, status: "error" }
  if (!data) return { row: null, status: "missing" }
  return { row: data, status: "ready" }
}

export async function createClientAccount(form) {
  return callClientFunction({
    action: "create",
    fullName: form.fullName.trim(),
    email: form.email.trim(),
    phone: form.phone.trim(),
    companyName: form.companyName.trim(),
    website: form.website.trim(),
    address: form.address.trim(),
    notes: form.notes.trim(),
  })
}

export async function updateClientEmail(userId, email) {
  return callClientFunction({ action: "update-email", userId, email: email.trim() })
}

export async function resendClientInvite(userId) {
  return callClientFunction({ action: "resend", userId })
}

export async function saveClientDetails(client, form) {
  if (!supabase) return "Supabase is not connected."
  const profileFields = {
    full_name: form.fullName.trim(),
    phone: form.phone.trim() || null,
  }
  const nextStatus = storedAccountStatus(client.profile?.status, form.status)
  const profileUpdate = await supabase.from("profiles").update(profileFields).eq("id", client.user_id)
  if (profileUpdate.error) return accountStatusError(profileUpdate.error) || "The profile could not be saved."
  if (nextStatus) {
    const statusMessage = await applyAccountStatus(client.user_id, client.profile?.status, nextStatus)
    if (statusMessage) return statusMessage
  }

  const clientUpdate = await supabase
    .from("clients")
    .update({
      company_name: form.companyName.trim() || null,
      website: form.website.trim() || null,
      address: form.address.trim() || null,
      notes: form.notes.trim() || null,
    })
    .eq("id", client.id)
  if (clientUpdate.error) return "The client details could not be saved."

  if (form.email.trim().toLowerCase() !== String(client.profile?.email || "").toLowerCase()) {
    const emailResult = await updateClientEmail(client.user_id, form.email)
    if (!emailResult.ok) return emailResult.message
  }
  return ""
}

export async function setClientStatus(userId, nextStatus, currentStatus, reason) {
  return applyAccountStatus(userId, currentStatus, nextStatus, reason)
}

export async function fetchProjectCounts() {
  if (!supabase) return null
  const { data, error } = await supabase.from("projects").select("client_user_id")
  if (error) return null
  const counts = {}
  for (const row of data ?? []) {
    if (!row.client_user_id) continue
    counts[row.client_user_id] = (counts[row.client_user_id] || 0) + 1
  }
  return counts
}

export async function fetchProjectSummary(userId) {
  const empty = { status: "error", rows: [], total: 0, active: 0, completed: 0 }
  if (!supabase) return empty
  const { data, error } = await supabase.from("projects").select(PROJECT_PORTAL_COLUMNS).eq("client_user_id", userId)
  if (error) return empty
  const rows = data ?? []
  return {
    status: "ready",
    rows,
    total: rows.length,
    active: rows.filter((row) => isActiveStatus(projectStatus(row))).length,
    completed: rows.filter((row) => isCompleteStatus(projectStatus(row))).length,
  }
}

function clientLoadProblem(error) {
  if (!error) return null
  const text = `${error.code || ""} ${error.message || ""}`
  if (/PGRST204|PGRST205|PGRST200|42P01|42703|could not find|relationship|column/i.test(text)) {
    return { status: "missing", message: "Run supabase/client_management.sql in the Supabase SQL Editor, then reload this page." }
  }
  if (error.code === "42501") {
    return { status: "error", message: "This admin account cannot read clients yet. Run supabase/client_management.sql, then reload." }
  }
  return { status: "error", message: "The client list could not be loaded." }
}

async function callClientFunction(body) {
  if (!supabase) return { ok: false, message: "Supabase is not connected." }
  const { data, error } = await supabase.functions.invoke("create-client", { body })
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
    message = "The create-client function is not deployed yet. No login or client row was saved. Deploy supabase/functions/create-client, then try again."
  }
  return { ok: false, message }
}
