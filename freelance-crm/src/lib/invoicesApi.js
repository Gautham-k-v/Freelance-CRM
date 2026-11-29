import { supabase } from "./supabase.js"
import { invoiceSavePayload, invoiceUpdatePayload } from "./invoiceValidation.js"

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

export function invoiceIsOverdue(invoice, today = localDateKey()) {
  return invoice?.status === "sent" && Boolean(invoice.due_date) && invoice.due_date < today
}

export async function fetchInvoices() {
  if (!supabase) return { rows: [], status: "error", message: "Supabase is not connected." }
  const { data, error } = await supabase
    .from("invoices")
    .select(INVOICE_COLUMNS)
    .order("created_at", { ascending: false })
    .limit(200)
  if (error) return { rows: [], status: "error", message: invoiceLoadMessage(error) }
  return { rows: data ?? [], status: "ready", message: "" }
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
  const { data, error } = await supabase
    .from("invoice_payments")
    .select("id, amount, paid_on, method, reference, notes, status, created_at")
    .eq("invoice_id", invoiceId)
    .order("paid_on", { ascending: false })
    .order("created_at", { ascending: false })
  if (error) return { status: "error", rows: [], message: invoicePaymentMessage(error, "load") }
  return { status: "ready", rows: data ?? [], message: "" }
}

const RECORDED_PAYMENT_PAGE = 1000

export async function fetchRecordedInvoiceRevenue() {
  if (!supabase) return { status: "error", amount: null, message: "Supabase is not connected." }
  let paise = 0
  let from = 0
  for (;;) {
    const page = await supabase
      .from("invoice_payments")
      .select("amount")
      .eq("status", "recorded")
      .order("id", { ascending: true })
      .range(from, from + RECORDED_PAYMENT_PAGE - 1)
    if (page.error) return { status: "error", amount: null, message: invoicePaymentMessage(page.error, "load") }
    const rows = page.data ?? []
    for (const row of rows) {
      const cents = paymentPaise(row.amount)
      if (cents == null) return { status: "error", amount: null, message: "A recorded payment amount could not be read." }
      paise += cents
    }
    if (rows.length < RECORDED_PAYMENT_PAGE) return { status: "ready", amount: paise / 100, message: "" }
    from += RECORDED_PAYMENT_PAGE
  }
}

export async function fetchRecordedInvoiceRevenueByMonth() {
  if (!supabase) return { status: "error", months: [], message: "Unable to load revenue overview." }
  const totals = new Map()
  let from = 0
  for (;;) {
    const page = await supabase
      .from("invoice_payments")
      .select("amount, paid_on")
      .eq("status", "recorded")
      .order("id", { ascending: true })
      .range(from, from + RECORDED_PAYMENT_PAGE - 1)
    if (page.error) return { status: "error", months: [], message: "Unable to load revenue overview." }
    const rows = page.data ?? []
    for (const row of rows) {
      const cents = paymentPaise(row.amount)
      const month = paymentMonth(row.paid_on)
      if (cents == null || !month) return { status: "error", months: [], message: "Unable to load revenue overview." }
      totals.set(month, (totals.get(month) || 0) + cents)
    }
    if (rows.length < RECORDED_PAYMENT_PAGE) break
    from += RECORDED_PAYMENT_PAGE
  }
  const months = [...totals.entries()]
    .sort(([left], [right]) => left.localeCompare(right))
    .map(([key, paise]) => ({ key, label: monthLabel(key), amount: paise / 100 }))
  return { status: "ready", months, message: "" }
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

function paymentPaise(value) {
  const number = Number(value)
  if (!Number.isFinite(number)) return null
  return Math.round(number * 100)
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
      const cents = paymentPaise(row.total_amount)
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
      const cents = paymentPaise(row.amount)
      if (cents == null) return { status: "error", amount: null, message: "A recorded payment amount could not be read." }
      paid.set(row.invoice_id, (paid.get(row.invoice_id) || 0) + cents)
    }
    if (rows.length < RECORDED_PAYMENT_PAGE) return null
    from += RECORDED_PAYMENT_PAGE
  }
}

export async function fetchClientInvoices() {
  if (!supabase) return { status: "error", invoices: [], message: "Supabase is not connected." }
  const { data: userData, error: userError } = await supabase.auth.getUser()
  const userId = userData?.user?.id
  if (userError || !userId) return { status: "error", invoices: [], message: "Sign in to view invoices." }

  const invoices = await supabase
    .from("invoices")
    .select("id, invoice_number, status, issue_date, due_date, total_amount")
    .eq("client_user_id", userId)
    .order("issue_date", { ascending: false })
    .order("id", { ascending: false })
    .limit(200)
  if (invoices.error) return { status: "error", invoices: [], message: invoiceLoadMessage(invoices.error) }

  const rows = invoices.data ?? []
  if (rows.length === 0) return { status: "ready", invoices: [], message: "" }

  const payments = await supabase
    .from("invoice_payments")
    .select("id, invoice_id, amount, paid_on, method, reference, notes, status, created_at")
    .in("invoice_id", rows.map((row) => row.id))
    .order("paid_on", { ascending: false })
    .order("created_at", { ascending: false })
  if (payments.error) return { status: "error", invoices: [], message: invoicePaymentMessage(payments.error, "load") }

  const byInvoice = new Map()
  for (const payment of payments.data ?? []) {
    const list = byInvoice.get(payment.invoice_id) || []
    list.push(payment)
    byInvoice.set(payment.invoice_id, list)
  }
  return {
    status: "ready",
    invoices: rows.map((row) => ({ ...row, payments: byInvoice.get(row.id) || [] })),
    message: "",
  }
}

export async function createInvoicePayment(payment) {
  if (!supabase) return { ok: false, message: "Supabase is not connected." }
  if (!INVOICE_ID_PATTERN.test(String(payment?.invoiceId || ""))) return { ok: false, message: "This payment could not be recorded." }
  const amount = Math.round(Number(payment.amount) * 100) / 100
  if (!Number.isFinite(amount) || amount <= 0) return { ok: false, message: "Enter an amount greater than zero." }
  const method = payment.method || null
  if (method && !INVOICE_PAYMENT_METHODS.some(([value]) => value === method)) return { ok: false, message: "Choose a payment method from the list." }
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
    })
    .select("id")
    .maybeSingle()
  if (created.error || !created.data?.id) return { ok: false, message: invoicePaymentMessage(created.error) }
  return { ok: true }
}

function invoicePaymentMessage(error, action = "record") {
  const text = `${error?.code || ""} ${error?.message || ""}`
  if (/cannot exceed the invoice total/i.test(text)) return "Recorded payments cannot exceed the invoice total."
  if (/only be saved for a sent or paid invoice|only be added to a sent or paid invoice/i.test(text)) {
    return "A recorded payment can only be saved for a sent or paid invoice."
  }
  if (/payment client must match/i.test(text)) return "The payment client must match the invoice client."
  if (/PGRST205|42P01|could not find the table/i.test(text)) return "Invoice payments are not available."
  if (error?.code === "42501") {
    return action === "load" ? "This account cannot read invoice payments." : "This account cannot record payments for this invoice."
  }
  return action === "load" ? "The payments for this invoice could not be loaded." : "The payment could not be recorded."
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

  const current = await supabase.from("invoices").select("id, status").eq("id", invoiceId).maybeSingle()
  if (current.error) return { ok: false, message: invoiceUpdateMessage(current.error) }
  if (!current.data) return { ok: false, message: "This invoice is not stored." }
  if (current.data.status !== "draft") return { ok: false, locked: true, message: "Only a draft invoice can be edited." }

  const header = await supabase
    .from("invoices")
    .update(payload.invoice)
    .eq("id", invoiceId)
    .eq("status", "draft")
    .select("id, status")
    .maybeSingle()
  if (header.error) return { ok: false, message: invoiceUpdateMessage(header.error) }
  if (!header.data || header.data.status !== "draft") return { ok: false, locked: true, message: "Only a draft invoice can be edited." }

  if (payload.inserts.length) {
    const inserted = await supabase
      .from("invoice_items")
      .insert(payload.inserts.map((item) => ({ ...item, invoice_id: invoiceId })))
      .select("id")
    if (inserted.error || inserted.data?.length !== payload.inserts.length) {
      return { ok: false, partial: true, message: "The draft was partially updated. Its new line items were not all saved." }
    }
  }

  for (const item of payload.updates) {
    const updated = await supabase
      .from("invoice_items")
      .update({ description: item.description, quantity: item.quantity, unit_price: item.unit_price })
      .eq("id", item.id)
      .eq("invoice_id", invoiceId)
      .select("id")
      .maybeSingle()
    if (updated.error || !updated.data?.id) {
      return { ok: false, partial: true, message: "The draft was partially updated. Its line items were not all saved." }
    }
  }

  for (const itemId of payload.deletes) {
    const removed = await supabase.from("invoice_items").delete().eq("id", itemId).eq("invoice_id", invoiceId).select("id")
    if (removed.error || removed.data?.length !== 1) {
      return { ok: false, partial: true, message: "The draft was partially updated. A removed line could not be deleted." }
    }
  }

  return { ok: true }
}

function invoiceUpdateMessage(error) {
  const text = `${error?.code || ""} ${error?.message || ""}`
  if (/invoice number cannot be changed/i.test(text)) return "The invoice number cannot be changed."
  if (/status change is not allowed/i.test(text)) return "Only a draft invoice can be edited."
  if (/project must belong/i.test(text)) return "That project does not belong to the selected client."
  if (/due_date|due date/i.test(text)) return "The due date cannot be earlier than the issue date."
  if (error?.code === "42501") return "This account cannot edit invoices."
  return "The invoice could not be saved."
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
