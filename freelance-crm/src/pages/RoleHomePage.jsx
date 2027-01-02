import { useEffect, useState } from "react"
import { Link, useSearchParams } from "react-router-dom"
import EmptyState from "../components/EmptyState.jsx"
import ErrorState from "../components/ErrorState.jsx"
import LoadingState from "../components/LoadingState.jsx"
import PageHeader from "../components/PageHeader.jsx"
import PrimaryButton from "../components/PrimaryButton.jsx"
import ProjectChat from "../components/ProjectChat.jsx"
import ProjectFilesSection from "../components/projects/ProjectFilesSection.jsx"
import ProjectTimeline from "../components/ProjectTimeline.jsx"
import { ProjectUpdateForm } from "../components/ProjectUpdateForm.jsx"
import { useToast } from "../context/ToastContext.jsx"
import { usePageTitle } from "../hooks/usePageTitle.js"
import { loadTable, recordFacts, recordTitle } from "../lib/crmAccess.js"
import { fetchMySalaryRecords } from "../lib/salaryApi.js"
import { salaryStatusLabel } from "../lib/salaryValidation.js"
import { supabase } from "../lib/supabase.js"
import { formatDate, formatInr } from "../utils/format.js"

const TASK_STATUSES = [
  ["not_started", "Not started"],
  ["in_progress", "In progress"],
  ["blocked", "Blocked"],
  ["done", "Done"],
]

export default function RoleHomePage() {
  const toast = useToast()
  const [searchParams, setSearchParams] = useSearchParams()
  const requestedId = searchParams.get("project") || ""
  const [projects, setProjects] = useState([])
  const [projectsStatus, setProjectsStatus] = useState("loading")
  const [salary, setSalary] = useState({ rows: [], status: "loading", message: "" })
  const [notice, setNotice] = useState("")
  const [selectedId, setSelectedId] = useState("")
  const [status, setStatus] = useState("in_progress")
  const [note, setNote] = useState("")
  const [busy, setBusy] = useState(false)
  const [refreshKey, setRefreshKey] = useState(0)
  usePageTitle("My work")

  useEffect(() => {
    let active = true
    Promise.all([loadTable("projects"), fetchMySalaryRecords()]).then(([projectResult, salaryResult]) => {
      if (!active) return
      setProjects(projectResult.rows)
      setSalary(salaryResult)
      setProjectsStatus(projectResult.message ? "error" : "ready")
      setNotice(projectResult.message || salaryResult.message)
    })
    return () => {
      active = false
    }
  }, [])

  const requested = projects.find((row) => String(row.id) === requestedId) || null
  const selected = requestedId
    ? requested
    : projects.find((row) => String(row.id) === String(selectedId)) || projects[0] || null

  async function saveStatus(event) {
    event.preventDefault()
    const activeProjectId = selected?.id
    if (!activeProjectId || !supabase || busy) return
    setBusy(true)
    setNotice("")
    const { error } = await supabase.from("task_updates").insert({
      project_ref: String(activeProjectId),
      status,
      note: note.trim() || null,
    })
    setBusy(false)
    if (error) {
      setNotice("The status was not saved. Developers can update a project only after an admin grants access.")
      return
    }
    setNote("")
    toast.success("Task status saved.")
    setRefreshKey((value) => value + 1)
  }

  function chooseProject(id) {
    setSelectedId(String(id))
    const next = new URLSearchParams(searchParams)
    next.set("project", String(id))
    setSearchParams(next, { replace: true })
  }

  return (
    <div className="stack">
      <PageHeader
        title="My work"
        subtitle="Projects an admin has granted to this developer account, with the same conversation the client sees."
      />
      {notice ? <p className="form-banner">{notice}</p> : null}
      {projectsStatus === "loading" ? <LoadingState label="Loading projects" /> : null}
      {projectsStatus === "error" ? (
        <div className="card card-pad">
          <ErrorState title="Projects could not be loaded" text="Files stay hidden until this account can read its projects." />
        </div>
      ) : null}
      {projectsStatus === "ready" && projects.length === 0 ? (
        <div className="card card-pad">
          <EmptyState
            title="No assigned projects"
            text="When an admin grants a project to this account, it will appear here. Other clients' and employees' records stay hidden."
          />
        </div>
      ) : null}
      {projectsStatus === "ready" && requestedId && !requested ? (
        <p className="form-banner">That project is not available on this account.</p>
      ) : null}
      {projectsStatus === "ready" && projects.length > 0 ? (
        <section className="stack">
          <div className="record-list">
            {projects.map((row) => (
              <button
                key={row.id}
                type="button"
                className={selected && String(row.id) === String(selected.id) ? "card record-card is-selected" : "card record-card"}
                onClick={() => chooseProject(row.id)}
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
                <div className="form-actions">
                  <PrimaryButton type="submit" disabled={busy}>
                    Save status
                  </PrimaryButton>
                </div>
              </form>
              <ProjectUpdateForm projectRef={selected.id} onSaved={() => setRefreshKey((value) => value + 1)} />
              <ProjectChat projectRef={selected.id} />
              <ProjectFilesSection key={selected.id} projectId={selected.id} />
            </>
          ) : null}
        </section>
      ) : null}
      <section className="card card-pad stack">
        <h2>Your salary</h2>
        <p>Salary records stay separate from client invoice collections.</p>
        {salary.status === "loading" ? <LoadingState label="Loading salary records" /> : null}
        {salary.status === "error" ? <p className="form-banner">{salary.message}</p> : null}
        {salary.status === "ready" && salary.rows.length === 0 ? <p>No salary records are stored for this account.</p> : null}
        {salary.status === "ready" && salary.rows.length > 0 ? (
          <ul>
            {salary.rows.slice(0, 5).map((row) => (
              <li key={row.id}>
                <strong>{formatInr(row.net_amount)}</strong>
                <span>
                  {" "}
                  · {salaryStatusLabel(row.status)} · {formatDate(row.period_start)} to {formatDate(row.period_end)}
                </span>
              </li>
            ))}
          </ul>
        ) : null}
        <Link className="text-link" to="/work/salary">
          View salary history
        </Link>
      </section>
    </div>
  )
}
