import { Link } from "react-router-dom"
import { accountStatusActions, accountStatusLabel } from "../../lib/accountStatus.js"
import { canResendInvite, originIsVerified } from "../../lib/accountReadiness.js"
import ActionMenu from "../ActionMenu.jsx"
import StatusBadge from "../StatusBadge.jsx"
import TableRegion from "../TableRegion.jsx"
import AccountReadinessIndicators, { AccountOriginText } from "../approval/AccountReadinessIndicators.jsx"
import { labelFor, EMPLOYMENT_TYPES } from "../../lib/developerValidation.js"
import { emptyTaskCount } from "../../lib/tasksApi.js"
import { formatDate } from "../../utils/format.js"

export default function DeveloperRoster({ developers, assignmentCounts, taskCounts, readinessState, onEdit, onStatus, onResend, onReview }) {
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
            <p>
              <AccountOriginText origin={developer.profile?.account_origin} verified={originIsVerified(developer.profile)} />
            </p>
            <AccountReadinessIndicators
              compact
              accountStatus={developer.profile?.status}
              readiness={readinessState?.byId?.[developer.user_id]}
              readinessStatus={readinessState?.status}
            />
            <p>{developer.designation || "No designation stored"} · {labelFor(EMPLOYMENT_TYPES, developer.employment_type)}</p>
            <p>{countLabel(assignmentCounts, developer.user_id)} assigned projects</p>
            <p>{taskLine(taskCounts, developer.user_id)}</p>
            <DeveloperActions developer={developer} onEdit={onEdit} onStatus={onStatus} onResend={onResend} onReview={onReview} />
          </article>
        ))}
      </div>
      <TableRegion label="Employees table">
        <table className="data">
          <thead>
            <tr>
              <th>Employee</th>
              <th>Email</th>
              <th className="col-secondary">Origin</th>
              <th>Status</th>
              <th>Readiness</th>
              <th className="col-secondary">Designation</th>
              <th>Projects</th>
              <th className="col-secondary col-date">Joined</th>
              <th className="col-actions">Actions</th>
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
                <td className="col-secondary">
                  <AccountOriginText origin={developer.profile?.account_origin} verified={originIsVerified(developer.profile)} />
                </td>
                <td>
                  <StatusBadge status={statusLabel(developer)} />
                </td>
                <td>
                  <AccountReadinessIndicators
                    compact
                    accountStatus={developer.profile?.status}
                    readiness={readinessState?.byId?.[developer.user_id]}
                    readinessStatus={readinessState?.status}
                  />
                </td>
                <td className="col-secondary">{developer.designation || "—"}</td>
                <td>{countLabel(assignmentCounts, developer.user_id)}</td>
                <td className="col-secondary col-date">{joinedLabel(developer)}</td>
                <td className="col-actions">
                  <DeveloperTableActions developer={developer} onEdit={onEdit} onStatus={onStatus} onResend={onResend} onReview={onReview} />
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      </TableRegion>
    </>
  )
}

function DeveloperActions({ developer, onEdit, onStatus, onResend, onReview }) {
  const pending = developer.profile?.status === "pending_approval"
  const actions = accountStatusActions(developer.profile?.status).filter((action) => !pending || (action.status !== "active" && action.status !== "rejected"))
  return (
    <div className="card-actions">
      <button type="button" className="btn btn-secondary" onClick={() => onEdit(developer)}>
        Edit
      </button>
      {pending && onReview ? (
        <button type="button" className="btn btn-ghost" onClick={() => onReview(developer)}>
          Review
        </button>
      ) : null}
      {canResendInvite(developer.profile) && onResend ? (
        <button type="button" className="btn btn-ghost" onClick={() => onResend(developer)}>
          Resend invite
        </button>
      ) : null}
      {actions.map((action) => (
        <button key={action.status} type="button" className="btn btn-ghost" onClick={() => onStatus(developer, action)}>
          {action.label}
        </button>
      ))}
    </div>
  )
}

function DeveloperTableActions({ developer, onEdit, onStatus, onResend, onReview }) {
  const pending = developer.profile?.status === "pending_approval"
  const actions = accountStatusActions(developer.profile?.status).filter((action) => !pending || (action.status !== "active" && action.status !== "rejected"))
  return (
    <div className="table-actions">
      <button type="button" className="btn btn-secondary btn-sm" onClick={() => onEdit(developer)}>
        Edit
      </button>
      <ActionMenu
        label="More"
        items={[
          pending && onReview ? { id: "review", label: "Review", onSelect: () => onReview(developer) } : null,
          canResendInvite(developer.profile) && onResend
            ? { id: "resend", label: "Resend invite", onSelect: () => onResend(developer) }
            : null,
          ...actions.map((action) => ({
            id: action.status,
            label: action.label,
            onSelect: () => onStatus(developer, action),
          })),
        ]}
      />
    </div>
  )
}

function statusLabel(developer) {
  return accountStatusLabel(developer.profile?.status)
}

function taskLine(taskCounts, userId) {
  if (!taskCounts || taskCounts.status === "loading") return "Loading tasks…"
  if (taskCounts.status !== "ready") return "Tasks unavailable"
  const count = taskCounts.counts[userId] || emptyTaskCount()
  return `${count.total} total · ${count.in_progress} in progress · ${count.completed} completed`
}

function countLabel(assignmentCounts, userId) {
  if (!assignmentCounts) return "Not linked"
  return String(assignmentCounts[userId] || 0)
}

function joinedLabel(developer) {
  const value = developer.date_joined || developer.created_at
  return value ? formatDate(value) : "—"
}
