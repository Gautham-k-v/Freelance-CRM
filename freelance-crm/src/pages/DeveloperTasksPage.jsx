import { useEffect, useMemo, useState } from "react"
import DeveloperTaskList from "../components/tasks/DeveloperTaskList.jsx"
import EmptyState from "../components/EmptyState.jsx"
import ErrorState from "../components/ErrorState.jsx"
import LoadingState from "../components/LoadingState.jsx"
import PageHeader from "../components/PageHeader.jsx"
import { useToast } from "../context/ToastContext.jsx"
import { usePageTitle } from "../hooks/usePageTitle.js"
import { emptyTaskCount, fetchMyTasks, updateDeveloperTaskStatus } from "../lib/tasksApi.js"
import { TASK_STATUSES } from "../lib/taskValidation.js"

export default function DeveloperTasksPage() {
  const toast = useToast()
  const [result, setResult] = useState({ rows: [], status: "loading", message: "" })
  const [status, setStatus] = useState("all")
  const [drafts, setDrafts] = useState({})
  const [savingId, setSavingId] = useState("")
  const [notice, setNotice] = useState("")
  usePageTitle("My tasks")

  useEffect(() => {
    let active = true
    fetchMyTasks().then((next) => {
      if (active) setResult(next)
    })
    return () => {
      active = false
    }
  }, [])

  const counts = useMemo(() => {
    const count = emptyTaskCount()
    for (const task of result.rows) {
      count.total += 1
      if (Object.prototype.hasOwnProperty.call(count, task.status)) count[task.status] += 1
    }
    return count
  }, [result.rows])

  const visible = useMemo(() => {
    if (status === "all") return result.rows
    return result.rows.filter((task) => task.status === status)
  }, [result.rows, status])

  const isLoading = result.status === "loading"
  const isError = result.status === "error" || result.status === "missing"

  async function changeStatus(task, nextStatus) {
    if (savingId || nextStatus === (drafts[task.id] || task.status)) return
    if (!TASK_STATUSES.some(([value]) => value === nextStatus)) return
    setDrafts((current) => ({ ...current, [task.id]: nextStatus }))
    setSavingId(task.id)
    setNotice("")
    const outcome = await updateDeveloperTaskStatus(task.id, nextStatus)
    setSavingId("")
    if (!outcome.ok) {
      setDrafts((current) => {
        const next = { ...current }
        delete next[task.id]
        return next
      })
      setNotice(outcome.message)
      return
    }
    setNotice("Status updated.")
    toast.success("Status updated.")
    const next = await fetchMyTasks()
    setResult(next)
    setDrafts((current) => {
      const cleared = { ...current }
      delete cleared[task.id]
      return cleared
    })
  }

  return (
    <div className="stack">
      <PageHeader
        title="My tasks"
        subtitle="Tasks assigned to this account. You can change the status of your own tasks."
      />
      {notice ? <p className="form-banner">{notice}</p> : null}
      {isLoading ? <LoadingState label="Loading tasks" /> : null}
      {isError ? (
        <div className="card card-pad">
          <ErrorState title="Tasks could not be loaded" text={result.message} />
        </div>
      ) : null}
      {result.status === "ready" ? (
        <>
          <dl className="meta-grid">
            <div>
              <dt>Total tasks</dt>
              <dd>{counts.total}</dd>
            </div>
            {TASK_STATUSES.map(([value, label]) => (
              <div key={value}>
                <dt>{label}</dt>
                <dd>{counts[value]}</dd>
              </div>
            ))}
          </dl>
          <div className="toolbar">
            <div className="filter">
              <label className="sr-only" htmlFor="my-task-status-filter">Status</label>
              <select id="my-task-status-filter" value={status} onChange={(event) => setStatus(event.target.value)} disabled={Boolean(savingId)}>
                <option value="all">All tasks ({counts.total})</option>
                {TASK_STATUSES.map(([value, label]) => (
                  <option key={value} value={value}>{label} ({counts[value]})</option>
                ))}
              </select>
            </div>
          </div>
          {result.message ? <p className="stat-hint">{result.message}</p> : null}
          <p className="stat-hint">{visible.length} of {result.rows.length} tasks</p>
          {visible.length === 0 ? (
            <div className="card card-pad">
              <EmptyState
                title={status === "all" ? "No assigned tasks" : "No tasks in this status"}
                text={status === "all"
                  ? "When an admin assigns a task to this account, it will appear here."
                  : "None of your assigned tasks use this status."}
              />
            </div>
          ) : (
            <DeveloperTaskList tasks={visible} drafts={drafts} savingId={savingId} onStatus={changeStatus} />
          )}
        </>
      ) : null}
    </div>
  )
}
