import { useEffect, useMemo, useState } from "react"
import DeveloperTaskList from "../components/tasks/DeveloperTaskList.jsx"
import EmptyState from "../components/EmptyState.jsx"
import ErrorState from "../components/ErrorState.jsx"
import LoadingState from "../components/LoadingState.jsx"
import PageHeader from "../components/PageHeader.jsx"
import { useToast } from "../context/ToastContext.jsx"
import { usePageTitle } from "../hooks/usePageTitle.js"
import SearchInput from "../components/SearchInput.jsx"
import { emptyTaskCount, fetchMyTasks, updateDeveloperTaskStatus } from "../lib/tasksApi.js"
import { TASK_PRIORITIES, TASK_STATUSES } from "../lib/taskValidation.js"

const PAGE_SIZE = 8

function todayKey() {
  const today = new Date()
  return `${today.getFullYear()}-${String(today.getMonth() + 1).padStart(2, "0")}-${String(today.getDate()).padStart(2, "0")}`
}

export default function DeveloperTasksPage() {
  const toast = useToast()
  const [result, setResult] = useState({ rows: [], status: "loading", message: "" })
  const [status, setStatus] = useState("all")
  const [query, setQuery] = useState("")
  const [priority, setPriority] = useState("all")
  const [due, setDue] = useState("all")
  const [page, setPage] = useState(0)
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
    const needle = query.trim().toLowerCase()
    const today = todayKey()
    return result.rows.filter((task) => {
      if (status !== "all" && task.status !== status) return false
      if (priority !== "all" && task.priority !== priority) return false
      if (due === "overdue" && !(task.status !== "completed" && task.due_date && task.due_date < today)) return false
      if (due === "dated" && !task.due_date) return false
      if (needle && !`${task.title || ""} ${task.project?.name || ""}`.toLowerCase().includes(needle)) return false
      return true
    })
  }, [due, priority, query, result.rows, status])

  const pageCount = Math.max(1, Math.ceil(visible.length / PAGE_SIZE))
  const currentPage = Math.min(page, pageCount - 1)
  const pageRows = visible.slice(currentPage * PAGE_SIZE, currentPage * PAGE_SIZE + PAGE_SIZE)
  const filtered = Boolean(query.trim()) || status !== "all" || priority !== "all" || due !== "all"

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
            <SearchInput id="my-task-search" label="Search tasks" value={query} onChange={(value) => { setQuery(value); setPage(0) }} placeholder="Search tasks" />
            <div className="filter">
              <label className="sr-only" htmlFor="my-task-status-filter">Status</label>
              <select id="my-task-status-filter" value={status} onChange={(event) => { setStatus(event.target.value); setPage(0) }} disabled={Boolean(savingId)}>
                <option value="all">All tasks ({counts.total})</option>
                {TASK_STATUSES.map(([value, label]) => (
                  <option key={value} value={value}>{label} ({counts[value]})</option>
                ))}
              </select>
            </div>
            <div className="filter">
              <label className="sr-only" htmlFor="my-task-priority-filter">Priority</label>
              <select id="my-task-priority-filter" value={priority} onChange={(event) => { setPriority(event.target.value); setPage(0) }} disabled={Boolean(savingId)}>
                <option value="all">All priorities</option>
                {TASK_PRIORITIES.map(([value, label]) => (
                  <option key={value} value={value}>{label}</option>
                ))}
              </select>
            </div>
            <div className="filter">
              <label className="sr-only" htmlFor="my-task-due-filter">Due</label>
              <select id="my-task-due-filter" value={due} onChange={(event) => { setDue(event.target.value); setPage(0) }} disabled={Boolean(savingId)}>
                <option value="all">All due dates</option>
                <option value="dated">Has a due date</option>
                <option value="overdue">Overdue</option>
              </select>
            </div>
            {filtered ? (
              <button type="button" className="btn btn-ghost" onClick={() => { setQuery(""); setStatus("all"); setPriority("all"); setDue("all"); setPage(0) }}>
                Clear filters
              </button>
            ) : null}
          </div>
          {result.message ? <p className="stat-hint">{result.message}</p> : null}
          <p className="stat-hint">{visible.length} of {result.rows.length} tasks</p>
          {visible.length === 0 ? (
            <div className="card card-pad">
              <EmptyState
                title={filtered ? "No matches" : "No assigned tasks"}
                text={filtered
                  ? "None of your assigned tasks match that search or filter."
                  : "When an admin assigns a task to this account, it will appear here."}
              />
            </div>
          ) : (
            <>
              <DeveloperTaskList tasks={pageRows} drafts={drafts} savingId={savingId} onStatus={changeStatus} />
              {visible.length > PAGE_SIZE ? (
                <div className="form-actions">
                  <button type="button" className="btn btn-secondary" disabled={currentPage === 0} onClick={() => setPage((value) => value - 1)}>
                    Previous
                  </button>
                  <button type="button" className="btn btn-secondary" disabled={currentPage + 1 >= pageCount} onClick={() => setPage((value) => value + 1)}>
                    Next
                  </button>
                </div>
              ) : null}
            </>
          )}
        </>
      ) : null}
    </div>
  )
}
