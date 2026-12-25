import { fetchDevelopers } from "./developersApi.js"
import { salaryPayload, validateSalaryForm, validateSalaryNotes } from "./salaryValidation.js"
import { supabase } from "./supabase.js"

const SALARY_COLUMNS = `
  id, employee_user_id, pay_type, period_start, period_end,
  gross_amount, bonus, deduction, net_amount, status, paid_on, payment_method, notes, created_at, updated_at,
  employee:employees!salary_records_employee_user_id_fkey (
    user_id,
    pay_type,
    profile:profiles!employees_user_id_fkey (full_name, email, status)
  )
`

const MY_SALARY_COLUMNS = `
  id, pay_type, period_start, period_end,
  gross_amount, bonus, deduction, net_amount, status, paid_on, payment_method, notes
`

export async function fetchSalaryRecords() {
  if (!supabase) return { rows: [], status: "error", message: "Supabase is not connected." }
  const { data, error } = await supabase
    .from("salary_records")
    .select(SALARY_COLUMNS)
    .order("period_start", { ascending: false })
    .order("created_at", { ascending: false })
    .limit(200)
  if (error) return { rows: [], status: "error", message: salaryProblem(error, "The salary records could not be loaded.") }
  return { rows: data ?? [], status: "ready", message: "" }
}

export async function fetchMySalaryRecords() {
  if (!supabase) return { rows: [], status: "error", message: "Supabase is not connected." }
  const { data, error } = await supabase
    .from("salary_records")
    .select(MY_SALARY_COLUMNS)
    .order("period_start", { ascending: false })
    .order("created_at", { ascending: false })
    .limit(200)
  if (error) {
    if (error.code === "42501") return { rows: [], status: "error", message: "This account cannot read salary records." }
    return { rows: [], status: "error", message: salaryProblem(error, "Your salary history could not be loaded.") }
  }
  return { rows: data ?? [], status: "ready", message: "" }
}

export async function fetchSalaryEmployees() {
  const list = await fetchDevelopers()
  if (list.status !== "ready") return { rows: [], status: list.status, message: list.message }
  return {
    rows: (list.rows ?? []).map((row) => ({
      user_id: row.user_id,
      full_name: row.profile?.full_name || "",
      email: row.profile?.email || "",
      status: row.profile?.status || "",
      pay_type: row.pay_type || "",
    })),
    status: "ready",
    message: "",
  }
}

export async function createSalaryRecord(form) {
  if (!supabase) return { ok: false, message: "Supabase is not connected." }
  const errors = validateSalaryForm(form)
  if (hasErrors(errors)) return { ok: false, errors, message: firstMessage(errors) }
  const { data, error } = await supabase
    .from("salary_records")
    .insert(salaryPayload(form))
    .select(SALARY_COLUMNS)
    .maybeSingle()
  if (error || !data) return { ok: false, message: salaryProblem(error, "The salary record could not be saved.") }
  return { ok: true, row: data }
}

export async function updateSalaryRecord(id, form) {
  if (!supabase) return { ok: false, message: "Supabase is not connected." }
  const current = await fetchSalaryStatus(id)
  if (!current.ok) return current
  if (current.row.status === "paid") {
    return { ok: false, message: "A paid salary record can only be changed in its notes." }
  }
  if (current.row.status === "cancelled") {
    return { ok: false, message: "A cancelled salary record stays in history and cannot be edited." }
  }
  const errors = validateSalaryForm(form)
  if (hasErrors(errors)) return { ok: false, errors, message: firstMessage(errors) }
  return writeSalaryRecord(id, salaryPayload(form), "The salary record could not be saved.")
}

export async function updateSalaryNotes(id, notes) {
  if (!supabase) return { ok: false, message: "Supabase is not connected." }
  const notesError = validateSalaryNotes(notes)
  if (notesError) return { ok: false, errors: { notes: notesError }, message: notesError }
  const current = await fetchSalaryStatus(id)
  if (!current.ok) return current
  if (current.row.status !== "paid") {
    return { ok: false, message: "Only a paid salary record is updated through notes alone." }
  }
  return writeSalaryRecord(id, { notes: String(notes || "").trim() || null }, "The salary notes could not be saved.")
}

export async function scheduleSalaryRecord(id) {
  if (!supabase) return { ok: false, message: "Supabase is not connected." }
  const current = await fetchSalaryStatus(id)
  if (!current.ok) return current
  if (current.row.status !== "pending" && current.row.status !== "scheduled") {
    return { ok: false, message: "Only a pending or scheduled salary record can be scheduled." }
  }
  return writeSalaryRecord(
    id,
    { status: "scheduled", paid_on: null, payment_method: null },
    "The salary record could not be scheduled.",
  )
}

export async function markSalaryPaid(id, paidOn, paymentMethod) {
  if (!supabase) return { ok: false, message: "Supabase is not connected." }
  const current = await fetchSalaryStatus(id)
  if (!current.ok) return current
  if (current.row.status !== "pending" && current.row.status !== "scheduled") {
    return { ok: false, message: "Only a pending or scheduled salary record can be marked paid." }
  }
  const form = salaryFormFromStatus(current.row, {
    status: "paid",
    paidOn,
    paymentMethod,
  })
  const errors = validateSalaryForm(form)
  if (hasErrors(errors)) return { ok: false, errors, message: firstMessage(errors) }
  return writeSalaryRecord(
    id,
    { status: "paid", paid_on: String(paidOn).trim(), payment_method: String(paymentMethod).trim() },
    "The salary record could not be marked paid.",
  )
}

export async function cancelSalaryRecord(id) {
  if (!supabase) return { ok: false, message: "Supabase is not connected." }
  const current = await fetchSalaryStatus(id)
  if (!current.ok) return current
  if (current.row.status !== "pending" && current.row.status !== "scheduled") {
    return { ok: false, message: "Only a pending or scheduled salary record can be cancelled." }
  }
  return writeSalaryRecord(
    id,
    { status: "cancelled", paid_on: null, payment_method: null },
    "The salary record could not be cancelled.",
  )
}

async function fetchSalaryStatus(id) {
  if (!isSalaryId(id)) return { ok: false, message: "The salary record could not be found." }
  const { data, error } = await supabase.from("salary_records").select("id, status, employee_user_id, pay_type, period_start, period_end, gross_amount, bonus, deduction, notes").eq("id", id).maybeSingle()
  if (error) return { ok: false, message: salaryProblem(error, "The salary record could not be loaded.") }
  if (!data) return { ok: false, message: "The salary record could not be found." }
  return { ok: true, row: data }
}

function salaryFormFromStatus(row, overrides) {
  return {
    employeeUserId: row.employee_user_id,
    payType: row.pay_type,
    month: row.pay_type === "monthly" ? String(row.period_start || "").slice(0, 7) : "",
    periodStart: row.period_start,
    periodEnd: row.period_end,
    grossAmount: row.gross_amount,
    bonus: row.bonus,
    deduction: row.deduction,
    notes: row.notes || "",
    paidOn: "",
    paymentMethod: "",
    status: row.status,
    ...overrides,
  }
}

async function writeSalaryRecord(id, payload, fallback) {
  const { data, error } = await supabase
    .from("salary_records")
    .update(payload)
    .eq("id", id)
    .select(SALARY_COLUMNS)
    .maybeSingle()
  if (error || !data) return { ok: false, message: salaryProblem(error, fallback) }
  return { ok: true, row: data }
}

function salaryProblem(error, fallback) {
  const text = `${error?.code || ""} ${error?.message || ""} ${error?.details || ""}`
  if (/23505|duplicate key|salary_records_active_period/i.test(text)) {
    return "A salary record already exists for this employee and period."
  }
  if (/can only be changed in its notes/i.test(text)) {
    return "A paid salary record can only be changed in its notes."
  }
  if (/cannot be cancelled/i.test(text)) {
    return "A paid salary record cannot be cancelled."
  }
  if (/first day of a month|complete calendar month/i.test(text)) {
    return "A monthly salary record must start on the first day of a month and end on the last day of that same month."
  }
  if (error?.code === "42501") return "This account cannot change salary records."
  if (error?.code === "PGRST205" || error?.code === "42P01" || /could not find the table/i.test(text)) {
    return "Salary records are not available."
  }
  const databaseMessage = String(error?.message || "").trim()
  return databaseMessage || fallback
}

function hasErrors(errors) {
  return Object.keys(errors).length > 0
}

function firstMessage(errors) {
  return Object.values(errors)[0] || "Check the salary record and try again."
}

function isSalaryId(value) {
  return /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(String(value || ""))
}
