import { useEffect, useState } from "react"
import EmptyState from "../components/EmptyState.jsx"
import ErrorState from "../components/ErrorState.jsx"
import LoadingState from "../components/LoadingState.jsx"
import PageHeader from "../components/PageHeader.jsx"
import StatCard from "../components/StatCard.jsx"
import { IconClients, IconPayments, IconProjects } from "../components/icons.jsx"
import { usePageTitle } from "../hooks/usePageTitle.js"
import { loadExactCount } from "../lib/crmAccess.js"
import { fetchRecordedInvoiceRevenueByMonth } from "../lib/invoicesApi.js"
import { fetchSalarySummary } from "../lib/salaryReports.js"
import { humanStatus } from "../lib/projectFields.js"
import { supabase } from "../lib/supabase.js"
import { formatInr } from "../utils/format.js"

const STATUS_ORDER = ["pending", "in_progress", "completed", "on_hold"]

function countValue(result) {
  if (!result) return "…"
  if (result.status === "ready") return String(result.count ?? 0)
  if (result.status === "missing") return "No data available"
  return "Could not load this count"
}

function countHint(result, readyHint) {
  if (!result) return "Checking the database…"
  if (result.status === "ready") return readyHint
  if (result.status === "missing") return "No data available"
  return "Could not load this count"
}

export default function ReportsPage() {
  const [counts, setCounts] = useState(null)
  const [revenue, setRevenue] = useState({ status: "loading", months: [] })
  const [salary, setSalary] = useState({ status: "loading", paidSalary: null, pendingSalary: null, scheduledSalary: null, paidMonths: [], warning: "", message: "" })
  const [delivery, setDelivery] = useState({ status: "loading", rows: [] })
  usePageTitle("Reports & Analytics")

  useEffect(() => {
    let active = true
    Promise.all([
      loadExactCount("projects"),
      loadExactCount("clients"),
      loadExactCount("payments"),
    ]).then((results) => {
      if (active) setCounts(results)
    })
    return () => {
      active = false
    }
  }, [])

  useEffect(() => {
    let active = true
    fetchRecordedInvoiceRevenueByMonth().then((next) => {
      if (active) setRevenue(next)
    })
    return () => {
      active = false
    }
  }, [])

  useEffect(() => {
    let active = true
    fetchProjectStatusCounts().then((next) => {
      if (active) setDelivery(next)
    })
    return () => {
      active = false
    }
  }, [])

  useEffect(() => {
    let active = true
    fetchSalarySummary().then((next) => {
      if (active) setSalary(next)
    })
    return () => {
      active = false
    }
  }, [])

  return (
    <div className="stack">
      <PageHeader
        title="Reports & Analytics"
        subtitle="Revenue is money collected from recorded invoice payments. Void invoices and void payment rows are excluded. Milestone payment records are a separate count and are not added to that revenue."
      />
      <section className="stat-grid cols-3" aria-label="Report totals">
        <StatCard icon={<IconProjects />} label="Projects" value={countValue(counts?.[0])} hint={countHint(counts?.[0], "Rows in projects")} />
        <StatCard icon={<IconClients />} label="Clients" value={countValue(counts?.[1])} hint={countHint(counts?.[1], "Rows in clients")} />
        <StatCard icon={<IconPayments />} label="Milestone Payment Records" value={countValue(counts?.[2])} hint={countHint(counts?.[2], "Legacy milestone payment rows. Not included in invoice revenue.")} />
      </section>
      <section className="stat-grid cols-3" aria-label="Salary totals">
        <StatCard icon={<IconPayments />} label="Paid salary" value={salaryValue(salary, "paidSalary")} hint={salaryHint(salary, "Net amount of paid salary records")} />
        <StatCard icon={<IconPayments />} label="Pending salary" value={salaryValue(salary, "pendingSalary")} hint={salaryHint(salary, "Net amount of pending salary records")} />
        <StatCard icon={<IconPayments />} label="Scheduled salary" value={salaryValue(salary, "scheduledSalary")} hint={salaryHint(salary, "Net amount of scheduled salary records")} />
      </section>
      {salary.status === "error" ? <p className="form-banner">{salary.message || "The salary summary could not be loaded."}</p> : null}
      <article className="card card-pad stack">
        <h2>Revenue</h2>
        <p className="stat-hint">Collected revenue from recorded invoice payments, by the payment date. Void invoices and void payment rows are excluded.</p>
        {revenue.status === "loading" ? <LoadingState label="Loading revenue" /> : null}
        {revenue.status === "error" ? (
          <ErrorState title="Unable to load revenue" text="Recorded invoice payments could not be loaded." />
        ) : null}
        {revenue.status === "ready" && revenue.warning && revenue.months.length > 0 ? <p className="stat-hint">{revenue.warning}</p> : null}
        {revenue.status === "ready" && revenue.months.length === 0 ? (
          <EmptyState title="No recorded invoice payments yet" text={revenue.warning || "Recorded invoice payments will appear here by month."} />
        ) : null}
        {revenue.status === "ready" && revenue.months.length > 0 ? (
          <div className="stack">
            {revenue.months.map((month) => (
              <div key={month.key}>
                <div className="progress-label">
                  <span>{month.label}</span>
                  <span>{formatInr(month.amount)}</span>
                </div>
                <div className="progress-track" role="img" aria-label={`${month.label}, ${formatInr(month.amount)}`}>
                  <span className="progress-fill" style={{ width: `${monthShare(month.amount, revenue.months)}%` }} />
                </div>
              </div>
            ))}
          </div>
        ) : null}
      </article>
      <article className="card card-pad stack">
        <h2>Paid salary by month</h2>
        <p className="stat-hint">Net amount of paid salary records, grouped by payment date.</p>
        {salary.status === "loading" ? <LoadingState label="Loading salary" /> : null}
        {salary.status === "error" ? (
          <ErrorState title="Unable to load salary" text={salary.message || "The salary summary could not be loaded."} />
        ) : null}
        {salary.status === "ready" && salary.warning && salary.paidMonths.length > 0 ? <p className="stat-hint">{salary.warning}</p> : null}
        {salary.status === "ready" && salary.paidMonths.length === 0 ? (
          <EmptyState title="No paid salary yet" text={salary.warning || "Paid salary will appear here by month."} />
        ) : null}
        {salary.status === "ready" && salary.paidMonths.length > 0 ? (
          <div className="stack">
            {salary.paidMonths.map((month) => (
              <div key={month.key}>
                <div className="progress-label">
                  <span>{month.label}</span>
                  <span>{formatInr(month.amount)}</span>
                </div>
                <div className="progress-track" role="img" aria-label={`${month.label}, ${formatInr(month.amount)}`}>
                  <span className="progress-fill" style={{ width: `${monthShare(month.amount, salary.paidMonths)}%` }} />
                </div>
              </div>
            ))}
          </div>
        ) : null}
      </article>
      <article className="card card-pad stack">
        <h2>Delivery</h2>
        {delivery.status === "loading" ? <LoadingState label="Loading delivery" /> : null}
        {delivery.status === "unsupported" || delivery.status === "missing" ? (
          <EmptyState title="Delivery analytics are not connected yet" text="Project status is not available, so no delivery breakdown is shown." />
        ) : null}
        {delivery.status === "unavailable" ? (
          <EmptyState title="Could not load delivery counts" text="The project list could not be read." />
        ) : null}
        {delivery.status === "ready" && delivery.rows.length === 0 ? (
          <EmptyState title="No projects yet" text="No project records are stored." />
        ) : null}
        {delivery.status === "ready" && delivery.rows.length > 0 ? (
          <ul className="plain-list">
            {delivery.rows.map((row) => (
              <li key={row.status || "none"}>
                <strong>{row.label}</strong>
                <span>{row.count}</span>
              </li>
            ))}
          </ul>
        ) : null}
      </article>
    </div>
  )
}

function salaryValue(summary, key) {
  if (summary.status === "loading") return "…"
  if (summary.status !== "ready" || summary[key] == null) return "No data available"
  return formatInr(summary[key])
}

function salaryHint(summary, readyHint) {
  if (summary.status === "loading") return "Checking salary records…"
  if (summary.status !== "ready") return "Salary totals could not be loaded."
  return readyHint
}

function monthShare(amount, months) {
  const max = Math.max(...months.map((month) => month.amount))
  if (!Number.isFinite(max) || max <= 0) return 0
  return Math.max(1, Math.round((amount / max) * 100))
}

async function fetchProjectStatusCounts() {
  if (!supabase) return { status: "unavailable", rows: [] }
  const counts = new Map()
  let from = 0
  const pageSize = 1000
  for (;;) {
    const page = await supabase
      .from("projects")
      .select("status")
      .order("id", { ascending: true })
      .range(from, from + pageSize - 1)
    if (page.error) return projectStatusError(page.error)
    const rows = page.data ?? []
    for (const row of rows) {
      const status = row.status == null || String(row.status).trim() === "" ? "" : String(row.status)
      counts.set(status, (counts.get(status) || 0) + 1)
    }
    if (rows.length < pageSize) break
    from += pageSize
  }
  return {
    status: "ready",
    rows: [...counts.entries()]
      .sort(([left], [right]) => compareStatus(left, right))
      .map(([status, count]) => ({
        status,
        label: status ? humanStatus(status) : "No status stored",
        count,
      })),
  }
}

function projectStatusError(error) {
  const text = `${error?.code || ""} ${error?.message || ""}`
  if (/PGRST205|42P01/.test(text)) return { status: "missing", rows: [] }
  if (error?.code === "42703" || (/status/i.test(text) && /column/i.test(text))) return { status: "unsupported", rows: [] }
  return { status: "unavailable", rows: [] }
}

function compareStatus(left, right) {
  const leftIndex = STATUS_ORDER.indexOf(left)
  const rightIndex = STATUS_ORDER.indexOf(right)
  if (leftIndex === -1 && rightIndex === -1) return left.localeCompare(right)
  if (leftIndex === -1) return 1
  if (rightIndex === -1) return -1
  return leftIndex - rightIndex
}
