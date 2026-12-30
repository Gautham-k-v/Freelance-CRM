import { useEffect, useState } from "react"
import { Link, useParams } from "react-router-dom"
import EmptyState from "../../components/EmptyState.jsx"
import ErrorState from "../../components/ErrorState.jsx"
import LoadingState from "../../components/LoadingState.jsx"
import PageHeader from "../../components/PageHeader.jsx"
import PrimaryButton from "../../components/PrimaryButton.jsx"
import StatusBadge from "../../components/StatusBadge.jsx"
import { usePageTitle } from "../../hooks/usePageTitle.js"
import { fetchInvoicePayments, fetchInvoiceRefunds, netCollectedPaise, outstandingPaise } from "../../lib/invoicesApi.js"
import { fetchPaymentAttempts, fetchPaymentRequest, reconcilePaymentRequest } from "../../lib/paymentRequestsApi.js"
import { purposeLabel, requestStatusLabel } from "../../lib/paymentRequestValidation.js"
import { openRazorpayCheckout } from "../../lib/razorpayCheckout.js"
import { supabase } from "../../lib/supabase.js"
import ReceiptPreparation from "../../components/receipts/ReceiptPreparation.jsx"
import { formatDate, formatInr } from "../../utils/format.js"

const PAYABLE = new Set(["pending", "order_created", "payment_attempted", "payment_authorized", "failed"])

export default function ClientPaymentRequestDetailPage() {
  const { requestId } = useParams()
  const [result, setResult] = useState({ status: "loading", requestId: "" })
  const [payments, setPayments] = useState([])
  const [refunds, setRefunds] = useState([])
  const [attempts, setAttempts] = useState([])
  const [phase, setPhase] = useState("idle")
  const [message, setMessage] = useState("")
  const ready = result.status === "ready" && result.requestId === requestId
  usePageTitle(ready ? result.row?.request_number || "Payment request" : "Payment request")

  async function reload() {
    const next = await fetchPaymentRequest(requestId)
    setResult({ ...next, requestId })
    if (next.row?.invoice_id) {
      const [history, refundHistory, attemptHistory] = await Promise.all([
        fetchInvoicePayments(next.row.invoice_id),
        fetchInvoiceRefunds(next.row.invoice_id),
        fetchPaymentAttempts(requestId),
      ])
      setPayments(history.rows || [])
      setRefunds(refundHistory.rows || [])
      setAttempts(attemptHistory.rows || [])
    }
  }

  async function reconcileAttempt(reason) {
    const reconciled = await reconcilePaymentRequest(requestId, reason)
    await reload()
    return reconciled
  }

  useEffect(() => {
    let active = true
    fetchPaymentRequest(requestId).then(async (next) => {
      if (!active) return
      setResult({ ...next, requestId })
      if (next.row?.invoice_id) {
        const [history, refundHistory, attemptHistory] = await Promise.all([
          fetchInvoicePayments(next.row.invoice_id),
          fetchInvoiceRefunds(next.row.invoice_id),
          fetchPaymentAttempts(requestId),
        ])
        if (active) {
          setPayments(history.rows || [])
          setRefunds(refundHistory.rows || [])
          setAttempts(attemptHistory.rows || [])
        }
      }
    })
    return () => {
      active = false
    }
  }, [requestId])

  async function payNow() {
    if (!supabase || !result.row) return
    setPhase("processing")
    setMessage("")
    const created = await supabase.functions.invoke("razorpay-create-order", { body: { requestId } })
    if (created.data?.recorded) {
      setPhase(created.data.reconciliation_required ? "verification_pending" : "success")
      setMessage(created.data.reconciliation_required
        ? "The captured payment needs administrator reconciliation."
        : "Payment verified and recorded.")
      await reload()
      return
    }
    if (created.error || !created.data?.orderId || !created.data?.keyId) {
      setPhase("failed")
      setMessage(created.data?.error || "The payment order could not be created.")
      return
    }
    try {
      const outcome = await openRazorpayCheckout({
        keyId: created.data.keyId,
        orderId: created.data.orderId,
        amount: created.data.amount,
        currency: created.data.currency,
        description: result.row.request_number,
        onFailure() {
          setPhase("failed")
          setMessage("The payment attempt failed. Checking the provider before any retry.")
          reconcileAttempt("checkout_failure").then((reconciled) => {
            setMessage(reconciled.ok
              ? "The payment attempt failed. You can try again."
              : (reconciled.message || "The payment attempt failed. You can try again."))
          })
        },
      })
      if (outcome.status === "dismissed") {
        setPhase("idle")
        setMessage("Checkout was closed. If a payment was submitted, verification may still be pending.")
        await reconcileAttempt("checkout_dismissed")
        return
      }
      setPhase("verification_pending")
      setMessage("Payment submitted. Waiting for server verification. Do not treat this as a completed payment yet.")
      const verified = await supabase.functions.invoke("razorpay-verify-payment", {
        body: {
          requestId,
          razorpay_payment_id: outcome.response?.razorpay_payment_id,
          razorpay_order_id: outcome.response?.razorpay_order_id,
          razorpay_signature: outcome.response?.razorpay_signature,
        },
      })
      if (verified.error || !verified.data?.recorded) {
        setPhase("verification_pending")
        setMessage(verified.data?.error || "Payment verification is pending. Refresh this page after a moment.")
        await reload()
        return
      }
      setPhase("success")
      setMessage("Payment verified and recorded.")
      await reload()
    } catch (error) {
      setPhase("failed")
      setMessage(error instanceof Error ? error.message : "Checkout could not be opened.")
    }
  }

  if (!ready && (result.requestId !== requestId || result.status === "loading")) return <LoadingState label="Loading payment request" />
  if (result.status === "missing") {
    return (
      <div className="stack">
        <Link className="text-link" to="/portal/payments">Back to payments</Link>
        <div className="card card-pad"><EmptyState title="Payment request unavailable" text="This payment request is unavailable." /></div>
      </div>
    )
  }
  if (result.status !== "ready" || !result.row) {
    return (
      <div className="stack">
        <Link className="text-link" to="/portal/payments">Back to payments</Link>
        <div className="card card-pad"><ErrorState title="Payment request could not be loaded" text={result.message} /></div>
      </div>
    )
  }

  const row = result.row
  const paidPaise = netCollectedPaise(payments, refunds)
  const outstanding = outstandingPaise(row.invoice?.total_amount, paidPaise)

  return (
    <div className="stack">
      <Link className="text-link" to="/portal/payments">Back to payments</Link>
      <PageHeader
        title={row.request_number}
        subtitle="Pay this request through Razorpay Checkout. Success is shown only after server verification."
      />
      <section className="card card-pad stack">
        <p><strong>Invoice:</strong> {row.invoice?.invoice_number || "Invoice"}</p>
        {row.project?.name ? <p><strong>Project:</strong> {row.project.name}</p> : null}
        <p><strong>Purpose:</strong> {purposeLabel(row.purpose)}</p>
        <p><strong>Requested amount:</strong> {formatInr(row.amount)}</p>
        <p><strong>Invoice total:</strong> {formatInr(row.invoice?.total_amount)}</p>
        <p><strong>Previously collected:</strong> {paidPaise == null ? "—" : formatInr(paidPaise / 100)}</p>
        <p><strong>Outstanding balance:</strong> {outstanding == null ? "—" : formatInr(outstanding / 100)}</p>
        <p><strong>Due date:</strong> {row.due_date ? formatDate(row.due_date) : "—"}</p>
        <p><strong>Status:</strong> <StatusBadge status={requestStatusLabel(row.status)} /></p>
        {row.description ? <p>{row.description}</p> : null}
        {message ? <p role="status">{message}</p> : null}
        {PAYABLE.has(row.status) ? (
          <PrimaryButton onClick={payNow} loading={phase === "processing"} disabled={phase === "processing" || phase === "verification_pending"}>
            Pay Now
          </PrimaryButton>
        ) : null}
        {row.status === "cancelled" ? <p>This payment request was cancelled.</p> : null}
        {row.status === "recorded" ? <p>This payment request is already paid.</p> : null}
        {row.status === "payment_attempted" || row.status === "failed" ? <p>A previous attempt did not complete. You can try again.</p> : null}
        {phase === "verification_pending" ? <p>Payment verification pending.</p> : null}
      </section>
      <ReceiptPreparation requestId={row.id} paymentRecorded={row.status === "recorded" || phase === "success"} />
      <section className="card card-pad">
        <h2>Payment attempts</h2>
        {attempts.length === 0 ? <p>No provider attempts recorded yet.</p> : (
          <ul>
            {attempts.map((attempt) => (
              <li key={attempt.id}>
                {formatDate(attempt.created_at)} · {attempt.razorpay_payment_id} · {attempt.status}
                {attempt.error_description ? ` · ${attempt.error_description}` : ""}
              </li>
            ))}
          </ul>
        )}
      </section>
      <section className="card card-pad">
        <h2>Payment history</h2>
        {payments.length === 0 ? <p>No recorded collections yet.</p> : (
          <ul>
            {payments.map((payment) => (
              <li key={payment.id}>{formatDate(payment.paid_on)} · {formatInr(payment.amount)} · {payment.status}</li>
            ))}
          </ul>
        )}
      </section>
    </div>
  )
}
