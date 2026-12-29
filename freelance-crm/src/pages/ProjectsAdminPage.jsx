import { useEffect, useMemo, useState } from "react"
import { Link, useSearchParams } from "react-router-dom"
import ProjectEditor from "../components/projects/ProjectEditor.jsx"
import EmptyState from "../components/EmptyState.jsx"
import ErrorState from "../components/ErrorState.jsx"
import LoadingState from "../components/LoadingState.jsx"
import PageHeader from "../components/PageHeader.jsx"
import PrimaryButton from "../components/PrimaryButton.jsx"
import SearchInput from "../components/SearchInput.jsx"
import { useToast } from "../context/ToastContext.jsx"
import { usePageTitle } from "../hooks/usePageTitle.js"
import { recordFacts, recordTitle } from "../lib/crmAccess.js"
import { projectStatus } from "../lib/projectFields.js"
import { fetchAdminProjects } from "../lib/projectsApi.js"
import { PROJECT_STATUSES } from "../lib/projectValidation.js"

const PAGE_SIZE = 8

export default function ProjectsAdminPage() {
  const toast = useToast()
  const [params] = useSearchParams()
  const [query, setQuery] = useState(params.get("q") || "")
  const [status, setStatus] = useState("all")
  const [page, setPage] = useState(0)
  const [result, setResult] = useState({ rows: [], status: "loading" })
  const [adding, setAdding] = useState(false)
  const [notice, setNotice] = useState("")
  usePageTitle("Projects")

  function reload() {
    setResult((current) => ({ ...current, status: "loading" }))
    fetchAdminProjects().then(setResult)
  }

  useEffect(() => {
    let active = true
    fetchAdminProjects().then((next) => {
      if (active) setResult(next)
    })
    return () => {
      active = false
    }
  }, [])

  const visible = useMemo(() => {
    const needle = query.trim().toLowerCase()
    return result.rows.filter((row) => {
      if (status !== "all" && projectStatus(row) !== status) return false
      if (!needle) return true
      return Object.values(row)
        .filter((value) => value != null && typeof value !== "object")
        .join(" ")
        .toLowerCase()
        .includes(needle)
    })
  }, [query, result.rows, status])

  const pageCount = Math.max(1, Math.ceil(visible.length / PAGE_SIZE))
  const currentPage = Math.min(page, pageCount - 1)
  const pageRows = visible.slice(currentPage * PAGE_SIZE, currentPage * PAGE_SIZE + PAGE_SIZE)
  const filtered = Boolean(query.trim()) || status !== "all"

  const isLoading = result.status === "loading"
  const isError = result.status === "unavailable"
  const isEmpty = result.status === "missing" || (result.status === "ready" && visible.length === 0)

  return (
    <div className="stack">
      <PageHeader
        title="Projects"
        subtitle="Work currently tracked in the database."
        actions={<PrimaryButton onClick={() => { setNotice(""); setAdding(true) }}>Add project</PrimaryButton>}
      />
      {notice ? <p className="form-banner">{notice}</p> : null}
      <div className="toolbar">
        <SearchInput id="projects-search" label="Search Projects" value={query} onChange={(value) => { setQuery(value); setPage(0) }} placeholder="Search projects" />
        <div className="filter">
          <label className="sr-only" htmlFor="project-status-filter">Status</label>
          <select id="project-status-filter" value={status} onChange={(event) => { setStatus(event.target.value); setPage(0) }}>
            <option value="all">All statuses</option>
            {PROJECT_STATUSES.map(([value, label]) => (
              <option key={value} value={value}>{label}</option>
            ))}
          </select>
        </div>
        {filtered ? (
          <button type="button" className="btn btn-ghost" onClick={() => { setQuery(""); setStatus("all"); setPage(0) }}>
            Clear filters
          </button>
        ) : null}
      </div>
      {result.status === "ready" ? <p className="stat-hint">{visible.length} of {result.rows.length} projects</p> : null}
      {isLoading ? <LoadingState label="Loading projects" /> : null}
      {isError ? (
        <div className="card card-pad">
          <ErrorState title="Could not load records" text="Supabase did not return this list. Nothing is filled in to replace it." />
        </div>
      ) : null}
      {isEmpty ? (
        <div className="card card-pad">
          <EmptyState
            title={filtered && result.status === "ready" ? "No matches" : "No projects created yet."}
            text={filtered && result.status === "ready" ? "Nothing in the loaded rows matches that search or status." : "No records are stored for this section."}
          />
        </div>
      ) : null}
      {result.status === "ready" && pageRows.length > 0 ? (
        <div className="record-list">
          {pageRows.map((row) => {
            const title = recordTitle(row)
            const facts = recordFacts(row).length ? recordFacts(row) : ["No status or amount fields on this row"]
            return (
              <Link key={row.id} to={`/projects/${row.id}`} className="card record-card">
                <strong>{title}</strong>
                {facts.map((fact) => (
                  <span key={fact}>{fact}</span>
                ))}
              </Link>
            )
          })}
        </div>
      ) : null}
      {result.status === "ready" && visible.length > PAGE_SIZE ? (
        <div className="form-actions">
          <button type="button" className="btn btn-secondary" disabled={currentPage === 0} onClick={() => setPage((value) => value - 1)}>
            Previous
          </button>
          <button type="button" className="btn btn-secondary" disabled={currentPage + 1 >= pageCount} onClick={() => setPage((value) => value + 1)}>
            Next
          </button>
        </div>
      ) : null}
      {adding ? (
        <ProjectEditor
          mode="create"
          onClose={() => setAdding(false)}
          onSaved={() => {
            setAdding(false)
            setNotice("Project saved.")
            toast.success("Project saved.")
            reload()
          }}
        />
      ) : null}
    </div>
  )
}
