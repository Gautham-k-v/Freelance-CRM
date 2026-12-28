import { Link } from "react-router-dom"
import { accountStatusActions, accountStatusLabel } from "../../lib/accountStatus.js"
import { canResendInvite, originIsVerified } from "../../lib/accountReadiness.js"
import ActionMenu from "../ActionMenu.jsx"
import StatusBadge from "../StatusBadge.jsx"
import TableRegion from "../TableRegion.jsx"
import AccountReadinessIndicators, { AccountOriginText } from "../approval/AccountReadinessIndicators.jsx"
import { formatDate } from "../../utils/format.js"

export default function EmployerRoster({ employers, projectCounts, readinessState, onEdit, onStatus, onResend, onReview }) {
  return (
    <>
      <div className="only-cards">
        {employers.map((employer) => (
          <article key={employer.id} className="card record-card">
            <EmployerFacts employer={employer} projectCounts={projectCounts} readinessState={readinessState} />
            <EmployerActions employer={employer} onEdit={onEdit} onStatus={onStatus} onResend={onResend} onReview={onReview} />
          </article>
        ))}
      </div>
      <TableRegion label="Employers table">
        <table className="data">
          <thead>
            <tr>
              <th>Employer</th>
              <th>Email</th>
              <th className="col-secondary">Origin</th>
              <th className="col-secondary">Company</th>
              <th>Projects</th>
              <th>Status</th>
              <th>Readiness</th>
              <th className="col-secondary col-date">Created</th>
              <th className="col-actions">Actions</th>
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
                <td className="col-secondary">
                  <AccountOriginText origin={employer.profile?.account_origin} verified={originIsVerified(employer.profile)} />
                </td>
                <td className="col-secondary">{employer.company_name || "—"}</td>
                <td>{countLabel(projectCounts, employer.user_id)}</td>
                <td>
                  <StatusBadge status={statusLabel(employer)} />
                </td>
                <td>
                  <AccountReadinessIndicators
                    compact
                    accountStatus={employer.profile?.status}
                    readiness={readinessState?.byId?.[employer.user_id]}
                    readinessStatus={readinessState?.status}
                  />
                </td>
                <td className="col-secondary col-date">{employer.created_at ? formatDate(employer.created_at) : "—"}</td>
                <td className="col-actions">
                  <EmployerTableActions employer={employer} onEdit={onEdit} onStatus={onStatus} onResend={onResend} onReview={onReview} />
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      </TableRegion>
    </>
  )
}

function EmployerFacts({ employer, projectCounts, readinessState }) {
  return (
    <>
      <div className="section-title">
        <h2>
          <Link to={`/employers/${employer.id}`}>{employer.profile?.full_name || "Unnamed employer"}</Link>
        </h2>
        <StatusBadge status={statusLabel(employer)} />
      </div>
      <p>{employer.profile?.email || "No email stored"}</p>
      <p>
        <AccountOriginText origin={employer.profile?.account_origin} verified={originIsVerified(employer.profile)} />
      </p>
      <AccountReadinessIndicators
        compact
        accountStatus={employer.profile?.status}
        readiness={readinessState?.byId?.[employer.user_id]}
        readinessStatus={readinessState?.status}
      />
      <p>{employer.company_name || "No company stored"}</p>
      <p>
        Developers not linked · {countLabel(projectCounts, employer.user_id)} projects · Created{" "}
        {employer.created_at ? formatDate(employer.created_at) : "—"}
      </p>
    </>
  )
}

function EmployerActions({ employer, onEdit, onStatus, onResend, onReview }) {
  const pending = employer.profile?.status === "pending_approval"
  const actions = accountStatusActions(employer.profile?.status).filter((action) => !pending || (action.status !== "active" && action.status !== "rejected"))
  return (
    <div className="card-actions">
      <button type="button" className="btn btn-secondary" onClick={() => onEdit(employer)}>
        Edit
      </button>
      {pending && onReview ? (
        <button type="button" className="btn btn-ghost" onClick={() => onReview(employer)}>
          Review
        </button>
      ) : null}
      {canResendInvite(employer.profile) && onResend ? (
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

function EmployerTableActions({ employer, onEdit, onStatus, onResend, onReview }) {
  const pending = employer.profile?.status === "pending_approval"
  const actions = accountStatusActions(employer.profile?.status).filter((action) => !pending || (action.status !== "active" && action.status !== "rejected"))
  return (
    <div className="table-actions">
      <button type="button" className="btn btn-secondary btn-sm" onClick={() => onEdit(employer)}>
        Edit
      </button>
      <ActionMenu
        label="More"
        items={[
          pending && onReview ? { id: "review", label: "Review", onSelect: () => onReview(employer) } : null,
          canResendInvite(employer.profile) && onResend
            ? { id: "resend", label: "Resend invite", onSelect: () => onResend(employer) }
            : null,
          ...actions.map((action) => ({
            id: action.status,
            label: action.label,
            onSelect: () => onStatus(employer, action),
          })),
        ]}
      />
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
