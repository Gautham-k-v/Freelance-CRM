import { useEffect, useMemo, useState } from "react"
import EmptyState from "../components/EmptyState.jsx"
import ErrorState from "../components/ErrorState.jsx"
import LoadingState from "../components/LoadingState.jsx"
import PageHeader from "../components/PageHeader.jsx"
import TableRegion from "../components/TableRegion.jsx"
import StatusBadge from "../components/StatusBadge.jsx"
import { usePageTitle } from "../hooks/usePageTitle.js"
import { fetchMySalaryRecords } from "../lib/salaryApi.js"
import { SALARY_PAY_TYPES, salaryPayTypeLabel, salaryPaymentMethodLabel, salaryStatusLabel } from "../lib/salaryValidation.js"
import { formatDate, formatInr } from "../utils/format.js"

const STATUS_FILTERS = [
  ["all", "All statuses"],
  ["pending", "Pending"],
  ["scheduled", "Scheduled"],
  ["paid", "Paid"],
  ["cancelled", "Cancelled"],
]

export default function DeveloperSalaryPage() {
  const [result, setResult] = useState({ rows: [], status: "loading", message: "" })
  const [status, setStatus] = useState("all")
  const [payType, setPayType] = useState("all")
  const [month, setMonth] = useState("")
  usePageTitle("Salary")

  useEffect(() => {
    let active = true
    fetchMySalaryRecords().then((next) => {
      if (active) setResult(next)
    })
    return () => {
      active = false
    }
  }, [])

  const visible = useMemo(() => {
    return result.rows.filter((row) => {
      if (status !== "all" && row.status !== status) return false
      if (payType !== "all" && row.pay_type !== payType) return false
      if (month && String(row.period_start || "").slice(0, 7) !== month) return false
      return true
    })
  }, [month, payType, result.rows, status])

  const summary = useMemo(() => summarize(result.rows), [result.rows])
  const filtered = status !== "all" || payType !== "all" || Boolean(month)
  const capped = result.status === "ready" && result.rows.length === 200
  const isLoading = result.status === "loading"
  const isError = result.status === "error" || result.status === "missing"

  return (
    <div className="stack">
      <PageHeader
        title="Salary"
        subtitle="Salary records stored for this account. Client invoice collections stay separate."
      />
      {isLoading ? <LoadingState label="Loading salary records" /> : null}
      {isError ? (
        <div className="card card-pad">
          <ErrorState title="Salary records could not be loaded" text={result.message || "Your salary history could not be loaded."} />
        </div>
      ) : null}
      {result.status === "ready" ? (
        <>
          <dl className="meta-grid" aria-label="Salary summary">
            <div>
              <dt>Salary records</dt>
              <dd>{summary.total}</dd>
            </div>
            <div>
              <dt>Pending</dt>
              <dd>{summary.pending}</dd>
            </div>
            <div>
              <dt>Scheduled</dt>
              <dd>{summary.scheduled}</dd>
            </div>
            <div>
              <dt>Paid</dt>
              <dd>{summary.paid}</dd>
            </div>
            <div>
              <dt>Total paid</dt>
              <dd>{formatInr(summary.paidAmount)}</dd>
            </div>
          </dl>
          {capped ? <p className="stat-hint">Showing the latest 200 salary records. Totals above use this same list.</p> : null}
          <div className="toolbar">
            <div className="filter">
              <label className="sr-only" htmlFor="my-salary-status-filter">Status</label>
              <select id="my-salary-status-filter" value={status} onChange={(event) => setStatus(event.target.value)}>
                {STATUS_FILTERS.map(([value, label]) => (
                  <option key={value} value={value}>{label}</option>
                ))}
              </select>
            </div>
            <div className="filter">
              <label className="sr-only" htmlFor="my-salary-type-filter">Compensation type</label>
              <select id="my-salary-type-filter" value={payType} onChange={(event) => setPayType(event.target.value)}>
                <option value="all">All types</option>
                {SALARY_PAY_TYPES.map(([value, label]) => (
                  <option key={value} value={value}>{label}</option>
                ))}
              </select>
            </div>
            <div className="filter">
              <label className="sr-only" htmlFor="my-salary-month-filter">Period month</label>
              <input id="my-salary-month-filter" type="month" value={month} onChange={(event) => setMonth(event.target.value)} />
            </div>
            {filtered ? (
              <button type="button" className="btn btn-ghost" onClick={() => { setStatus("all"); setPayType("all"); setMonth("") }}>
                Clear filters
              </button>
            ) : null}
          </div>
          <p className="stat-hint">{visible.length} of {result.rows.length} salary records</p>
          {visible.length === 0 ? (
            <div className="card card-pad">
              <EmptyState
                title={filtered ? "No matches" : "No salary records yet"}
                text={filtered
                  ? "Nothing in the loaded salary records matches that filter."
                  : "When an admin records salary for this account, it will appear here."}
              />
            </div>
          ) : (
            <SalaryHistory rows={visible} />
          )}
        </>
      ) : null}
    </div>
  )
}

function SalaryHistory({ rows }) {
  return (
    <>
      <div className="only-cards">
        {rows.map((row) => (
          <article key={row.id} className="card record-card">
            <div className="section-title">
              <h2>{periodLabel(row)}</h2>
              <strong>{formatInr(row.net_amount)}</strong>
            </div>
            <p>{salaryPayTypeLabel(row.pay_type)}</p>
            <p>Gross {formatInr(row.gross_amount)} · Bonus {formatInr(row.bonus)} · Deduction {formatInr(row.deduction)}</p>
            <p><StatusBadge status={salaryStatusLabel(row.status)} /></p>
            {row.status === "paid" ? <p>Paid {row.paid_on ? formatDate(row.paid_on) : "No date stored"} · {salaryPaymentMethodLabel(row.payment_method)}</p> : null}
            {noteText(row) ? <p>{noteText(row)}</p> : null}
          </article>
        ))}
      </div>
      <TableRegion label="Salary records table">
        <table className="data">
          <thead>
            <tr>
              <th>Period</th>
              <th>Type</th>
              <th>Gross</th>
              <th className="col-secondary">Bonus</th>
              <th className="col-secondary">Deduction</th>
              <th>Net</th>
              <th>Status</th>
              <th>Paid</th>
              <th className="col-secondary">Method</th>
              <th className="col-secondary">Notes</th>
            </tr>
          </thead>
          <tbody>
            {rows.map((row) => (
              <tr key={row.id}>
                <td>{periodLabel(row)}</td>
                <td>{salaryPayTypeLabel(row.pay_type)}</td>
                <td>{formatInr(row.gross_amount)}</td>
                <td className="col-secondary">{formatInr(row.bonus)}</td>
                <td className="col-secondary">{formatInr(row.deduction)}</td>
                <td>{formatInr(row.net_amount)}</td>
                <td><StatusBadge status={salaryStatusLabel(row.status)} /></td>
                <td>{row.status === "paid" ? (row.paid_on ? formatDate(row.paid_on) : "No date stored") : "—"}</td>
                <td className="col-secondary">{row.status === "paid" ? salaryPaymentMethodLabel(row.payment_method) : "—"}</td>
                <td className="col-secondary">{noteText(row) || "—"}</td>
              </tr>
            ))}
          </tbody>
        </table>
      </TableRegion>
    </>
  )
}

function summarize(rows) {
  let pending = 0
  let scheduled = 0
  let paid = 0
  let paidCents = 0
  for (const row of rows) {
    if (row.status === "pending") pending += 1
    else if (row.status === "scheduled") scheduled += 1
    else if (row.status === "paid") {
      paid += 1
      const cents = Math.round(Number(row.net_amount) * 100)
      if (Number.isFinite(cents)) paidCents += cents
    }
  }
  return { total: rows.length, pending, scheduled, paid, paidAmount: paidCents / 100 }
}

function periodLabel(row) {
  const start = row.period_start ? formatDate(row.period_start) : "No start"
  const end = row.period_end ? formatDate(row.period_end) : "No end"
  return `${start} – ${end}`
}

function noteText(row) {
  return String(row.notes || "").trim()
}
