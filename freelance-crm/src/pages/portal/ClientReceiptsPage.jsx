import { useEffect, useMemo, useState } from "react"
import EmptyState from "../../components/EmptyState.jsx"
import ErrorState from "../../components/ErrorState.jsx"
import LoadingState from "../../components/LoadingState.jsx"
import PageHeader from "../../components/PageHeader.jsx"
import SearchInput from "../../components/SearchInput.jsx"
import StatusBadge from "../../components/StatusBadge.jsx"
import TableRegion from "../../components/TableRegion.jsx"
import ReceiptDownloadButton from "../../components/receipts/ReceiptDownloadButton.jsx"
import ReceiptRefundNote from "../../components/receipts/ReceiptRefundNote.jsx"
import { IconPayments } from "../../components/icons.jsx"
import { usePageTitle } from "../../hooks/usePageTitle.js"
import { fetchPaymentReceipts, fetchReceiptRefunds, receiptFailureMessage, receiptStatusLabel } from "../../lib/receiptsApi.js"
import { formatDate, formatInr } from "../../utils/format.js"

export default function ClientReceiptsPage() {
  const [result, setResult] = useState({ rows: [], status: "loading", message: "" })
  const [refunds, setRefunds] = useState([])
  const [query, setQuery] = useState("")
  usePageTitle("Receipts")

  useEffect(() => {
    let active = true
    fetchPaymentReceipts().then(async (next) => {
      if (!active) return
      setResult(next)
      if (next.status === "ready") {
        const refundResult = await fetchReceiptRefunds(next.rows)
        if (active) setRefunds(refundResult.rows || [])
      }
    })
    return () => {
      active = false
    }
  }, [])

  const visible = useMemo(() => {
    const needle = query.trim().toLowerCase()
    if (!needle) return result.rows
    return result.rows.filter((row) => `${row.receipt_number || ""} ${row.invoice_number || ""} ${row.request_number || ""}`.toLowerCase().includes(needle))
  }, [query, result.rows])

  return (
    <div className="stack">
      <PageHeader title="Receipts" subtitle="Payment receipts for recorded collections. A receipt is available after the CRM finishes preparing the PDF." />
      <div className="toolbar">
        <SearchInput id="client-receipt-search" label="Search receipts" value={query} onChange={setQuery} placeholder="Search by receipt, invoice, or request" />
      </div>
      {result.status === "loading" ? <LoadingState label="Loading receipts" /> : null}
      {result.status === "error" ? (
        <div className="card card-pad">
          <ErrorState title="Receipts could not be loaded" text={result.message} />
        </div>
      ) : null}
      {result.status === "ready" && visible.length === 0 ? (
        <div className="card card-pad">
          <EmptyState icon={<IconPayments />} title="No receipts" text="When a payment is recorded, its receipt will appear here." />
        </div>
      ) : null}
      {result.status === "ready" && visible.length > 0 ? (
        <>
          <div className="only-cards">
            {visible.map((row) => (
              <article key={row.id} className="card record-card">
                <div className="section-title">
                  <h2>{row.receipt_number}</h2>
                  <strong>{formatInr(row.amount)}</strong>
                </div>
                <p>{row.invoice_number || "Invoice"} · {row.request_number || "Payment"}</p>
                <p>{row.payment_date ? formatDate(row.payment_date) : "No date stored"}</p>
                <div><StatusBadge status={receiptStatusLabel(row.receipt_status)} /></div>
                <ReceiptRefundNote receipt={row} refunds={refunds} />
                {receiptFailureMessage(row.receipt_status) ? <p>{receiptFailureMessage(row.receipt_status)}</p> : null}
                <ReceiptDownloadButton receipt={row} />
              </article>
            ))}
          </div>
          <TableRegion label="Receipts">
            <table className="data">
              <thead>
                <tr>
                  <th>Receipt</th>
                  <th>Invoice</th>
                  <th>Payment date</th>
                  <th>Amount</th>
                  <th>Status</th>
                  <th>Refund</th>
                  <th>Download</th>
                </tr>
              </thead>
              <tbody>
                {visible.map((row) => (
                  <tr key={row.id}>
                    <td>{row.receipt_number}</td>
                    <td>{row.invoice_number || "Invoice"}</td>
                    <td>{row.payment_date ? formatDate(row.payment_date) : "—"}</td>
                    <td>{formatInr(row.amount)}</td>
                    <td><StatusBadge status={receiptStatusLabel(row.receipt_status)} /></td>
                    <td><ReceiptRefundNote receipt={row} refunds={refunds} compact /></td>
                    <td><ReceiptDownloadButton receipt={row} /></td>
                  </tr>
                ))}
              </tbody>
            </table>
          </TableRegion>
        </>
      ) : null}
    </div>
  )
}
