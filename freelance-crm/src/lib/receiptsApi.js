import { downloadTrustedReceiptPdf, receiptSignedUrlProblem } from "./signedDownloadUrl.js"
import { supabase } from "./supabase.js"

const RECEIPT_COLUMNS = `
  id, receipt_number, invoice_id, invoice_payment_id, payment_request_id, client_user_id,
  receipt_status, amount, currency, payment_date, invoice_number, request_number,
  client_name, generation_attempts, last_error, generated_at, created_at
`

export function receiptStatusLabel(status) {
  if (status === "pending" || status === "pending_phase_16c") return "Preparing"
  if (status === "processing") return "Preparing"
  if (status === "generated") return "Ready"
  if (status === "retryable_failed") return "Retrying"
  if (status === "terminal_failed") return "Needs attention"
  return status || "Preparing"
}

export function receiptFailureMessage(status) {
  if (status === "retryable_failed") return "The payment is recorded. Receipt preparation will retry automatically."
  if (status === "terminal_failed") return "The payment is recorded. Receipt preparation needs administrator attention."
  return ""
}

function amountPaise(value) {
  const match = String(value ?? "").trim().match(/^(\d+)(?:\.(\d{1,2}))?$/)
  if (!match) return null
  return Number(match[1]) * 100 + Number(`${match[2] || ""}00`.slice(0, 2))
}

export function receiptRefundSummary(receipt, refunds = []) {
  const paymentId = receipt?.invoice_payment_id
  const rows = (refunds || []).filter((row) => row.invoice_payment_id === paymentId)
  const processedPaise = rows
    .filter((row) => row.status === "processed")
    .reduce((sum, row) => sum + (amountPaise(row.amount) || 0), 0)
  const pending = rows.some((row) => row.status === "pending")
  const failedOnly = rows.length > 0 && rows.every((row) => row.status === "failed")
  const receiptPaise = amountPaise(receipt?.amount) || 0

  if (processedPaise <= 0 && pending) return "Refund pending"
  if (processedPaise <= 0 && failedOnly) return "Refund failed"
  if (processedPaise <= 0) return "Original payment"
  if (receiptPaise > 0 && processedPaise >= receiptPaise) return "Fully refunded"
  return "Partially refunded"
}

export async function fetchReceiptRefunds(receipts = []) {
  if (!supabase) return { rows: [], status: "error", message: "Supabase is not connected." }
  const paymentIds = [...new Set((receipts || []).map((row) => row.invoice_payment_id).filter(Boolean))]
  if (paymentIds.length === 0) return { rows: [], status: "ready", message: "" }
  const { data, error } = await supabase
    .from("payment_refunds")
    .select("id, invoice_payment_id, amount, status")
    .in("invoice_payment_id", paymentIds)
  if (error) {
    if (error.code === "42P01" || error.code === "PGRST205") return { rows: [], status: "ready", message: "" }
    return { rows: [], status: "error", message: "Refund status could not be loaded." }
  }
  return { rows: data || [], status: "ready", message: "" }
}

export async function fetchPaymentReceipts() {
  if (!supabase) return { rows: [], status: "error", message: "Supabase is not connected." }
  const { data, error } = await supabase
    .from("payment_receipts")
    .select(RECEIPT_COLUMNS)
    .order("created_at", { ascending: false })
    .limit(200)
  if (error) return { rows: [], status: "error", message: "Receipts could not be loaded." }
  return { rows: data || [], status: "ready", message: "" }
}

export async function fetchPaymentReceiptsForInvoice(invoiceId) {
  if (!supabase) return { rows: [], status: "error", message: "Supabase is not connected." }
  const { data, error } = await supabase
    .from("payment_receipts")
    .select(RECEIPT_COLUMNS)
    .eq("invoice_id", invoiceId)
    .order("created_at", { ascending: false })
  if (error) return { rows: [], status: "error", message: "Receipts could not be loaded." }
  return { rows: data || [], status: "ready", message: "" }
}

export async function fetchPaymentReceiptForRequest(requestId) {
  if (!supabase) return { row: null, status: "error", message: "Supabase is not connected." }
  const { data, error } = await supabase
    .from("payment_receipts")
    .select(RECEIPT_COLUMNS)
    .eq("payment_request_id", requestId)
    .order("created_at", { ascending: false })
    .limit(1)
    .maybeSingle()
  if (error) return { row: null, status: "error", message: "The receipt could not be loaded." }
  if (!data) return { row: null, status: "missing", message: "" }
  return { row: data, status: "ready", message: "" }
}

export async function downloadPaymentReceipt(receiptId) {
  if (!supabase) return { ok: false, message: "Supabase is not connected." }
  const { data, error } = await supabase.functions.invoke("payment-receipt-download", {
    body: { receiptId },
  })
  if (error || !data?.url) {
    return { ok: false, message: data?.error || "The receipt download could not be prepared." }
  }
  if (receiptSignedUrlProblem(data.url)) {
    return { ok: false, message: "The receipt download could not be prepared." }
  }
  return {
    ok: true,
    url: data.url,
    filename: data.filename || "receipt.pdf",
    receiptNumber: data.receiptNumber || "",
  }
}

export async function initiateReceiptDownload(url, filename) {
  return downloadTrustedReceiptPdf(url, filename)
}

export function autoDownloadStorageKey(receiptId) {
  return `receipt-auto-download:${receiptId}`
}

export function hasAutoDownloadedReceipt(receiptId) {
  try {
    return sessionStorage.getItem(autoDownloadStorageKey(receiptId)) === "1"
  } catch {
    return false
  }
}

export function markAutoDownloadedReceipt(receiptId) {
  try {
    sessionStorage.setItem(autoDownloadStorageKey(receiptId), "1")
  } catch {
    // Session storage may be unavailable; the manual button remains.
  }
}

export async function retryPaymentReceipt(receiptId) {
  if (!supabase) return { ok: false, message: "Supabase is not connected." }
  const { data, error } = await supabase.rpc("retry_payment_receipt", { p_receipt_id: receiptId })
  if (error || !data?.id) {
    return { ok: false, message: "This receipt could not be retried." }
  }
  return { ok: true, row: data }
}
