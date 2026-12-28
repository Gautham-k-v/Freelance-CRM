import EmptyState from "../EmptyState.jsx"
import ErrorState from "../ErrorState.jsx"
import LoadingState from "../LoadingState.jsx"
import PrimaryButton from "../PrimaryButton.jsx"
import StatusBadge from "../StatusBadge.jsx"
import { humanStatus } from "../../lib/projectFields.js"

export default function LeadProjectReview({
  leadName,
  review,
  selectedIds,
  confirming,
  linking,
  error,
  onToggle,
  onRequestLink,
  onConfirmLink,
  onCancelConfirm,
  onSkip,
  onRetry,
}) {
  const rows = review.rows ?? []
  const eligible = rows.filter((row) => row.eligible_for_linking)
  const sameClient = rows.filter((row) => row.link_state === "same_client")
  const differentClient = rows.filter((row) => row.link_state === "different_client")
  const clientName = rows[0]?.client_full_name || "the converted client"
  const clientEligible = rows[0]?.client_eligible !== false
  const selectedCount = selectedIds.length

  if (review.status === "loading") {
    return <LoadingState label="Loading associated projects" />
  }

  if (review.status === "error" || review.status === "missing") {
    return (
      <div className="stack">
        <ErrorState title="Associated projects could not be loaded" text={review.message || "Associated projects could not be loaded."} />
        <div className="form-actions">
          <PrimaryButton onClick={onRetry}>Retry</PrimaryButton>
          <button type="button" className="btn btn-secondary" onClick={onSkip}>Keep projects unlinked</button>
        </div>
      </div>
    )
  }

  if (rows.length === 0) {
    return (
      <div className="stack">
        <EmptyState
          title="No associated projects"
          text="This converted lead has no projects to review. Lead conversion is already complete."
        />
        <div className="form-actions">
          <button type="button" className="btn btn-secondary" onClick={onSkip}>Close</button>
        </div>
      </div>
    )
  }

  return (
    <div className="stack">
      <p>
        Lead conversion succeeded for “{leadName}”. Associated client: {clientName}.
        Linking a project grants that client access to the selected projects.
      </p>
      {!clientEligible ? (
        <p className="form-banner">The converted client is not an active client, so unassigned projects cannot be linked yet.</p>
      ) : null}
      {error ? <p className="form-banner">{error}</p> : null}

      <ProjectGroup
        title="Unassigned projects eligible for linking"
        empty="No unassigned projects are waiting for a client."
        rows={eligible}
        selectable
        selectedIds={selectedIds}
        disabled={linking || !clientEligible}
        onToggle={onToggle}
      />
      <ProjectGroup
        title="Projects already linked to the intended client"
        empty="No associated project is already linked to this client."
        rows={sameClient}
      />
      <ProjectGroup
        title="Projects linked to a different client"
        empty="No associated project is linked to a different client."
        rows={differentClient}
        note="These projects stay unchanged. Use the project editor if an administrator later decides to reassign a client."
      />

      {confirming ? (
        <div className="stack">
          <p className="form-banner">
            Link {selectedCount} selected {selectedCount === 1 ? "project" : "projects"} to {clientName}?
            This grants the client access to those projects.
          </p>
          <div className="form-actions">
            <PrimaryButton onClick={onConfirmLink} disabled={linking}>
              {linking ? "Linking…" : "Confirm project linking"}
            </PrimaryButton>
            <button type="button" className="btn btn-secondary" disabled={linking} onClick={onCancelConfirm}>
              Cancel
            </button>
          </div>
        </div>
      ) : (
        <div className="form-actions">
          <PrimaryButton onClick={onRequestLink} disabled={linking || selectedCount === 0 || !clientEligible}>
            Link selected projects
          </PrimaryButton>
          <button type="button" className="btn btn-secondary" disabled={linking} onClick={onSkip}>
            Keep projects unlinked
          </button>
        </div>
      )}
    </div>
  )
}

function ProjectGroup({ title, empty, rows, selectable = false, selectedIds = [], disabled = false, onToggle, note }) {
  return (
    <section className="stack">
      <h3>{title}</h3>
      {note ? <p className="stat-hint">{note}</p> : null}
      {rows.length === 0 ? <p className="stat-hint">{empty}</p> : null}
      {rows.map((row) => (
        <article key={row.project_id} className="card record-card">
          <div className="section-title">
            <h2>{row.project_name || `Project ${row.project_id}`}</h2>
            <StatusBadge status={humanStatus(row.project_status) || row.project_status} />
          </div>
          <p>Current client: {clientLabel(row)}</p>
          <p>{eligibilityLabel(row)}</p>
          {selectable ? (
            <label className="stat-hint">
              <input
                type="checkbox"
                checked={selectedIds.includes(row.project_id)}
                disabled={disabled || !row.eligible_for_linking}
                onChange={() => onToggle(row.project_id)}
              />
              {" "}Select for linking
            </label>
          ) : null}
        </article>
      ))}
    </section>
  )
}

function clientLabel(row) {
  if (!row.project_client_user_id) return "Not linked"
  if (row.link_state === "same_client") return row.client_full_name || "Intended client"
  return "A different client"
}

function eligibilityLabel(row) {
  if (row.link_state === "unassigned" && row.eligible_for_linking) return "Eligible for administrator-confirmed linking."
  if (row.link_state === "unassigned") return "Unassigned. Linking is unavailable until the converted client is active."
  if (row.link_state === "same_client") return "Already linked to the intended client. No additional change is needed."
  return "Linked to a different client. This review will not change that association."
}
