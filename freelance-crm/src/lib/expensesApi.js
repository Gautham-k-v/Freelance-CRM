import { expensePayload } from "./expenseValidation.js"
import { supabase } from "./supabase.js"

const EXPENSE_COLUMNS = "id, title, description, amount, category, expense_date, payment_method, created_at"

export async function fetchExpenses() {
  if (!supabase) return { rows: [], status: "error", message: "Supabase is not connected." }
  const { data, error } = await supabase
    .from("expenses")
    .select(EXPENSE_COLUMNS)
    .order("expense_date", { ascending: false })
    .order("created_at", { ascending: false })
    .limit(200)
  if (error) return { rows: [], ...expenseProblem(error, "load") }
  return { rows: data ?? [], status: "ready", message: "" }
}

export async function saveExpense(form, expenseId) {
  if (!supabase) return { ok: false, message: "Supabase is not connected." }
  const payload = expensePayload(form)
  const query = expenseId
    ? supabase.from("expenses").update(payload).eq("id", expenseId)
    : supabase.from("expenses").insert(payload)
  const { data, error } = await query.select("id").maybeSingle()
  if (error || !data?.id) return { ok: false, message: expenseProblem(error, "save").message }
  return { ok: true, id: data.id }
}

export async function deleteExpense(expenseId) {
  if (!supabase) return { ok: false, message: "Supabase is not connected." }
  const { data, error } = await supabase.from("expenses").delete().eq("id", expenseId).select("id")
  if (error) return { ok: false, message: expenseProblem(error, "delete").message }
  if (!data?.length) return { ok: false, message: "The expense could not be deleted." }
  return { ok: true }
}

function expenseProblem(error, action) {
  const text = `${error?.code || ""} ${error?.message || ""}`
  if (error?.code === "PGRST205" || error?.code === "42P01" || /could not find the table/i.test(text)) {
    return { status: "missing", message: "Expenses are not set up yet. Run supabase/expense_management.sql in the Supabase SQL Editor." }
  }
  if (error?.code === "42501") {
    const message = action === "load"
      ? "This account cannot read expenses."
      : action === "delete"
        ? "This account cannot delete expenses."
        : "This account cannot save expenses."
    return { status: "error", message }
  }
  if (/title/i.test(text)) return { status: "error", message: "Title must be 1 to 160 characters." }
  if (/description/i.test(text)) return { status: "error", message: "Description must be 1000 characters or fewer." }
  if (/amount/i.test(text)) return { status: "error", message: "Enter an amount greater than zero, with at most 2 decimal places." }
  if (/category/i.test(text)) return { status: "error", message: "Choose a category from the list." }
  if (/payment_method/i.test(text)) return { status: "error", message: "Choose a payment method from the list." }
  if (/expense_date/i.test(text)) return { status: "error", message: "Choose a valid expense date." }
  const message = action === "load"
    ? "The expense list could not be loaded."
    : action === "delete"
      ? "The expense could not be deleted."
      : "The expense could not be saved."
  return { status: "error", message }
}
