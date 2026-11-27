import { useState } from "react"
import { Link } from "react-router-dom"
import FilterDropdown from "../components/FilterDropdown.jsx"
import PageHeader from "../components/PageHeader.jsx"
import PaymentCard from "../components/PaymentCard.jsx"
import StatCard from "../components/StatCard.jsx"
import StatusBadge from "../components/StatusBadge.jsx"
import { IconPayments } from "../components/icons.jsx"
import { PAYMENT_STATUSES, clientById, payments, projectById, summarizePayments } from "../data/mockData.js"
import { usePageTitle } from "../hooks/usePageTitle.js"
import { formatDate, formatMoney } from "../utils/format.js"

export default function PaymentsPage() {
  const [status, setStatus] = useState("all")
  usePageTitle("Payments")
  const totals = summarizePayments(payments)

  const visible = payments.filter((payment) => status === "all" || payment.status === status)

  return (
    <div className="stack">
      <PageHeader title="Payments" subtitle="What has been invoiced, paid, and still outstanding." />

      <section className="stat-grid cols-3" aria-label="Payment summary">
        <StatCard icon={<IconPayments />} label="Total revenue" value={formatMoney(totals.total)} hint="All recorded invoices" />
        <StatCard icon={<IconPayments />} label="Paid" value={formatMoney(totals.paid)} hint="Received" />
        <StatCard
          icon={<IconPayments />}
          label="Pending"
          value={formatMoney(totals.pending)}
          hint={totals.overdue ? `Includes ${formatMoney(totals.overdue)} overdue` : "Awaiting payment"}
        />
      </section>

      <div className="toolbar">
        <FilterDropdown
          id="payment-status"
          label="Filter by payment status"
          value={status}
          onChange={setStatus}
          options={[{ value: "all", label: "All payments" }, ...PAYMENT_STATUSES.map((item) => ({ value: item, label: item }))]}
        />
      </div>

      {visible.length === 0 ? (
        <div className="empty empty-compact">
          <h2>No payments in this view</h2>
          <p>Try another status.</p>
          <button type="button" className="btn btn-secondary" onClick={() => setStatus("all")}>
            Show all payments
          </button>
        </div>
      ) : (
        <>
          <div className="only-table card">
            <table className="data">
              <thead>
                <tr>
                  <th scope="col">Client</th>
                  <th scope="col">Project</th>
                  <th scope="col">Amount</th>
                  <th scope="col">Payment date</th>
                  <th scope="col">Status</th>
                  <th scope="col">Method</th>
                </tr>
              </thead>
              <tbody>
                {visible.map((payment) => {
                  const client = clientById(payment.clientId)
                  const project = projectById(payment.projectId)
                  return (
                    <tr key={payment.id}>
                      <td>
                        <Link className="text-link strong" to={`/clients/${payment.clientId}`}>
                          {client?.company}
                        </Link>
                      </td>
                      <td>{project?.name}</td>
                      <td className="nowrap">{formatMoney(payment.amount)}</td>
                      <td className="nowrap">{formatDate(payment.date)}</td>
                      <td>
                        <StatusBadge status={payment.status} />
                      </td>
                      <td>{payment.method}</td>
                    </tr>
                  )
                })}
              </tbody>
            </table>
          </div>
          <div className="only-cards payment-list">
            {visible.map((payment) => (
              <PaymentCard key={payment.id} payment={payment} />
            ))}
          </div>
        </>
      )}
    </div>
  )
}
