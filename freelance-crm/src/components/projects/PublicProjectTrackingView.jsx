import { publicTrackingProjection } from "../../lib/publicTrackingProjection.js"

const STATUS_LABELS = {
  planning: "Planning",
  pending: "Pending",
  in_progress: "In progress",
  on_hold: "On hold",
  completed: "Completed",
  cancelled: "Cancelled",
  done: "Done",
}

function formatPublicDate(value) {
  if (!value) return ""
  const text = String(value)
  const date = new Date(text.includes("T") ? text : `${text}T00:00:00`)
  if (Number.isNaN(date.getTime())) return text
  return new Intl.DateTimeFormat("en-US", { month: "short", day: "numeric", year: "numeric" }).format(date)
}

export default function PublicProjectTrackingView({ projection, titleAs = "h2" }) {
  const data = publicTrackingProjection(projection)
  const TitleTag = titleAs === "h1" ? "h1" : "h2"
  if (!data) {
    return <p>Public tracking information is not available.</p>
  }

  return (
    <article className="public-tracking-view stack">
      <header>
        <TitleTag>{data.public_title || "Untitled public project"}</TitleTag>
        <p>{data.public_status ? (STATUS_LABELS[data.public_status] || data.public_status) : "Public status not set"}</p>
      </header>
      <dl className="meta-grid">
        <div>
          <dt>Progress</dt>
          <dd>{data.progress == null ? "Unknown" : `${data.progress}%`}</dd>
        </div>
        <div>
          <dt>Estimated completion</dt>
          <dd>{data.deadline ? formatPublicDate(data.deadline) : "Not shown"}</dd>
        </div>
        <div>
          <dt>Last public update</dt>
          <dd>{data.last_public_update_at ? formatPublicDate(data.last_public_update_at) : "None yet"}</dd>
        </div>
      </dl>
      <section className="stack">
        <h3>Milestones</h3>
        {data.milestones.length === 0 ? <p>No public milestones have been approved.</p> : (
          <ol>
            {data.milestones.map((item, index) => (
              <li key={`${item.public_title}-${index}`}>
                <strong>{item.public_title}</strong>
                {item.status ? <span> · {STATUS_LABELS[item.status] || item.status}</span> : null}
              </li>
            ))}
          </ol>
        )}
      </section>
      <section className="stack">
        <h3>Updates</h3>
        {data.updates.length === 0 ? <p>No public updates have been approved.</p> : (
          <ul>
            {data.updates.map((item, index) => (
              <li key={`${item.created_at || "update"}-${index}`}>
                <p>{item.public_body}</p>
                {item.created_at ? <p className="stat-hint">{formatPublicDate(item.created_at)}</p> : null}
              </li>
            ))}
          </ul>
        )}
      </section>
    </article>
  )
}
