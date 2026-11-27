import { useState } from "react"
import PageHeader from "../components/PageHeader.jsx"
import ProjectCard from "../components/ProjectCard.jsx"
import { PROJECT_STATUSES, projects } from "../data/mockData.js"
import { usePageTitle } from "../hooks/usePageTitle.js"

export default function ProjectsPage() {
  const [status, setStatus] = useState("All")
  usePageTitle("Projects")

  const visible = projects.filter((project) => status === "All" || project.status === status)

  const counts = {
    All: projects.length,
    ...Object.fromEntries(PROJECT_STATUSES.map((item) => [item, projects.filter((project) => project.status === item).length])),
  }

  return (
    <div className="stack">
      <PageHeader title="Projects" subtitle="Work underway, in review, and already delivered." />
      <div className="segments" role="tablist" aria-label="Filter projects by status">
        {["All", ...PROJECT_STATUSES].map((item) => (
          <button
            key={item}
            type="button"
            role="tab"
            aria-selected={status === item}
            className={status === item ? "is-active" : undefined}
            onClick={() => setStatus(item)}
          >
            {item}
            <span>{counts[item]}</span>
          </button>
        ))}
      </div>
      {visible.length === 0 ? (
        <div className="empty empty-compact">
          <h2>No projects in this view</h2>
          <p>Choose another status to see the rest of your work.</p>
        </div>
      ) : (
        <div className="project-grid">
          {visible.map((project) => (
            <ProjectCard key={project.id} project={project} />
          ))}
        </div>
      )}
    </div>
  )
}
