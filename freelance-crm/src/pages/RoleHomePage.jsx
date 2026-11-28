import { useEffect, useState } from "react"
import EmptyState from "../components/EmptyState.jsx"
import PageHeader from "../components/PageHeader.jsx"
import PrimaryButton from "../components/PrimaryButton.jsx"
import ProjectChat from "../components/ProjectChat.jsx"
import ProjectTimeline from "../components/ProjectTimeline.jsx"
import { ProjectUpdateForm } from "../components/ProjectUpdateForm.jsx"
import { useAuth } from "../context/AuthContext.jsx"
import { usePageTitle } from "../hooks/usePageTitle.js"
import { loadTable, recordFacts, recordTitle } from "../lib/crmAccess.js"
import { supabase } from "../lib/supabase.js"

const TASK_STATUSES = [
  ["not_started", "Not started"],
  ["in_progress", "In progress"],
  ["blocked", "Blocked"],
  ["done", "Done"],
]

export default function RoleHomePage() {
  const { session } = useAuth()
  const [projects, setProjects] = useState([])
  const [payments, setPayments] = useState([])
  const [notice, setNotice] = useState("")
  const [selectedId, setSelectedId] = useState("")
  const [files, setFiles] = useState([])
  const [status, setStatus] = useState("in_progress")
  const [note, setNote] = useState("")
  const [busy, setBusy] = useState(false)
  const [refreshKey, setRefreshKey] = useState(0)
  usePageTitle("My work")

  useEffect(() => {
    let active = true
    Promise.all([loadTable("projects"), loadTable("payments")]).then(([projectResult, paymentResult]) => {
      if (!active) return
      setProjects(projectResult.rows)
      setPayments(paymentResult.rows)
      setNotice(projectResult.message || paymentResult.message)
      setSelectedId((current) => current || projectResult.rows[0]?.id || "")
    })
    return () => {
      active = false
    }
  }, [])

  useEffect(() => {
    if (!selectedId || !supabase) return undefined
    let active = true
    supabase.storage
      .from("project-files")
      .list(`${selectedId}/${session.user.id}`)
      .then(({ data }) => {
        if (active) setFiles(data ?? [])
      })
    return () => {
      active = false
    }
  }, [selectedId, session.user.id])

  async function saveStatus(event) {
    event.preventDefault()
    if (!selectedId || !supabase) return
    setBusy(true)
    const { error } = await supabase.from("task_updates").insert({
      project_ref: String(selectedId),
      status,
      note: note.trim() || null,
    })
    setBusy(false)
    if (error) {
      setNotice("The status was not saved. Developers can update a project only after an admin grants access.")
      return
    }
    setNote("")
    setRefreshKey((value) => value + 1)
  }

  async function uploadFile(event) {
    const file = event.target.files?.[0]
    event.target.value = ""
    if (!file || !selectedId || !supabase) return
    const safeName = file.name.replace(/[^\w.\- ]+/g, "")
    const path = `${selectedId}/${session.user.id}/${Date.now()}-${safeName}`
    setBusy(true)
    const { error } = await supabase.storage.from("project-files").upload(path, file)
    setBusy(false)
    if (error) {
      setNotice("The file was not uploaded. Check that this project is granted to the account and that the SQL script has been run.")
      return
    }
    setFiles((current) => [{ id: path, name: file.name }, ...current])
  }

  const selected = projects.find((row) => String(row.id) === String(selectedId))

  return (
    <div className="stack">
      <PageHeader
        title="My work"
        subtitle="Projects an admin has granted to this developer account, with the same conversation the client sees."
      />
      {notice ? <p className="form-banner">{notice}</p> : null}
      {projects.length === 0 ? (
        <div className="card card-pad">
          <EmptyState
            title="No assigned projects"
            text="When an admin grants a project to this account, it will appear here. Other clients' and employees' records stay hidden."
          />
        </div>
      ) : (
        <section className="stack">
          <div className="record-list">
            {projects.map((row) => (
              <button
                key={row.id}
                type="button"
                className={String(row.id) === String(selectedId) ? "card record-card is-selected" : "card record-card"}
                onClick={() => setSelectedId(row.id)}
              >
                <strong>{recordTitle(row)}</strong>
                {recordFacts(row).map((fact) => (
                  <span key={fact}>{fact}</span>
                ))}
              </button>
            ))}
          </div>
          {selected ? (
            <>
              <ProjectTimeline project={selected} projectRef={selected.id} refreshKey={refreshKey} />
              <form className="card card-pad stack" onSubmit={saveStatus}>
                <h2>Task status</h2>
                <div className="field">
                  <label htmlFor="task-status">Status</label>
                  <select id="task-status" value={status} onChange={(event) => setStatus(event.target.value)}>
                    {TASK_STATUSES.map(([value, label]) => (
                      <option key={value} value={value}>
                        {label}
                      </option>
                    ))}
                  </select>
                </div>
                <div className="field">
                  <label htmlFor="task-note">Note</label>
                  <textarea id="task-note" value={note} onChange={(event) => setNote(event.target.value)} />
                </div>
                <PrimaryButton type="submit" disabled={busy}>
                  Save status
                </PrimaryButton>
              </form>
              <ProjectUpdateForm projectRef={selected.id} onSaved={() => setRefreshKey((value) => value + 1)} />
              <ProjectChat projectRef={selected.id} />
              <section className="card card-pad stack">
                <h2>Project files</h2>
                <div className="field">
                  <label htmlFor="project-file">Upload</label>
                  <input id="project-file" type="file" onChange={uploadFile} />
                </div>
                {files.length === 0 ? <p>No files in your folder for this project.</p> : null}
                <ul>
                  {files.map((file) => (
                    <li key={file.id || file.name}>{file.name}</li>
                  ))}
                </ul>
              </section>
            </>
          ) : null}
        </section>
      )}
      <section className="card card-pad stack">
        <h2>Your payments</h2>
        {payments.length === 0 ? <p>No payment records are visible to this account.</p> : null}
        <ul>
          {payments.map((row) => (
            <li key={row.id}>
              <strong>{recordTitle(row)}</strong>
              {recordFacts(row).map((fact) => (
                <span key={fact}> · {fact}</span>
              ))}
            </li>
          ))}
        </ul>
      </section>
    </div>
  )
}
