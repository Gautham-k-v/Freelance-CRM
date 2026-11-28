import { Link } from "react-router-dom"
import StatusBadge from "../StatusBadge.jsx"
import { formatDate } from "../../utils/format.js"

export default function ClientRoster({ clients, projectCounts, onEdit, onStatus }) {
  return (
    <>
      <div className="only-cards">
        {clients.map((client) => (
          <article key={client.id} className="card record-card">
            <ClientFacts client={client} projectCounts={projectCounts} />
            <ClientActions client={client} onEdit={onEdit} onStatus={onStatus} />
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
                  <ClientActions client={client} onEdit={onEdit} onStatus={onStatus} />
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

function ClientActions({ client, onEdit, onStatus }) {
  const active = client.profile?.status !== "inactive"
  return (
    <div className="card-actions">
      <button type="button" className="btn btn-secondary" onClick={() => onEdit(client)}>
        Edit
      </button>
      <button type="button" className="btn btn-ghost" onClick={() => onStatus(client, active ? "inactive" : "active")}>
        {active ? "Deactivate" : "Reactivate"}
      </button>
    </div>
  )
}

function statusLabel(client) {
  return client.profile?.status === "inactive" ? "Inactive" : "Active"
}

function projectLabel(projectCounts, userId) {
  if (!projectCounts) return "Not linked"
  return String(projectCounts[userId] || 0)
}
