import { Link } from "react-router-dom"
import StatusBadge from "../StatusBadge.jsx"
import { labelFor, EMPLOYMENT_TYPES } from "../../lib/developerValidation.js"
import { formatDate } from "../../utils/format.js"

export default function DeveloperRoster({ developers, assignmentCounts, onEdit, onStatus }) {
  return (
    <>
      <div className="only-cards">
        {developers.map((developer) => (
          <article key={developer.id} className="card record-card">
            <div className="section-title">
              <h2>
                <Link to={`/developers/${developer.id}`}>{developer.profile?.full_name || "Unnamed employee"}</Link>
              </h2>
              <StatusBadge status={statusLabel(developer)} />
            </div>
            <p>{developer.profile?.email || "No email stored"}</p>
            <p>{developer.designation || "No designation stored"} · {labelFor(EMPLOYMENT_TYPES, developer.employment_type)}</p>
            <p>{countLabel(assignmentCounts, developer.user_id)} assigned projects</p>
            <DeveloperActions developer={developer} onEdit={onEdit} onStatus={onStatus} />
          </article>
        ))}
      </div>
      <div className="only-table card">
        <table className="data">
          <thead>
            <tr>
              <th>Employee</th>
              <th>Email</th>
              <th>Phone</th>
              <th>Designation</th>
              <th>Type</th>
              <th>Status</th>
              <th>Projects</th>
              <th>Joined</th>
              <th>Actions</th>
            </tr>
          </thead>
          <tbody>
            {developers.map((developer) => (
              <tr key={developer.id}>
                <td>
                  <Link className="text-link" to={`/developers/${developer.id}`}>
                    {developer.profile?.full_name || "Unnamed employee"}
                  </Link>
                </td>
                <td>{developer.profile?.email || "—"}</td>
                <td>{developer.profile?.phone || "—"}</td>
                <td>{developer.designation || "—"}</td>
                <td>{labelFor(EMPLOYMENT_TYPES, developer.employment_type)}</td>
                <td>
                  <StatusBadge status={statusLabel(developer)} />
                </td>
                <td>{countLabel(assignmentCounts, developer.user_id)}</td>
                <td>{joinedLabel(developer)}</td>
                <td>
                  <DeveloperActions developer={developer} onEdit={onEdit} onStatus={onStatus} />
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
    </>
  )
}

function DeveloperActions({ developer, onEdit, onStatus }) {
  const active = developer.profile?.status !== "inactive"
  return (
    <div className="card-actions">
      <button type="button" className="btn btn-secondary" onClick={() => onEdit(developer)}>
        Edit
      </button>
      <button type="button" className="btn btn-ghost" onClick={() => onStatus(developer, active ? "inactive" : "active")}>
        {active ? "Deactivate" : "Reactivate"}
      </button>
    </div>
  )
}

function statusLabel(developer) {
  return developer.profile?.status === "inactive" ? "Inactive" : "Active"
}

function countLabel(assignmentCounts, userId) {
  if (!assignmentCounts) return "Not linked"
  return String(assignmentCounts[userId] || 0)
}

function joinedLabel(developer) {
  const value = developer.date_joined || developer.created_at
  return value ? formatDate(value) : "—"
}
