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
import { fetchAdminProjects } from "../lib/projectsApi.js"

export default function ProjectsAdminPage() {
  const toast = useToast()
  const [params] = useSearchParams()
  const [query, setQuery] = useState(params.get("q") || "")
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
    if (!needle) return result.rows
    return result.rows.filter((row) =>
      Object.values(row)
        .filter((value) => value != null && typeof value !== "object")
        .join(" ")
        .toLowerCase()
        .includes(needle),
    )
  }, [query, result.rows])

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
      <SearchInput id="projects-search" label="Search Projects" value={query} onChange={setQuery} placeholder="Search projects" />
      {isLoading ? <LoadingState label="Loading projects" /> : null}
      {isError ? (
        <div className="card card-pad">
          <ErrorState title="Could not load records" text="Supabase did not return this list. Nothing is filled in to replace it." />
        </div>
      ) : null}
      {isEmpty ? (
        <div className="card card-pad">
          <EmptyState
            title={query && result.status === "ready" ? "No matches" : "No projects created yet."}
            text={query && result.status === "ready" ? "Nothing in the loaded rows matches that search." : "No records are stored for this section."}
          />
        </div>
      ) : null}
      {result.status === "ready" && visible.length > 0 ? (
        <div className="record-list">
          {visible.map((row) => {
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
