import { useEffect, useState } from "react"
import { AUDIT_PAGE_SIZE, fetchAccountAuditHistory, lifecycleActionLabel } from "../../lib/accountAudit.js"
import { accountStatusLabel } from "../../lib/accountStatus.js"
import { formatDateTime } from "../../utils/format.js"
import EmptyState from "../EmptyState.jsx"
import LoadingState from "../LoadingState.jsx"

export default function AccountAuditHistory({ userId }) {
  const [page, setPage] = useState(0)
  const [result, setResult] = useState({ status: "loading", rows: [], total: 0, message: "" })

  useEffect(() => {
    let active = true
    fetchAccountAuditHistory(userId, page).then((next) => {
      if (active) setResult(next)
    })
    return () => {
      active = false
    }
  }, [page, userId])

  const pageCount = Math.max(1, Math.ceil((result.total || 0) / AUDIT_PAGE_SIZE))

  return (
    <section className="stack" aria-label="Account audit history">
      <h3>Audit history</h3>
      {result.status === "loading" ? <LoadingState label="Loading audit history" /> : null}
      {result.status === "error" ? (
        <EmptyState title="Audit history unavailable" text={result.message} />
      ) : null}
      {result.status === "ready" && result.rows.length === 0 ? (
        <EmptyState title="No lifecycle events" text="No administrator status changes are stored for this account yet." />
      ) : null}
      {result.status === "ready" && result.rows.length > 0 ? (
        <ul className="plain-list">
          {result.rows.map((row) => (
            <li key={row.id}>
              <strong>{lifecycleActionLabel(row.previous_status, row.new_status)}</strong>
              <span>
                {accountStatusLabel(row.previous_status)} → {accountStatusLabel(row.new_status)}
                {" · "}
                {row.actor_name}
                {" · "}
                {row.created_at ? formatDateTime(row.created_at) : "No timestamp"}
              </span>
              {row.reason ? <span>Reason: {row.reason}</span> : null}
            </li>
          ))}
        </ul>
      ) : null}
      {result.status === "ready" && result.total > AUDIT_PAGE_SIZE ? (
        <div className="form-actions">
          <button type="button" className="btn btn-secondary" disabled={page === 0} onClick={() => setPage((value) => value - 1)}>
            Previous
          </button>
          <button type="button" className="btn btn-secondary" disabled={page + 1 >= pageCount} onClick={() => setPage((value) => value + 1)}>
            Next
          </button>
        </div>
      ) : null}
    </section>
  )
}
