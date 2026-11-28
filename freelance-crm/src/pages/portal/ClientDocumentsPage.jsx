import { useEffect, useState } from "react"
import EmptyState from "../../components/EmptyState.jsx"
import PageHeader from "../../components/PageHeader.jsx"
import { useAuth } from "../../context/AuthContext.jsx"
import { usePageTitle } from "../../hooks/usePageTitle.js"
import { useMyProjects } from "../../hooks/useMyProjects.js"
import { projectName } from "../../lib/projectFields.js"
import { supabase } from "../../lib/supabase.js"

async function filesFor(projectId) {
  if (!supabase) return { files: [], error: "Supabase is not connected." }
  const root = await supabase.storage.from("project-files").list(String(projectId))
  if (root.error) return { files: [], error: root.error.message }
  const files = []
  for (const entry of root.data ?? []) {
    if (entry.id) {
      files.push({ path: `${projectId}/${entry.name}`, name: entry.name })
      continue
    }
    const nested = await supabase.storage.from("project-files").list(`${projectId}/${entry.name}`)
    for (const file of nested.data ?? []) {
      if (file.name) files.push({ path: `${projectId}/${entry.name}/${file.name}`, name: file.name })
    }
  }
  return { files, error: "" }
}

export default function ClientDocumentsPage() {
  const { session } = useAuth()
  const projects = useMyProjects()
  const [chosenId, setChosenId] = useState("")
  const [files, setFiles] = useState([])
  const [notice, setNotice] = useState("")
  const [busy, setBusy] = useState(false)
  const projectId = chosenId || (projects.rows[0] ? String(projects.rows[0].id) : "")
  usePageTitle("Documents")

  useEffect(() => {
    if (!projectId) return undefined
    let active = true
    filesFor(projectId).then((result) => {
      if (!active) return
      setFiles(result.files)
      setNotice(result.error ? "Files could not be listed. The storage policies may still need supabase/auth_access.sql." : "")
    })
    return () => {
      active = false
    }
  }, [projectId])

  async function upload(event) {
    const file = event.target.files?.[0]
    event.target.value = ""
    if (!file || !projectId || !supabase || !session?.user?.id) return
    const safeName = file.name.replace(/[^\w.\- ]+/g, "")
    const path = `${projectId}/${session.user.id}/${Date.now()}-${safeName}`
    setBusy(true)
    const { error } = await supabase.storage.from("project-files").upload(path, file)
    setBusy(false)
    if (error) {
      setNotice("The file was not uploaded. This account can upload only for a project that has been granted.")
      return
    }
    setFiles((current) => [{ path, name: file.name }, ...current])
    setNotice("")
  }

  return (
    <div className="stack">
      <PageHeader
        title="Documents"
        subtitle="Files stored for your projects. This page does not invent documents."
        actions={
          <label className="btn btn-primary">
            {busy ? "Uploading…" : "Upload file"}
            <input className="sr-only" type="file" onChange={upload} disabled={busy || !projectId} />
          </label>
        }
      />
      {projects.rows.length === 0 ? (
        <div className="card card-pad">
          <EmptyState title="No project files" text="Documents appear after a project is shared with this account and a file is uploaded." />
        </div>
      ) : (
        <section className="card card-pad stack">
          {notice ? <p className="form-banner">{notice}</p> : null}
          <div className="field">
            <label htmlFor="document-project">Project</label>
            <select id="document-project" value={projectId} onChange={(event) => setChosenId(event.target.value)}>
              {projects.rows.map((project) => (
                <option key={project.id} value={project.id}>
                  {projectName(project)}
                </option>
              ))}
            </select>
          </div>
          {files.length === 0 ? <p>No files are stored for this project yet.</p> : null}
          <ul className="plain-list">
            {files.map((file) => (
              <li key={file.path}>
                <strong>{file.name}</strong>
              </li>
            ))}
          </ul>
        </section>
      )}
    </div>
  )
}
