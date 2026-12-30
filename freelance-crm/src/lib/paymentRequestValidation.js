import { paiseFromMoney } from "./invoiceValidation.js"

export const PAYMENT_PURPOSES = [
  ["advance", "Advance payment"],
  ["milestone", "Milestone payment"],
  ["partial", "Partial payment"],
  ["final_settlement", "Final settlement"],
]

export function purposeLabel(purpose) {
  return PAYMENT_PURPOSES.find(([value]) => value === purpose)?.[1] || purpose || "Payment"
}

export function emptyPaymentRequestForm() {
  return {
    clientUserId: "",
    projectId: "",
    invoiceId: "",
    purpose: "partial",
    amount: "",
    description: "",
    dueDate: "",
  }
}

export function validatePaymentRequestForm(form, invoices) {
  const errors = {}
  if (!form.clientUserId) errors.clientUserId = "Choose a client."
  const invoice = invoices.find((row) => row.id === form.invoiceId)
  if (!form.invoiceId || !invoice) errors.invoiceId = "Choose a sent invoice for this client."
  else if (invoice.client_user_id !== form.clientUserId) errors.invoiceId = "Choose an invoice that belongs to this client."
  else if (invoice.status !== "sent") errors.invoiceId = "Payment requests require a sent invoice."
  if (form.projectId && invoice?.project_id && String(invoice.project_id) !== String(form.projectId)) {
    errors.projectId = "Choose the project on this invoice."
  }
  if (!PAYMENT_PURPOSES.some(([value]) => value === form.purpose)) errors.purpose = "Choose a payment purpose."
  const paise = paiseFromMoney(form.amount)
  if (paise == null || paise < 100) errors.amount = "Enter an amount of at least 1.00 with up to 2 decimal places."
  if (form.description && form.description.trim().length > 500) errors.description = "Description must be 500 characters or fewer."
  return errors
}

export function requestStatusLabel(status) {
  const labels = {
    pending: "Pending",
    order_created: "Order created",
    payment_attempted: "Payment attempted",
    payment_authorized: "Authorized",
    verification_pending: "Verification pending",
    captured: "Captured",
    recorded: "Recorded",
    failed: "Failed",
    cancelled: "Cancelled",
    reconciliation_required: "Reconciliation required",
    refund_pending: "Refund pending",
    partially_refunded: "Partially refunded",
    fully_refunded: "Fully refunded",
  }
  return labels[status] || status || "Unknown"
}
