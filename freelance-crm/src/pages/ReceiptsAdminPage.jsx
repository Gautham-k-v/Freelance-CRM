import { useEffect, useMemo, useState } from "react"
import Button from "../components/Button.jsx"
import EmptyState from "../components/EmptyState.jsx"
import ErrorState from "../components/ErrorState.jsx"
import FilterDropdown from "../components/FilterDropdown.jsx"
import LoadingState from "../components/LoadingState.jsx"
import PageHeader from "../components/PageHeader.jsx"
import SearchInput from "../components/SearchInput.jsx"
import StatusBadge from "../components/StatusBadge.jsx"
import TableRegion from "../components/TableRegion.jsx"
import ReceiptDownloadButton from "../components/receipts/ReceiptDownloadButton.jsx"
import ReceiptRefundNote from "../components/receipts/ReceiptRefundNote.jsx"
import { IconPayments } from "../components/icons.jsx"
import { useToast } from "../context/ToastContext.jsx"
import { usePageTitle } from "../hooks/usePageTitle.js"
import { fetchPaymentReceipts, fetchReceiptRefunds, receiptStatusLabel, retryPaymentReceipt } from "../lib/receiptsApi.js"
import { formatDate, formatInr } from "../utils/format.js"

const STATUS_OPTIONS = [
  { value: "all", label: "All statuses" },
  { value: "pending", label: "Preparing" },
  { value: "processing", label: "Processing" },
  { value: "generated", label: "Ready" },
  { value: "retryable_failed", label: "Retrying" },
  { value: "terminal_failed", label: "Needs attention" },
]

export default function ReceiptsAdminPage() {
  const toast = useToast()
  const [result, setResult] = useState({ rows: [], status: "loading", message: "" })
  const [refunds, setRefunds] = useState([])
  const [query, setQuery] = useState("")
  const [status, setStatus] = useState("all")
  const [retrying, setRetrying] = useState("")
  usePageTitle("Receipts")

  async function reload() {
    const next = await fetchPaymentReceipts()
    setResult(next)
    if (next.status === "ready") {
      const refundResult = await fetchReceiptRefunds(next.rows)
      setRefunds(refundResult.rows || [])
    }
  }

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
    return result.rows.filter((row) => {
      if (status !== "all" && row.receipt_status !== status && !(status === "pending" && row.receipt_status === "pending_phase_16c")) return false
      if (!needle) return true
      return `${row.receipt_number || ""} ${row.invoice_number || ""} ${row.request_number || ""} ${row.client_name || ""}`.toLowerCase().includes(needle)
    })
  }, [query, result.rows, status])

  async function retry(row) {
    setRetrying(row.id)
    const retried = await retryPaymentReceipt(row.id)
    setRetrying("")
    if (!retried.ok) {
      toast.error(retried.message)
      return
    }
    toast.success(`Retry queued for ${row.receipt_number}.`)
    await reload()
  }

  return (
    <div className="stack">
      <PageHeader title="Receipts" subtitle="Generated payment receipts stay tied to the original collection. Retry does not create a second receipt number." />
      <div className="toolbar">
        <SearchInput id="admin-receipt-search" label="Search receipts" value={query} onChange={setQuery} placeholder="Search by receipt, client, invoice, or request" />
        <FilterDropdown id="admin-receipt-status" label="Filter receipts by status" value={status} onChange={setStatus} options={STATUS_OPTIONS} />
      </div>
      {result.status === "loading" ? <LoadingState label="Loading receipts" /> : null}
      {result.status === "error" ? (
        <div className="card card-pad">
          <ErrorState title="Receipts could not be loaded" text={result.message} />
        </div>
      ) : null}
      {result.status === "ready" && visible.length === 0 ? (
        <div className="card card-pad">
          <EmptyState icon={<IconPayments />} title="No receipts" text="Recorded payments will create receipts automatically." />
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
                <p>{row.client_name || "Client"} · {row.invoice_number || "Invoice"}</p>
                <p>{row.payment_date ? formatDate(row.payment_date) : "No date stored"}</p>
                <div><StatusBadge status={receiptStatusLabel(row.receipt_status)} /></div>
                <ReceiptRefundNote receipt={row} refunds={refunds} />
                <p>Attempts {row.generation_attempts || 0}</p>
                {row.last_error ? <p>{row.last_error}</p> : null}
                <ReceiptDownloadButton receipt={row} />
                {row.receipt_status === "retryable_failed" || row.receipt_status === "terminal_failed" || row.receipt_status === "pending" ? (
                  <Button variant="secondary" size="sm" loading={retrying === row.id} onClick={() => retry(row)}>
                    Retry generation
                  </Button>
                ) : null}
              </article>
            ))}
          </div>
          <TableRegion label="Receipts">
            <table className="data">
              <thead>
                <tr>
                  <th>Receipt</th>
                  <th>Client</th>
                  <th>Invoice</th>
                  <th>Amount</th>
                  <th>Status</th>
                  <th>Refund</th>
                  <th>Attempts</th>
                  <th>Failure</th>
                  <th>Actions</th>
                </tr>
              </thead>
              <tbody>
                {visible.map((row) => (
                  <tr key={row.id}>
                    <td>{row.receipt_number}</td>
                    <td>{row.client_name || "Client"}</td>
                    <td>{row.invoice_number || "Invoice"}</td>
                    <td>{formatInr(row.amount)}</td>
                    <td><StatusBadge status={receiptStatusLabel(row.receipt_status)} /></td>
                    <td><ReceiptRefundNote receipt={row} refunds={refunds} compact /></td>
                    <td>{row.generation_attempts || 0}</td>
                    <td>{row.last_error || "—"}</td>
                    <td>
                      <ReceiptDownloadButton receipt={row} />
                      {row.receipt_status === "retryable_failed" || row.receipt_status === "terminal_failed" || row.receipt_status === "pending" ? (
                        <Button variant="secondary" size="sm" loading={retrying === row.id} onClick={() => retry(row)}>
                          Retry generation
                        </Button>
                      ) : null}
                    </td>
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
