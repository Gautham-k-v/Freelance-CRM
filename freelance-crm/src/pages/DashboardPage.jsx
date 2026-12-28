import { Link } from "react-router-dom"
import { useEffect, useState } from "react"
import EmptyState from "../components/EmptyState.jsx"
import ErrorState from "../components/ErrorState.jsx"
import LoadingState from "../components/LoadingState.jsx"
import PageHeader from "../components/PageHeader.jsx"
import StatCard from "../components/StatCard.jsx"
import {
  IconClients,
  IconDevelopers,
  IconEmployers,
  IconExpenses,
  IconPayments,
  IconProjects,
} from "../components/icons.jsx"
import { useAuth } from "../context/AuthContext.jsx"
import { usePageTitle } from "../hooks/usePageTitle.js"
import { loadCount, loadRows, recordFacts, recordTitle } from "../lib/crmAccess.js"
import { fetchClients } from "../lib/clientsApi.js"
import { fetchDeveloperStats } from "../lib/developersApi.js"
import { fetchRecordedInvoiceRevenue, fetchRecordedInvoiceRevenueByMonth, fetchSentInvoiceOutstanding } from "../lib/invoicesApi.js"
import { fetchSalarySummary } from "../lib/salaryReports.js"
import { firstName, formatInr } from "../utils/format.js"

function statValue(result) {
  if (!result) return "…"
  if (result.status !== "ready") return "0"
  return String(result.count ?? 0)
}

function expenseValue(result) {
  if (!result) return "…"
  if (result.status !== "ready") return "No data available"
  return String(result.count ?? 0)
}

function employeeValue(stats, key) {
  if (!stats) return "…"
  if (stats.status !== "ready" || stats[key] == null) return stats.status === "ready" ? "No data available" : "0"
  return String(stats[key])
}

function employeeHint(stats, key, readyHint) {
  if (!stats) return "Checking the database…"
  if (stats.status !== "ready" || stats[key] == null) return "No data available"
  return readyHint
}

function statHint(result, readyHint) {
  if (!result) return "Checking the database…"
  if (result.status !== "ready") return "No data available"
  return readyHint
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

export default function DashboardPage() {
  const { profile } = useAuth()
  const [stats, setStats] = useState(null)
  const [projects, setProjects] = useState({ rows: [], status: "loading" })
  const [revenue, setRevenue] = useState({ status: "loading", amount: null })
  const [pending, setPending] = useState({ status: "loading", amount: null })
  const [overview, setOverview] = useState({ status: "loading", months: [] })
  const [clients, setClients] = useState({ rows: [], status: "loading" })
  const [employees, setEmployees] = useState(null)
  const [salary, setSalary] = useState({ status: "loading", paidSalary: null, pendingSalary: null, scheduledSalary: null, recordCount: null, message: "" })
  usePageTitle("Dashboard")

  useEffect(() => {
    let active = true
    Promise.all([
      loadCount("clients"),
      loadCount("projects"),
      fetchDeveloperStats(),
      loadCount("employers"),
      loadCount("expenses"),
      loadRows("projects", { limit: 5 }),
      fetchClients(),
      loadCount("tasks"),
    ]).then(([clients, projectCount, employeeStats, employers, expenses, projectRows, clientRows, tasks]) => {
      if (!active) return
      setEmployees(employeeStats)
      setStats({ clients, projectCount, employers, expenses, tasks })
      setProjects(projectRows)
      setClients({
        status: clientRows.status === "ready" ? "ready" : "unavailable",
        rows: (clientRows.rows || []).slice(0, 5).map((row) => ({
          ...row,
          full_name: row.profile?.full_name || "",
          email: row.profile?.email || "",
          status: row.profile?.status || "",
        })),
      })
    })
    return () => {
      active = false
    }
  }, [])

  useEffect(() => {
    let active = true
    fetchRecordedInvoiceRevenue().then((next) => {
      if (active) setRevenue(next)
    })
    return () => {
      active = false
    }
  }, [])

  useEffect(() => {
    let active = true
    fetchSentInvoiceOutstanding().then((next) => {
      if (active) setPending(next)
    })
    return () => {
      active = false
    }
  }, [])

  useEffect(() => {
    let active = true
    fetchRecordedInvoiceRevenueByMonth().then((next) => {
      if (active) setOverview(next)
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

  const deadlines = projects.rows.filter((row) => row.due_date || row.deadline || row.due_on)

  return (
    <div className="stack">
      <PageHeader
        title="Dashboard"
        subtitle={`Welcome back, ${firstName(profile?.full_name || profile?.email || "there")}. Counts come from Supabase. Zero means nothing was returned.`}
      />

      <section className="stat-grid admin-stats" aria-label="Summary">
        <StatCard icon={<IconClients />} label="Total clients" value={statValue(stats?.clients)} hint={statHint(stats?.clients, "Rows in clients")} />
        <StatCard icon={<IconProjects />} label="Active projects" value={statValue(stats?.projectCount)} hint={statHint(stats?.projectCount, "Rows in projects")} />
        <StatCard icon={<IconDevelopers />} label="Total employees" value={employeeValue(employees, "total")} hint={employeeHint(employees, "total", "Rows in employees")} />
        <StatCard icon={<IconDevelopers />} label="Active employees" value={employeeValue(employees, "active")} hint={employeeHint(employees, "active", "Status is active")} />
        <StatCard icon={<IconDevelopers />} label="Inactive employees" value={employeeValue(employees, "inactive")} hint={employeeHint(employees, "inactive", "Status is inactive")} />
        <StatCard icon={<IconDevelopers />} label="Assigned employees" value={employeeValue(employees, "assigned")} hint={employeeHint(employees, "assigned", "Employees with a project assignment")} />
        <StatCard icon={<IconEmployers />} label="Total employers" value={statValue(stats?.employers)} hint={statHint(stats?.employers, "Rows in employers")} />
        <StatCard
          icon={<IconPayments />}
          label="Total revenue"
          value={revenue.status === "loading" ? "…" : revenue.status !== "ready" || revenue.amount == null ? "No data available" : formatInr(revenue.amount)}
          hint={revenue.status === "ready" && revenue.amount != null ? "Recorded invoice payments. Void invoices and void payment rows are excluded." : "No data available"}
        />
        <StatCard
          icon={<IconPayments />}
          label="Pending payments"
          value={pending.status === "loading" ? "…" : pending.status !== "ready" || pending.amount == null ? "No data available" : formatInr(pending.amount)}
          hint={pending.status === "ready" && pending.amount != null ? "Outstanding balance on sent invoices" : "No data available"}
        />
        <StatCard icon={<IconExpenses />} label="Expense records" value={expenseValue(stats?.expenses)} hint={statHint(stats?.expenses, "Rows in expenses")} />
        <StatCard icon={<IconPayments />} label="Paid salary" value={salaryValue(salary, "paidSalary")} hint={salaryHint(salary, "Net amount of paid salary records")} />
        <StatCard icon={<IconPayments />} label="Pending salary" value={salaryValue(salary, "pendingSalary")} hint={salaryHint(salary, "Net amount of pending salary records")} />
        <StatCard icon={<IconPayments />} label="Scheduled salary" value={salaryValue(salary, "scheduledSalary")} hint={salaryHint(salary, "Net amount of scheduled salary records")} />
      </section>
      {salary.status === "error" ? <p className="form-banner">{salary.message || "The salary summary could not be loaded."}</p> : null}

      <section className="dash-grid">
        <article className="card card-pad">
          <div className="section-title">
            <h2>Recent projects</h2>
            <Link className="text-link" to="/projects">View projects</Link>
          </div>
          <RecordPreview result={projects} empty="No projects yet." />
        </article>
        <article className="card card-pad">
          <div className="section-title">
            <h2>Recent clients</h2>
            <Link className="text-link" to="/clients">View clients</Link>
          </div>
          <RecordPreview result={clients} empty="No clients yet." />
        </article>
        <article className="card card-pad">
          <div className="section-title">
            <h2>Recent activity</h2>
          </div>
          <EmptyState title="No recent activity" text="No activity has been recorded." />
        </article>
        <article className="card card-pad">
          <div className="section-title">
            <h2>Upcoming deadlines</h2>
          </div>
          {projects.status === "loading" ? (
            <LoadingState label="Loading deadlines" />
          ) : projects.status === "unavailable" ? (
            <ErrorState title="Could not load deadlines" text="Supabase did not return the project list." />
          ) : deadlines.length === 0 ? (
            <EmptyState title="No deadlines yet" text="No project deadline is stored." />
          ) : (
            <ul className="plain-list">
              {deadlines.map((row) => (
                <li key={row.id}>
                  <strong>{recordTitle(row)}</strong>
                  <span>{row.due_date || row.deadline || row.due_on}</span>
                </li>
              ))}
            </ul>
          )}
        </article>
        <article className="card card-pad">
          <div className="section-title">
            <h2>Pending tasks</h2>
            <Link className="text-link" to="/tasks">View tasks</Link>
          </div>
          {!stats ? (
            <LoadingState label="Loading tasks" />
          ) : stats.tasks?.status === "unavailable" ? (
            <ErrorState title="Could not load tasks" text="Supabase did not return a task count." />
          ) : stats.tasks?.status === "ready" && stats.tasks.count > 0 ? (
            <p>{stats.tasks.count} tasks are stored for this account.</p>
          ) : (
            <EmptyState title="No tasks yet" text="No tasks are stored." />
          )}
        </article>
        <article className="card card-pad">
          <div className="section-title">
            <h2>Revenue overview</h2>
            <Link className="text-link" to="/reports">View reports</Link>
          </div>
          {overview.status === "loading" ? <LoadingState label="Loading revenue overview" /> : null}
          {overview.status === "error" ? (
            <ErrorState title="Unable to load revenue overview" text={overview.message || "Unable to load revenue overview."} />
          ) : null}
          {overview.status === "ready" && overview.warning && overview.months.length > 0 ? <p className="stat-hint">{overview.warning}</p> : null}
          {overview.status === "ready" && overview.months.length === 0 ? (
            <EmptyState title="No recorded invoice payments yet" text={overview.warning || "Recorded invoice payments will appear here by month."} />
          ) : null}
          {overview.status === "ready" && overview.months.length > 0 ? (
            <div className="stack">
              {overview.months.map((month) => (
                <div key={month.key}>
                  <div className="progress-label">
                    <span>{month.label}</span>
                    <span>{formatInr(month.amount)}</span>
                  </div>
                  <div className="progress-track" role="img" aria-label={`${month.label}, ${formatInr(month.amount)}`}>
                    <span className="progress-fill" style={{ width: `${monthShare(month.amount, overview.months)}%` }} />
                  </div>
                </div>
              ))}
            </div>
          ) : null}
        </article>
      </section>
    </div>
  )
}

function monthShare(amount, months) {
  const max = Math.max(...months.map((month) => month.amount))
  if (!Number.isFinite(max) || max <= 0) return 0
  return Math.max(1, Math.round((amount / max) * 100))
}

function RecordPreview({ result, empty }) {
  if (result.status === "loading") return <LoadingState label="Loading records" />
  if (result.status === "unavailable") return <ErrorState title="Could not load records" text="Supabase did not return this list." />
  if (result.status !== "ready" || result.rows.length === 0) return <EmptyState title={empty} text="No records are stored." />
  return (
    <ul className="plain-list">
      {result.rows.map((row) => (
        <li key={row.id || recordTitle(row)}>
          <strong>{recordTitle(row)}</strong>
          <span>{recordFacts(row).join(" · ") || "No status fields on this row"}</span>
        </li>
      ))}
    </ul>
  )
}
