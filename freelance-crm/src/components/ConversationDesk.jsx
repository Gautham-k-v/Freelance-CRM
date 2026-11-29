import { useEffect, useState } from "react"
import { subscribeUnreadRefresh, unreadByProject } from "../lib/portalData.js"
import { projectName } from "../lib/projectFields.js"
import { useAuth } from "../context/AuthContext.jsx"
import ProjectChat from "./ProjectChat.jsx"

export default function ConversationDesk({ projects }) {
  const { session } = useAuth()
  const [chosenId, setChosenId] = useState("")
  const [counts, setCounts] = useState({})
  const [truncated, setTruncated] = useState(false)
  const selectedId = projects.some((project) => String(project.id) === chosenId)
    ? chosenId
    : projects[0]
      ? String(projects[0].id)
      : ""

  useEffect(() => {
    let active = true
    function load() {
      unreadByProject(session?.user?.id).then((result) => {
        if (!active) return
        setCounts(result.counts)
        setTruncated(Boolean(result.truncated))
      })
    }
    load()
    const unsubscribe = subscribeUnreadRefresh(load)
    return () => {
      active = false
      unsubscribe()
    }
  }, [session?.user?.id, selectedId])

  const selected = projects.find((project) => String(project.id) === selectedId)

  if (projects.length === 0) {
    return null
  }

  return (
    <div className="desk">
      {truncated ? (
        <p className="limit-note">Unread counts include only the latest 300 messages from other people.</p>
      ) : null}
      <div className="desk-list">
        {projects.map((project) => {
          const id = String(project.id)
          const count = counts[id] || 0
          return (
            <button
              key={id}
              type="button"
              className={id === selectedId ? "desk-item is-selected" : "desk-item"}
              onClick={() => setChosenId(id)}
            >
              <strong>{projectName(project)}</strong>
              {count > 0 ? <span className="nav-count">{count}</span> : null}
            </button>
          )
        })}
      </div>
      {selected ? <ProjectChat projectRef={selected.id} /> : null}
    </div>
  )
}
