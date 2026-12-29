import { Link } from "react-router-dom"
import EmptyState from "../../components/EmptyState.jsx"
import LoadingState from "../../components/LoadingState.jsx"
import PageHeader from "../../components/PageHeader.jsx"
import PortalProjectCard from "../../components/PortalProjectCard.jsx"
import StatCard from "../../components/StatCard.jsx"
import { IconProjects, IconTasks } from "../../components/icons.jsx"
import { useAuth } from "../../context/AuthContext.jsx"
import { usePageTitle } from "../../hooks/usePageTitle.js"
import { useMyProjects } from "../../hooks/useMyProjects.js"
import { isActiveStatus, isCompleteStatus, isPendingStatus, projectStatus } from "../../lib/projectFields.js"
import { firstName } from "../../utils/format.js"

export default function ClientOverviewPage() {
  const { profile } = useAuth()
  const projects = useMyProjects()
  usePageTitle("Overview")
  const rows = projects.rows
  const active = rows.filter((row) => isActiveStatus(projectStatus(row))).length
  const completed = rows.filter((row) => isCompleteStatus(projectStatus(row))).length
  const pending = rows.filter((row) => isPendingStatus(projectStatus(row))).length
  const hasStatus = rows.length === 0 || rows.some((row) => projectStatus(row))

  return (
    <div className="stack">
      <PageHeader
        title="Overview"
        subtitle={`Welcome back, ${firstName(profile?.full_name || profile?.email || "there")}. These are the projects shared with this client account.`}
      />
      {projects.status === "loading" ? <LoadingState label="Loading projects" /> : null}
      {projects.status === "missing" ? (
        <div className="card card-pad">
          <EmptyState title="No projects yet" text="No projects are available for this account." />
        </div>
      ) : null}
      {projects.status === "unavailable" ? (
        <div className="card card-pad">
          <EmptyState title="Projects could not be loaded" text="This client account cannot read projects yet. An admin needs to grant a project from Settings." />
        </div>
      ) : null}
      {projects.status === "ready" ? (
        <>
          <section className="stat-grid admin-stats" aria-label="Summary">
            <StatCard icon={<IconProjects />} label="Total projects" value={String(rows.length)} hint="Projects this account can open" />
            <StatCard icon={<IconProjects />} label="Active projects" value={hasStatus ? String(active) : "—"} hint={hasStatus ? "In progress projects on this account" : "These rows have no status field"} />
            <StatCard icon={<IconProjects />} label="Completed projects" value={hasStatus ? String(completed) : "—"} hint={hasStatus ? "Completed projects on this account" : "These rows have no status field"} />
            <StatCard icon={<IconTasks />} label="Pending projects" value={hasStatus ? String(pending) : "—"} hint={hasStatus ? "Pending, on hold, or in review" : "Nothing is counted without a status"} />
          </section>
          {rows.length === 0 ? (
            <div className="card card-pad">
              <EmptyState
                title="No projects yet"
                text="No projects are shared with this account yet."
              />
            </div>
          ) : (
            <section className="stack">
              <div className="section-title">
                <h2>Your projects</h2>
                <Link className="text-link" to="/portal/projects">
                  View all
                </Link>
              </div>
              <div className="project-grid">
                {rows.slice(0, 4).map((project) => (
                  <PortalProjectCard key={project.id} project={project} to={`/portal/projects/${project.id}`} />
                ))}
              </div>
            </section>
          )}
        </>
      ) : null}
    </div>
  )
}
