import { useEffect, useMemo, useRef, useState } from "react"
import Button from "../components/Button.jsx"
import EmptyState from "../components/EmptyState.jsx"
import ErrorState from "../components/ErrorState.jsx"
import FilterDropdown from "../components/FilterDropdown.jsx"
import LoadingState from "../components/LoadingState.jsx"
import Modal from "../components/Modal.jsx"
import PageHeader from "../components/PageHeader.jsx"
import PrimaryButton from "../components/PrimaryButton.jsx"
import SearchInput from "../components/SearchInput.jsx"
import StatusBadge from "../components/StatusBadge.jsx"
import TableRegion from "../components/TableRegion.jsx"
import { IconPayments } from "../components/icons.jsx"
import { useToast } from "../context/ToastContext.jsx"
import { usePageTitle } from "../hooks/usePageTitle.js"
import {
  cancelPaymentRequest,
  createPaymentRequest,
  fetchPaymentAttempts,
  fetchPaymentCaptures,
  fetchPaymentReconciliations,
  fetchPaymentRecoveryJobs,
  fetchPaymentRequestLookups,
  fetchPaymentRequests,
  invoiceOutstandingAmount,
  reconcilePaymentRequest,
  refundCapturedPayment,
} from "../lib/paymentRequestsApi.js"
import {
  PAYMENT_PURPOSES,
  emptyPaymentRequestForm,
  purposeLabel,
  requestStatusLabel,
  validatePaymentRequestForm,
} from "../lib/paymentRequestValidation.js"
import { formatDate, formatInr } from "../utils/format.js"

const STATUS_OPTIONS = [
  { value: "all", label: "All statuses" },
  { value: "pending", label: "Pending" },
  { value: "recorded", label: "Recorded" },
  { value: "cancelled", label: "Cancelled" },
  { value: "reconciliation_required", label: "Reconciliation required" },
]

function clientName(row) {
  return row?.client?.profile?.full_name || row?.client?.company_name || "Client"
}

export default function PaymentRequestsAdminPage() {
  const toast = useToast()
  const [result, setResult] = useState({ rows: [], status: "loading", message: "" })
  const [captures, setCaptures] = useState([])
  const [reconciliations, setReconciliations] = useState([])
  const [attempts, setAttempts] = useState([])
  const [recoveryJobs, setRecoveryJobs] = useState([])
  const [refunding, setRefunding] = useState("")
  const [reconciling, setReconciling] = useState("")
  const [lookups, setLookups] = useState({ status: "loading", clients: [], invoices: [], message: "" })
  const [query, setQuery] = useState("")
  const [status, setStatus] = useState("all")
  const [creating, setCreating] = useState(false)
  const [form, setForm] = useState(emptyPaymentRequestForm)
  const [errors, setErrors] = useState({})
  const [saving, setSaving] = useState(false)
  const [cancelling, setCancelling] = useState("")
  const saveLock = useRef(false)
  usePageTitle("Payment requests")

  function reload() {
    setResult((current) => ({ ...current, status: "loading" }))
    fetchPaymentRequests().then(setResult)
    fetchPaymentCaptures().then((next) => setCaptures(next.rows || []))
    fetchPaymentReconciliations().then((next) => setReconciliations(next.rows || []))
    fetchPaymentAttempts().then((next) => setAttempts(next.rows || []))
    fetchPaymentRecoveryJobs().then((next) => setRecoveryJobs(next.rows || []))
  }

  useEffect(() => {
    let active = true
    Promise.all([fetchPaymentRequests(), fetchPaymentRequestLookups(), fetchPaymentCaptures(), fetchPaymentReconciliations(), fetchPaymentAttempts(), fetchPaymentRecoveryJobs()]).then(([requests, nextLookups, nextCaptures, nextReconciliations, nextAttempts, nextJobs]) => {
      if (!active) return
      setResult(requests)
      setLookups(nextLookups)
      setCaptures(nextCaptures.rows || [])
      setReconciliations(nextReconciliations.rows || [])
      setAttempts(nextAttempts.rows || [])
      setRecoveryJobs(nextJobs.rows || [])
    })
    return () => {
      active = false
    }
  }, [])

  const visible = useMemo(() => {
    const needle = query.trim().toLowerCase()
    return result.rows.filter((row) => {
      if (status !== "all" && row.status !== status) return false
      if (!needle) return true
      const haystack = `${row.request_number || ""} ${row.invoice?.invoice_number || ""} ${clientName(row)} ${purposeLabel(row.purpose)}`.toLowerCase()
      return haystack.includes(needle)
    })
  }, [query, result.rows, status])

  const clientInvoices = lookups.invoices.filter((invoice) => !form.clientUserId || invoice.client_user_id === form.clientUserId)
  const selectedInvoice = lookups.invoices.find((invoice) => invoice.id === form.invoiceId)

  function openCreate() {
    setErrors({})
    setForm({ ...emptyPaymentRequestForm(), idempotencyKey: crypto.randomUUID() })
    setCreating(true)
  }

  async function submit(event) {
    event.preventDefault()
    if (saveLock.current) return
    const nextErrors = validatePaymentRequestForm(form, lookups.invoices)
    setErrors(nextErrors)
    if (Object.keys(nextErrors).length) return
    saveLock.current = true
    setSaving(true)
    const saved = await createPaymentRequest(form)
    setSaving(false)
    saveLock.current = false
    if (!saved.ok) {
      toast.error(saved.message)
      return
    }
    toast.success("Payment request created.")
    setCreating(false)
    reload()
  }

  async function reconcileRequest(row) {
    setReconciling(row.id)
    const reconciled = await reconcilePaymentRequest(row.id, "lost_callback")
    setReconciling("")
    if (!reconciled.ok) toast.error(reconciled.message)
    else {
      toast.success("Provider payment state refreshed.")
      reload()
    }
  }

  async function cancelRequest(row) {
    setCancelling(row.id)
    const cancelled = await cancelPaymentRequest(row.id)
    setCancelling("")
    if (!cancelled.ok) {
      toast.error(cancelled.message)
      return
    }
    toast.success("Payment request cancelled.")
    reload()
  }

  return (
    <div className="stack">
      <PageHeader
        eyebrow="Finance"
        title="Payment requests"
        subtitle="Request invoice payments from clients. Collections are recorded only after a verified captured payment."
        actions={<PrimaryButton onClick={openCreate}>New payment request</PrimaryButton>}
      />
      <div className="toolbar">
        <SearchInput
          id="payment-request-search"
          label="Search payment requests"
          value={query}
          onChange={setQuery}
          placeholder="Search by request, invoice, or client"
        />
        <FilterDropdown id="payment-request-status" label="Status" value={status} onChange={setStatus} options={STATUS_OPTIONS} />
      </div>
      {result.status === "loading" ? <LoadingState label="Loading payment requests" /> : null}
      {result.status === "error" ? (
        <div className="card card-pad">
          <ErrorState title="Payment requests could not be loaded" text={result.message} />
        </div>
      ) : null}
      {result.status === "ready" && visible.length === 0 ? (
        <div className="card card-pad">
          <EmptyState
            icon={<IconPayments />}
            title={result.rows.length ? "No matching payment requests" : "No payment requests"}
            text={result.rows.length ? "Try a different search or status filter." : "Create a request against a sent invoice to collect a client payment."}
          />
        </div>
      ) : null}
      {result.status === "ready" && visible.length > 0 ? (
        <>
        <div className="only-cards">
          {visible.map((row) => (
            <article key={row.id} className="card record-card">
              <div className="section-title">
                <h2>{row.request_number}</h2>
                <strong>{formatInr(row.amount)}</strong>
              </div>
              <p>{clientName(row)}</p>
              <p>{row.invoice?.invoice_number || "Invoice"} · {purposeLabel(row.purpose)}</p>
              <StatusBadge status={requestStatusLabel(row.status)} />
              <p>{row.due_date ? formatDate(row.due_date) : "No due date"}</p>
              {["pending", "order_created", "payment_attempted", "payment_authorized", "failed"].includes(row.status) ? (
                <Button variant="secondary" size="sm" loading={cancelling === row.id} onClick={() => cancelRequest(row)}>
                  Cancel
                </Button>
              ) : null}
              {["order_created", "payment_attempted", "payment_authorized", "failed", "verification_pending"].includes(row.status) ? (
                <Button variant="secondary" size="sm" loading={reconciling === row.id} onClick={() => reconcileRequest(row)}>
                  Reconcile
                </Button>
              ) : null}
              {row.status === "recorded" || row.status === "partially_refunded" ? (
                <Button
                  variant="secondary"
                  size="sm"
                  loading={refunding === row.id}
                  onClick={async () => {
                    const capture = captures.find((item) => item.payment_request_id === row.id && item.recorded)
                    if (!capture) {
                      toast.error("No recorded capture is available to refund.")
                      return
                    }
                    setRefunding(row.id)
                    const refunded = await refundCapturedPayment(capture.id, capture.amount)
                    setRefunding("")
                    if (!refunded.ok) toast.error(refunded.message)
                    else {
                      toast.success("Refund submitted.")
                      reload()
                    }
                  }}
                >
                  Refund
                </Button>
              ) : null}
            </article>
          ))}
        </div>
        <TableRegion label="Payment requests">
          <table className="data">
            <thead>
              <tr>
                <th>Request</th>
                <th>Client</th>
                <th>Invoice</th>
                <th>Purpose</th>
                <th>Amount</th>
                <th>Status</th>
                <th>Due</th>
                <th>Actions</th>
              </tr>
            </thead>
            <tbody>
              {visible.map((row) => (
                <tr key={row.id}>
                  <td>{row.request_number}</td>
                  <td>{clientName(row)}</td>
                  <td>{row.invoice?.invoice_number || "Invoice"}</td>
                  <td>{purposeLabel(row.purpose)}</td>
                  <td>{formatInr(row.amount)}</td>
                  <td><StatusBadge status={requestStatusLabel(row.status)} /></td>
                  <td>{row.due_date ? formatDate(row.due_date) : "—"}</td>
                  <td>
                    {["pending", "order_created", "payment_attempted", "payment_authorized", "failed"].includes(row.status) ? (
                      <>
                        <Button variant="secondary" size="sm" loading={cancelling === row.id} onClick={() => cancelRequest(row)}>
                          Cancel
                        </Button>
                        {row.status !== "pending" ? (
                          <Button variant="secondary" size="sm" loading={reconciling === row.id} onClick={() => reconcileRequest(row)}>
                            Reconcile
                          </Button>
                        ) : null}
                      </>
                    ) : row.status === "recorded" || row.status === "partially_refunded" ? (
                      <Button
                        variant="secondary"
                        size="sm"
                        loading={refunding === row.id}
                        onClick={async () => {
                          const capture = captures.find((item) => item.payment_request_id === row.id && item.recorded)
                          if (!capture) {
                            toast.error("No recorded capture is available to refund.")
                            return
                          }
                          setRefunding(row.id)
                          const refunded = await refundCapturedPayment(capture.id, capture.amount)
                          setRefunding("")
                          if (!refunded.ok) toast.error(refunded.message)
                          else {
                            toast.success("Refund submitted.")
                            reload()
                          }
                        }}
                      >
                        Refund
                      </Button>
                    ) : "—"}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </TableRegion>
        </>
      ) : null}
      {reconciliations.length > 0 ? (
        <section className="card card-pad">
          <h2>Reconciliation queue</h2>
          <ul>
            {reconciliations.map((item) => (
              <li key={item.id}>{item.kind}: {item.detail || "Needs review"}</li>
            ))}
          </ul>
        </section>
      ) : null}
      {recoveryJobs.length > 0 ? (
        <section className="card card-pad">
          <h2>Payment recovery</h2>
          <ul>
            {recoveryJobs.map((job) => (
              <li key={job.id}>{job.reason}: {job.status} · attempt {job.attempt_count}{job.last_error ? ` · ${job.last_error}` : ""}</li>
            ))}
          </ul>
        </section>
      ) : null}
      {attempts.length > 0 ? (
        <section className="card card-pad">
          <h2>Provider attempts</h2>
          <ul>
            {attempts.map((attempt) => (
              <li key={attempt.id}>
                {attempt.razorpay_payment_id} · {attempt.status}
                {attempt.error_description ? ` · ${attempt.error_description}` : ""}
              </li>
            ))}
          </ul>
        </section>
      ) : null}
      {creating ? (
        <Modal title="New payment request" subtitle="The requested amount cannot exceed the remaining payable invoice balance." onClose={() => setCreating(false)}>
          <form className="form-grid" onSubmit={submit}>
            <div className={`field ${errors.clientUserId ? "has-error" : ""}`}>
              <label htmlFor="payment-request-client">Client</label>
              <select
                id="payment-request-client"
                value={form.clientUserId}
                onChange={(event) => setForm((current) => ({ ...current, clientUserId: event.target.value, invoiceId: "", projectId: "" }))}
              >
                <option value="">Choose a client</option>
                {lookups.clients.map((client) => (
                  <option key={client.user_id} value={client.user_id}>
                    {client.profile?.full_name || client.company_name || "Client"}
                  </option>
                ))}
              </select>
              {errors.clientUserId ? <p className="field-error">{errors.clientUserId}</p> : null}
            </div>
            <div className={`field ${errors.invoiceId ? "has-error" : ""}`}>
              <label htmlFor="payment-request-invoice">Invoice</label>
              <select
                id="payment-request-invoice"
                value={form.invoiceId}
                onChange={(event) => {
                  const invoice = lookups.invoices.find((row) => row.id === event.target.value)
                  setForm((current) => ({
                    ...current,
                    invoiceId: event.target.value,
                    projectId: invoice?.project_id ? String(invoice.project_id) : "",
                    amount: current.purpose === "final_settlement" && invoice ? String(invoiceOutstandingAmount(invoice) ?? "") : current.amount,
                  }))
                }}
              >
                <option value="">Choose a sent invoice</option>
                {clientInvoices.map((invoice) => (
                  <option key={invoice.id} value={invoice.id}>
                    {invoice.invoice_number} · outstanding {formatInr(invoiceOutstandingAmount(invoice))}
                  </option>
                ))}
              </select>
              {errors.invoiceId ? <p className="field-error">{errors.invoiceId}</p> : null}
            </div>
            <div className={`field ${errors.purpose ? "has-error" : ""}`}>
              <label htmlFor="payment-request-purpose">Purpose</label>
              <select
                id="payment-request-purpose"
                value={form.purpose}
                onChange={(event) => {
                  const purpose = event.target.value
                  setForm((current) => ({
                    ...current,
                    purpose,
                    amount: purpose === "final_settlement" && selectedInvoice ? String(invoiceOutstandingAmount(selectedInvoice) ?? "") : current.amount,
                  }))
                }}
              >
                {PAYMENT_PURPOSES.map(([value, label]) => (
                  <option key={value} value={value}>{label}</option>
                ))}
              </select>
              {errors.purpose ? <p className="field-error">{errors.purpose}</p> : null}
            </div>
            <div className={`field ${errors.amount ? "has-error" : ""}`}>
              <label htmlFor="payment-request-amount">Requested amount</label>
              <input
                id="payment-request-amount"
                inputMode="decimal"
                value={form.amount}
                onChange={(event) => setForm((current) => ({ ...current, amount: event.target.value }))}
              />
              {errors.amount ? <p className="field-error">{errors.amount}</p> : null}
            </div>
            <div className={`field ${errors.description ? "has-error" : ""}`}>
              <label htmlFor="payment-request-description">Description</label>
              <textarea
                id="payment-request-description"
                value={form.description}
                onChange={(event) => setForm((current) => ({ ...current, description: event.target.value }))}
              />
              {errors.description ? <p className="field-error">{errors.description}</p> : null}
            </div>
            <div className="field">
              <label htmlFor="payment-request-due">Due date</label>
              <input
                id="payment-request-due"
                type="date"
                value={form.dueDate}
                onChange={(event) => setForm((current) => ({ ...current, dueDate: event.target.value }))}
              />
            </div>
            {lookups.status === "error" ? <p className="field-error">{lookups.message}</p> : null}
            <div className="form-actions">
              <Button variant="secondary" type="button" onClick={() => setCreating(false)}>Close</Button>
              <PrimaryButton type="submit" loading={saving}>Create request</PrimaryButton>
            </div>
          </form>
        </Modal>
      ) : null}
    </div>
  )
}
