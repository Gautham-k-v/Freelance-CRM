import { useEffect, useState } from "react"
import { Link, useParams } from "react-router-dom"
import EmptyState from "../components/EmptyState.jsx"
import LoadingState from "../components/LoadingState.jsx"
import PageHeader from "../components/PageHeader.jsx"
import StatusBadge from "../components/StatusBadge.jsx"
import { usePageTitle } from "../hooks/usePageTitle.js"
import {
  fetchEmployerPortalDeveloperNames,
  fetchEmployerPortalMilestones,
  fetchEmployerPortalProject,
  fetchEmployerPortalTasks,
} from "../lib/employerPortalApi.js"
import { humanStatus, storedProgress } from "../lib/projectFields.js"
import { formatDate } from "../utils/format.js"

export default function EmployerProjectPage() {
  const { projectId } = useParams()
  const parsedId = Number(projectId)
  const projectIsValid = Number.isInteger(parsedId) && parsedId > 0
  const [project, setProject] = useState(null)
  const [projectState, setProjectState] = useState(projectIsValid ? "loading" : "missing")
  const [projectMessage, setProjectMessage] = useState("")
  const [milestones, setMilestones] = useState(emptyResult(false))
  const [tasks, setTasks] = useState(emptyResult(false))
  const [names, setNames] = useState(emptyResult(false))
  const [loadedFor, setLoadedFor] = useState(projectId)
  if (loadedFor !== projectId) {
    setLoadedFor(projectId)
    setProject(null)
    setProjectState(projectIsValid ? "loading" : "missing")
    setProjectMessage("")
    setMilestones(emptyResult(false))
    setTasks(emptyResult(false))
    setNames(emptyResult(false))
  }
  usePageTitle(project?.name || "Project")

  useEffect(() => {
    if (!projectIsValid) return undefined
    let active = true
    fetchEmployerPortalProject(parsedId).then((result) => {
      if (!active) return
      const available = result.status === "ready" && result.row
      setProject(available ? result.row : null)
      setProjectState(result.status === "ready" && !result.row ? "missing" : result.status)
      setProjectMessage(result.message)
      if (!available) {
        setMilestones(emptyResult(false))
        setTasks(emptyResult(false))
        setNames(emptyResult(false))
        return
      }
      setMilestones(emptyResult(true))
      setTasks(emptyResult(true))
      setNames(emptyResult(true))
      fetchEmployerPortalMilestones(parsedId).then((next) => {
        if (active) setMilestones(next)
      })
      fetchEmployerPortalTasks(parsedId).then((next) => {
        if (active) setTasks(next)
      })
      fetchEmployerPortalDeveloperNames(parsedId).then((next) => {
        if (active) setNames(next)
      })
    })
    return () => {
      active = false
    }
  }, [parsedId, projectIsValid])

  return (
    <div className="stack">
      <PageHeader
        title={project?.name || "Project"}
        subtitle="Status, dates, milestones, and stored project progress for this assigned project."
        actions={
          <Link className="btn btn-secondary" to="/company">
            Back to company
          </Link>
        }
      />
      {projectState === "loading" ? <LoadingState label="Loading project" /> : null}
      {projectState === "error" ? (
        <div className="card card-pad">
          <EmptyState title="Project unavailable" text={projectMessage} />
        </div>
      ) : null}
      {projectState === "missing" ? (
        <div className="card card-pad">
          <EmptyState title="Project unavailable" text="This project is not available on this account." />
        </div>
      ) : null}
      {project ? (
        <>
          <section className="card card-pad stack">
            <div className="section-title">
              <h2>Overview</h2>
              {project.status ? <StatusBadge status={humanStatus(project.status)} /> : null}
            </div>
            <dl className="employer-facts">
              <Info label="Stored progress" value={storedProgress(project.progress)} />
              <Info label="Start" value={project.start_date ? formatDate(project.start_date) : ""} />
              <Info label="Deadline" value={project.deadline ? formatDate(project.deadline) : ""} />
              {tasks.status === "ready" ? <Info label="Stored tasks" value={tasks.rows.length === 0 ? "None stored" : String(tasks.rows.length)} /> : null}
            </dl>
            <p>{project.scope || "No scope is stored."}</p>
          </section>
          <Section title="Developers" result={names} empty="No developer name is stored for this project.">
            <ul className="team-list">
              {names.rows.map((row, index) => (
                <li key={`${row.full_name}-${index}`}>
                  <strong>{row.full_name}</strong>
                </li>
              ))}
            </ul>
          </Section>
          <Section title="Milestones" result={milestones} empty="No milestones are stored for this project.">
            <div className="stack">
              {milestones.rows.map((row, index) => (
                <article key={row.id} className="card card-pad">
                  <div className="section-title">
                    <h3>{row.title}</h3>
                    {row.status ? <StatusBadge status={humanStatus(row.status)} /> : null}
                  </div>
                  <p className="stat-hint">{milestoneOrder(index, row.position)}</p>
                  <p>{row.completed_at ? `Completed ${formatDate(row.completed_at)}` : "Not completed"}</p>
                </article>
              ))}
            </div>
          </Section>
          <Section title="Tasks" result={tasks} empty="No tasks are stored for this project.">
            <div className="stack">
              {tasks.rows.map((row) => (
                <article key={row.id} className="card card-pad">
                  <div className="section-title">
                    <h3>{row.title}</h3>
                    {row.status ? <StatusBadge status={humanStatus(row.status)} /> : null}
                  </div>
                  <p>
                    {row.priority ? humanStatus(row.priority) : "No priority"}
                    {" · "}
                    {row.due_date ? formatDate(row.due_date) : "No due date"}
                  </p>
                </article>
              ))}
            </div>
          </Section>
        </>
      ) : null}
    </div>
  )
}

function milestoneOrder(index, position) {
  const place = `Order ${index + 1}`
  if (position == null || position === "") return place
  return `${place} · Stored position ${position}`
}

function emptyResult(pending) {
  return { status: pending ? "loading" : "ready", rows: [], message: "" }
}

function Section({ title, result, empty, children }) {
  return (
    <section className="stack">
      <h2>{title}</h2>
      {result.status === "loading" ? <LoadingState label={`Loading ${title.toLowerCase()}`} /> : null}
      {result.status === "error" ? (
        <div className="card card-pad">
          <EmptyState title={`${title} are unavailable`} text={result.message} />
        </div>
      ) : null}
      {result.status === "ready" && result.rows.length === 0 ? (
        <div className="card card-pad">
          <EmptyState title={`No ${title.toLowerCase()}`} text={empty} />
        </div>
      ) : null}
      {result.status === "ready" && result.rows.length > 0 ? children : null}
    </section>
  )
}

function Info({ label, value }) {
  return (
    <div>
      <dt>{label}</dt>
      <dd>{value || "Not stored"}</dd>
    </div>
  )
}
