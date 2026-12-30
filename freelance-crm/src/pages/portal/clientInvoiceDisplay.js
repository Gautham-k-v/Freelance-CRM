import { INVOICE_PAYMENT_METHODS, invoiceDisplayLabel, invoiceDisplayStatus, invoiceIsOverdue, netCollectedPaise, outstandingPaise } from "../../lib/invoicesApi.js"
import { formatInr } from "../../utils/format.js"

const METHOD_LABELS = Object.fromEntries(INVOICE_PAYMENT_METHODS)

export function clientInvoiceView(invoice, payments, refunds = []) {
  const paid = netCollectedPaise(payments, refunds)
  const display = invoice?.status === "void" || invoice?.status === "paid" || paid == null
    ? invoice?.status
    : invoiceDisplayStatus(invoice, paid)
  const overdue = invoice?.status !== "void" && paid != null && invoiceIsOverdue(invoice, paid)
  if (invoice?.status === "void") {
    return { paid, display: "void", overdue: false, dueLabel: "", dueValue: "", notice: "No payment is due." }
  }
  if (invoice?.status === "paid") {
    return { paid, display: "paid", overdue: false, dueLabel: "Outstanding balance", dueValue: formatInr(0), notice: "" }
  }
  const outstanding = outstandingPaise(invoice?.total_amount, paid)
  if (outstanding == null) {
    return { paid, display: display || "", overdue: false, dueLabel: "Outstanding balance", dueValue: "—", notice: "" }
  }
  return {
    paid,
    display,
    overdue,
    dueLabel: "Outstanding balance",
    dueValue: formatInr(outstanding / 100),
    notice: "",
  }
}

export function clientStatusLabel(status) {
  return invoiceDisplayLabel(status)
}

export function paymentMethodLabel(method) {
  if (!method) return "No method stored"
  return METHOD_LABELS[method] || method
}

export function formatQuantity(value) {
  const number = Number(value)
  if (!Number.isFinite(number)) return "—"
  return new Intl.NumberFormat("en-IN", { maximumFractionDigits: 2 }).format(number)
}

export function formatTaxRate(value) {
  const number = Number(value)
  if (!Number.isFinite(number)) return "—"
  return `${new Intl.NumberFormat("en-IN", { maximumFractionDigits: 2 }).format(number)}%`
}
