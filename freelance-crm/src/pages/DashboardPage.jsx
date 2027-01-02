import { Link } from "react-router-dom"
import { useEffect, useState } from "react"
import Button from "../components/Button.jsx"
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
import { accountStatusLabel } from "../lib/accountStatus.js"
import { fetchDashboardSummary } from "../lib/dashboardApi.js"
import { firstName, formatDate, formatInr } from "../utils/format.js"
import { humanStatus, projectDeadline, projectName } from "../lib/projectFields.js"

function moneyValue(summary, key) {
  if (!summary) return "…"
  if (summary.status !== "ready" || summary[key] == null) return "No data available"
  return formatInr(summary[key])
}

function countValue(summary, key) {
  if (!summary) return "…"
  if (summary.status !== "ready") return "0"
  return String(summary[key] ?? 0)
}

export default function DashboardPage() {
  const { profile } = useAuth()
  const [from, setFrom] = useState("")
  const [to, setTo] = useState("")
  const [summary, setSummary] = useState(null)
  usePageTitle("Dashboard")

  useEffect(() => {
    let active = true
    fetchDashboardSummary({ from, to }).then((next) => {
      if (active) setSummary(next)
    })
    return () => {
      active = false
    }
  }, [from, to])

  const deadlines = summary?.upcomingDeadlines || (summary?.recentProjects || []).filter((row) => projectDeadline(row))

  return (
    <div className="stack">
      <PageHeader
        title="Dashboard"
        subtitle={`Welcome back, ${firstName(profile?.full_name || profile?.email || "there")}. Counts and money come from authorized CRM records.`}
      />

      <div className="toolbar">
        <div className="filter">
          <label htmlFor="dashboard-from">From</label>
          <input
            id="dashboard-from"
            type="date"
            value={from}
            onChange={(event) => {
              setFrom(event.target.value)
              setSummary(null)
            }}
          />
        </div>
        <div className="filter">
          <label htmlFor="dashboard-to">To</label>
          <input
            id="dashboard-to"
            type="date"
            value={to}
            onChange={(event) => {
              setTo(event.target.value)
              setSummary(null)
            }}
          />
        </div>
        {from || to ? (
          <Button
            variant="ghost"
            onClick={() => {
              setFrom("")
              setTo("")
              setSummary(null)
            }}
          >
            Clear dates
          </Button>
        ) : null}
      </div>

      {!summary ? <LoadingState label="Loading dashboard" /> : null}
      {summary?.status === "error" ? (
        <ErrorState title="Dashboard could not be loaded" text={summary.message || "Authorized records could not be loaded."} />
      ) : null}

      {summary?.status === "ready" ? (
        <>
          <section className="stat-grid admin-stats" aria-label="Summary">
            <StatCard icon={<IconClients />} label="Total clients" value={countValue(summary, "clients")} hint="Client accounts" />
            <StatCard icon={<IconDevelopers />} label="Total developers" value={countValue(summary, "developers")} hint="Developer accounts" />
            <StatCard icon={<IconEmployers />} label="Total employers" value={countValue(summary, "employers")} hint="Employer accounts" />
            <StatCard icon={<IconProjects />} label="Active projects" value={countValue(summary, "activeProjects")} hint="Pending or in progress" />
            <StatCard icon={<IconProjects />} label="Completed projects" value={countValue(summary, "completedProjects")} hint="Completed or done" />
            <StatCard icon={<IconProjects />} label="Pending tasks" value={countValue(summary, "pendingTasks")} hint="Tasks that are not completed" />
            <StatCard icon={<IconProjects />} label="Overdue tasks" value={countValue(summary, "overdueTasks")} hint="Incomplete tasks past the due date" />
            <StatCard icon={<IconPayments />} label="Billed revenue" value={moneyValue(summary, "billed")} hint="Sent and paid invoice totals. Draft and void invoices are excluded." />
            <StatCard icon={<IconPayments />} label="Collected revenue" value={moneyValue(summary, "collected")} hint="Recorded invoice payments. Void payment rows are excluded." />
            <StatCard icon={<IconPayments />} label="Outstanding balances" value={moneyValue(summary, "outstanding")} hint="Unpaid balance on sent invoices" />
            <StatCard icon={<IconPayments />} label="Overdue invoices" value={countValue(summary, "overdueInvoices")} hint="Sent invoices with a remaining balance past the due date" />
            <StatCard icon={<IconExpenses />} label="Expenses" value={moneyValue(summary, "expenses")} hint="Recorded expense amounts" />
            <StatCard icon={<IconPayments />} label="Salary obligations" value={moneyValue(summary, "salaryObligations")} hint="Pending and scheduled salary net amounts" />
          </section>

          <section className="dash-grid">
            <article className="card card-pad">
              <div className="section-title">
                <h2>Recent projects</h2>
                <Link className="text-link" to="/projects">View projects</Link>
              </div>
              {summary.recentProjects.length === 0 ? (
                <EmptyState title="No projects yet" text="No projects are stored." />
              ) : (
                <ul className="plain-list">
                  {summary.recentProjects.map((row) => (
                    <li key={row.id}>
                      <Link className="text-link" to={`/projects/${row.id}`}>
                        <strong>{projectName(row)}</strong>
                      </Link>
                      <span>{humanStatus(row.status)}</span>
                    </li>
                  ))}
                </ul>
              )}
            </article>
            <article className="card card-pad">
              <div className="section-title">
                <h2>Recent clients</h2>
                <Link className="text-link" to="/clients">View clients</Link>
              </div>
              {summary.recentClients.length === 0 ? (
                <EmptyState title="No clients yet" text="No clients are stored." />
              ) : (
                <ul className="plain-list">
                  {summary.recentClients.map((row) => (
                    <li key={row.user_id}>
                      <Link className="text-link" to={row.id ? `/clients/${row.id}` : "/clients"}>
                        <strong>{row.profile?.full_name || "Client"}</strong>
                      </Link>
                      <span>{row.profile?.status ? accountStatusLabel(row.profile.status) : "No status"}</span>
                    </li>
                  ))}
                </ul>
              )}
            </article>
            <article className="card card-pad">
              <div className="section-title">
                <h2>Recent activity</h2>
              </div>
              {summary.activity.length === 0 ? (
                <EmptyState title="No recent activity" text="No authorized business activity is stored for this range." />
              ) : (
                <ul className="plain-list">
                  {summary.activity.map((row) => (
                    <li key={row.id}>
                      <Link className="text-link" to={row.href}><strong>{row.title}</strong></Link>
                      <span>{row.detail}</span>
                    </li>
                  ))}
                </ul>
              )}
            </article>
            <article className="card card-pad">
              <div className="section-title">
                <h2>Upcoming deadlines</h2>
              </div>
              {deadlines.length === 0 ? (
                <EmptyState title="No upcoming deadlines" text="No active project has an upcoming deadline." />
              ) : (
                <ul className="plain-list">
                  {deadlines.map((row) => (
                    <li key={row.id}>
                      <Link className="text-link" to={`/projects/${row.id}`}>
                        <strong>{projectName(row)}</strong>
                      </Link>
                      <span>{formatDate(projectDeadline(row))}</span>
                    </li>
                  ))}
                </ul>
              )}
            </article>
          </section>
        </>
      ) : null}
    </div>
  )
}
