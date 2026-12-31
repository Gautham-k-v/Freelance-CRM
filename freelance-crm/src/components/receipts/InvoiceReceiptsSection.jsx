import { useEffect, useState } from "react"
import EmptyState from "../EmptyState.jsx"
import ErrorState from "../ErrorState.jsx"
import LoadingState from "../LoadingState.jsx"
import StatusBadge from "../StatusBadge.jsx"
import ReceiptDownloadButton from "./ReceiptDownloadButton.jsx"
import ReceiptRefundNote from "./ReceiptRefundNote.jsx"
import { fetchPaymentReceiptsForInvoice, fetchReceiptRefunds, receiptFailureMessage, receiptStatusLabel } from "../../lib/receiptsApi.js"
import { formatDate, formatInr } from "../../utils/format.js"

export default function InvoiceReceiptsSection({ invoiceId }) {
  const [result, setResult] = useState({ rows: [], status: "loading", message: "", invoiceId: "" })
  const [refunds, setRefunds] = useState([])

  useEffect(() => {
    let active = true
    fetchPaymentReceiptsForInvoice(invoiceId).then(async (next) => {
      if (!active) return
      setResult({ ...next, invoiceId })
      if (next.status === "ready") {
        const refundResult = await fetchReceiptRefunds(next.rows)
        if (active) setRefunds(refundResult.rows || [])
      }
    })
    return () => {
      active = false
    }
  }, [invoiceId])

  const ready = result.invoiceId === invoiceId

  return (
    <section className="card card-pad stack">
      <h2>Payment receipts</h2>
      {!ready || result.status === "loading" ? <LoadingState label="Loading receipts" /> : null}
      {ready && result.status === "error" ? <ErrorState title="Receipts could not be loaded" text={result.message} /> : null}
      {ready && result.status === "ready" && result.rows.length === 0 ? (
        <EmptyState title="No receipts" text="Receipts appear after a payment is recorded for this invoice." />
      ) : null}
      {ready && result.status === "ready" && result.rows.length > 0 ? result.rows.map((row) => (
        <article key={row.id} className="card record-card">
          <div className="section-title">
            <strong>{row.receipt_number}</strong>
            <div><StatusBadge status={receiptStatusLabel(row.receipt_status)} /></div>
          </div>
          <p>{row.payment_date ? formatDate(row.payment_date) : "No date stored"} · {formatInr(row.amount)}</p>
          <ReceiptRefundNote receipt={row} refunds={refunds} />
          {receiptFailureMessage(row.receipt_status) ? <p>{receiptFailureMessage(row.receipt_status)}</p> : null}
          <ReceiptDownloadButton receipt={row} />
        </article>
      )) : null}
    </section>
  )
}
