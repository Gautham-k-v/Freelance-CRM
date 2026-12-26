import { Link } from "react-router-dom"
import { accountStatusActions, accountStatusLabel } from "../../lib/accountStatus.js"
import { canResendInvite } from "../../lib/accountReadiness.js"
import StatusBadge from "../StatusBadge.jsx"
import { formatDate } from "../../utils/format.js"

export default function ClientRoster({ clients, projectCounts, onEdit, onStatus, onResend }) {
  return (
    <>
      <div className="only-cards">
        {clients.map((client) => (
          <article key={client.id} className="card record-card">
            <ClientFacts client={client} projectCounts={projectCounts} />
            <ClientActions client={client} onEdit={onEdit} onStatus={onStatus} onResend={onResend} />
          </article>
        ))}
      </div>
      <div className="only-table card">
        <table className="data">
          <thead>
            <tr>
              <th>Client</th>
              <th>Email</th>
              <th>Phone</th>
              <th>Company</th>
              <th>Projects</th>
              <th>Status</th>
              <th>Created</th>
              <th>Actions</th>
            </tr>
          </thead>
          <tbody>
            {clients.map((client) => (
              <tr key={client.id}>
                <td>
                  <Link className="text-link" to={`/clients/${client.id}`}>
                    {client.profile?.full_name || "Unnamed client"}
                  </Link>
                </td>
                <td>{client.profile?.email || "—"}</td>
                <td>{client.profile?.phone || "—"}</td>
                <td>{client.company_name || "—"}</td>
                <td>{projectLabel(projectCounts, client.user_id)}</td>
                <td>
                  <StatusBadge status={statusLabel(client)} />
                </td>
                <td>{client.created_at ? formatDate(client.created_at) : "—"}</td>
                <td>
                  <ClientActions client={client} onEdit={onEdit} onStatus={onStatus} onResend={onResend} />
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
    </>
  )
}

function ClientFacts({ client, projectCounts }) {
  return (
    <>
      <div className="section-title">
        <h2>
          <Link to={`/clients/${client.id}`}>{client.profile?.full_name || "Unnamed client"}</Link>
        </h2>
        <StatusBadge status={statusLabel(client)} />
      </div>
      <p>{client.profile?.email || "No email stored"}</p>
      <p>{client.profile?.phone || "No phone stored"}</p>
      <p>{client.company_name || "No company stored"}</p>
      <p>
        {projectLabel(projectCounts, client.user_id)} projects · Created {client.created_at ? formatDate(client.created_at) : "—"}
      </p>
    </>
  )
}

function ClientActions({ client, onEdit, onStatus, onResend }) {
  const actions = accountStatusActions(client.profile?.status)
  return (
    <div className="card-actions">
      <button type="button" className="btn btn-secondary" onClick={() => onEdit(client)}>
        Edit
      </button>
      {canResendInvite(client.profile) && onResend ? (
        <button type="button" className="btn btn-ghost" onClick={() => onResend(client)}>
          Resend invite
        </button>
      ) : null}
      {actions.map((action) => (
        <button key={action.status} type="button" className="btn btn-ghost" onClick={() => onStatus(client, action)}>
          {action.label}
        </button>
      ))}
    </div>
  )
}

function statusLabel(client) {
  return accountStatusLabel(client.profile?.status)
}

function projectLabel(projectCounts, userId) {
  if (!projectCounts) return "Not linked"
  return String(projectCounts[userId] || 0)
}
