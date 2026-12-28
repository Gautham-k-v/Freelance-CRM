import { useState } from "react"
import { useSearchParams } from "react-router-dom"
import EmptyState from "../../components/EmptyState.jsx"
import ErrorState from "../../components/ErrorState.jsx"
import LoadingState from "../../components/LoadingState.jsx"
import PageHeader from "../../components/PageHeader.jsx"
import ProjectFilesSection from "../../components/projects/ProjectFilesSection.jsx"
import { usePageTitle } from "../../hooks/usePageTitle.js"
import { useMyProjects } from "../../hooks/useMyProjects.js"
import { projectName } from "../../lib/projectFields.js"

export default function ClientDocumentsPage() {
  const projects = useMyProjects()
  const [params] = useSearchParams()
  const requestedId = params.get("project") || ""
  const [manualId, setManualId] = useState("")
  const [manualFor, setManualFor] = useState(requestedId)
  const knownRequest = projects.rows.some((project) => String(project.id) === requestedId)
  const projectId = (manualFor === requestedId && manualId)
    || (knownRequest ? requestedId : (projects.rows[0] ? String(projects.rows[0].id) : ""))
  usePageTitle("Documents")

  return (
    <div className="stack">
      <PageHeader
        title="Documents"
        subtitle="Files stored for your projects. This page does not invent documents."
      />
      {projects.status === "loading" ? <LoadingState label="Loading projects" /> : null}
      {projects.status === "unavailable" || projects.status === "missing" ? (
        <div className="card card-pad">
          <ErrorState title="Projects could not be loaded" text="Files stay hidden until this account can read its projects." />
        </div>
      ) : null}
      {projects.status === "ready" && projects.rows.length === 0 ? (
        <div className="card card-pad">
          <EmptyState title="No project files" text="Documents appear after a project is shared with this account and a file is uploaded." />
        </div>
      ) : null}
      {projects.status === "ready" && projects.rows.length > 0 ? (
        <div className="stack">
          <section className="card card-pad">
            <div className="field">
              <label htmlFor="document-project">Project</label>
              <select
                id="document-project"
                value={projectId}
                onChange={(event) => {
                  setManualFor(requestedId)
                  setManualId(event.target.value)
                }}
              >
                {projects.rows.map((project) => (
                  <option key={project.id} value={project.id}>
                    {projectName(project)}
                  </option>
                ))}
              </select>
            </div>
          </section>
          <ProjectFilesSection key={projectId} projectId={projectId} />
        </div>
      ) : null}
    </div>
  )
}
