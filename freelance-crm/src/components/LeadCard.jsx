import { formatDate } from "../utils/format.js"
import { IconMail, IconTrash } from "./icons.jsx"
import StatusBadge from "./StatusBadge.jsx"

export default function LeadCard({ lead, onRemove }) {
  return (
    <article className="card record-card">
      <div className="card-top">
        <div>
          <h3>{lead.name}</h3>
          <p>{lead.company || "Independent"}</p>
        </div>
        <StatusBadge status={lead.status} />
      </div>
      <dl className="meta-grid">
        <div>
          <dt>Email</dt>
          <dd className="wrap">{lead.email}</dd>
        </div>
        <div>
          <dt>Phone</dt>
          <dd>{lead.phone || "—"}</dd>
        </div>
        <div>
          <dt>Source</dt>
          <dd>{lead.source}</dd>
        </div>
        <div>
          <dt>Added</dt>
          <dd>{formatDate(lead.createdAt)}</dd>
        </div>
      </dl>
      {lead.notes ? <p className="note">{lead.notes}</p> : null}
      <div className="card-actions">
        <a className="btn btn-secondary" href={`mailto:${lead.email}`}>
          <IconMail /> Email
        </a>
        <button type="button" className="btn btn-ghost" onClick={() => onRemove(lead.id)}>
          <IconTrash /> Remove
        </button>
      </div>
    </article>
  )
}

export function LeadActions({ lead, onRemove }) {
  return (
    <div className="row-actions">
      <a className="icon-btn" href={`mailto:${lead.email}`} aria-label={`Email ${lead.name}`}>
        <IconMail />
      </a>
      <button type="button" className="icon-btn" aria-label={`Remove ${lead.name}`} onClick={() => onRemove(lead.id)}>
        <IconTrash />
      </button>
    </div>
  )
}
