import { Link } from "react-router-dom"
import PageHeader from "../components/PageHeader.jsx"
import StatCard from "../components/StatCard.jsx"
import StatusBadge from "../components/StatusBadge.jsx"
import { IconClients, IconLeads, IconPayments, IconProjects } from "../components/icons.jsx"
import { useCrm } from "../context/CrmContext.jsx"
import {
  LEAD_STATUSES,
  clientById,
  clients,
  payments,
  projectById,
  projects,
  summarizePayments,
} from "../data/mockData.js"
import { usePageTitle } from "../hooks/usePageTitle.js"
import { firstName, formatDate, formatMoney, formatRelative } from "../utils/format.js"

export default function DashboardPage() {
  const { leads, activity, profile } = useCrm()
  usePageTitle("Dashboard")

  const totals = summarizePayments(payments)
  const openLeads = leads.filter((lead) => lead.status !== "Won" && lead.status !== "Lost").length
  const newLeads = leads.filter((lead) => lead.status === "New").length
  const activeProjects = projects.filter((project) => project.status === "In progress" || project.status === "Review")

  return (
    <div className="stack">
      <PageHeader
        title="Dashboard"
        subtitle={`Welcome back, ${firstName(profile.name)}. Here's an overview of your leads, clients, projects, and payments.`}
      />

      <section className="stat-grid cols-4" aria-label="Summary">
        <StatCard icon={<IconLeads />} label="Leads" value={leads.length} hint={`${openLeads} open · ${newLeads} new`} />
        <StatCard icon={<IconClients />} label="Clients" value={clients.length} hint="Active relationships" />
        <StatCard icon={<IconProjects />} label="Projects" value={projects.length} hint={`${activeProjects.length} still in motion`} />
        <StatCard
          icon={<IconPayments />}
          label="Outstanding"
          value={formatMoney(totals.pending)}
          hint={totals.overdue ? `${formatMoney(totals.overdue)} overdue` : "Nothing overdue"}
        />
      </section>

      <section className="split">
        <article className="card card-pad">
          <div className="section-title">
            <h2>Recent activity</h2>
          </div>
          <ul className="activity-list">
            {activity.slice(0, 6).map((item) => (
              <li key={item.id}>
                <Link to={item.href}>
                  <span className="activity-copy">
                    <strong>{item.title}</strong>
                    <small>{item.detail}</small>
                  </span>
                  <time dateTime={item.at}>{formatRelative(item.at)}</time>
                </Link>
              </li>
            ))}
          </ul>
        </article>

        <article className="card card-pad">
          <div className="section-title">
            <h2>Lead pipeline</h2>
            <Link className="text-link" to="/leads">
              View leads
            </Link>
          </div>
          <ul className="pipeline">
            {LEAD_STATUSES.map((status) => {
              const count = leads.filter((lead) => lead.status === status).length
              const width = leads.length ? (count / leads.length) * 100 : 0
              return (
                <li key={status}>
                  <span>{status}</span>
                  <span className="pipeline-track">
                    <span style={{ width: `${width}%` }} />
                  </span>
                  <strong>{count}</strong>
                </li>
              )
            })}
          </ul>
        </article>
      </section>

      <section className="split">
        <article className="card card-pad">
          <div className="section-title">
            <h2>Active projects</h2>
            <Link className="text-link" to="/projects">
              View projects
            </Link>
          </div>
          <ul className="compact-list">
            {activeProjects.map((project) => {
              const client = clientById(project.clientId)
              return (
                <li key={project.id}>
                  <div>
                    <strong>{project.name}</strong>
                    <small>{client?.company}</small>
                  </div>
                  <div className="compact-progress">
                    <span>{project.progress}%</span>
                    <span className="progress-track">
                      <span className="progress-fill is-progress" style={{ width: `${project.progress}%` }} />
                    </span>
                  </div>
                </li>
              )
            })}
          </ul>
        </article>

        <article className="card card-pad">
          <div className="section-title">
            <h2>Payments</h2>
            <Link className="text-link" to="/payments">
              View payments
            </Link>
          </div>
          <dl className="money-list">
            <div>
              <dt>Total revenue</dt>
              <dd>{formatMoney(totals.total)}</dd>
            </div>
            <div>
              <dt>Paid</dt>
              <dd>{formatMoney(totals.paid)}</dd>
            </div>
            <div>
              <dt>Pending</dt>
              <dd>{formatMoney(totals.pending)}</dd>
            </div>
          </dl>
          <ul className="compact-list">
            {payments.slice(0, 3).map((payment) => {
              const client = clientById(payment.clientId)
              const project = projectById(payment.projectId)
              return (
                <li key={payment.id}>
                  <div>
                    <strong>{client?.company}</strong>
                    <small>
                      {project?.name} · {formatDate(payment.date)}
                    </small>
                  </div>
                  <div className="compact-end">
                    <strong>{formatMoney(payment.amount)}</strong>
                    <StatusBadge status={payment.status} />
                  </div>
                </li>
              )
            })}
          </ul>
        </article>
      </section>
    </div>
  )
}
