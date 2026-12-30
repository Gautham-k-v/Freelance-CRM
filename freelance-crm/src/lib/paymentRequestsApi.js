import { supabase } from "./supabase.js"
import { fetchClients } from "./clientsApi.js"
import { fetchInvoices, outstandingPaise, recordedPaise } from "./invoicesApi.js"

const REQUEST_COLUMNS = `
  id, request_number, client_user_id, project_id, invoice_id, purpose, amount, amount_paise, currency,
  description, due_date, status, reserved_amount, created_at, cancelled_at,
  invoice:invoices!payment_requests_invoice_id_fkey (id, invoice_number, total_amount, status, due_date),
  project:projects!payment_requests_project_id_fkey (id, name),
  client:clients!payment_requests_client_user_id_fkey (
    user_id,
    company_name,
    profile:profiles!clients_user_id_fkey (full_name)
  )
`

function requestMessage(error, fallback) {
  const text = `${error?.message || ""} ${error?.details || ""}`.trim()
  if (/administrator/i.test(text)) return "Only an active administrator can manage payment requests."
  if (/remaining payable/i.test(text)) return "The requested amount cannot exceed the remaining payable balance."
  if (/final settlement/i.test(text)) return "A final settlement must request the remaining payable balance."
  if (/sent invoice/i.test(text)) return "Payment requests require a sent invoice with an outstanding balance."
  if (/does not belong/i.test(text) || /does not match/i.test(text)) return "The client, project, and invoice must belong together."
  if (/already submitted/i.test(text)) return "This payment request was already submitted."
  if (/no longer be cancelled/i.test(text)) return "This payment request can no longer be cancelled."
  if (/active client/i.test(text)) return "Choose an active client account."
  return fallback
}

export async function fetchPaymentRequests() {
  if (!supabase) return { rows: [], status: "error", message: "Supabase is not connected." }
  const { data, error } = await supabase
    .from("payment_requests")
    .select(REQUEST_COLUMNS)
    .order("created_at", { ascending: false })
    .limit(200)
  if (error) return { rows: [], status: "error", message: "Payment requests could not be loaded." }
  return { rows: data || [], status: "ready", message: "" }
}

export async function fetchPaymentRequest(requestId) {
  if (!supabase) return { status: "error", message: "Supabase is not connected.", row: null }
  const { data, error } = await supabase.from("payment_requests").select(REQUEST_COLUMNS).eq("id", requestId).maybeSingle()
  if (error) return { status: "error", message: "The payment request could not be loaded.", row: null }
  if (!data) return { status: "missing", message: "This payment request is unavailable.", row: null }
  return { status: "ready", message: "", row: data }
}

export async function fetchPaymentRequestLookups() {
  const [clients, invoices] = await Promise.all([fetchClients(), fetchInvoices()])
  if (clients.status !== "ready") return { status: "error", message: clients.message || "Clients could not be loaded.", clients: [], invoices: [] }
  if (invoices.status !== "ready") return { status: "error", message: invoices.message || "Invoices could not be loaded.", clients: [], invoices: [] }
  return {
    status: "ready",
    message: "",
    clients: clients.rows.filter((row) => row.profile?.status === "active"),
    invoices: invoices.rows.filter((row) => row.status === "sent"),
  }
}

export function invoiceOutstandingAmount(invoice) {
  const outstanding = outstandingPaise(invoice.total_amount, invoice.recordedPaise ?? recordedPaise([]))
  if (outstanding == null) return null
  return outstanding / 100
}

export async function createPaymentRequest(form) {
  if (!supabase) return { ok: false, message: "Supabase is not connected." }
  const { data, error } = await supabase.rpc("create_payment_request", {
    p_client_user_id: form.clientUserId,
    p_project_id: form.projectId ? Number(form.projectId) : null,
    p_invoice_id: form.invoiceId,
    p_purpose: form.purpose,
    p_amount: form.amount,
    p_description: form.description?.trim() || null,
    p_due_date: form.dueDate || null,
    p_idempotency_key: form.idempotencyKey,
  })
  if (error || !data?.id) return { ok: false, message: requestMessage(error, "The payment request could not be created.") }
  return { ok: true, row: data }
}

export async function fetchPaymentAttempts(requestId) {
  if (!supabase) return { rows: [], status: "error", message: "Supabase is not connected." }
  let query = supabase
    .from("payment_attempts")
    .select("id, payment_request_id, razorpay_payment_id, amount_paise, status, method, error_code, error_description, created_at")
    .order("created_at", { ascending: false })
    .limit(200)
  if (requestId) query = query.eq("payment_request_id", requestId)
  const { data, error } = await query
  if (error) return { rows: [], status: "error", message: "Payment attempts could not be loaded." }
  return { rows: data || [], status: "ready", message: "" }
}

export async function fetchPaymentRecoveryJobs() {
  if (!supabase) return { rows: [], status: "error", message: "Supabase is not connected." }
  const { data, error } = await supabase
    .from("payment_recovery_jobs")
    .select("id, payment_request_id, reason, status, attempt_count, next_attempt_at, last_error, created_at")
    .in("status", ["pending", "running", "exhausted"])
    .order("created_at", { ascending: false })
    .limit(100)
  if (error) return { rows: [], status: "error", message: "Payment recovery jobs could not be loaded." }
  return { rows: data || [], status: "ready", message: "" }
}

export async function reconcilePaymentRequest(requestId, reason = "lost_callback") {
  if (!supabase) return { ok: false, message: "Supabase is not connected." }
  const { data, error } = await supabase.functions.invoke("razorpay-reconcile", {
    body: { requestId, reason },
  })
  if (error || !data?.ok) return { ok: false, message: data?.error || "The payment could not be reconciled.", data }
  return { ok: true, data }
}

export async function fetchPaymentCaptures() {
  if (!supabase) return { rows: [], status: "error", message: "Supabase is not connected." }
  const { data, error } = await supabase
    .from("payment_captures")
    .select("id, payment_request_id, razorpay_payment_id, razorpay_order_id, amount, recorded, reconciliation_required, captured_at")
    .order("captured_at", { ascending: false })
    .limit(200)
  if (error) return { rows: [], status: "error", message: "Payment captures could not be loaded." }
  return { rows: data || [], status: "ready", message: "" }
}

export async function fetchPaymentReconciliations() {
  if (!supabase) return { rows: [], status: "error", message: "Supabase is not connected." }
  const { data, error } = await supabase
    .from("payment_reconciliations")
    .select("id, kind, status, detail, created_at, payment_request_id, invoice_id")
    .eq("status", "open")
    .order("created_at", { ascending: false })
    .limit(100)
  if (error) return { rows: [], status: "error", message: "Reconciliation items could not be loaded." }
  return { rows: data || [], status: "ready", message: "" }
}

export async function refundCapturedPayment(captureId, amount) {
  if (!supabase) return { ok: false, message: "Supabase is not connected." }
  const { data, error } = await supabase.functions.invoke("razorpay-refund", {
    body: { captureId, amount, idempotencyKey: crypto.randomUUID() },
  })
  if (error || !data?.ok) return { ok: false, message: data?.error || "The refund could not be completed." }
  return { ok: true, refund: data.refund }
}

export async function cancelPaymentRequest(requestId) {
  if (!supabase) return { ok: false, message: "Supabase is not connected." }
  const { data, error } = await supabase.rpc("cancel_payment_request", { p_request_id: requestId })
  if (error || !data?.id) return { ok: false, message: requestMessage(error, "The payment request could not be cancelled.") }
  return { ok: true, row: data }
}
