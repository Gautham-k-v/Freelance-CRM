import { useEffect, useMemo, useState } from "react"
import { Link } from "react-router-dom"
import EmptyState from "../components/EmptyState.jsx"
import LoadingState from "../components/LoadingState.jsx"
import PageHeader from "../components/PageHeader.jsx"
import SearchInput from "../components/SearchInput.jsx"
import StatCard from "../components/StatCard.jsx"
import StatusBadge from "../components/StatusBadge.jsx"
import { IconDashboard, IconProjects, IconReports, IconTasks } from "../components/icons.jsx"
import { usePageTitle } from "../hooks/usePageTitle.js"
import { fetchEmployerCompanyProfile, fetchEmployerPortalProjects } from "../lib/employerPortalApi.js"
import { humanStatus, isActiveStatus, isCompleteStatus, storedProgress } from "../lib/projectFields.js"
import { formatDate } from "../utils/format.js"

export default function EmployerHomePage() {
  const [company, setCompany] = useState(null)
  const [companyState, setCompanyState] = useState("loading")
  const [companyMessage, setCompanyMessage] = useState("")
  const [projects, setProjects] = useState([])
  const [projectsState, setProjectsState] = useState("loading")
  const [projectsMessage, setProjectsMessage] = useState("")
  const [query, setQuery] = useState("")
  const [status, setStatus] = useState("all")
  const [sort, setSort] = useState("assigned")
  usePageTitle(company?.company_name || company?.full_name || "Company")

  useEffect(() => {
    let active = true
    fetchEmployerCompanyProfile().then((result) => {
      if (!active) return
      setCompany(result.row)
      setCompanyState(result.status)
      setCompanyMessage(result.message)
    })
    fetchEmployerPortalProjects().then((result) => {
      if (!active) return
      setProjects(result.rows)
      setProjectsState(result.status)
      setProjectsMessage(result.message)
    })
    return () => {
      active = false
    }
  }, [])

  const statuses = useMemo(() => {
    const values = new Set(projects.map((project) => project.status).filter((item) => item != null && item !== "").map(String))
    return [...values].sort((left, right) => humanStatus(left).localeCompare(humanStatus(right)))
  }, [projects])

  const summary = useMemo(() => summarizeProjects(projects), [projects])
  const visible = useMemo(() => filterProjects(projects, query, status, sort), [projects, query, status, sort])

  return (
    <div className="stack">
      <PageHeader
        title={company?.company_name || company?.full_name || "Company"}
        subtitle="Projects assigned to this employer account."
      />
      {companyState === "loading" ? <LoadingState label="Loading company" /> : null}
      {companyState === "error" ? (
        <div className="card card-pad">
          <EmptyState title="Company details are unavailable" text={companyMessage} />
        </div>
      ) : null}
      {companyState === "ready" && !company ? (
        <div className="card card-pad">
          <EmptyState title="Company details are unavailable" text="This account does not have a company profile yet." />
        </div>
      ) : null}
      {company ? (
        <section className="card card-pad stack">
          <h2>Company</h2>
          <dl className="employer-facts">
            <Info label="Contact" value={company.full_name} />
            <Info label="Company" value={company.company_name} />
            <Info label="Website" value={company.website} />
            <Info label="Address" value={company.address} />
          </dl>
          <p>{company.company_description || "No company description is stored."}</p>
        </section>
      ) : null}
      {projectsState === "ready" ? (
        <section className="stat-grid cols-4" aria-label="Assigned project summary">
          <StatCard icon={<IconProjects />} label="Total projects" value={String(summary.total)} hint="Assigned to this account" />
          <StatCard icon={<IconDashboard />} label="Active projects" value={String(summary.active)} hint="Status is in progress" />
          <StatCard icon={<IconTasks />} label="Completed projects" value={String(summary.completed)} hint="Status is completed or done" />
          <StatCard
            icon={<IconReports />}
            label="Next deadline"
            value={summary.next ? formatDate(summary.next.deadline) : "None"}
            hint={summary.next ? summary.next.name || `Project ${summary.next.id}` : "No upcoming deadline is stored"}
          />
        </section>
      ) : null}
      <section className="stack">
        <h2>Projects</h2>
        {projectsState === "loading" ? <LoadingState label="Loading projects" /> : null}
        {projectsState === "error" ? (
          <div className="card card-pad">
            <EmptyState title="Projects are unavailable" text={projectsMessage} />
          </div>
        ) : null}
        {projectsState === "ready" ? (
          <>
            <div className="employer-filters">
              <SearchInput id="employer-project-search" label="Search projects" value={query} onChange={setQuery} placeholder="Search by project name" />
              <div className="field">
                <label htmlFor="employer-status">Status</label>
                <select id="employer-status" value={status} onChange={(event) => setStatus(event.target.value)}>
                  <option value="all">All statuses</option>
                  {statuses.map((item) => (
                    <option key={item} value={item}>
                      {humanStatus(item)}
                    </option>
                  ))}
                </select>
              </div>
              <div className="field">
                <label htmlFor="employer-sort">Sort</label>
                <select id="employer-sort" value={sort} onChange={(event) => setSort(event.target.value)}>
                  <option value="assigned">Assigned order</option>
                  <option value="name">Project name</option>
                  <option value="deadline">Deadline</option>
                  <option value="progress">Progress</option>
                </select>
              </div>
            </div>
            {visible.length === 0 ? (
              <div className="card card-pad">
                <EmptyState
                  title={projects.length === 0 ? "No projects yet" : "No matches"}
                  text={projects.length === 0 ? "No projects are assigned to this account." : "No assigned project matches that name or status."}
                />
              </div>
            ) : (
              <div className="project-grid">
                {visible.map((project) => (
                  <article key={project.id} className="card project-tile">
                    <div className="section-title">
                      <h2>
                        <Link to={`/company/projects/${project.id}`}>{project.name || `Project ${project.id}`}</Link>
                      </h2>
                      {project.status ? <StatusBadge status={humanStatus(project.status)} /> : null}
                    </div>
                    <dl className="employer-facts">
                      <Info label="Stored progress" value={storedProgress(project.progress)} />
                      <Info label="Start" value={project.start_date ? formatDate(project.start_date) : "Not stored"} />
                      <Info label="Deadline" value={project.deadline ? formatDate(project.deadline) : "Not stored"} />
                    </dl>
                  </article>
                ))}
              </div>
            )}
          </>
        ) : null}
      </section>
    </div>
  )
}

function summarizeProjects(projects) {
  return {
    total: projects.length,
    active: projects.filter((project) => isActiveStatus(project.status)).length,
    completed: projects.filter((project) => isCompleteStatus(project.status)).length,
    next: nextDeadline(projects),
  }
}

function nextDeadline(projects) {
  const today = todayKey()
  const upcoming = projects
    .map((project) => ({ project, key: dateKey(project.deadline) }))
    .filter((item) => item.key && item.key >= today)
    .sort((left, right) => left.key.localeCompare(right.key) || left.project.id - right.project.id)
  if (!upcoming.length) return null
  return upcoming[0].project
}

function filterProjects(projects, query, status, sort) {
  const needle = query.trim().toLowerCase()
  const matched = projects.filter((project) => {
    if (status !== "all" && String(project.status || "") !== status) return false
    if (!needle) return true
    return String(project.name || "").toLowerCase().includes(needle)
  })
  return sortProjects(matched, sort)
}

function sortProjects(projects, sort) {
  const rows = [...projects]
  if (sort === "name") {
    rows.sort((left, right) => String(left.name || "").localeCompare(String(right.name || ""), undefined, { sensitivity: "base" }) || left.id - right.id)
  } else if (sort === "deadline") {
    rows.sort((left, right) => compareOptional(dateKey(left.deadline), dateKey(right.deadline), true) || left.id - right.id)
  } else if (sort === "progress") {
    rows.sort((left, right) => compareOptional(progressNumber(left.progress), progressNumber(right.progress), false) || left.id - right.id)
  }
  return rows
}

function compareOptional(left, right, ascending) {
  if (left == null && right == null) return 0
  if (left == null) return 1
  if (right == null) return -1
  if (left === right) return 0
  const order = left < right ? -1 : 1
  return ascending ? order : -order
}

function progressNumber(value) {
  if (value == null || value === "") return null
  const number = Number(value)
  return Number.isFinite(number) ? number : null
}

function dateKey(value) {
  const match = String(value || "").match(/^(\d{4}-\d{2}-\d{2})/)
  return match ? match[1] : null
}

function todayKey() {
  const now = new Date()
  const month = String(now.getMonth() + 1).padStart(2, "0")
  const day = String(now.getDate()).padStart(2, "0")
  return `${now.getFullYear()}-${month}-${day}`
}

function Info({ label, value }) {
  return (
    <div>
      <dt>{label}</dt>
      <dd>{value || "Not stored"}</dd>
    </div>
  )
}
