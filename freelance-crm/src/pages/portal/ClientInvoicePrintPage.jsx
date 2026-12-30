import { useEffect, useState } from "react"
import { Link, useParams } from "react-router-dom"
import EmptyState from "../../components/EmptyState.jsx"
import { PrintParty, PrintPayments } from "../../components/invoices/PrintPayments.jsx"
import { useAuth } from "../../context/AuthContext.jsx"
import { usePageTitle } from "../../hooks/usePageTitle.js"
import { fetchClientInvoice } from "../../lib/invoicesApi.js"
import { supabase } from "../../lib/supabase.js"
import { formatDate, formatInr } from "../../utils/format.js"
import { clientInvoiceView, clientStatusLabel, formatQuantity, formatTaxRate } from "./clientInvoiceDisplay.js"

export default function ClientInvoicePrintPage() {
  const { invoiceId } = useParams()
  const { profile } = useAuth()
  const [result, setResult] = useState({ status: "loading", invoiceId: "" })
  const [billing, setBilling] = useState({ status: "idle", company: "", address: "" })
  const ready = result.status === "ready" && result.invoiceId === invoiceId
  const billingReady = !profile?.id || !supabase || billing.status === "ready"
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

  useEffect(() => {
    if (!profile?.id || !supabase) return undefined
    let active = true
    supabase
      .from("clients")
      .select("company_name, address")
      .eq("user_id", profile.id)
      .maybeSingle()
      .then(({ data, error }) => {
        if (!active) return
        if (error || !data) {
          setBilling({ status: "ready", company: "", address: "" })
          return
        }
        setBilling({
          status: "ready",
          company: data.company_name?.trim() || "",
          address: data.address?.trim() || "",
        })
      })
    return () => {
      active = false
    }
  }, [profile?.id])

  if (result.invoiceId !== invoiceId || result.status === "loading") return <p className="invoice-print-message">Loading invoice…</p>
  if (result.status === "unavailable" || result.status !== "ready" || !result.invoice) {
    const title = result.status === "unavailable" ? "Invoice unavailable" : "Invoice could not be loaded"
    const text = result.status === "unavailable" ? "This invoice is unavailable." : result.message || "The invoice could not be loaded."
    return (
      <div className="invoice-print">
        <div className="invoice-print-toolbar">
          <Link className="text-link" to="/portal/invoices">Back to invoices</Link>
        </div>
        <div className="card card-pad">
          <EmptyState title={title} text={text} />
        </div>
      </div>
    )
  }
  if (!billingReady) return <p className="invoice-print-message">Loading invoice…</p>

  const invoice = result.invoice
  const view = clientInvoiceView(invoice, result.payments, result.refunds)
  const notes = invoice.notes?.trim() || ""

  return (
    <div className="invoice-print">
      <div className="invoice-print-toolbar">
        <Link className="text-link" to={`/portal/invoices/${invoice.id}`}>Back to invoice</Link>
        <button type="button" className="btn btn-primary" onClick={() => window.print()}>Print / Save as PDF</button>
      </div>
      <article className="invoice-sheet">
        <header className="invoice-head">
          <div>
            <p className="invoice-kicker">Invoice</p>
            <h1>{invoice.invoice_number}</h1>
            <p className="invoice-status">{view.display === "void" ? "VOID" : clientStatusLabel(view.display)}</p>
          </div>
        </header>
        <section className="invoice-parties">
          <PrintParty title="Bill to" lines={[profile?.full_name, billing.company, profile?.email, billing.address]} />
          <dl>
            <div><dt>Issue date</dt><dd>{invoice.issue_date ? formatDate(invoice.issue_date) : "—"}</dd></div>
            <div><dt>Due date</dt><dd>{invoice.due_date ? formatDate(invoice.due_date) : "—"}</dd></div>
            {result.projectName ? <div><dt>Project</dt><dd>{result.projectName}</dd></div> : null}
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
          <div><span>Tax rate</span><strong>{formatTaxRate(invoice.tax_rate)}</strong></div>
          <div><span>Tax</span><strong>{formatInr(invoice.tax_amount)}</strong></div>
          <div><span>Total</span><strong>{formatInr(invoice.total_amount)}</strong></div>
        </section>
        <PrintPayments payments={result.payments} view={view} />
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
