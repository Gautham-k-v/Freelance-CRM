import { useEffect, useState } from "react"
import { useParams } from "react-router-dom"
import EmptyState from "../../components/EmptyState.jsx"
import LoadingState from "../../components/LoadingState.jsx"
import ClientGitHubActivity from "../../components/projects/ClientGitHubActivity.jsx"
import ProjectFilesSection from "../../components/projects/ProjectFilesSection.jsx"
import ProjectDetail from "../../components/ProjectDetail.jsx"
import { usePageTitle } from "../../hooks/usePageTitle.js"
import { projectName } from "../../lib/projectFields.js"
import { PROJECT_PORTAL_COLUMNS } from "../../lib/projectColumns.js"
import { supabase } from "../../lib/supabase.js"

export default function ClientProjectPage() {
  const { projectId } = useParams()
  const [project, setProject] = useState(null)
  const [state, setState] = useState("loading")
  usePageTitle(project ? projectName(project) : "Project")

  useEffect(() => {
    if (!supabase || !projectId) return undefined
    let active = true
    supabase
      .from("projects")
      .select(PROJECT_PORTAL_COLUMNS)
      .eq("id", projectId)
      .maybeSingle()
      .then(({ data, error }) => {
        if (!active) return
        if (error || !data) {
          setState("missing")
          return
        }
        setProject(data)
        setState("ready")
      })
    return () => {
      active = false
    }
  }, [projectId])

  if (state === "loading") return <LoadingState label="Loading this project" />
  if (state === "missing") {
    return (
      <div className="card card-pad">
        <EmptyState
          title="Project unavailable"
          text="This project is not shared with the signed-in client. Opening another client’s project id does not reveal it."
        />
      </div>
    )
  }

  return (
    <div className="stack">
      <ProjectDetail project={project} canManage={false} showInternal={false} backTo="/portal/projects" backLabel="Back to my projects" />
      <ProjectFilesSection key={`files-${project.id}`} projectId={project.id} />
      <ClientGitHubActivity key={project.id} projectId={project.id} />
    </div>
  )
}
