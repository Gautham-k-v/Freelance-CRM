import { Link } from "react-router-dom"
import {
  humanStatus,
  progressPercent,
  projectDeadline,
  projectDescription,
  projectDeveloperUser,
  projectName,
  projectStart,
  projectStatus,
} from "../lib/projectFields.js"
import { formatDate } from "../utils/format.js"
import PersonName from "./PersonName.jsx"
import StatusBadge from "./StatusBadge.jsx"

export default function PortalProjectCard({ project, to }) {
  const status = projectStatus(project)
  const progress = progressPercent(project)
  const description = projectDescription(project)
  const start = projectStart(project)
  const deadline = projectDeadline(project)

  return (
    <article className="card project-tile">
      <div className="section-title">
        <h2>
          <Link to={to}>{projectName(project)}</Link>
        </h2>
        {status ? <StatusBadge status={humanStatus(status)} /> : null}
      </div>
      <p>{description || "No description is stored on this project."}</p>
      <dl className="meta-grid compact">
        <div>
          <dt>Progress</dt>
          <dd>{progress == null ? "No tasks yet" : `${progress}%`}</dd>
        </div>
        <div>
          <dt>Developer</dt>
          <dd>
            <PersonName userId={projectDeveloperUser(project)} />
          </dd>
        </div>
        <div>
          <dt>Start</dt>
          <dd>{start ? formatDate(start) : "Not stored"}</dd>
        </div>
        <div>
          <dt>Delivery</dt>
          <dd>{deadline ? formatDate(deadline) : "Not stored"}</dd>
        </div>
      </dl>
      {progress != null ? (
        <div className="progress-track" role="img" aria-label={`${progress}% complete`}>
          <span className="progress-fill is-progress" style={{ width: `${progress}%` }} />
        </div>
      ) : null}
    </article>
  )
}
