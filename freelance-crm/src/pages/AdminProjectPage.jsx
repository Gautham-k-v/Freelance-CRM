import { useEffect, useState } from "react"
import { useParams } from "react-router-dom"
import EmptyState from "../components/EmptyState.jsx"
import ProjectDetail from "../components/ProjectDetail.jsx"
import ProjectEditor from "../components/projects/ProjectEditor.jsx"
import { usePageTitle } from "../hooks/usePageTitle.js"
import { projectName } from "../lib/projectFields.js"
import { fetchLeadLabel } from "../lib/projectsApi.js"
import { supabase } from "../lib/supabase.js"

export default function AdminProjectPage() {
  const { projectId } = useParams()
  const [project, setProject] = useState(null)
  const [leadLabel, setLeadLabel] = useState("")
  const [state, setState] = useState("loading")
  const [editing, setEditing] = useState(false)
  const [notice, setNotice] = useState("")
  const [reloadKey, setReloadKey] = useState(0)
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
      {notice ? <p className="form-banner">{notice}</p> : null}
      <p className="stat-hint">Record id for Settings access: {project.id}</p>
      <ProjectDetail
        project={project}
        canManage
        backTo="/projects"
        backLabel="Back to projects"
        leadLabel={leadLabel}
        onEdit={() => {
          setNotice("")
          setEditing(true)
        }}
      />
      {editing ? (
        <ProjectEditor
          mode="edit"
          project={project}
          onClose={() => setEditing(false)}
          onSaved={() => {
            setEditing(false)
            setNotice("Project updated.")
            setReloadKey((value) => value + 1)
          }}
        />
      ) : null}
    </div>
  )
}
