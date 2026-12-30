import { useEffect, useMemo, useState } from "react"
import { Link } from "react-router-dom"
import EmptyState from "../../components/EmptyState.jsx"
import ErrorState from "../../components/ErrorState.jsx"
import LoadingState from "../../components/LoadingState.jsx"
import PageHeader from "../../components/PageHeader.jsx"
import SearchInput from "../../components/SearchInput.jsx"
import StatusBadge from "../../components/StatusBadge.jsx"
import { usePageTitle } from "../../hooks/usePageTitle.js"
import { fetchClientInvoices } from "../../lib/invoicesApi.js"
import { formatDate, formatInr } from "../../utils/format.js"
import { clientInvoiceView, clientStatusLabel, paymentMethodLabel } from "./clientInvoiceDisplay.js"

export default function ClientInvoicesPage() {
  const [result, setResult] = useState({ status: "loading", invoices: [], truncated: false, message: "" })
  const [query, setQuery] = useState("")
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

  const needle = query.trim().toLowerCase()
  const invoices = useMemo(() => {
    if (!needle) return result.invoices
    return result.invoices.filter((invoice) => String(invoice.invoice_number || "").toLowerCase().includes(needle))
  }, [needle, result.invoices])

  return (
    <div className="stack">
      <PageHeader title="Invoices" subtitle="Invoices and recorded payments visible to this client account." />
      {result.status === "loading" ? <LoadingState label="Loading invoices" /> : null}
      {result.status === "error" ? (
        <div className="card card-pad">
          <ErrorState title="Invoices could not be loaded" text={result.message || "The invoices could not be loaded."} />
        </div>
      ) : null}
      {result.status === "ready" && result.invoices.length > 0 ? (
        <SearchInput id="client-invoice-search" label="Search by invoice number" placeholder="Search by invoice number" value={query} onChange={setQuery} />
      ) : null}
      {result.status === "ready" && result.truncated ? (
        <p className="stat-hint">Showing the 200 most recent invoices. Older invoices are not in this list or in this search.</p>
      ) : null}
      {result.status === "ready" && result.invoices.length === 0 ? (
        <div className="card card-pad">
          <EmptyState title="No invoices yet" text="No sent, paid, or void invoices are visible to this account." />
        </div>
      ) : null}
      {result.status === "ready" && result.invoices.length > 0 && invoices.length === 0 ? (
        <div className="card card-pad">
          <EmptyState title="No matching invoices" text="No invoice number in this list matches that search." />
        </div>
      ) : null}
      {result.status === "ready" && invoices.length > 0 ? (
        <div className="stack">
          {invoices.map((invoice) => <ClientInvoice key={invoice.id} invoice={invoice} />)}
        </div>
      ) : null}
    </div>
  )
}

function ClientInvoice({ invoice }) {
  const view = clientInvoiceView(invoice, invoice.payments, invoice.refunds)
  return (
    <article className="card card-pad stack">
      <div className="client-invoice-head">
        <div className="client-invoice-title">
          <h2><Link className="text-link" to={`/portal/invoices/${invoice.id}`}>{invoice.invoice_number || "Invoice"}</Link></h2>
          <span className="card-actions">
            <StatusBadge status={view.display === "void" ? "VOID" : clientStatusLabel(view.display)} />
            {view.overdue ? <StatusBadge status="Overdue" /> : null}
          </span>
        </div>
        <Link className="btn btn-secondary" to={`/portal/invoices/${invoice.id}`}>View invoice</Link>
      </div>
      <dl className="meta-grid">
        <Info label="Issue date" value={invoice.issue_date ? formatDate(invoice.issue_date) : "—"} />
        <Info label="Due date" value={invoice.due_date ? formatDate(invoice.due_date) : "—"} />
        <Info label="Tax" value={formatInr(invoice.tax_amount)} />
        <Info label="Invoice total" value={formatInr(invoice.total_amount)} />
        <Info label="Total recorded payments" value={view.paid == null ? "—" : formatInr(view.paid / 100)} />
        {view.notice ? <Info label="Balance" value={view.notice} /> : <Info label={view.dueLabel} value={view.dueValue} />}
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
