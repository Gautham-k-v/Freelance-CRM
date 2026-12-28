import { useMemo, useState } from "react"
import EmptyState from "../../components/EmptyState.jsx"
import LoadingState from "../../components/LoadingState.jsx"
import PageHeader from "../../components/PageHeader.jsx"
import PortalProjectCard from "../../components/PortalProjectCard.jsx"
import SearchInput from "../../components/SearchInput.jsx"
import { usePageTitle } from "../../hooks/usePageTitle.js"
import { useMyProjects } from "../../hooks/useMyProjects.js"
import { humanStatus, projectName, projectStatus } from "../../lib/projectFields.js"

export default function ClientProjectsPage() {
  const projects = useMyProjects()
  const [query, setQuery] = useState("")
  const [status, setStatus] = useState("all")
  usePageTitle("My Projects")

  const statuses = useMemo(() => {
    const values = new Set(projects.rows.map((row) => projectStatus(row)).filter(Boolean).map(String))
    return [...values]
  }, [projects.rows])

  const visible = useMemo(() => {
    const needle = query.trim().toLowerCase()
    return projects.rows.filter((row) => {
      const rowStatus = String(projectStatus(row) || "")
      if (status !== "all" && rowStatus !== status) return false
      if (!needle) return true
      return projectName(row).toLowerCase().includes(needle) || rowStatus.toLowerCase().includes(needle)
    })
  }, [projects.rows, query, status])

  return (
    <div className="stack">
      <PageHeader title="My Projects" subtitle="Every project shared with this client login. Search and status use the rows Supabase returned." />
      {projects.status === "loading" ? <LoadingState label="Loading projects" /> : null}
      {projects.status === "unavailable" || projects.status === "missing" ? (
        <div className="card card-pad">
          <EmptyState title="No project list" text="This account cannot read projects yet, or the projects table is not available." />
        </div>
      ) : null}
      {projects.status === "ready" ? (
        <>
          <div className="filter-row">
            <SearchInput id="portal-project-search" label="Search projects" value={query} onChange={setQuery} placeholder="Search projects" />
            <div className="field">
              <label htmlFor="portal-status">Status</label>
              <select id="portal-status" value={status} onChange={(event) => setStatus(event.target.value)}>
                <option value="all">All statuses</option>
                {statuses.map((item) => (
                  <option key={item} value={item}>
                    {humanStatus(item)}
                  </option>
                ))}
              </select>
            </div>
          </div>
          {visible.length === 0 ? (
            <div className="card card-pad">
              <EmptyState
                title={projects.rows.length === 0 ? "No projects yet" : "No matches"}
                text={
                  projects.rows.length === 0
                    ? "An admin grants a project to this account from Settings. Other clients’ projects are not listed."
                    : "Nothing in your projects matches that search or status."
                }
              />
            </div>
          ) : (
            <div className="project-grid">
              {visible.map((project) => (
                <PortalProjectCard key={project.id} project={project} to={`/portal/projects/${project.id}`} />
              ))}
            </div>
          )}
        </>
      ) : null}
    </div>
  )
}
