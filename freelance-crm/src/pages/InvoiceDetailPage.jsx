import { useEffect, useRef, useState } from "react"
import { Link, useLocation, useParams } from "react-router-dom"
import EmptyState from "../components/EmptyState.jsx"
import Modal from "../components/Modal.jsx"
import PrimaryButton from "../components/PrimaryButton.jsx"
import StatusBadge from "../components/StatusBadge.jsx"
import { usePageTitle } from "../hooks/usePageTitle.js"
import { fetchInvoice, invoiceIsOverdue, updateInvoiceStatus } from "../lib/invoicesApi.js"
import { formatDate, formatInr } from "../utils/format.js"

const STATUS_LABELS = {
  draft: "Draft",
  sent: "Sent",
  paid: "Paid",
  void: "Void",
}

const STATUS_ACTIONS = {
  draft: [
    { to: "sent", label: "Mark as Sent", title: "Mark as Sent", text: "This invoice will leave Draft and can no longer be edited." },
    { to: "void", label: "Void Invoice", title: "Void Invoice", text: "This invoice will become void and cannot be changed again." },
  ],
  sent: [
    { to: "paid", label: "Mark as Paid", title: "Mark as Paid", text: "This invoice will be marked paid. This does not create or record a payment." },
    { to: "void", label: "Void Invoice", title: "Void Invoice", text: "This invoice will become void and cannot be changed again." },
  ],
  paid: [
    { to: "void", label: "Void Invoice", title: "Void Invoice", text: "This invoice will become void and cannot be changed again." },
  ],
}

export default function InvoiceDetailPage() {
  const { invoiceId } = useParams()
  const location = useLocation()
  const arrivalNotice = location.state?.notice || ""
  const arrivalTone = location.state?.tone || "success"
  const [notice, setNotice] = useState(arrivalNotice)
  const [noticeTone, setNoticeTone] = useState(arrivalTone)
  const [result, setResult] = useState({ status: "loading", invoiceId: "", row: null, items: [], itemsStatus: "idle", itemsMessage: "", message: "" })
  const [confirming, setConfirming] = useState(null)
  const [actionError, setActionError] = useState("")
  const [saving, setSaving] = useState(false)
  const savingLock = useRef(false)
  const ready = result.status === "ready" && result.invoiceId === invoiceId
  usePageTitle(ready ? result.row?.invoice_number || "Invoice" : "Invoice")

  useEffect(() => {
    let active = true
    fetchInvoice(invoiceId).then((next) => {
      if (!active) return
      setConfirming(null)
      setActionError("")
      setNotice(arrivalNotice)
      setNoticeTone(arrivalTone)
      setResult({ ...next, invoiceId })
    })
    return () => { active = false }
  }, [arrivalNotice, arrivalTone, invoiceId])

  function closeConfirm() {
    if (savingLock.current) return
    setConfirming(null)
    setActionError("")
  }

  async function confirmStatus() {
    const invoice = result.row
    if (savingLock.current || !confirming || !invoice) return
    savingLock.current = true
    setSaving(true)
    setActionError("")
    try {
      const saved = await updateInvoiceStatus(invoice.id, invoice.status, confirming.to)
      if (saved.changed) {
        setConfirming(null)
        setNotice("The invoice status changed, and the page has been refreshed.")
        setNoticeTone("error")
        const next = await fetchInvoice(invoiceId)
        setResult({ ...next, invoiceId })
        return
      }
      if (!saved.ok || saved.status !== confirming.to) {
        setActionError(saved.message || "The invoice status could not be changed.")
        return
      }
      setConfirming(null)
      setNotice(statusNotice(saved.status))
      setNoticeTone("success")
      const next = await fetchInvoice(invoiceId)
      setResult({ ...next, invoiceId })
    } catch {
      setActionError("The invoice status could not be changed.")
    } finally {
      savingLock.current = false
      setSaving(false)
    }
  }

  if (!ready && result.invoiceId !== invoiceId) return <p>Loading invoice…</p>
  if (result.status === "loading") return <p>Loading invoice…</p>
  if (result.status === "missing") {
    return (
      <div className="stack">
        <Link className="text-link" to="/invoices">Back to invoices</Link>
        <div className="card card-pad">
          <EmptyState title="Invoice not found" text="This invoice is not stored." />
        </div>
      </div>
    )
  }
  if (result.status === "denied") {
    return (
      <div className="stack">
        <Link className="text-link" to="/invoices">Back to invoices</Link>
        <div className="card card-pad">
          <EmptyState title="Invoice unavailable" text="This account cannot read invoices." />
        </div>
      </div>
    )
  }
  if (result.status !== "ready" || !result.row) {
    return (
      <div className="stack">
        <Link className="text-link" to="/invoices">Back to invoices</Link>
        <div className="card card-pad">
          <EmptyState title="Invoice could not be loaded" text={result.message || "The invoice could not be loaded."} />
        </div>
      </div>
    )
  }

  const invoice = result.row
  const notes = invoice.notes?.trim()
  return (
    <div className="stack">
      <Link className="text-link" to="/invoices">Back to invoices</Link>
      {notice ? <div className={noticeTone === "error" ? "form-banner" : "save-note"}>{notice}</div> : null}
      <header className="page-header">
        <div>
          <h1>{invoice.invoice_number}</h1>
          <p>{clientName(invoice)}</p>
        </div>
        <div className="page-actions">
          <Link className="btn btn-secondary" to={`/invoices/${invoice.id}/print`}>Print invoice</Link>
          {invoice.status === "draft" ? <Link className="btn btn-secondary" to={`/invoices/${invoice.id}/edit`}>Edit</Link> : null}
          {(STATUS_ACTIONS[invoice.status] || []).map((action) => (
            <button key={action.to} type="button" className="btn btn-secondary" disabled={saving} onClick={() => { setActionError(""); setConfirming(action) }}>
              {action.label}
            </button>
          ))}
          <StatusBadge status={STATUS_LABELS[invoice.status] || invoice.status} />
          {invoiceIsOverdue(invoice) ? <StatusBadge status="Overdue" /> : null}
        </div>
      </header>
      <section className="card card-pad">
        <h2>Invoice details</h2>
        <dl className="meta-grid">
          <Info label="Client" value={clientName(invoice)} />
          <Info label="Email" value={clientEmail(invoice)} />
          <Info label="Company" value={invoice.client?.company_name?.trim() || "Not stored"} />
          <Info label="Address" value={invoice.client?.address?.trim() || "Not stored"} />
          <Info label="Project" value={projectLabel(invoice)} />
          <Info label="Issue date" value={invoice.issue_date ? formatDate(invoice.issue_date) : "—"} />
          <Info label="Due date" value={invoice.due_date ? formatDate(invoice.due_date) : "—"} />
        </dl>
      </section>
      <section className="stack" aria-label="Line items">
        <h2>Line items</h2>
        {result.itemsStatus === "error" ? (
          <div className="card card-pad">
            <EmptyState title="Line items could not be loaded" text={result.itemsMessage} />
          </div>
        ) : null}
        {result.itemsStatus === "ready" && result.items.length === 0 ? (
          <div className="card card-pad">
            <EmptyState title="No line items" text="No line items are stored for this invoice." />
          </div>
        ) : null}
        {result.itemsStatus === "ready" && result.items.length > 0 ? <InvoiceLines items={result.items} /> : null}
      </section>
      <section className="card card-pad">
        <h2>Totals</h2>
        <dl className="meta-grid">
          <Info label="Subtotal" value={formatInr(invoice.subtotal)} />
          <Info label="Tax rate" value={formatTaxRate(invoice.tax_rate)} />
          <Info label="Tax amount" value={formatInr(invoice.tax_amount)} />
          <Info label="Total" value={formatInr(invoice.total_amount)} />
        </dl>
      </section>
      {notes ? (
        <section className="card card-pad stack">
          <h2>Notes</h2>
          <p>{notes}</p>
        </section>
      ) : null}
      {confirming ? (
        <Modal title={confirming.title} subtitle={confirming.text} onClose={closeConfirm}>
          {actionError ? <div className="form-banner">{actionError}</div> : null}
          <div className="form-actions">
            <PrimaryButton onClick={confirmStatus} disabled={saving}>{saving ? "Saving…" : confirming.label}</PrimaryButton>
            <button type="button" className="btn btn-secondary" disabled={saving} onClick={closeConfirm}>Cancel</button>
          </div>
        </Modal>
      ) : null}
    </div>
  )
}

function statusNotice(status) {
  if (status === "sent") return "Invoice marked as sent."
  if (status === "paid") return "Invoice marked as paid."
  if (status === "void") return "Invoice voided."
  return "Invoice status updated."
}

function InvoiceLines({ items }) {
  return (
    <>
      <div className="only-cards">
        {items.map((item, index) => (
          <article key={item.id || `${item.description}-${index}`} className="card record-card">
            <h3>{item.description}</h3>
            <p>Quantity {formatQuantity(item.quantity)}</p>
            <p>Unit price {formatInr(item.unit_price)}</p>
            <p>Line total {formatInr(item.line_total)}</p>
          </article>
        ))}
      </div>
      <div className="only-table card">
        <table className="data">
          <thead>
            <tr>
              <th>Description</th>
              <th>Quantity</th>
              <th>Unit price</th>
              <th>Line total</th>
            </tr>
          </thead>
          <tbody>
            {items.map((item, index) => (
              <tr key={item.id || `${item.description}-${index}`}>
                <td>{item.description}</td>
                <td>{formatQuantity(item.quantity)}</td>
                <td>{formatInr(item.unit_price)}</td>
                <td>{formatInr(item.line_total)}</td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
    </>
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

function clientName(invoice) {
  return invoice.client?.profile?.full_name?.trim() || "Unnamed client"
}

function clientEmail(invoice) {
  return invoice.client?.profile?.email?.trim() || "No email stored"
}

function projectLabel(invoice) {
  if (!invoice.project_id) return "No project"
  if (!invoice.project) return "Project unavailable"
  return invoice.project.name?.trim() || "Untitled project"
}

function formatQuantity(value) {
  const number = Number(value)
  if (!Number.isFinite(number)) return "—"
  return new Intl.NumberFormat("en-IN", { maximumFractionDigits: 2 }).format(number)
}

function formatTaxRate(value) {
  const number = Number(value)
  if (!Number.isFinite(number)) return "—"
  return `${new Intl.NumberFormat("en-IN", { maximumFractionDigits: 2 }).format(number)}%`
}
