import { Link } from "react-router-dom"
import { clientById } from "../data/mockData.js"
import { formatDate, formatMoney } from "../utils/format.js"
import StatusBadge from "./StatusBadge.jsx"

export default function ProjectCard({ project }) {
  const client = clientById(project.clientId)
  const tone =
    project.status === "Completed" ? "done" : project.status === "Review" ? "review" : project.status === "On hold" ? "hold" : "progress"

  return (
    <article className="card record-card">
      <div className="card-top">
        <div>
          <h3>{project.name}</h3>
          {client ? (
            <Link className="text-link" to={`/clients/${client.id}`}>
              {client.company}
            </Link>
          ) : (
            <p>Client</p>
          )}
        </div>
        <StatusBadge status={project.status} />
      </div>
      <div className="progress">
        <div className="progress-label">
          <span>Progress</span>
          <span>{project.progress}%</span>
        </div>
        <div className="progress-track" role="img" aria-label={`${project.progress}% complete`}>
          <span className={`progress-fill is-${tone}`} style={{ width: `${project.progress}%` }} />
        </div>
      </div>
      <dl className="meta-grid">
        <div>
          <dt>Start date</dt>
          <dd>{formatDate(project.start)}</dd>
        </div>
        <div>
          <dt>Deadline</dt>
          <dd>{formatDate(project.deadline)}</dd>
        </div>
        <div>
          <dt>Budget</dt>
          <dd>{formatMoney(project.budget)}</dd>
        </div>
      </dl>
    </article>
  )
}
