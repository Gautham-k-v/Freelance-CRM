import { useEffect, useState } from "react"
import { Link, useParams } from "react-router-dom"
import EmptyState from "../../components/EmptyState.jsx"
import ErrorState from "../../components/ErrorState.jsx"
import LoadingState from "../../components/LoadingState.jsx"
import StatusBadge from "../../components/StatusBadge.jsx"
import { usePageTitle } from "../../hooks/usePageTitle.js"
import { fetchClientInvoice } from "../../lib/invoicesApi.js"
import InvoiceReceiptsSection from "../../components/receipts/InvoiceReceiptsSection.jsx"
import { formatDate, formatInr } from "../../utils/format.js"
import { clientInvoiceView, clientStatusLabel, formatQuantity, formatTaxRate, paymentMethodLabel } from "./clientInvoiceDisplay.js"

export default function ClientInvoiceDetailPage() {
  const { invoiceId } = useParams()
  const [result, setResult] = useState({ status: "loading", invoiceId: "" })
  const ready = result.status === "ready" && result.invoiceId === invoiceId
  usePageTitle(ready ? result.invoice?.invoice_number || "Invoice" : "Invoice")

  useEffect(() => {
    let active = true
    fetchClientInvoice(invoiceId).then((next) => {
      if (active) setResult({ ...next, invoiceId })
    })
    return () => {
      active = false
    }
  }, [invoiceId])

  if (!ready && (result.invoiceId !== invoiceId || result.status === "loading")) return <LoadingState label="Loading invoice" />
  if (result.status === "unavailable") {
    return (
      <div className="stack">
        <Link className="text-link" to="/portal/invoices">Back to invoices</Link>
        <div className="card card-pad">
          <EmptyState title="Invoice unavailable" text="This invoice is unavailable." />
        </div>
      </div>
    )
  }
  if (result.status !== "ready" || !result.invoice) {
    return (
      <div className="stack">
        <Link className="text-link" to="/portal/invoices">Back to invoices</Link>
        <div className="card card-pad">
          <ErrorState title="Invoice could not be loaded" text={result.message || "The invoice could not be loaded."} />
        </div>
      </div>
    )
  }

  const invoice = result.invoice
  const view = clientInvoiceView(invoice, result.payments, result.refunds)
  const notes = invoice.notes?.trim() || ""

  return (
    <div className="stack">
      <Link className="text-link" to="/portal/invoices">Back to invoices</Link>
      <div className="client-invoice-head">
        <div className="client-invoice-title">
          <h1>{invoice.invoice_number}</h1>
          <span className="card-actions">
            <StatusBadge status={view.display === "void" ? "VOID" : clientStatusLabel(view.display)} />
            {view.overdue ? <StatusBadge status="Overdue" /> : null}
          </span>
        </div>
        <Link className="btn btn-secondary" to={`/portal/invoices/${invoice.id}/print`}>Print invoice</Link>
      </div>
      <section className="card card-pad">
        <dl className="meta-grid">
          <Info label="Issue date" value={invoice.issue_date ? formatDate(invoice.issue_date) : "—"} />
          <Info label="Due date" value={invoice.due_date ? formatDate(invoice.due_date) : "—"} />
          {result.projectName ? <Info label="Project" value={result.projectName} /> : null}
        </dl>
      </section>
      <section className="card card-pad stack">
        <h2>Line items</h2>
        {result.items.length === 0 ? <p>No line items are stored for this invoice.</p> : <LineTable items={result.items} />}
      </section>
      <section className="card card-pad">
        <dl className="meta-grid">
          <Info label="Subtotal" value={formatInr(invoice.subtotal)} />
          <Info label="Tax rate" value={formatTaxRate(invoice.tax_rate)} />
          <Info label="Tax" value={formatInr(invoice.tax_amount)} />
          <Info label="Total" value={formatInr(invoice.total_amount)} />
        </dl>
      </section>
      {notes ? (
        <section className="card card-pad stack">
          <h2>Notes</h2>
          <p className="note-copy">{notes}</p>
        </section>
      ) : null}
      <section className="card card-pad stack">
        <h2>Payments</h2>
        {result.payments.length === 0 ? <p>No payments are stored for this invoice.</p> : result.payments.map((payment) => (
          <PaymentLine key={payment.id} payment={payment} />
        ))}
        {view.notice ? <p>{view.notice}</p> : (
          <dl className="meta-grid">
            <Info label={view.dueLabel} value={view.dueValue} />
          </dl>
        )}
      </section>
      <InvoiceReceiptsSection invoiceId={invoiceId} />
    </div>
  )
}

function LineTable({ items }) {
  return (
    <table className="client-lines">
      <thead>
        <tr>
          <th>Description</th>
          <th>Quantity</th>
          <th>Unit price</th>
          <th>Line total</th>
        </tr>
      </thead>
      <tbody>
        {items.map((item) => (
          <tr key={item.id}>
            <td data-label="Description">{item.description}</td>
            <td data-label="Quantity">{formatQuantity(item.quantity)}</td>
            <td data-label="Unit price">{formatInr(item.unit_price)}</td>
            <td data-label="Line total">{formatInr(item.line_total)}</td>
          </tr>
        ))}
      </tbody>
    </table>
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
      <p>{paymentMethodLabel(payment.method)}</p>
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
