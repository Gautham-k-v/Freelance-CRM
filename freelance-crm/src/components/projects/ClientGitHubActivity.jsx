import { useEffect, useState } from "react"
import { fetchPublishedGitHubActivity } from "../../lib/githubApi.js"
import { clientSafeActivitySummary } from "../../lib/githubSanitize.js"
import { formatDateTime } from "../../utils/format.js"
import EmptyState from "../EmptyState.jsx"
import ErrorState from "../ErrorState.jsx"
import LoadingState from "../LoadingState.jsx"
import StatusBadge from "../StatusBadge.jsx"

export default function ClientGitHubActivity({ projectId }) {
  const [rows, setRows] = useState([])
  const [state, setState] = useState("loading")
  const [message, setMessage] = useState("")

  useEffect(() => {
    let active = true
    fetchPublishedGitHubActivity(projectId).then((result) => {
      if (!active) return
      if (result.status === "error") {
        setState("error")
        setMessage(result.message)
        return
      }
      setRows(result.rows)
      setState("ready")
    })
    return () => {
      active = false
    }
  }, [projectId])

  if (state === "loading") return <LoadingState label="Loading development activity" />
  if (state === "error") {
    return (
      <section className="card card-pad">
        <ErrorState title="Could not load development activity" text={message} />
      </section>
    )
  }

  return (
    <section className="card card-pad stack">
      <h2>Development activity</h2>
      {rows.length === 0 ? (
        <EmptyState title="No published activity" text="Published development updates will appear here after administrator review." />
      ) : (
        <ol className="stack">
          {rows.map((row) => (
            <li key={row.id}>
              <StatusBadge status={row.activity_type === "pull_request" ? "Pull request" : "Commit"} />
              <p>{row.client_summary || clientSafeActivitySummary(row)}</p>
              <p>{formatDateTime(row.activity_at)}</p>
            </li>
          ))}
        </ol>
      )}
    </section>
  )
}
