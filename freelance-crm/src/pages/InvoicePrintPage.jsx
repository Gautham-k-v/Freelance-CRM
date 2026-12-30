import { useEffect, useState } from "react"
import { Link, useParams } from "react-router-dom"
import EmptyState from "../components/EmptyState.jsx"
import { useAuth } from "../context/AuthContext.jsx"
import { usePageTitle } from "../hooks/usePageTitle.js"
import { PrintParty, PrintPayments } from "../components/invoices/PrintPayments.jsx"
import { fetchInvoice, fetchInvoicePayments, fetchInvoiceRefunds } from "../lib/invoicesApi.js"
import { fetchWorkspaceTaxSettings } from "../lib/taxSettingsApi.js"
import { formatDate, formatInr } from "../utils/format.js"
import { clientInvoiceView, clientStatusLabel, formatQuantity, formatTaxRate } from "./portal/clientInvoiceDisplay.js"

export default function InvoicePrintPage() {
  const { invoiceId } = useParams()
  const { profile } = useAuth()
  const [result, setResult] = useState({ status: "loading", invoiceId: "", row: null, items: [], itemsStatus: "idle", itemsMessage: "", message: "" })
  const [taxLabel, setTaxLabel] = useState("Tax")
  const [payments, setPayments] = useState({ status: "loading", invoiceId: "", rows: [], message: "" })
  const [refunds, setRefunds] = useState({ status: "loading", invoiceId: "", rows: [], message: "" })
  const ready = result.status === "ready" && result.invoiceId === invoiceId && result.itemsStatus === "ready"
  const paymentsReady = payments.status === "ready" && payments.invoiceId === invoiceId
  usePageTitle(ready ? result.row?.invoice_number || "Invoice" : "Invoice")

  useEffect(() => {
    let active = true
    fetchWorkspaceTaxSettings().then((loaded) => {
      if (active && loaded.ok) setTaxLabel(loaded.settings.taxLabel || "Tax")
    })
    return () => {
      active = false
    }
  }, [])

  useEffect(() => {
    let active = true
    fetchInvoice(invoiceId).then((next) => {
      if (active) setResult({ ...next, invoiceId })
    })
    return () => { active = false }
  }, [invoiceId])

  useEffect(() => {
    let active = true
    fetchInvoicePayments(invoiceId).then((next) => {
      if (active) setPayments({ ...next, invoiceId })
    })
    fetchInvoiceRefunds(invoiceId).then((next) => {
      if (active) setRefunds({ ...next, invoiceId })
    })
    return () => { active = false }
  }, [invoiceId])

  if (!ready && (result.invoiceId !== invoiceId || result.status === "loading")) return <p className="invoice-print-message">Loading invoice…</p>
  if (result.status === "missing") return <PrintProblem title="Invoice not found" text="This invoice is not stored." invoiceId="" />
  if (result.status === "denied") return <PrintProblem title="Invoice unavailable" text="This account cannot read invoices." invoiceId="" />
  if (result.status !== "ready" || !result.row) {
    return <PrintProblem title="Invoice could not be loaded" text={result.message || "The invoice could not be loaded."} invoiceId="" />
  }
  if (result.itemsStatus !== "ready") {
    return (
      <PrintProblem
        title="Line items could not be loaded"
        text={result.itemsMessage || "The stored line items could not be loaded, so this invoice cannot be printed."}
        invoiceId={invoiceId}
      />
    )
  }
  const refundsReady = refunds.status === "ready" && refunds.invoiceId === invoiceId
  if ((!paymentsReady && (payments.invoiceId !== invoiceId || payments.status === "loading")) || (!refundsReady && (refunds.invoiceId !== invoiceId || refunds.status === "loading"))) return <p className="invoice-print-message">Loading invoice…</p>
  if (!paymentsReady) {
    return (
      <PrintProblem
        title="Payments could not be loaded"
        text={payments.message || "The payments could not be loaded, so this invoice cannot be printed."}
        invoiceId={invoiceId}
      />
    )
  }

  const invoice = result.row
  const notes = invoice.notes?.trim() || ""
  const senderName = profile?.full_name?.trim() || ""
  const senderEmail = profile?.email?.trim() || ""
  const view = clientInvoiceView(invoice, payments.rows, refunds.rows)
  const status = view.display === "void" ? "VOID" : clientStatusLabel(view.display)

  return (
    <div className="invoice-print">
      <div className="invoice-print-toolbar">
        <Link className="text-link" to={`/invoices/${invoice.id}`}>Back to invoice</Link>
        <button type="button" className="btn btn-primary" onClick={() => window.print()}>Print / Save as PDF</button>
      </div>
      <article className="invoice-sheet">
        <header className="invoice-head">
          <div>
            <p className="invoice-kicker">Invoice</p>
            <h1>{invoice.invoice_number}</h1>
            <p className="invoice-status">{status}</p>
          </div>
          {senderName || senderEmail ? (
            <div>
              <h2>From</h2>
              {senderName ? <p>{senderName}</p> : null}
              {senderEmail ? <p>{senderEmail}</p> : null}
            </div>
          ) : null}
        </header>
        <section className="invoice-parties">
          <PrintParty
            title="Bill to"
            lines={[
              clientName(invoice),
              invoice.client?.company_name,
              invoice.client?.profile?.email,
              invoice.client?.address,
            ]}
          />
          <dl>
            <div><dt>Issue date</dt><dd>{invoice.issue_date ? formatDate(invoice.issue_date) : "—"}</dd></div>
            <div><dt>Due date</dt><dd>{invoice.due_date ? formatDate(invoice.due_date) : "—"}</dd></div>
            <div><dt>Project</dt><dd>{projectLabel(invoice)}</dd></div>
          </dl>
        </section>
        {result.items.length === 0 ? <p>No line items are stored for this invoice.</p> : (
          <table className="invoice-lines">
            <thead>
              <tr>
                <th>Description</th>
                <th>Quantity</th>
                <th>Unit price</th>
                <th>Line total</th>
              </tr>
            </thead>
            <tbody>
              {result.items.map((item) => (
                <tr key={item.id}>
                  <td>{item.description}</td>
                  <td>{formatQuantity(item.quantity)}</td>
                  <td>{formatInr(item.unit_price)}</td>
                  <td>{formatInr(item.line_total)}</td>
                </tr>
              ))}
            </tbody>
          </table>
        )}
        <section className="invoice-totals">
          <div><span>Subtotal</span><strong>{formatInr(invoice.subtotal)}</strong></div>
          <div><span>{taxLabel} rate</span><strong>{formatTaxRate(invoice.tax_rate)}</strong></div>
          <div><span>{taxLabel}</span><strong>{formatInr(invoice.tax_amount)}</strong></div>
          <div><span>Grand total</span><strong>{formatInr(invoice.total_amount)}</strong></div>
        </section>
        <PrintPayments payments={payments.rows} view={view} />
        {notes ? (
          <section className="invoice-notes">
            <h2>Notes</h2>
            <p className="note-copy">{notes}</p>
          </section>
        ) : null}
      </article>
    </div>
  )
}

function PrintProblem({ title, text, invoiceId }) {
  return (
    <div className="invoice-print">
      <div className="invoice-print-toolbar">
        <Link className="text-link" to={invoiceId ? `/invoices/${invoiceId}` : "/invoices"}>{invoiceId ? "Back to invoice" : "Back to invoices"}</Link>
      </div>
      <div className="card card-pad">
        <EmptyState title={title} text={text} />
      </div>
    </div>
  )
}

function clientName(invoice) {
  return invoice.client?.profile?.full_name?.trim() || "Unnamed client"
}

function projectLabel(invoice) {
  if (!invoice.project_id) return "No project"
  if (!invoice.project) return "Project unavailable"
  return invoice.project.name?.trim() || "Untitled project"
}

