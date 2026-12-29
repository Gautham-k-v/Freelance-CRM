import { PROJECT_PORTAL_COLUMNS } from "./projectColumns.js"
import { supabase } from "./supabase.js"

function accessMessage(error) {
  if (!error) return ""
  if (error.code === "PGRST205" || error.code === "42P01") {
    return "This part of the database is not set up yet. Run supabase/auth_access.sql in the Supabase SQL Editor."
  }
  if (error.code === "42501") {
    return "The database refused this read. Run supabase/auth_access.sql so signed-in users receive the correct permissions."
  }
  return "The records could not be loaded."
}

export async function loadTable(table) {
  const result = await loadRows(table)
  return { rows: result.rows, message: result.status === "ready" ? "" : accessMessage({ code: result.code }) }
}

export async function loadRows(table, options = {}) {
  if (!supabase) return { rows: [], count: null, status: "unavailable", code: "" }

  const run = (ordered) => {
    const columns = table === "projects" ? PROJECT_PORTAL_COLUMNS : "*"
    let query = supabase.from(table).select(columns, { count: "exact" }).limit(options.limit ?? 50)
    if (options.role) query = query.eq("role", options.role)
    if (ordered) query = query.order("created_at", { ascending: false })
    return query
  }

  let result = await run(true)
  if (result.error && /created_at|column/i.test(result.error.message || "")) result = await run(false)
  if (result.error?.code === "PGRST205" || result.error?.code === "42P01") {
    return { rows: [], count: null, status: "missing", code: result.error.code }
  }
  if (result.error) return { rows: [], count: null, status: "unavailable", code: result.error.code || "" }
  return {
    rows: result.data ?? [],
    count: result.count ?? result.data?.length ?? 0,
    status: "ready",
    code: "",
  }
}

export async function loadAllSelect(table, columns, orderColumn = "created_at") {
  if (!supabase) return { rows: [], status: "error", message: "Supabase is not connected." }
  const rows = []
  const pageSize = 200
  let from = 0
  for (;;) {
    const page = await supabase
      .from(table)
      .select(columns)
      .order(orderColumn, { ascending: false })
      .range(from, from + pageSize - 1)
    if (page.error) return { rows: [], status: "error", error: page.error }
    const batch = page.data ?? []
    rows.push(...batch)
    if (batch.length < pageSize) return { rows, status: "ready", message: "" }
    from += pageSize
  }
}

export async function loadCount(table, options = {}) {
  const result = await loadRows(table, { ...options, limit: 1 })
  return { count: result.status === "ready" ? result.count ?? 0 : null, status: result.status }
}

export async function loadExactCount(table) {
  if (!supabase) return { count: null, status: "unavailable", code: "" }
  const result = await supabase.from(table).select("id", { count: "exact", head: true })
  if (result.error?.code === "PGRST205" || result.error?.code === "42P01") {
    return { count: null, status: "missing", code: result.error.code }
  }
  if (result.error) return { count: null, status: "unavailable", code: result.error.code || "" }
  return { count: result.count ?? 0, status: "ready", code: "" }
}

const MONEY_KEYS = ["amount", "total", "value", "revenue", "paid_amount"]

export function moneyValue(row) {
  for (const key of MONEY_KEYS) {
    const value = Number(row?.[key])
    if (row?.[key] != null && row[key] !== "" && Number.isFinite(value)) return value
  }
  return null
}

export function recordTitle(row) {
  for (const key of ["name", "title", "full_name", "company_name", "company", "email"]) {
    if (row?.[key]) return String(row[key])
  }
  return row?.id ? `Record ${row.id}` : "Record"
}

export function recordFacts(row) {
  const preferred = ["status", "progress", "milestone", "amount", "due_date", "stage", "email"]
  const facts = []
  for (const key of preferred) {
    if (row?.[key] != null && typeof row[key] !== "object") {
      const label = key.replaceAll("_", " ").replace(/^\w/, (letter) => letter.toUpperCase())
      let value = row[key]
      if (key === "status") value = String(value).replaceAll("_", " ").replace(/^\w/, (letter) => letter.toUpperCase())
      if (key === "progress" && Number.isFinite(Number(value))) value = `${Number(value)}%`
      facts.push(`${label}: ${value}`)
    }
  }
  return facts.slice(0, 3)
}
