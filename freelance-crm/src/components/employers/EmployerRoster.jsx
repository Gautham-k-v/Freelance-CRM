import { Link } from "react-router-dom"
import { accountStatusActions, accountStatusLabel } from "../../lib/accountStatus.js"
import StatusBadge from "../StatusBadge.jsx"
import { formatDate } from "../../utils/format.js"

export default function EmployerRoster({ employers, projectCounts, onEdit, onStatus, onResend }) {
  return (
    <>
      <div className="only-cards">
        {employers.map((employer) => (
          <article key={employer.id} className="card record-card">
            <EmployerFacts employer={employer} projectCounts={projectCounts} />
            <EmployerActions employer={employer} onEdit={onEdit} onStatus={onStatus} onResend={onResend} />
          </article>
        ))}
      </div>
      <div className="only-table card">
        <table className="data">
          <thead>
            <tr>
              <th>Employer</th>
              <th>Email</th>
              <th>Phone</th>
              <th>Company</th>
              <th>Developers</th>
              <th>Projects</th>
              <th>Status</th>
              <th>Created</th>
              <th>Actions</th>
            </tr>
          </thead>
          <tbody>
            {employers.map((employer) => (
              <tr key={employer.id}>
                <td>
                  <Link className="text-link" to={`/employers/${employer.id}`}>
                    {employer.profile?.full_name || "Unnamed employer"}
                  </Link>
                </td>
                <td>{employer.profile?.email || "—"}</td>
                <td>{employer.profile?.phone || "—"}</td>
                <td>{employer.company_name || "—"}</td>
                <td>Not linked</td>
                <td>{countLabel(projectCounts, employer.user_id)}</td>
                <td>
                  <StatusBadge status={statusLabel(employer)} />
                </td>
                <td>{employer.created_at ? formatDate(employer.created_at) : "—"}</td>
                <td>
                  <EmployerActions employer={employer} onEdit={onEdit} onStatus={onStatus} onResend={onResend} />
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
    </>
  )
}

function EmployerFacts({ employer, projectCounts }) {
  return (
    <>
      <div className="section-title">
        <h2>
          <Link to={`/employers/${employer.id}`}>{employer.profile?.full_name || "Unnamed employer"}</Link>
        </h2>
        <StatusBadge status={statusLabel(employer)} />
      </div>
      <p>{employer.profile?.email || "No email stored"}</p>
      <p>{employer.profile?.phone || "No phone stored"}</p>
      <p>{employer.company_name || "No company stored"}</p>
      <p>
        Developers not linked · {countLabel(projectCounts, employer.user_id)} projects · Created{" "}
        {employer.created_at ? formatDate(employer.created_at) : "—"}
      </p>
    </>
  )
}

function EmployerActions({ employer, onEdit, onStatus, onResend }) {
  const actions = accountStatusActions(employer.profile?.status)
  return (
    <div className="card-actions">
      <button type="button" className="btn btn-secondary" onClick={() => onEdit(employer)}>
        Edit
      </button>
      {employer.profile?.status === "pending_approval" && onResend ? (
        <button type="button" className="btn btn-ghost" onClick={() => onResend(employer)}>
          Resend invite
        </button>
      ) : null}
      {actions.map((action) => (
        <button key={action.status} type="button" className="btn btn-ghost" onClick={() => onStatus(employer, action)}>
          {action.label}
        </button>
      ))}
    </div>
  )
}

function statusLabel(employer) {
  return accountStatusLabel(employer.profile?.status)
}

function countLabel(projectCounts, userId) {
  if (!projectCounts) return "Not linked"
  return String(projectCounts[userId] || 0)
}
