import { useState } from "react"
import { Link } from "react-router-dom"
import {
  humanStatus,
  progressPercent,
  projectClientUser,
  projectDeadline,
  projectBudget,
  projectDescription,
  projectDeveloperUser,
  projectEmployerUser,
  projectName,
  projectScope,
  projectStart,
  projectStatus,
} from "../lib/projectFields.js"
import { formatDate, formatMoney } from "../utils/format.js"
import PersonName from "./PersonName.jsx"
import ClientProjectTeam from "./projects/ClientProjectTeam.jsx"
import ProjectFilesSection from "./projects/ProjectFilesSection.jsx"
import ProjectTasks from "./projects/ProjectTasks.jsx"
import ProjectTeam from "./projects/ProjectTeam.jsx"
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

export default function ProjectDetail({ project, canManage, backTo, backLabel, onEdit, leadLabel, showInternal = true }) {
  const [refreshKey, setRefreshKey] = useState(0)
  const [editingMilestone, setEditingMilestone] = useState(null)
  const status = projectStatus(project)
  const progress = progressPercent(project)
  const description = projectDescription(project)
  const scope = projectScope(project)
  const start = projectStart(project)
  const deadline = projectDeadline(project)
  const budget = projectBudget(project)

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
        <div className="page-actions">
          {onEdit ? (
            <button type="button" className="btn btn-secondary" onClick={onEdit}>
              Edit project
            </button>
          ) : null}
          {status ? <StatusBadge status={humanStatus(status)} /> : null}
        </div>
      </header>
      <section className="card card-pad stack">
        <dl className="meta-grid">
          <Fact label="Status">{status ? humanStatus(status) : null}</Fact>
          <Fact label="Progress">{progress == null ? "No tasks yet" : `${progress}%`}</Fact>
          {showInternal ? <Fact label="Budget">{budget == null ? null : formatMoney(Number(budget))}</Fact> : null}
          <Fact label="Start">{start ? formatDate(start) : null}</Fact>
          <Fact label="Expected delivery">{deadline ? formatDate(deadline) : null}</Fact>
          {leadLabel ? <Fact label="Lead">{leadLabel}</Fact> : null}
          <Fact label="Client">
            <PersonName userId={projectClientUser(project)} empty="Not linked to a login" />
          </Fact>
          {showInternal ? (
            <Fact label="Employer">
              <PersonName userId={projectEmployerUser(project)} empty="Not linked to a login" />
            </Fact>
          ) : null}
          {showInternal ? (
            <Fact label="Developer">
              <PersonName userId={projectDeveloperUser(project)} empty="Not assigned" />
            </Fact>
          ) : null}
        </dl>
        <h2>Scope of work</h2>
        <p>{scope || "Scope of work is not stored on this project yet."}</p>
        <p className="stat-hint">Calculated from completed tasks.</p>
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
      {canManage ? <ProjectTeam projectId={project.id} /> : null}
      {showInternal ? null : <ClientProjectTeam projectId={project.id} />}
      {canManage ? <ProjectTasks project={project} /> : null}
      {canManage ? <ProjectFilesSection key={project.id} projectId={project.id} /> : null}
      <ProjectTimeline
        project={project}
        projectRef={project.id}
        refreshKey={refreshKey}
        onEditMilestone={canManage ? setEditingMilestone : undefined}
      />
      {canManage ? (
        <>
          <MilestoneForm
            key={editingMilestone?.id || "new"}
            projectRef={project.id}
            milestone={editingMilestone}
            onCancel={() => setEditingMilestone(null)}
            onSaved={(next) => {
              setEditingMilestone(next)
              setRefreshKey((value) => value + 1)
            }}
          />
          <ProjectUpdateForm projectRef={project.id} onSaved={() => setRefreshKey((value) => value + 1)} />
        </>
      ) : null}
      <ProjectChat projectRef={project.id} />
    </div>
  )
}
