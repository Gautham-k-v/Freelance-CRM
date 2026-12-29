import { useEffect, useMemo, useState } from "react"
import { Link } from "react-router-dom"
import EmptyState from "../../components/EmptyState.jsx"
import ErrorState from "../../components/ErrorState.jsx"
import LoadingState from "../../components/LoadingState.jsx"
import PageHeader from "../../components/PageHeader.jsx"
import SearchInput from "../../components/SearchInput.jsx"
import StatusBadge from "../../components/StatusBadge.jsx"
import TableRegion from "../../components/TableRegion.jsx"
import { IconPayments } from "../../components/icons.jsx"
import { usePageTitle } from "../../hooks/usePageTitle.js"
import { fetchPaymentRequests } from "../../lib/paymentRequestsApi.js"
import { purposeLabel, requestStatusLabel } from "../../lib/paymentRequestValidation.js"
import { formatDate, formatInr } from "../../utils/format.js"

export default function ClientPaymentRequestsPage() {
  const [result, setResult] = useState({ rows: [], status: "loading", message: "" })
  const [query, setQuery] = useState("")
  usePageTitle("Payments")

  useEffect(() => {
    let active = true
    fetchPaymentRequests().then((next) => {
      if (active) setResult(next)
    })
    return () => {
      active = false
    }
  }, [])

  const visible = useMemo(() => {
    const needle = query.trim().toLowerCase()
    if (!needle) return result.rows
    return result.rows.filter((row) => `${row.request_number || ""} ${row.invoice?.invoice_number || ""}`.toLowerCase().includes(needle))
  }, [query, result.rows])

  return (
    <div className="stack">
      <PageHeader title="Payments" subtitle="Payment requests from the administrator. A payment is complete only after the CRM verifies it." />
      <div className="toolbar">
        <SearchInput id="client-payment-search" label="Search payment requests" value={query} onChange={setQuery} placeholder="Search by request or invoice" />
      </div>
      {result.status === "loading" ? <LoadingState label="Loading payment requests" /> : null}
      {result.status === "error" ? (
        <div className="card card-pad">
          <ErrorState title="Payment requests could not be loaded" text={result.message} />
        </div>
      ) : null}
      {result.status === "ready" && visible.length === 0 ? (
        <div className="card card-pad">
          <EmptyState icon={<IconPayments />} title="No payment requests" text="When an administrator requests a payment, it will appear here." />
        </div>
      ) : null}
      {result.status === "ready" && visible.length > 0 ? (
        <>
        <div className="only-cards">
          {visible.map((row) => (
            <article key={row.id} className="card record-card">
              <div className="section-title">
                <h2><Link className="text-link" to={`/portal/payments/${row.id}`}>{row.request_number}</Link></h2>
                <strong>{formatInr(row.amount)}</strong>
              </div>
              <p>{row.invoice?.invoice_number || "Invoice"} · {purposeLabel(row.purpose)}</p>
              <StatusBadge status={requestStatusLabel(row.status)} />
              <p>{row.due_date ? formatDate(row.due_date) : "No due date"}</p>
            </article>
          ))}
        </div>
        <TableRegion label="Payment requests">
          <table className="data">
            <thead>
              <tr>
                <th>Request</th>
                <th>Invoice</th>
                <th>Purpose</th>
                <th>Amount</th>
                <th>Status</th>
                <th>Due</th>
              </tr>
            </thead>
            <tbody>
              {visible.map((row) => (
                <tr key={row.id}>
                  <td><Link className="text-link" to={`/portal/payments/${row.id}`}>{row.request_number}</Link></td>
                  <td>{row.invoice?.invoice_number || "Invoice"}</td>
                  <td>{purposeLabel(row.purpose)}</td>
                  <td>{formatInr(row.amount)}</td>
                  <td><StatusBadge status={requestStatusLabel(row.status)} /></td>
                  <td>{row.due_date ? formatDate(row.due_date) : "—"}</td>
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
