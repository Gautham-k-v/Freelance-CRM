import { accountStatusError, applyAccountStatus, storedAccountStatus } from "./accountStatus.js"
import { loadAllSelect } from "./crmAccess.js"
import { moneyValue } from "./crmAccess.js"
import { supabase } from "./supabase.js"

const EMPLOYER_COLUMNS = `
  id, user_id, company_name, website, address, company_description, notes, created_at, updated_at,
  profile:profiles!employers_user_id_fkey (id, full_name, email, phone, status, avatar_url, created_at, account_origin)
`

export async function fetchEmployers() {
  const loaded = await loadAllSelect("employers", EMPLOYER_COLUMNS)
  if (loaded.status !== "ready") {
    const problem = employerLoadProblem(loaded.error)
    return { rows: [], ...(problem || { status: "error", message: loaded.message }) }
  }
  return { rows: loaded.rows, status: "ready", message: "" }
}

export async function fetchEmployer(employerId) {
  if (!supabase) return { row: null, status: "error" }
  const { data, error } = await supabase.from("employers").select(EMPLOYER_COLUMNS).eq("id", employerId).maybeSingle()
  if (error) return { row: null, status: "error" }
  if (!data) return { row: null, status: "missing" }
  return { row: data, status: "ready" }
}

export async function createEmployerAccount(form) {
  return callEmployerFunction({
    action: "create",
    fullName: form.fullName.trim(),
    email: form.email.trim(),
    phone: form.phone.trim(),
    companyName: form.companyName.trim(),
    website: form.website.trim(),
    address: form.address.trim(),
    companyDescription: form.companyDescription.trim(),
    notes: form.notes.trim(),
  })
}

export async function updateEmployerEmail(userId, email) {
  return callEmployerFunction({ action: "update-email", userId, email: email.trim() })
}

export async function resendEmployerInvite(userId) {
  return callEmployerFunction({ action: "resend", userId })
}

export async function saveEmployerDetails(employer, form) {
  if (!supabase) return "Supabase is not connected."
  const profileFields = {
    full_name: form.fullName.trim(),
    phone: form.phone.trim() || null,
  }
  const nextStatus = storedAccountStatus(employer.profile?.status, form.status)
  const profileUpdate = await supabase.from("profiles").update(profileFields).eq("id", employer.user_id)
  if (profileUpdate.error) return accountStatusError(profileUpdate.error) || "The profile could not be saved."
  if (nextStatus) {
    const statusMessage = await applyAccountStatus(employer.user_id, employer.profile?.status, nextStatus)
    if (statusMessage) return statusMessage
  }

  const employerUpdate = await supabase
    .from("employers")
    .update({
      company_name: form.companyName.trim() || null,
      website: form.website.trim() || null,
      address: form.address.trim() || null,
      company_description: form.companyDescription.trim() || null,
      notes: form.notes.trim() || null,
    })
    .eq("id", employer.id)
  if (employerUpdate.error) return "The employer details could not be saved."

  if (form.email.trim().toLowerCase() !== String(employer.profile?.email || "").toLowerCase()) {
    const emailResult = await updateEmployerEmail(employer.user_id, form.email)
    if (!emailResult.ok) return emailResult.message
  }
  return ""
}

export async function setEmployerStatus(userId, nextStatus, currentStatus, reason) {
  return applyAccountStatus(userId, currentStatus, nextStatus, reason)
}

export async function fetchEmployerProjectCounts() {
  if (!supabase) return null
  const { data, error } = await supabase.from("projects").select("employer_user_id")
  if (error) return null
  const counts = {}
  for (const row of data ?? []) {
    if (!row.employer_user_id) continue
    counts[row.employer_user_id] = (counts[row.employer_user_id] || 0) + 1
  }
  return counts
}

export async function fetchEmployerProjects(userId) {
  if (!supabase) return { connected: false, rows: [] }
  const { data, error } = await supabase.from("projects").select("id, status, name").eq("employer_user_id", userId)
  if (error) return { connected: false, rows: [] }
  return { connected: true, rows: data ?? [] }
}

export async function fetchEmployerPayments(projectIds = []) {
  if (!supabase) return { connected: false, total: null }
  const ids = [...new Set((projectIds || []).filter((value) => value != null))]
  if (ids.length === 0) return { connected: true, total: null }
  const result = await supabase.from("payments").select("id, project_id, amount").in("project_id", ids)
  if (result.error) return { connected: false, total: null }
  const amounts = (result.data ?? []).map(moneyValue).filter((value) => value != null)
  if (amounts.length === 0) return { connected: true, total: null }
  return { connected: true, total: amounts.reduce((sum, value) => sum + value, 0) }
}

function employerLoadProblem(error) {
  if (!error) return null
  const text = `${error.code || ""} ${error.message || ""}`
  if (/PGRST204|PGRST205|PGRST200|42P01|42703|could not find|relationship|column/i.test(text)) {
    return { status: "missing", message: "Run supabase/employer_management.sql in the Supabase SQL Editor, then reload this page." }
  }
  if (error.code === "42501") {
    return { status: "error", message: "This admin account cannot read employers yet. Run supabase/employer_management.sql, then reload." }
  }
  return { status: "error", message: "The employer list could not be loaded." }
}

async function callEmployerFunction(body) {
  if (!supabase) return { ok: false, message: "Supabase is not connected." }
  const { data, error } = await supabase.functions.invoke("create-employer", { body })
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
    message = "The create-employer function is not deployed yet. No login or employer row was saved. Deploy supabase/functions/create-employer, then try again."
  }
  return { ok: false, message }
}
