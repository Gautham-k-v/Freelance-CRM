import { useEffect, useMemo, useState } from "react"
import { useToast } from "../../context/ToastContext.jsx"
import {
  connectProjectRepository,
  disconnectProjectRepository,
  fetchProjectGitHubActivity,
  fetchProjectGitHubConnection,
  githubSyncLabel,
  publishGitHubActivity,
  syncProjectRepository,
  unpublishGitHubActivity,
  verifyProjectRepository,
} from "../../lib/githubApi.js"
import { sanitizeGitHubError, sanitizeGitHubTitle } from "../../lib/githubSanitize.js"
import { formatDateTime } from "../../utils/format.js"
import Button from "../Button.jsx"
import EmptyState from "../EmptyState.jsx"
import ErrorState from "../ErrorState.jsx"
import FilterDropdown from "../FilterDropdown.jsx"
import LoadingState from "../LoadingState.jsx"
import Modal from "../Modal.jsx"
import StatusBadge from "../StatusBadge.jsx"

const FILTERS = [
  { value: "all", label: "All activity" },
  { value: "private", label: "Private" },
  { value: "published", label: "Published" },
]

export default function ProjectGitHubPanel({ projectId }) {
  const toast = useToast()
  const [connection, setConnection] = useState(null)
  const [activity, setActivity] = useState([])
  const [state, setState] = useState("loading")
  const [message, setMessage] = useState("")
  const [repository, setRepository] = useState("")
  const [filter, setFilter] = useState("all")
  const [busy, setBusy] = useState("")
  const [confirmDisconnect, setConfirmDisconnect] = useState(false)
  const [summaries, setSummaries] = useState({})

  async function reload() {
    const [connectionResult, activityResult] = await Promise.all([
      fetchProjectGitHubConnection(projectId),
      fetchProjectGitHubActivity(projectId),
    ])
    if (connectionResult.status === "error" || activityResult.status === "error") {
      setState("error")
      setMessage(connectionResult.message || activityResult.message)
      return
    }
    setConnection(connectionResult.row)
    setActivity(activityResult.rows)
    setState("ready")
  }

  useEffect(() => {
    let active = true
    Promise.all([fetchProjectGitHubConnection(projectId), fetchProjectGitHubActivity(projectId)]).then(
      ([connectionResult, activityResult]) => {
        if (!active) return
        if (connectionResult.status === "error" || activityResult.status === "error") {
          setState("error")
          setMessage(connectionResult.message || activityResult.message)
          return
        }
        setConnection(connectionResult.row)
        setActivity(activityResult.rows)
        setState("ready")
      },
    )
    return () => {
      active = false
    }
  }, [projectId])

  const visible = useMemo(() => {
    if (filter === "published") return activity.filter((row) => row.client_visible)
    if (filter === "private") return activity.filter((row) => !row.client_visible)
    return activity
  }, [activity, filter])

  async function run(label, work) {
    setBusy(label)
    const result = await work()
    setBusy("")
    if (!result.ok) {
      toast.error(result.message)
      await reload()
      return
    }
    toast.success(label === "sync" ? "Synchronization finished." : "GitHub connection updated.")
    await reload()
  }

  if (state === "loading") return <LoadingState label="Loading GitHub integration" />
  if (state === "error") {
    return (
      <section className="card card-pad">
        <ErrorState title="Could not load GitHub integration" text={message} />
      </section>
    )
  }

  return (
    <section className="card card-pad stack">
      <div className="section-title">
        <h2>GitHub integration</h2>
        <StatusBadge status={connection ? githubSyncLabel(connection.last_sync_status) : "Disconnected"} />
      </div>
      {connection ? (
        <dl className="meta-grid">
          <div>
            <dt>Repository</dt>
            <dd>
              {connection.owner}/{connection.repo_name}
            </dd>
          </div>
          <div>
            <dt>Status</dt>
            <dd>{connection.status === "active" ? "Connected" : "Disconnected"}</dd>
          </div>
          <div>
            <dt>Last successful synchronization</dt>
            <dd>{connection.last_synced_at ? formatDateTime(connection.last_synced_at) : "Not synchronized yet"}</dd>
          </div>
        </dl>
      ) : (
        <EmptyState title="No repository connected" text="Connect one GitHub repository to collect private commit and pull request activity." />
      )}
      {connection?.last_error_code ? (
        <p className="form-banner" role="status">
          {sanitizeGitHubError(connection.last_error_code)}
        </p>
      ) : null}
      <div className="stack">
        <div className="field">
          <label htmlFor={`github-repository-${projectId}`}>Repository identity</label>
          <input
            id={`github-repository-${projectId}`}
            value={repository}
            onChange={(event) => setRepository(event.target.value)}
            placeholder="owner/name or https://github.com/owner/name"
            autoComplete="off"
          />
        </div>
        <div className="page-actions">
          <Button
            loading={busy === "connect"}
            onClick={() => run("connect", () => connectProjectRepository(projectId, repository))}
          >
            {connection?.status === "active" ? "Change repository" : "Connect repository"}
          </Button>
          <Button
            variant="secondary"
            loading={busy === "verify"}
            onClick={() => run("verify", () => verifyProjectRepository(projectId, repository || `${connection?.owner}/${connection?.repo_name}`))}
          >
            Verify access
          </Button>
          {connection?.status === "active" ? (
            <Button variant="secondary" loading={busy === "sync"} onClick={() => run("sync", () => syncProjectRepository(projectId))}>
              Sync now
            </Button>
          ) : null}
          {connection?.status === "active" ? (
            <Button variant="secondary" onClick={() => setConfirmDisconnect(true)}>
              Disconnect
            </Button>
          ) : null}
        </div>
      </div>
      <div className="section-title github-activity-title">
        <h3>Development activity</h3>
        <FilterDropdown id={`github-filter-${projectId}`} label="Filter GitHub activity" value={filter} onChange={setFilter} options={FILTERS} />
      </div>
      {visible.length === 0 ? (
        <EmptyState title="No GitHub activity" text="Synchronized commits and pull requests stay private until an administrator publishes them." />
      ) : (
        <ul className="stack">
          {visible.map((row) => (
            <li key={row.id} className="card card-pad">
              <p>
                <strong>{row.activity_type === "pull_request" ? "Pull request" : "Commit"}</strong>
                {" · "}
                {sanitizeGitHubTitle(row.title)}
              </p>
              <p>{formatDateTime(row.activity_at)}</p>
              <StatusBadge status={row.client_visible ? "Published" : "Private"} />
              {row.client_visible ? (
                <Button variant="secondary" size="sm" onClick={() => run("unpublish", () => unpublishGitHubActivity(row.id))}>
                  Unpublish
                </Button>
              ) : (
                <div className="stack">
                  <div className="field">
                    <label htmlFor={`github-summary-${row.id}`}>Client summary</label>
                    <input
                      id={`github-summary-${row.id}`}
                      value={summaries[row.id] ?? ""}
                      onChange={(event) => setSummaries((current) => ({ ...current, [row.id]: event.target.value }))}
                      placeholder="Sanitized client-facing summary"
                    />
                  </div>
                  <Button size="sm" onClick={() => run("publish", () => publishGitHubActivity(row.id, summaries[row.id] || ""))}>
                    Publish
                  </Button>
                </div>
              )}
            </li>
          ))}
        </ul>
      )}
      {confirmDisconnect ? (
        <Modal title="Disconnect GitHub repository" onClose={() => setConfirmDisconnect(false)}>
          <p>Disconnecting keeps stored activity and stops synchronization.</p>
          <div className="page-actions">
            <Button
              loading={busy === "disconnect"}
              onClick={async () => {
                await run("disconnect", () => disconnectProjectRepository(projectId))
                setConfirmDisconnect(false)
              }}
            >
              Confirm disconnect
            </Button>
            <Button variant="secondary" onClick={() => setConfirmDisconnect(false)}>
              Cancel
            </Button>
          </div>
        </Modal>
      ) : null}
    </section>
  )
}
