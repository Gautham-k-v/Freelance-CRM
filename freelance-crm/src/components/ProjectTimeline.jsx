import { useEffect, useState } from "react"
import LoadingState from "./LoadingState.jsx"
import { useAuth } from "../context/AuthContext.jsx"
import { loadPeople, loadProjectStory, taskNoteScope } from "../lib/portalData.js"
import { humanStatus, projectCreated, projectDeadline, projectStart } from "../lib/projectFields.js"
import { formatDate, formatDateTime } from "../utils/format.js"

function when(value, withTime) {
  if (!value) return ""
  return withTime ? formatDateTime(value) : formatDate(value)
}

export default function ProjectTimeline({ project, projectRef, refreshKey = 0, onEditMilestone }) {
  const { ready, session, profile } = useAuth()
  const userId = session?.user?.id || ""
  const role = profile?.role || ""
  const accountStatus = profile?.status || ""
  const [story, setStory] = useState(null)
  const [people, setPeople] = useState([])

  useEffect(() => {
    if (!projectRef || !ready) return undefined
    let active = true
    loadProjectStory(projectRef, taskNoteScope(role, accountStatus, userId)).then(async (result) => {
      const authors = await loadPeople((result.updates.rows || []).map((row) => row.author_id))
      if (!active) return
      setStory(result)
      setPeople(authors)
    })
    return () => {
      active = false
    }
  }, [projectRef, refreshKey, ready, role, accountStatus, userId])

  const events = []
  const created = projectCreated(project)
  if (created) events.push({ id: "created", title: "Project created", meta: when(created, true) })
  const start = projectStart(project)
  if (start) events.push({ id: "start", title: "Start date", meta: when(start) })

  const milestones = [...(story?.milestones.rows ?? [])].sort((a, b) => (a.position ?? 0) - (b.position ?? 0) || String(a.created_at).localeCompare(String(b.created_at)))
  for (const item of milestones) {
    events.push({
      id: item.id,
      kind: "milestone",
      record: item,
      title: item.title,
      meta: `${humanStatus(item.status)}${item.completed_at ? ` · ${when(item.completed_at, true)}` : ""}`,
      detail: item.detail,
    })
  }
  const updates = [...(story?.updates.rows ?? [])].sort((a, b) => String(b.created_at).localeCompare(String(a.created_at)))
  for (const item of updates) {
    const author = people.find((person) => person.id === item.author_id)
    const name = author?.full_name || author?.email || "Author unavailable"
    events.push({ id: item.id, title: item.body, meta: `${name} · ${when(item.created_at, true)}` })
  }
  for (const item of story?.tasks.rows ?? []) {
    events.push({
      id: item.id,
      title: humanStatus(item.status) || "Status update",
      meta: when(item.created_at, true),
      detail: item.note,
    })
  }
  const deadline = projectDeadline(project)
  if (deadline) events.push({ id: "deadline", title: "Expected delivery", meta: when(deadline) })

  const missingTables = story && (story.milestones.missing || story.updates.missing)

  return (
    <section className="card card-pad stack">
      <h2>Timeline</h2>
      {missingTables ? (
        <p className="stat-hint">No milestones are stored yet. Completed stages are not added automatically.</p>
      ) : null}
      {!story ? <LoadingState label="Loading project history" /> : null}
      {story?.milestones.unavailable ? <p className="form-banner">Milestones could not be loaded.</p> : null}
      {story?.updates.unavailable ? <p className="form-banner">Project updates could not be loaded.</p> : null}
      {story && events.length === 0 ? (
        <p>This project has no stored dates, milestones, or updates yet.</p>
      ) : (
        <ol className="timeline">
          {events.map((item) => (
            <li key={item.id}>
              <strong>{item.title}</strong>
              {item.meta ? <span>{item.meta}</span> : null}
              {item.detail ? <p>{item.detail}</p> : null}
              {onEditMilestone && item.kind === "milestone" ? (
                <button type="button" className="btn btn-ghost" onClick={() => onEditMilestone(item.record)}>
                  Edit
                </button>
              ) : null}
            </li>
          ))}
        </ol>
      )}
    </section>
  )
}
