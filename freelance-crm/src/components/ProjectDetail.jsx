import { useState } from "react"
import { Link } from "react-router-dom"
import {
  humanStatus,
  progressPercent,
  projectClientUser,
  projectDeadline,
  projectDescription,
  projectDeveloperUser,
  projectName,
  projectScope,
  projectStart,
  projectStatus,
} from "../lib/projectFields.js"
import { formatDate } from "../utils/format.js"
import PersonName from "./PersonName.jsx"
import ProjectChat from "./ProjectChat.jsx"
import ProjectTimeline from "./ProjectTimeline.jsx"
import { MilestoneForm, ProjectUpdateForm } from "./ProjectUpdateForm.jsx"
import StatusBadge from "./StatusBadge.jsx"

function Fact({ label, children }) {
  return (
    <div>
      <dt>{label}</dt>
      <dd>{children || "Not stored on this project"}</dd>
    </div>
  )
}

export default function ProjectDetail({ project, canManage, backTo, backLabel }) {
  const [refreshKey, setRefreshKey] = useState(0)
  const status = projectStatus(project)
  const progress = progressPercent(project)
  const description = projectDescription(project)
  const scope = projectScope(project)
  const start = projectStart(project)
  const deadline = projectDeadline(project)

  return (
    <div className="stack">
      <Link className="text-link" to={backTo}>
        {backLabel}
      </Link>
      <header className="page-header">
        <div>
          <h1>{projectName(project)}</h1>
          <p>{description || "This project row has no description yet."}</p>
        </div>
        {status ? <StatusBadge status={humanStatus(status)} /> : null}
      </header>
      <section className="card card-pad stack">
        <dl className="meta-grid">
          <Fact label="Status">{status ? humanStatus(status) : null}</Fact>
          <Fact label="Progress">{progress == null ? null : `${progress}%`}</Fact>
          <Fact label="Start">{start ? formatDate(start) : null}</Fact>
          <Fact label="Expected delivery">{deadline ? formatDate(deadline) : null}</Fact>
          <Fact label="Client">
            <PersonName userId={projectClientUser(project)} empty="Not linked to a login" />
          </Fact>
          <Fact label="Developer">
            <PersonName userId={projectDeveloperUser(project)} empty="Not assigned" />
          </Fact>
        </dl>
        <h2>Scope of work</h2>
        <p>{scope || "Scope of work is not stored on this project yet."}</p>
        {progress != null ? (
          <div className="progress">
            <div className="progress-label">
              <span>Progress</span>
              <span>{progress}%</span>
            </div>
            <div className="progress-track" role="img" aria-label={`${progress}% complete`}>
              <span className="progress-fill is-progress" style={{ width: `${progress}%` }} />
            </div>
          </div>
        ) : null}
      </section>
      <ProjectTimeline project={project} projectRef={project.id} refreshKey={refreshKey} />
      {canManage ? (
        <>
          <MilestoneForm projectRef={project.id} onSaved={() => setRefreshKey((value) => value + 1)} />
          <ProjectUpdateForm projectRef={project.id} onSaved={() => setRefreshKey((value) => value + 1)} />
        </>
      ) : null}
      <ProjectChat projectRef={project.id} />
    </div>
  )
}
