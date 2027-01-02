import { loadAllSelect } from "./crmAccess.js"
import { supabase } from "./supabase.js"
import { invoiceSavePayload, invoiceUpdatePayload, paiseFromMoney } from "./invoiceValidation.js"

const INVOICE_COLUMNS = `
  id, invoice_number, client_user_id, project_id, issue_date, due_date, total_amount, status, created_at,
  client:clients!invoices_client_user_id_fkey (
    user_id,
    profile:profiles!clients_user_id_fkey (full_name, email)
  ),
  project:projects!invoices_project_id_fkey (id, name)
`

export function localDateKey(date = new Date()) {
  const month = String(date.getMonth() + 1).padStart(2, "0")
  const day = String(date.getDate()).padStart(2, "0")
  return `${date.getFullYear()}-${month}-${day}`
}

export function moneyPaise(value) {
  return paiseFromMoney(value)
}

export function recordedPaise(rows) {
  let sum = 0
  for (const row of rows || []) {
    if (row?.status !== "recorded") continue
    const cents = moneyPaise(row.amount)
    if (cents == null) return null
    sum += cents
  }
  return sum
}

export function outstandingPaise(total, paidPaise) {
  const totalPaise = moneyPaise(total)
  if (totalPaise == null || paidPaise == null) return null
  return totalPaise - paidPaise
}

export function netCollectedPaise(payments, refunds) {
  const paid = recordedPaise(payments)
  if (paid == null) return null
  let refunded = 0
  for (const row of refunds || []) {
    if (row?.status && row.status !== "processed") continue
    const cents = moneyPaise(row.amount)
    if (cents == null) return null
    refunded += cents
  }
  return Math.max(0, paid - refunded)
}

const DISPLAY_LABELS = {
  draft: "Draft",
  sent: "Sent",
  partially_paid: "Partially Paid",
  paid: "Paid",
  void: "Void",
}

export function invoiceDisplayStatus(invoice, paidPaise) {
  const status = invoice?.status
  if (status === "draft" || status === "void" || status === "paid") return status
  if (status !== "sent") return status || ""
  const outstanding = outstandingPaise(invoice.total_amount, paidPaise)
  if (outstanding == null) return "sent"
  if (outstanding <= 0) return "paid"
  if (paidPaise > 0) return "partially_paid"
  return "sent"
}

export function invoiceDisplayLabel(status) {
  return DISPLAY_LABELS[status] || status || "Invoice"
}

export function invoiceIsOverdue(invoice, paidPaise, today = localDateKey()) {
  if (!invoice || invoice.status === "draft" || invoice.status === "void" || invoice.status === "paid") return false
  const outstanding = outstandingPaise(invoice.total_amount, paidPaise)
  if (outstanding == null || outstanding <= 0) return false
  return Boolean(invoice.due_date) && invoice.due_date < today
}

export async function fetchInvoices() {
  const loaded = await loadAllSelect("invoices", INVOICE_COLUMNS)
  if (loaded.status !== "ready") {
    if (!loaded.error) return { rows: [], status: "error", message: loaded.message || "Supabase is not connected." }
    return { rows: [], status: "error", message: invoiceLoadMessage(loaded.error) }
  }
  const rows = loaded.rows
  const paid = new Map()
  const ids = rows.map((row) => row.id)
  for (let index = 0; index < ids.length; index += 100) {
    const loaded = await loadRecordedPaise(ids.slice(index, index + 100), paid)
    if (loaded) return { rows: [], status: "error", message: loaded.message }
  }
  return {
    rows: rows.map((row) => ({ ...row, recordedPaise: paid.get(row.id) || 0 })),
    status: "ready",
    message: "",
  }
}

const INVOICE_DETAIL_COLUMNS = `
  id, invoice_number, client_user_id, project_id, issue_date, due_date, subtotal, tax_rate, tax_amount, total_amount, status, notes,
  client:clients!invoices_client_user_id_fkey (
    company_name,
    address,
    profile:profiles!clients_user_id_fkey (full_name, email)
  ),
  project:projects!invoices_project_id_fkey (id, name)
`

const INVOICE_ID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i

export async function fetchInvoice(invoiceId) {
  if (!supabase) return { status: "error", message: "Supabase is not connected.", row: null, items: [], itemsStatus: "idle", itemsMessage: "" }
  if (!INVOICE_ID_PATTERN.test(String(invoiceId || ""))) {
    return { status: "missing", message: "", row: null, items: [], itemsStatus: "idle", itemsMessage: "" }
  }
  const invoice = await supabase.from("invoices").select(INVOICE_DETAIL_COLUMNS).eq("id", invoiceId).maybeSingle()
  if (invoice.error?.code === "22P02" || (!invoice.error && !invoice.data)) {
    return { status: "missing", message: "", row: null, items: [], itemsStatus: "idle", itemsMessage: "" }
  }
  if (invoice.error) return { status: invoice.error.code === "42501" ? "denied" : "error", message: invoiceDetailMessage(invoice.error), row: null, items: [], itemsStatus: "idle", itemsMessage: "" }

  const items = await supabase
    .from("invoice_items")
    .select("id, description, quantity, unit_price, line_total")
    .eq("invoice_id", invoiceId)
    .order("created_at", { ascending: true })
  if (items.error) {
    const denied = items.error.code === "42501"
    return {
      status: "ready",
      message: "",
      row: invoice.data,
      items: [],
      itemsStatus: "error",
      itemsMessage: denied ? "This account cannot read invoice lines." : "The line items could not be loaded.",
    }
  }
  return { status: "ready", message: "", row: invoice.data, items: items.data ?? [], itemsStatus: "ready", itemsMessage: "" }
}

export const INVOICE_PAYMENT_METHODS = [
  ["bank_transfer", "Bank Transfer"],
  ["upi", "UPI"],
  ["cash", "Cash"],
  ["card", "Card"],
  ["cheque", "Cheque"],
  ["other", "Other"],
]

export async function fetchInvoicePayments(invoiceId) {
  if (!supabase) return { status: "error", rows: [], message: "Supabase is not connected." }
  if (!INVOICE_ID_PATTERN.test(String(invoiceId || ""))) return { status: "error", rows: [], message: "The payments for this invoice could not be loaded." }
  const payments = await loadClientPayments([invoiceId])
  if (payments.error) return { status: "error", rows: [], message: invoicePaymentMessage(payments.error, "load") }
  return { status: "ready", rows: payments.rows, message: "" }
}

export async function fetchInvoiceRefunds(invoiceId) {
  if (!supabase) return { status: "error", rows: [], message: "Supabase is not connected." }
  if (!INVOICE_ID_PATTERN.test(String(invoiceId || ""))) return { status: "error", rows: [], message: "The refunds for this invoice could not be loaded." }
  const refunds = await supabase
    .from("payment_refunds")
    .select("id, invoice_id, amount, status")
    .eq("invoice_id", invoiceId)
    .eq("status", "processed")
    .order("created_at", { ascending: true })
  if (refunds.error) {
    if (refunds.error.code === "42P01" || refunds.error.code === "PGRST205") return { status: "ready", rows: [], message: "" }
    return { status: "error", rows: [], message: "The refunds for this invoice could not be loaded." }
  }
  return { status: "ready", rows: refunds.data || [], message: "" }
}

const RECORDED_PAYMENT_PAGE = 1000

export async function fetchRecordedInvoiceRevenue() {
  if (!supabase) return { status: "error", amount: null, message: "Supabase is not connected." }
  let paise = 0
  let from = 0
  for (;;) {
    const page = await supabase
      .from("invoice_payments")
      .select("amount, invoice:invoices!inner(status)")
      .eq("status", "recorded")
      .neq("invoice.status", "void")
      .order("id", { ascending: true })
      .range(from, from + RECORDED_PAYMENT_PAGE - 1)
    if (page.error) return { status: "error", amount: null, message: invoicePaymentMessage(page.error, "load") }
    const rows = page.data ?? []
    for (const row of rows) {
      const cents = moneyPaise(row.amount)
      if (cents == null) return { status: "error", amount: null, message: "A recorded payment amount could not be read." }
      paise += cents
    }
    if (rows.length < RECORDED_PAYMENT_PAGE) break
    from += RECORDED_PAYMENT_PAGE
  }

  from = 0
  for (;;) {
    const page = await supabase
      .from("payment_refunds")
      .select("amount, invoice:invoices!inner(status)")
      .eq("status", "processed")
      .neq("invoice.status", "void")
      .order("id", { ascending: true })
      .range(from, from + RECORDED_PAYMENT_PAGE - 1)
    if (page.error) {
      if (page.error.code === "42P01" || page.error.code === "PGRST205") return { status: "ready", amount: paise / 100, message: "" }
      return { status: "error", amount: null, message: "A processed refund amount could not be read." }
    }
    const rows = page.data ?? []
    for (const row of rows) {
      const cents = moneyPaise(row.amount)
      if (cents == null) return { status: "error", amount: null, message: "A processed refund amount could not be read." }
      paise -= cents
    }
    if (rows.length < RECORDED_PAYMENT_PAGE) return { status: "ready", amount: Math.max(0, paise) / 100, message: "" }
    from += RECORDED_PAYMENT_PAGE
  }
}

function dateInRange(value, from, to) {
  if (!from && !to) return true
  const key = String(value || "").slice(0, 10)
  if (!/^\d{4}-\d{2}-\d{2}$/.test(key)) return false
  if (from && key < from) return false
  if (to && key > to) return false
  return true
}

export async function fetchRecordedInvoiceRevenueByMonth({ from: rangeFrom = "", to: rangeTo = "" } = {}) {
  if (!supabase) return { status: "error", months: [], message: "Unable to load revenue overview." }
  const totals = new Map()
  let skippedDates = 0
  let from = 0
  for (;;) {
    const page = await supabase
      .from("invoice_payments")
      .select("amount, paid_on, invoice:invoices!inner(status)")
      .eq("status", "recorded")
      .neq("invoice.status", "void")
      .order("id", { ascending: true })
      .range(from, from + RECORDED_PAYMENT_PAGE - 1)
    if (page.error) return { status: "error", months: [], message: "Unable to load revenue overview." }
    const rows = page.data ?? []
    for (const row of rows) {
      const cents = moneyPaise(row.amount)
      if (cents == null) return { status: "error", months: [], message: "Unable to load revenue overview." }
      if (!dateInRange(row.paid_on, rangeFrom, rangeTo)) continue
      const month = paymentMonth(row.paid_on)
      if (!month) {
        skippedDates += 1
        continue
      }
      totals.set(month, (totals.get(month) || 0) + cents)
    }
    if (rows.length < RECORDED_PAYMENT_PAGE) break
    from += RECORDED_PAYMENT_PAGE
  }

  from = 0
  for (;;) {
    const page = await supabase
      .from("payment_refunds")
      .select("amount, created_at, invoice:invoices!inner(status)")
      .eq("status", "processed")
      .neq("invoice.status", "void")
      .order("id", { ascending: true })
      .range(from, from + RECORDED_PAYMENT_PAGE - 1)
    if (page.error) {
      if (page.error.code !== "42P01" && page.error.code !== "PGRST205") {
        return { status: "error", months: [], message: "Unable to load revenue overview." }
      }
      break
    }
    const rows = page.data ?? []
    for (const row of rows) {
      const cents = moneyPaise(row.amount)
      if (cents == null) return { status: "error", months: [], message: "Unable to load revenue overview." }
      if (!dateInRange(row.created_at, rangeFrom, rangeTo)) continue
      const month = paymentMonth(row.created_at)
      if (!month) {
        skippedDates += 1
        continue
      }
      totals.set(month, Math.max(0, (totals.get(month) || 0) - cents))
    }
    if (rows.length < RECORDED_PAYMENT_PAGE) break
    from += RECORDED_PAYMENT_PAGE
  }

  const months = [...totals.entries()]
    .sort(([left], [right]) => left.localeCompare(right))
    .map(([key, paise]) => ({ key, label: monthLabel(key), amount: paise / 100 }))
  const warning = skippedDates === 0
    ? ""
    : skippedDates === 1
      ? "A payment with an unreadable date was left out of the monthly totals."
      : "Payments with unreadable dates were left out of the monthly totals."
  return { status: "ready", months, message: "", warning }
}

function paymentMonth(value) {
  const match = /^(\d{4})-(\d{2})/.exec(String(value || ""))
  if (!match) return ""
  const month = Number(match[2])
  if (month < 1 || month > 12) return ""
  return `${match[1]}-${match[2]}`
}

function monthLabel(key) {
  const [year, month] = key.split("-")
  return new Intl.DateTimeFormat("en-US", { month: "short", year: "numeric" }).format(new Date(Number(year), Number(month) - 1, 1))
}

export async function fetchSentInvoiceOutstanding() {
  if (!supabase) return { status: "error", amount: null, message: "Supabase is not connected." }
  const totals = new Map()
  let from = 0
  for (;;) {
    const page = await supabase
      .from("invoices")
      .select("id, total_amount")
      .eq("status", "sent")
      .order("id", { ascending: true })
      .range(from, from + RECORDED_PAYMENT_PAGE - 1)
    if (page.error) return { status: "error", amount: null, message: invoiceLoadMessage(page.error) }
    const rows = page.data ?? []
    for (const row of rows) {
      const cents = moneyPaise(row.total_amount)
      if (cents == null) return { status: "error", amount: null, message: "A sent invoice total could not be read." }
      totals.set(row.id, cents)
    }
    if (rows.length < RECORDED_PAYMENT_PAGE) break
    from += RECORDED_PAYMENT_PAGE
  }
  if (totals.size === 0) return { status: "ready", amount: 0, message: "" }

  const paid = new Map()
  const ids = [...totals.keys()]
  for (let index = 0; index < ids.length; index += 100) {
    const loaded = await loadRecordedPaise(ids.slice(index, index + 100), paid)
    if (loaded) return loaded
  }

  let outstanding = 0
  for (const [id, total] of totals) {
    const remainder = total - (paid.get(id) || 0)
    if (remainder > 0) outstanding += remainder
  }
  return { status: "ready", amount: outstanding / 100, message: "" }
}

export async function fetchClientInvoiceSummary(userId) {
  if (!supabase) return { status: "error", message: "Supabase is not connected." }
  if (!userId) return { status: "error", message: "The invoice totals for this client could not be loaded." }
  const invoices = []
  let from = 0
  for (;;) {
    const page = await supabase
      .from("invoices")
      .select("id, status, total_amount, due_date")
      .eq("client_user_id", userId)
      .in("status", ["sent", "paid"])
      .order("id", { ascending: true })
      .range(from, from + RECORDED_PAYMENT_PAGE - 1)
    if (page.error) return { status: "error", message: invoiceLoadMessage(page.error) }
    const rows = page.data ?? []
    invoices.push(...rows)
    if (rows.length < RECORDED_PAYMENT_PAGE) break
    from += RECORDED_PAYMENT_PAGE
  }
  if (invoices.length === 0) return { status: "empty", message: "" }

  const paid = new Map()
  const ids = invoices.map((row) => row.id)
  for (let index = 0; index < ids.length; index += 100) {
    const loaded = await loadRecordedPaise(ids.slice(index, index + 100), paid)
    if (loaded) return { status: "error", message: loaded.message }
  }

  const today = localDateKey()
  let totalPaise = 0
  let recorded = 0
  let outstanding = 0
  let overdue = 0
  for (const invoice of invoices) {
    const total = moneyPaise(invoice.total_amount)
    const paidPaise = paid.get(invoice.id) || 0
    if (total == null) return { status: "error", message: "An invoice total could not be read." }
    totalPaise += total
    recorded += paidPaise
    const remainder = invoice.status === "paid" ? 0 : Math.max(0, total - paidPaise)
    outstanding += remainder
    if (invoiceIsOverdue(invoice, paidPaise, today)) overdue += remainder
  }
  return { status: "ready", message: "", totalPaise, recordedPaise: recorded, outstandingPaise: outstanding, overduePaise: overdue }
}

async function loadRecordedPaise(invoiceIds, paid) {
  let from = 0
  for (;;) {
    const page = await supabase
      .from("invoice_payments")
      .select("invoice_id, amount")
      .eq("status", "recorded")
      .in("invoice_id", invoiceIds)
      .order("id", { ascending: true })
      .range(from, from + RECORDED_PAYMENT_PAGE - 1)
    if (page.error) return { status: "error", amount: null, message: invoicePaymentMessage(page.error, "load") }
    const rows = page.data ?? []
    for (const row of rows) {
      const cents = moneyPaise(row.amount)
      if (cents == null) return { status: "error", amount: null, message: "A recorded payment amount could not be read." }
      paid.set(row.invoice_id, (paid.get(row.invoice_id) || 0) + cents)
    }
    if (rows.length < RECORDED_PAYMENT_PAGE) break
    from += RECORDED_PAYMENT_PAGE
  }

  from = 0
  for (;;) {
    const page = await supabase
      .from("payment_refunds")
      .select("invoice_id, amount")
      .eq("status", "processed")
      .in("invoice_id", invoiceIds)
      .order("id", { ascending: true })
      .range(from, from + RECORDED_PAYMENT_PAGE - 1)
    if (page.error) {
      if (page.error.code === "42P01" || page.error.code === "PGRST205") return null
      return { status: "error", amount: null, message: "A processed refund amount could not be read." }
    }
    const rows = page.data ?? []
    for (const row of rows) {
      const cents = moneyPaise(row.amount)
      if (cents == null) return { status: "error", amount: null, message: "A processed refund amount could not be read." }
      paid.set(row.invoice_id, Math.max(0, (paid.get(row.invoice_id) || 0) - cents))
    }
    if (rows.length < RECORDED_PAYMENT_PAGE) return null
    from += RECORDED_PAYMENT_PAGE
  }
}

const CLIENT_INVOICE_LIMIT = 200
const CLIENT_INVOICE_COLUMNS = `
  id, invoice_number, client_user_id, project_id, issue_date, due_date,
  subtotal, tax_rate, tax_amount, total_amount, status, notes
`
const CLIENT_VISIBLE_STATUSES = ["sent", "paid", "void"]

async function signedInUserId() {
  const { data, error } = await supabase.auth.getUser()
  const userId = data?.user?.id
  if (error || !userId) return ""
  return userId
}

function unavailableClientInvoice() {
  return {
    status: "unavailable",
    invoice: null,
    items: [],
    payments: [],
    refunds: [],
    projectName: "",
    message: "This invoice is unavailable.",
  }
}

async function loadPagedRows(fetchPage) {
  const rows = []
  let from = 0
  for (;;) {
    const page = await fetchPage(from, from + RECORDED_PAYMENT_PAGE - 1)
    if (page.error) return { rows: [], error: page.error }
    const batch = page.data ?? []
    rows.push(...batch)
    if (batch.length < RECORDED_PAYMENT_PAGE) return { rows, error: null }
    from += RECORDED_PAYMENT_PAGE
  }
}

async function loadClientPayments(invoiceIds) {
  const rows = []
  for (let index = 0; index < invoiceIds.length; index += 100) {
    const ids = invoiceIds.slice(index, index + 100)
    const page = await loadPagedRows((start, end) => supabase
      .from("invoice_payments")
      .select("id, invoice_id, amount, paid_on, method, reference, notes, status, created_at")
      .in("invoice_id", ids)
      .order("id", { ascending: true })
      .range(start, end))
    if (page.error) return page
    rows.push(...page.rows)
  }
  rows.sort(compareClientPayments)
  return { rows, error: null }
}

function compareClientPayments(left, right) {
  const byDate = String(right.paid_on || "").localeCompare(String(left.paid_on || ""))
  if (byDate !== 0) return byDate
  return String(right.created_at || "").localeCompare(String(left.created_at || ""))
}

function paymentsByInvoice(rows) {
  const byInvoice = new Map()
  for (const payment of rows) {
    const list = byInvoice.get(payment.invoice_id) || []
    list.push(payment)
    byInvoice.set(payment.invoice_id, list)
  }
  return byInvoice
}

export async function fetchClientInvoices() {
  const empty = { status: "error", invoices: [], truncated: false, message: "Supabase is not connected." }
  if (!supabase) return empty
  const userId = await signedInUserId()
  if (!userId) return { ...empty, message: "Sign in to view invoices." }

  const invoices = await supabase
    .from("invoices")
    .select("id, invoice_number, status, issue_date, due_date, tax_amount, total_amount")
    .eq("client_user_id", userId)
    .order("issue_date", { ascending: false })
    .order("id", { ascending: false })
    .limit(CLIENT_INVOICE_LIMIT + 1)
  if (invoices.error) return { ...empty, message: invoiceLoadMessage(invoices.error) }

  const loaded = invoices.data ?? []
  const truncated = loaded.length > CLIENT_INVOICE_LIMIT
  const rows = truncated ? loaded.slice(0, CLIENT_INVOICE_LIMIT) : loaded
  if (rows.length === 0) return { status: "ready", invoices: [], truncated: false, message: "" }

  const payments = await loadClientPayments(rows.map((row) => row.id))
  if (payments.error) return { ...empty, message: invoicePaymentMessage(payments.error, "load") }
  const refunds = await loadClientRefunds(rows.map((row) => row.id))
  if (refunds.error) return { ...empty, message: "The refunds for these invoices could not be loaded." }

  const byInvoice = paymentsByInvoice(payments.rows)
  const refundsByInvoice = paymentsByInvoice(refunds.rows)
  return {
    status: "ready",
    invoices: rows.map((row) => ({
      ...row,
      payments: byInvoice.get(row.id) || [],
      refunds: refundsByInvoice.get(row.id) || [],
    })),
    truncated,
    message: "",
  }
}

export async function fetchClientInvoice(invoiceId) {
  const failed = { status: "error", invoice: null, items: [], payments: [], refunds: [], projectName: "", message: "Supabase is not connected." }
  if (!supabase) return failed
  const userId = await signedInUserId()
  if (!userId) return { ...failed, message: "Sign in to view invoices." }
  if (!INVOICE_ID_PATTERN.test(String(invoiceId || ""))) return unavailableClientInvoice()

  const invoice = await supabase
    .from("invoices")
    .select(CLIENT_INVOICE_COLUMNS)
    .eq("id", invoiceId)
    .eq("client_user_id", userId)
    .maybeSingle()
  if (invoice.error) {
    if (invoice.error.code === "42501" || invoice.error.code === "22P02") return unavailableClientInvoice()
    return { ...failed, message: invoiceLoadMessage(invoice.error) }
  }

  const row = invoice.data
  if (!row || row.client_user_id !== userId || !CLIENT_VISIBLE_STATUSES.includes(row.status)) return unavailableClientInvoice()

  const items = await loadPagedRows((start, end) => supabase
    .from("invoice_items")
    .select("id, description, quantity, unit_price, line_total")
    .eq("invoice_id", row.id)
    .order("created_at", { ascending: true })
    .order("id", { ascending: true })
    .range(start, end))
  if (items.error) return { ...failed, message: items.error.code === "42501" ? "This invoice is unavailable." : "The invoice lines could not be loaded." }

  let projectName = ""
  if (row.project_id != null) {
    const project = await supabase.from("projects").select("id, name").eq("id", row.project_id).maybeSingle()
    if (!project.error) projectName = project.data?.name?.trim() || ""
  }

  const payments = await loadClientPayments([row.id])
  if (payments.error) {
    return { ...failed, message: payments.error.code === "42501" ? "This invoice is unavailable." : invoicePaymentMessage(payments.error, "load") }
  }
  const refunds = await loadClientRefunds([row.id])
  if (refunds.error) {
    return { ...failed, message: "The refunds for this invoice could not be loaded." }
  }

  return {
    status: "ready",
    invoice: row,
    items: items.rows,
    payments: payments.rows,
    refunds: refunds.rows,
    projectName,
    message: "",
  }
}

async function loadClientRefunds(invoiceIds) {
  if (!invoiceIds.length) return { rows: [], error: null }
  const refunds = await supabase
    .from("payment_refunds")
    .select("id, invoice_id, amount, status")
    .in("invoice_id", invoiceIds)
    .eq("status", "processed")
  if (refunds.error) {
    if (refunds.error.code === "42P01" || refunds.error.code === "PGRST205") return { rows: [], error: null }
    return { rows: [], error: refunds.error }
  }
  return { rows: refunds.data || [], error: null }
}

export async function createInvoicePayment(payment) {
  if (!supabase) return { ok: false, message: "Supabase is not connected." }
  if (!INVOICE_ID_PATTERN.test(String(payment?.invoiceId || ""))) return { ok: false, message: "This payment could not be recorded." }
  const amount = moneyAmount(payment.amount)
  if (amount == null || amount <= 0) return { ok: false, message: "Enter an amount greater than zero." }
  const method = payment.method || null
  if (method && !INVOICE_PAYMENT_METHODS.some(([value]) => value === method)) return { ok: false, message: "Choose a payment method from the list." }
  const idempotencyKey = String(payment.idempotencyKey || "").trim() || null
  if (idempotencyKey && (idempotencyKey.length < 8 || idempotencyKey.length > 80)) {
    return { ok: false, message: "This payment could not be recorded." }
  }
  const created = await supabase
    .from("invoice_payments")
    .insert({
      invoice_id: payment.invoiceId,
      client_user_id: payment.clientUserId,
      amount,
      paid_on: payment.paidOn,
      method,
      reference: payment.reference?.trim() || null,
      notes: payment.notes?.trim() || null,
      idempotency_key: idempotencyKey,
    })
    .select("id")
    .maybeSingle()
  if (created.error || !created.data?.id) return { ok: false, message: invoicePaymentMessage(created.error) }
  return { ok: true }
}

export async function updateInvoicePayment(payment) {
  if (!supabase) return { ok: false, message: "Supabase is not connected." }
  if (!INVOICE_ID_PATTERN.test(String(payment?.paymentId || ""))) return { ok: false, message: "This payment could not be updated." }
  const amount = moneyAmount(payment.amount)
  if (amount == null || amount <= 0) return { ok: false, message: "Enter an amount greater than zero." }
  if (!payment.paidOn) return { ok: false, message: "Paid date is required." }
  const method = payment.method || null
  if (method && !INVOICE_PAYMENT_METHODS.some(([value]) => value === method)) return { ok: false, message: "Choose a payment method from the list." }
  const reference = String(payment.reference || "").trim() || null
  const notes = String(payment.notes || "").trim() || null
  if (reference && reference.length > 80) return { ok: false, message: "Reference must be 80 characters or fewer." }
  if (notes && notes.length > 1000) return { ok: false, message: "Notes must be 1000 characters or fewer." }
  const updated = await supabase
    .from("invoice_payments")
    .update({ amount, paid_on: payment.paidOn, method, reference, notes })
    .eq("id", payment.paymentId)
    .eq("status", "recorded")
    .select("id")
    .maybeSingle()
  if (updated.error) return { ok: false, message: invoicePaymentMessage(updated.error, "update") }
  if (!updated.data?.id) return { ok: false, message: "This payment could not be updated. Only a recorded payment can be edited." }
  return { ok: true }
}

export function paymentNotesWithVoidReason(notes, reason) {
  const cleanReason = String(reason || "").trim()
  if (!cleanReason) return { notes: null, error: "Enter a reason for voiding this payment." }
  const line = `Void reason: ${cleanReason}`
  const existing = String(notes || "").trim()
  const next = existing ? `${existing}\n${line}` : line
  if (next.length > 1000) return { notes: null, error: "The void reason does not fit in the payment notes. Shorten the reason and try again." }
  return { notes: next, error: "" }
}

export async function voidInvoicePayment(payment) {
  if (!supabase) return { ok: false, message: "Supabase is not connected." }
  if (!INVOICE_ID_PATTERN.test(String(payment?.paymentId || ""))) return { ok: false, message: "This payment could not be voided." }
  const notes = paymentNotesWithVoidReason(payment.notes, payment.reason)
  if (notes.error) return { ok: false, message: notes.error }
  const updated = await supabase
    .from("invoice_payments")
    .update({ status: "void", notes: notes.notes })
    .eq("id", payment.paymentId)
    .eq("status", "recorded")
    .select("id, status")
    .maybeSingle()
  if (updated.error) return { ok: false, message: invoicePaymentMessage(updated.error, "void") }
  if (!updated.data?.id || updated.data.status !== "void") return { ok: false, message: "This payment could not be voided. Only a recorded payment can be voided." }
  return { ok: true }
}

function invoicePaymentMessage(error, action = "record") {
  const text = `${error?.code || ""} ${error?.message || ""}`
  if (/cannot exceed the invoice total/i.test(text)) return "Recorded payments cannot exceed the invoice total."
  if (/only be saved for a sent or paid invoice|only be added to a sent or paid invoice/i.test(text)) {
    return "A recorded payment can only be saved for a sent or paid invoice."
  }
  if (/payment client must match/i.test(text)) return "The payment client must match the invoice client."
  if (/invoice_payments_recorded_reference_uidx|invoice_payments_idempotency_uidx|duplicate key/i.test(text)) {
    return "This payment was already recorded."
  }
  if (/PGRST205|42P01|could not find the table/i.test(text)) return "Invoice payments are not available."
  if (error?.code === "42501") {
    if (action === "load") return "This account cannot read invoice payments."
    if (action === "update") return "This account cannot edit payments for this invoice."
    if (action === "void") return "This account cannot void payments for this invoice."
    return "This account cannot record payments for this invoice."
  }
  if (action === "load") return "The payments for this invoice could not be loaded."
  if (action === "update") return "The payment could not be updated."
  if (action === "void") return "The payment could not be voided."
  return "The payment could not be recorded."
}

function invoiceDetailMessage(error) {
  const text = `${error.code || ""} ${error.message || ""}`
  if (/PGRST205|42P01|could not find the table/i.test(text)) return "The invoices table is not available."
  if (error.code === "42501") return "This account cannot read invoices."
  return "The invoice could not be loaded."
}

function invoiceLoadMessage(error) {
  const text = `${error.code || ""} ${error.message || ""}`
  if (/PGRST205|42P01|could not find the table/i.test(text)) {
    return "The invoices table is not available. Nothing is shown as an empty list."
  }
  if (error.code === "42501") return "This account cannot read invoices."
  return "The invoice list could not be loaded."
}

export async function fetchInvoiceProjects(clientUserId) {
  if (!supabase) return { rows: [], status: "error", message: "Supabase is not connected." }
  if (!clientUserId) return { rows: [], status: "ready", message: "" }
  const { data, error } = await supabase
    .from("projects")
    .select("id, name")
    .eq("client_user_id", clientUserId)
    .order("name")
    .limit(200)
  if (error) return { rows: [], status: "error", message: "Projects for this client could not be loaded." }
  return { rows: data ?? [], status: "ready", message: "" }
}

const INVOICE_STATUS_TRANSITIONS = {
  draft: ["sent", "void"],
  sent: ["paid", "void"],
  paid: ["void"],
}

export async function updateInvoiceStatus(invoiceId, fromStatus, toStatus) {
  if (!supabase) return { ok: false, message: "Supabase is not connected." }
  if (!INVOICE_ID_PATTERN.test(String(invoiceId || ""))) return { ok: false, message: "This invoice could not be updated." }
  if (!INVOICE_STATUS_TRANSITIONS[fromStatus]?.includes(toStatus)) {
    return { ok: false, message: "That invoice status change is not allowed." }
  }
  const updated = await supabase
    .from("invoices")
    .update({ status: toStatus })
    .eq("id", invoiceId)
    .eq("status", fromStatus)
    .select("status")
    .maybeSingle()
  if (updated.error) return { ok: false, message: invoiceStatusMessage(updated.error) }
  if (!updated.data) return { ok: false, changed: true, message: "The invoice status changed, and the page has been refreshed." }
  if (updated.data.status !== toStatus) return { ok: false, message: "The stored invoice status did not match the requested status." }
  return { ok: true, status: updated.data.status }
}

function invoiceStatusMessage(error) {
  const text = `${error?.code || ""} ${error?.message || ""}`
  if (/marked paid only when recorded payments equal/i.test(text)) {
    return "An invoice can be marked paid only when recorded payments equal the invoice total."
  }
  if (/return to sent only when recorded payments are below/i.test(text)) {
    return "A paid invoice can return to sent only when recorded payments are below the invoice total."
  }
  if (/status change is not allowed/i.test(text)) return "That invoice status change is not allowed."
  if (/project must belong/i.test(text)) return "That project does not belong to the selected client."
  if (error?.code === "42501") return "This account cannot update invoices."
  return "The invoice status could not be changed."
}

export async function updateInvoiceDraft(invoiceId, form, originalItemIds) {
  if (!supabase) return { ok: false, message: "Supabase is not connected." }
  if (!INVOICE_ID_PATTERN.test(String(invoiceId || ""))) return { ok: false, message: "This invoice could not be updated." }
  const payload = invoiceUpdatePayload(form, originalItemIds)
  if (!payload) return { ok: false, message: "Check the invoice fields, then save the changes again." }

  const saved = await supabase.rpc("save_invoice_draft", {
    p_invoice_id: invoiceId,
    p_client_user_id: payload.invoice.client_user_id,
    p_project_id: payload.invoice.project_id,
    p_issue_date: payload.invoice.issue_date,
    p_due_date: payload.invoice.due_date,
    p_tax_rate: payload.invoice.tax_rate,
    p_notes: payload.invoice.notes,
    p_items: payload.items,
  })
  if (saved.error) {
    const message = invoiceUpdateMessage(saved.error)
    return { ok: false, locked: /only a draft invoice can be edited/i.test(message), message }
  }
  return { ok: true }
}

function moneyAmount(value) {
  const paise = moneyPaise(value)
  if (paise == null) return null
  return Number((paise / 100).toFixed(2))
}

function invoiceUpdateMessage(error) {
  const text = `${error?.code || ""} ${error?.message || ""}`
  if (/invoice number cannot be changed/i.test(text)) return "The invoice number cannot be changed."
  if (/status change is not allowed/i.test(text)) return "Only a draft invoice can be edited."
  if (/project must belong/i.test(text)) return "That project does not belong to the selected client."
  if (/due_date|due date/i.test(text)) return "The due date cannot be earlier than the issue date."
  if (/only a draft invoice can be edited/i.test(text)) return "Only a draft invoice can be edited."
  if (/PGRST202|save_invoice_draft|could not find the function/i.test(text)) {
    return "Draft saving is not available until the invoice integrity migration has been run."
  }
  if (error?.code === "42501") return "This account cannot edit invoices."
  return "The invoice could not be saved."
}

export async function deleteInvoice(invoiceId) {
  if (!supabase) return { ok: false, message: "Supabase is not connected." }
  if (!INVOICE_ID_PATTERN.test(String(invoiceId || ""))) return { ok: false, message: "This invoice could not be deleted." }
  const removed = await supabase.from("invoices").delete().eq("id", invoiceId).eq("status", "draft").select("id")
  if (removed.error) return { ok: false, message: invoiceDeleteMessage(removed.error) }
  if (removed.data?.length !== 1) return { ok: false, message: "Only a draft invoice can be deleted." }
  return { ok: true }
}

function invoiceDeleteMessage(error) {
  const text = `${error?.code || ""} ${error?.message || ""}`
  if (/only a draft invoice can be deleted/i.test(text)) return "Only a draft invoice can be deleted."
  if (/invoice_payments|foreign key|violates foreign key/i.test(text)) return "This invoice could not be deleted because a payment is still attached to it."
  if (error?.code === "42501") return "This account cannot delete invoices."
  return "The invoice could not be deleted."
}

export async function createInvoiceDraft(form) {
  if (!supabase) return { ok: false, message: "Supabase is not connected." }
  const payload = invoiceSavePayload(form)
  if (!payload || payload.invoice.tax_rate == null) return { ok: false, message: "Check the invoice fields, then save the draft again." }

  const created = await supabase.from("invoices").insert(payload.invoice).select("id, invoice_number").single()
  if (created.error || !created.data?.id) return { ok: false, message: invoiceSaveMessage(created.error) }

  const lines = payload.items.map((item) => ({ ...item, invoice_id: created.data.id }))
  const savedLines = await supabase.from("invoice_items").insert(lines).select("id")
  if (!savedLines.error && savedLines.data?.length === lines.length) {
    return { ok: true, invoiceNumber: created.data.invoice_number }
  }

  const removed = await supabase.from("invoices").delete().eq("id", created.data.id).select("id")
  if (!removed.error && removed.data?.length === 1) {
    return { ok: false, message: "Invoice creation failed, and the unfinished draft was removed." }
  }
  const number = created.data.invoice_number || "without a number"
  return {
    ok: false,
    message: `Draft invoice ${number} was created, but its line items could not be saved. The draft could not be removed.`,
  }
}

function invoiceSaveMessage(error) {
  const text = `${error?.code || ""} ${error?.message || ""}`
  if (/project must belong/i.test(text)) return "That project does not belong to the selected client."
  if (/due_date|due date/i.test(text)) return "The due date cannot be earlier than the issue date."
  if (error?.code === "42501") return "This account cannot create invoices."
  return "The invoice could not be saved."
}
