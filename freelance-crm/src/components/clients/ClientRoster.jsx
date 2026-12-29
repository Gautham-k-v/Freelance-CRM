import { Link } from "react-router-dom"
import { accountStatusActions, accountStatusLabel } from "../../lib/accountStatus.js"
import { canResendInvite } from "../../lib/accountReadiness.js"
import ActionMenu from "../ActionMenu.jsx"
import StatusBadge from "../StatusBadge.jsx"
import TableRegion from "../TableRegion.jsx"
import { formatDate } from "../../utils/format.js"

export default function ClientRoster({ clients, projectCounts, onEdit, onStatus, onResend, onReview }) {
  return (
    <>
      <div className="only-cards">
        {clients.map((client) => (
          <article key={client.id} className="card record-card">
            <ClientFacts client={client} projectCounts={projectCounts} />
            <ClientActions client={client} onEdit={onEdit} onStatus={onStatus} onResend={onResend} onReview={onReview} />
          </article>
        ))}
      </div>
      <TableRegion label="Clients table">
        <table className="data">
          <thead>
            <tr>
              <th>Client</th>
              <th>Email</th>
              <th className="col-secondary">Phone</th>
              <th className="col-secondary">Company</th>
              <th>Projects</th>
              <th>Status</th>
              <th className="col-secondary col-date">Created</th>
              <th className="col-actions">Actions</th>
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
                <td className="col-secondary">{client.profile?.phone || "—"}</td>
                <td className="col-secondary">{client.company_name || "—"}</td>
                <td>{projectLabel(projectCounts, client.user_id)}</td>
                <td>
                  <StatusBadge status={statusLabel(client)} />
                </td>
                <td className="col-secondary col-date">{client.created_at ? formatDate(client.created_at) : "—"}</td>
                <td className="col-actions">
                  <ClientTableActions client={client} onEdit={onEdit} onStatus={onStatus} onResend={onResend} onReview={onReview} />
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      </TableRegion>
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

function ClientActions({ client, onEdit, onStatus, onResend, onReview }) {
  const pending = client.profile?.status === "pending_approval"
  const actions = accountStatusActions(client.profile?.status).filter((action) => !pending || (action.status !== "active" && action.status !== "rejected"))
  return (
    <div className="card-actions">
      <button type="button" className="btn btn-secondary" onClick={() => onEdit(client)}>
        Edit
      </button>
      {pending && onReview ? (
        <button type="button" className="btn btn-ghost" onClick={() => onReview(client)}>
          Review
        </button>
      ) : null}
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

function ClientTableActions({ client, onEdit, onStatus, onResend, onReview }) {
  const pending = client.profile?.status === "pending_approval"
  const actions = accountStatusActions(client.profile?.status).filter((action) => !pending || (action.status !== "active" && action.status !== "rejected"))
  return (
    <div className="table-actions">
      <button type="button" className="btn btn-secondary btn-sm" onClick={() => onEdit(client)}>
        Edit
      </button>
      <ActionMenu
        label="More"
        items={[
          pending && onReview ? { id: "review", label: "Review", onSelect: () => onReview(client) } : null,
          canResendInvite(client.profile) && onResend
            ? { id: "resend", label: "Resend invite", onSelect: () => onResend(client) }
            : null,
          ...actions.map((action) => ({
            id: action.status,
            label: action.label,
            onSelect: () => onStatus(client, action),
          })),
        ]}
      />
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
