import { Link, useParams } from "react-router-dom"
import EmptyState from "../components/EmptyState.jsx"
import StatusBadge from "../components/StatusBadge.jsx"
import { IconArrowLeft } from "../components/icons.jsx"
import { useCrm } from "../context/CrmContext.jsx"
import {
  clientById,
  paymentsForClient,
  projectById,
  projectsForClient,
  summarizePayments,
} from "../data/mockData.js"
import { usePageTitle } from "../hooks/usePageTitle.js"
import { formatDate, formatMoney, formatRelative, initials } from "../utils/format.js"

export default function ClientProfilePage() {
  const { clientId } = useParams()
  const { activity } = useCrm()
  const client = clientById(clientId)
  usePageTitle(client ? client.name : "Client")

  if (!client) {
    return (
      <EmptyState
        title="Client not found"
        text="That client is not in this workspace."
        action={
          <Link className="btn btn-primary" to="/clients">
            Back to clients
          </Link>
        }
      />
    )
  }

  const clientProjects = projectsForClient(client.id)
  const clientPayments = paymentsForClient(client.id)
  const totals = summarizePayments(clientPayments)
  const history = activity.filter((item) => item.clientId === client.id)

  return (
    <div className="stack">
      <Link className="back-link" to="/clients">
        <IconArrowLeft /> Clients
      </Link>

      <section className="card card-pad profile-hero">
        <div className="profile-ident">
          <span className="avatar lg">{initials(client.name)}</span>
          <div>
            <h1>{client.name}</h1>
            <p>{client.company}</p>
          </div>
        </div>
        <a className="btn btn-primary" href={`mailto:${client.email}`}>
          Email
        </a>
      </section>

      <div className="profile-grid">
        <div className="stack">
          <article className="card card-pad">
            <div className="section-title">
              <h2>Contact</h2>
              <StatusBadge status={client.status} />
            </div>
            <dl className="detail-list">
              <div>
                <dt>Email</dt>
                <dd>
                  <a className="text-link" href={`mailto:${client.email}`}>
                    {client.email}
                  </a>
                </dd>
              </div>
              <div>
                <dt>Phone</dt>
                <dd>
                  <a className="text-link" href={`tel:${client.phone}`}>
                    {client.phone}
                  </a>
                </dd>
              </div>
              <div>
                <dt>Location</dt>
                <dd>{client.location}</dd>
              </div>
              <div>
                <dt>Website</dt>
                <dd>{client.website}</dd>
              </div>
              <div>
                <dt>Client since</dt>
                <dd>{formatDate(client.since)}</dd>
              </div>
            </dl>
          </article>

          <article className="balance-card">
            <p>Outstanding</p>
            <strong>{formatMoney(totals.pending)}</strong>
            <span>
              {formatMoney(totals.paid)} paid of {formatMoney(totals.total)} billed
            </span>
          </article>
        </div>

        <div className="stack">
          <article className="card card-pad">
            <div className="section-title">
              <h2>Projects</h2>
              <Link className="text-link" to="/projects">
                All projects
              </Link>
            </div>
            {clientProjects.length === 0 ? (
              <p className="muted">No projects for this client yet.</p>
            ) : (
              <ul className="compact-list">
                {clientProjects.map((project) => (
                  <li key={project.id}>
                    <div>
                      <strong>{project.name}</strong>
                      <small>
                        {formatDate(project.start)} – {formatDate(project.deadline)} · {formatMoney(project.budget)}
                      </small>
                    </div>
                    <div className="compact-end">
                      <StatusBadge status={project.status} />
                      <span className="progress-track">
                        <span className="progress-fill is-progress" style={{ width: `${project.progress}%` }} />
                      </span>
                    </div>
                  </li>
                ))}
              </ul>
            )}
          </article>

          <article className="card card-pad">
            <div className="section-title">
              <h2>Payments</h2>
              <Link className="text-link" to="/payments">
                All payments
              </Link>
            </div>
            <ul className="compact-list">
              {clientPayments.map((payment) => {
                const project = projectById(payment.projectId)
                return (
                  <li key={payment.id}>
                    <div>
                      <strong>{formatMoney(payment.amount)}</strong>
                      <small>
                        {project?.name} · {formatDate(payment.date)} · {payment.method}
                      </small>
                    </div>
                    <StatusBadge status={payment.status} />
                  </li>
                )
              })}
            </ul>
          </article>

          <article className="card card-pad">
            <div className="section-title">
              <h2>Activity</h2>
            </div>
            {history.length === 0 ? (
              <p className="muted">No history for this client yet.</p>
            ) : (
              <ul className="activity-list">
                {history.map((item) => (
                  <li key={item.id}>
                    <div className="activity-static">
                      <span className="activity-copy">
                        <strong>{item.title}</strong>
                        <small>{item.detail}</small>
                      </span>
                      <time dateTime={item.at}>{formatRelative(item.at)}</time>
                    </div>
                  </li>
                ))}
              </ul>
            )}
          </article>
        </div>
      </div>
    </div>
  )
}
