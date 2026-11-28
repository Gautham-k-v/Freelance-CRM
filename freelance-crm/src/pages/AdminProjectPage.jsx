import { useEffect, useState } from "react"
import { useParams } from "react-router-dom"
import EmptyState from "../components/EmptyState.jsx"
import ProjectDetail from "../components/ProjectDetail.jsx"
import { usePageTitle } from "../hooks/usePageTitle.js"
import { projectName } from "../lib/projectFields.js"
import { supabase } from "../lib/supabase.js"

export default function AdminProjectPage() {
  const { projectId } = useParams()
  const [project, setProject] = useState(null)
  const [state, setState] = useState("loading")
  usePageTitle(project ? projectName(project) : "Project")

  useEffect(() => {
    if (!supabase || !projectId) return undefined
    let active = true
    supabase
      .from("projects")
      .select("*")
      .eq("id", projectId)
      .maybeSingle()
      .then(({ data, error }) => {
        if (!active) return
        if (error) {
          setState("error")
          return
        }
        if (!data) {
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

  if (state === "loading") return <p>Loading this project…</p>
  if (state === "error") {
    return (
      <div className="card card-pad">
        <EmptyState title="Could not load this project" text="Supabase did not return the project." />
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
      <p className="stat-hint">Record id for Settings access: {project.id}</p>
      <ProjectDetail project={project} canManage backTo="/projects" backLabel="Back to projects" />
    </div>
  )
}
