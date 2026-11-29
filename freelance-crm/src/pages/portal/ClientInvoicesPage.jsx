import { useEffect, useState } from "react"
import EmptyState from "../../components/EmptyState.jsx"
import PageHeader from "../../components/PageHeader.jsx"
import StatusBadge from "../../components/StatusBadge.jsx"
import { usePageTitle } from "../../hooks/usePageTitle.js"
import { INVOICE_PAYMENT_METHODS, fetchClientInvoices, invoiceDisplayLabel, invoiceDisplayStatus, invoiceIsOverdue, outstandingPaise, recordedPaise } from "../../lib/invoicesApi.js"
import { formatDate, formatInr } from "../../utils/format.js"

const METHOD_LABELS = Object.fromEntries(INVOICE_PAYMENT_METHODS)

export default function ClientInvoicesPage() {
  const [result, setResult] = useState({ status: "loading", invoices: [], message: "" })
  usePageTitle("Invoices")

  useEffect(() => {
    let active = true
    fetchClientInvoices().then((next) => {
      if (active) setResult(next)
    })
    return () => {
      active = false
    }
  }, [])

  return (
    <div className="stack">
      <PageHeader title="Invoices" subtitle="Invoices and recorded payments visible to this client account." />
      {result.status === "loading" ? <p>Loading invoices…</p> : null}
      {result.status === "error" ? (
        <div className="card card-pad">
          <EmptyState title="Invoices could not be loaded" text={result.message || "The invoices could not be loaded."} />
        </div>
      ) : null}
      {result.status === "ready" && result.invoices.length === 0 ? (
        <div className="card card-pad">
          <EmptyState title="No invoices yet" text="No sent, paid, or void invoices are visible to this account." />
        </div>
      ) : null}
      {result.status === "ready" && result.invoices.length > 0 ? (
        <div className="stack">
          {result.invoices.map((invoice) => <ClientInvoice key={invoice.id} invoice={invoice} />)}
        </div>
      ) : null}
    </div>
  )
}

function ClientInvoice({ invoice }) {
  const paid = recordedPaise(invoice.payments)
  const outstanding = outstandingPaise(invoice.total_amount, paid)
  const display = paid == null ? invoice.status : invoiceDisplayStatus(invoice, paid)
  return (
    <article className="card card-pad stack">
      <div className="section-title">
        <h2>{invoice.invoice_number || "Invoice"}</h2>
        <span className="card-actions">
          <StatusBadge status={invoiceDisplayLabel(display)} />
          {paid != null && invoiceIsOverdue(invoice, paid) ? <StatusBadge status="Overdue" /> : null}
        </span>
      </div>
      <dl className="meta-grid">
        <Info label="Issue date" value={invoice.issue_date ? formatDate(invoice.issue_date) : "—"} />
        <Info label="Due date" value={invoice.due_date ? formatDate(invoice.due_date) : "—"} />
        <Info label="Invoice total" value={formatInr(invoice.total_amount)} />
        <Info label="Total recorded payments" value={formatCents(paid)} />
        <Info label="Outstanding balance" value={formatCents(outstanding)} />
      </dl>
      <h3>Payments</h3>
      {invoice.payments.length === 0 ? <p>No payments are stored for this invoice.</p> : null}
      {invoice.payments.map((payment) => <PaymentLine key={payment.id} payment={payment} />)}
    </article>
  )
}

function PaymentLine({ payment }) {
  const reference = payment.reference?.trim()
  const notes = payment.notes?.trim()
  return (
    <div className="card record-card">
      <div className="section-title">
        <strong>{formatInr(payment.amount)}</strong>
        <StatusBadge status={payment.status === "void" ? "Void" : "Recorded"} />
      </div>
      <p>{payment.paid_on ? formatDate(payment.paid_on) : "No date stored"}</p>
      <p>{methodLabel(payment.method)}</p>
      {reference ? <p>Reference {reference}</p> : null}
      {notes ? <p>{notes}</p> : null}
    </div>
  )
}

function Info({ label, value }) {
  return (
    <div>
      <dt>{label}</dt>
      <dd>{value}</dd>
    </div>
  )
}

function formatCents(cents) {
  if (cents == null) return "—"
  return formatInr(cents / 100)
}

function methodLabel(method) {
  if (!method) return "No method stored"
  return METHOD_LABELS[method] || method
}
