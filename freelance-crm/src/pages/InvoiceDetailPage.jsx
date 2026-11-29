import { useEffect, useRef, useState } from "react"
import { Link, useLocation, useParams } from "react-router-dom"
import EmptyState from "../components/EmptyState.jsx"
import Modal from "../components/Modal.jsx"
import PrimaryButton from "../components/PrimaryButton.jsx"
import StatusBadge from "../components/StatusBadge.jsx"
import { usePageTitle } from "../hooks/usePageTitle.js"
import { INVOICE_PAYMENT_METHODS, createInvoicePayment, fetchInvoice, fetchInvoicePayments, invoiceIsOverdue, localDateKey, updateInvoiceStatus } from "../lib/invoicesApi.js"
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

const METHOD_LABELS = Object.fromEntries(INVOICE_PAYMENT_METHODS)

function emptyPaymentForm() {
  return { amount: "", paidOn: localDateKey(), method: "", reference: "", notes: "" }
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
  const [payments, setPayments] = useState({ status: "loading", invoiceId: "", rows: [], message: "" })
  const [paymentReload, setPaymentReload] = useState(0)
  const [recording, setRecording] = useState(false)
  const [paymentForm, setPaymentForm] = useState(emptyPaymentForm)
  const [paymentErrors, setPaymentErrors] = useState({})
  const savingLock = useRef(false)
  const paymentLock = useRef(false)
  const ready = result.status === "ready" && result.invoiceId === invoiceId
  usePageTitle(ready ? result.row?.invoice_number || "Invoice" : "Invoice")

  useEffect(() => {
    let active = true
    fetchInvoice(invoiceId).then((next) => {
      if (!active) return
      setConfirming(null)
      setRecording(false)
      setActionError("")
      setNotice(arrivalNotice)
      setNoticeTone(arrivalTone)
      setResult({ ...next, invoiceId })
    })
    return () => { active = false }
  }, [arrivalNotice, arrivalTone, invoiceId])

  useEffect(() => {
    let active = true
    fetchInvoicePayments(invoiceId).then((next) => {
      if (active) setPayments({ ...next, invoiceId })
    })
    return () => { active = false }
  }, [invoiceId, paymentReload])

  function closeConfirm() {
    if (savingLock.current) return
    setConfirming(null)
    setActionError("")
  }

  function openRecord() {
    if (savingLock.current || paymentLock.current) return
    setConfirming(null)
    setActionError("")
    setPaymentErrors({})
    setPaymentForm(emptyPaymentForm())
    setRecording(true)
  }

  function closeRecord() {
    if (paymentLock.current) return
    setRecording(false)
    setPaymentErrors({})
  }

  function updatePaymentForm(key, value) {
    setPaymentForm((current) => ({ ...current, [key]: value }))
  }

  async function submitPayment(event) {
    event.preventDefault()
    const invoice = result.row
    if (paymentLock.current || !invoice) return
    const outstanding = outstandingCents(invoice.total_amount, payments.rows)
    const errors = validatePaymentForm(paymentForm, outstanding)
    setPaymentErrors(errors)
    if (Object.keys(errors).length > 0) return
    paymentLock.current = true
    setSaving(true)
    setPaymentErrors({})
    try {
      const saved = await createInvoicePayment({
        invoiceId: invoice.id,
        clientUserId: invoice.client_user_id,
        amount: Number(paymentForm.amount),
        paidOn: paymentForm.paidOn,
        method: paymentForm.method,
        reference: paymentForm.reference,
        notes: paymentForm.notes,
      })
      if (!saved.ok) {
        setPaymentErrors({ form: saved.message || "The payment could not be recorded." })
        return
      }
      setRecording(false)
      setNotice("Payment recorded.")
      setNoticeTone("success")
      setPaymentReload((value) => value + 1)
    } catch {
      setPaymentErrors({ form: "The payment could not be recorded." })
    } finally {
      paymentLock.current = false
      setSaving(false)
    }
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
  const paymentsReady = payments.status === "ready" && payments.invoiceId === invoiceId
  const paidCents = paymentsReady ? recordedCents(payments.rows) : null
  const totalCents = moneyCents(invoice.total_amount)
  const balanceCents = paidCents == null || totalCents == null ? null : totalCents - paidCents
  const canRecord = (invoice.status === "sent" || invoice.status === "paid") && balanceCents != null && balanceCents > 0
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
          {canRecord ? <button type="button" className="btn btn-secondary" disabled={saving} onClick={openRecord}>Record payment</button> : null}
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
      <section className="card card-pad stack">
        <h2>Payments</h2>
        {payments.invoiceId !== invoiceId || payments.status === "loading" ? <p>Loading payments…</p> : null}
        {payments.invoiceId === invoiceId && payments.status === "error" ? <div className="form-banner">{payments.message}</div> : null}
        {paymentsReady ? (
          <dl className="meta-grid">
            <Info label="Invoice total" value={formatInr(invoice.total_amount)} />
            <Info label="Total recorded payments" value={formatCents(paidCents)} />
            <Info label="Outstanding balance" value={formatCents(balanceCents)} />
          </dl>
        ) : null}
        {paymentsReady && payments.rows.length === 0 ? <EmptyState title="No payments recorded" text="No payments are stored for this invoice." /> : null}
        {paymentsReady && payments.rows.length > 0 ? <PaymentHistory rows={payments.rows} /> : null}
      </section>
      {notes ? (
        <section className="card card-pad stack">
          <h2>Notes</h2>
          <p>{notes}</p>
        </section>
      ) : null}
      {recording ? (
        <Modal title="Record payment" subtitle="This records a payment and does not change the invoice status." onClose={closeRecord}>
          <form className="stack" onSubmit={submitPayment}>
            {paymentErrors.form ? <div className="form-banner">{paymentErrors.form}</div> : null}
            <div className="form-grid">
              <PaymentField id="payment-amount" label="Amount" required error={paymentErrors.amount}>
                <input id="payment-amount" inputMode="decimal" value={paymentForm.amount} disabled={saving} onChange={(event) => updatePaymentForm("amount", event.target.value)} />
              </PaymentField>
              <PaymentField id="payment-date" label="Paid date" required error={paymentErrors.paidOn}>
                <input id="payment-date" type="date" value={paymentForm.paidOn} disabled={saving} onChange={(event) => updatePaymentForm("paidOn", event.target.value)} />
              </PaymentField>
              <PaymentField id="payment-method" label="Payment method" error={paymentErrors.method} className="span-2">
                <select id="payment-method" value={paymentForm.method} disabled={saving} onChange={(event) => updatePaymentForm("method", event.target.value)}>
                  <option value="">No method</option>
                  {INVOICE_PAYMENT_METHODS.map(([value, label]) => <option key={value} value={value}>{label}</option>)}
                </select>
              </PaymentField>
              <PaymentField id="payment-reference" label="Reference" error={paymentErrors.reference} className="span-2">
                <input id="payment-reference" value={paymentForm.reference} maxLength={80} disabled={saving} onChange={(event) => updatePaymentForm("reference", event.target.value)} />
              </PaymentField>
              <PaymentField id="payment-notes" label="Notes" error={paymentErrors.notes} className="span-2">
                <textarea id="payment-notes" value={paymentForm.notes} maxLength={1000} disabled={saving} onChange={(event) => updatePaymentForm("notes", event.target.value)} />
              </PaymentField>
            </div>
            <div className="form-actions">
              <PrimaryButton type="submit" disabled={saving}>{saving ? "Saving…" : "Record payment"}</PrimaryButton>
              <button type="button" className="btn btn-secondary" disabled={saving} onClick={closeRecord}>Cancel</button>
            </div>
          </form>
        </Modal>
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

function PaymentHistory({ rows }) {
  return (
    <>
      <div className="only-cards">
        {rows.map((row) => <PaymentCard key={row.id} row={row} />)}
      </div>
      <div className="only-table card">
        <table className="data">
          <thead>
            <tr>
              <th>Amount</th>
              <th>Date</th>
              <th>Method</th>
              <th>Reference</th>
              <th>Notes</th>
              <th>Status</th>
            </tr>
          </thead>
          <tbody>
            {rows.map((row) => (
              <tr key={row.id}>
                <td>{formatInr(row.amount)}</td>
                <td>{row.paid_on ? formatDate(row.paid_on) : "—"}</td>
                <td>{methodLabel(row.method)}</td>
                <td>{row.reference?.trim() || "—"}</td>
                <td>{row.notes?.trim() || "—"}</td>
                <td><StatusBadge status={paymentStatusLabel(row.status)} /></td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
    </>
  )
}

function PaymentCard({ row }) {
  const notes = row.notes?.trim()
  const reference = row.reference?.trim()
  return (
    <article className="card record-card">
      <div className="section-title">
        <h3>{formatInr(row.amount)}</h3>
        <StatusBadge status={paymentStatusLabel(row.status)} />
      </div>
      <p>{row.paid_on ? formatDate(row.paid_on) : "No date stored"}</p>
      <p>{methodLabel(row.method)}</p>
      {reference ? <p>Reference {reference}</p> : null}
      {notes ? <p>{notes}</p> : null}
    </article>
  )
}

function PaymentField({ id, label, required, error, className = "", children }) {
  return (
    <div className={`field ${className} ${error ? "has-error" : ""}`.trim()}>
      <label htmlFor={id}>
        {label} {required ? <span className="req">*</span> : null}
      </label>
      {children}
      {error ? <p className="field-error">{error}</p> : null}
    </div>
  )
}

function validatePaymentForm(form, outstanding) {
  const errors = {}
  const amountText = form.amount.trim()
  if (!amountText) errors.amount = "Amount is required."
  else if (!/^\d+(\.\d{1,2})?$/.test(amountText) || Number(amountText) <= 0) errors.amount = "Enter an amount greater than zero, with at most 2 decimal places."
  else if (outstanding == null) errors.amount = "The outstanding balance is not available."
  else if (moneyCents(amountText) > outstanding) errors.amount = "The amount cannot exceed the outstanding balance."
  if (!form.paidOn) errors.paidOn = "Paid date is required."
  if (form.reference.trim().length > 80) errors.reference = "Reference must be 80 characters or fewer."
  if (form.notes.trim().length > 1000) errors.notes = "Notes must be 1000 characters or fewer."
  return errors
}

function recordedCents(rows) {
  return rows.reduce((sum, row) => {
    if (row.status !== "recorded") return sum
    const cents = moneyCents(row.amount)
    return cents == null ? sum : sum + cents
  }, 0)
}

function outstandingCents(total, rows) {
  const totalCents = moneyCents(total)
  if (totalCents == null) return null
  return totalCents - recordedCents(rows)
}

function moneyCents(value) {
  const number = Number(value)
  if (!Number.isFinite(number)) return null
  return Math.round(number * 100)
}

function formatCents(cents) {
  if (cents == null) return "—"
  return formatInr(cents / 100)
}

function methodLabel(method) {
  if (!method) return "No method stored"
  return METHOD_LABELS[method] || method
}

function paymentStatusLabel(status) {
  if (status === "recorded") return "Recorded"
  if (status === "void") return "Void"
  return status || "Recorded"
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
