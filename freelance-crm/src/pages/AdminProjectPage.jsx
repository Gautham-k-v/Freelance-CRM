import { useEffect, useRef, useState } from "react"
import { useParams } from "react-router-dom"
import EmptyState from "../components/EmptyState.jsx"
import ErrorState from "../components/ErrorState.jsx"
import LoadingState from "../components/LoadingState.jsx"
import ProjectDetail from "../components/ProjectDetail.jsx"
import ProjectEditor from "../components/projects/ProjectEditor.jsx"
import ProjectGitHubPanel from "../components/projects/ProjectGitHubPanel.jsx"
import ProjectTrackingPanel from "../components/projects/ProjectTrackingPanel.jsx"
import { useToast } from "../context/ToastContext.jsx"
import { usePageTitle } from "../hooks/usePageTitle.js"
import { projectName } from "../lib/projectFields.js"
import { fetchAdminProject, fetchLeadLabel } from "../lib/projectsApi.js"

export default function AdminProjectPage() {
  const toast = useToast()
  const { projectId } = useParams()
  const [project, setProject] = useState(null)
  const [leadLabel, setLeadLabel] = useState("")
  const [state, setState] = useState("loading")
  const [editing, setEditing] = useState(false)
  const [notice, setNotice] = useState("")
  const [reloadKey, setReloadKey] = useState(0)
  const [outdatedProjectId, setOutdatedProjectId] = useState(null)
  const refreshAfterSave = useRef(false)
  const projectRef = useRef(null)
  const outdatedNotice = "The project was successfully saved. The displayed project details may be outdated. Reload the page before making another edit."
  const detailsOutdated = outdatedProjectId != null && String(outdatedProjectId) === String(projectId)
  usePageTitle(project ? projectName(project) : "Project")

  useEffect(() => {
    projectRef.current = project
  }, [project])

  useEffect(() => {
    if (!projectId) return undefined
    let active = true
    fetchAdminProject(projectId).then((result) => {
      if (!active) return
      const savedRefresh = refreshAfterSave.current
      refreshAfterSave.current = false
      if (result.status === "unavailable" || !result.row) {
        if (savedRefresh && projectRef.current) {
          setOutdatedProjectId(projectId)
          setNotice(outdatedNotice)
          setState("ready")
          return
        }
        setState(result.status === "unavailable" ? "error" : "missing")
        return
      }
      setProject(result.row)
      setOutdatedProjectId(null)
      setState("ready")
    })
    return () => {
      active = false
    }
  }, [projectId, reloadKey])

  useEffect(() => {
    if (!project?.lead_id) return undefined
    let active = true
    fetchLeadLabel(project.lead_id).then((label) => {
      if (active) setLeadLabel(label)
    })
    return () => {
      active = false
    }
  }, [project])

  if (state === "loading") return <LoadingState label="Loading this project" />
  if (state === "error") {
    return (
      <div className="card card-pad">
        <ErrorState title="Could not load this project" text="Supabase did not return the project." />
      </div>
    )
  }
  if (state === "missing") {
    return (
      <div className="card card-pad">
        <EmptyState title="Project not found" text="This project id did not return a row for the admin account." />
      </div>
    )
  }

  return (
    <div className="stack">
      {notice ? <p className="form-banner">{notice}</p> : null}
      <p className="stat-hint">Record id for Settings access: {project.id}</p>
      <ProjectDetail
        project={project}
        canManage
        backTo="/projects"
        backLabel="Back to projects"
        leadLabel={leadLabel}
        onEdit={() => {
          if (detailsOutdated) {
            setNotice(outdatedNotice)
            return
          }
          setNotice("")
          setEditing(true)
        }}
      />
      <ProjectTrackingPanel key={project.id} projectId={project.id} />
      <ProjectGitHubPanel key={`github-${project.id}`} projectId={project.id} />
      {editing ? (
        <ProjectEditor
          mode="edit"
          project={project}
          onClose={() => setEditing(false)}
          onSaved={() => {
            setEditing(false)
            setNotice("Project updated.")
            toast.success("Project updated.")
            refreshAfterSave.current = true
            setReloadKey((value) => value + 1)
          }}
        />
      ) : null}
    </div>
  )
}
