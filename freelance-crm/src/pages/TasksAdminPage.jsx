import { useEffect, useMemo, useState } from "react"
import TaskEditor from "../components/tasks/TaskEditor.jsx"
import TaskRoster from "../components/tasks/TaskRoster.jsx"
import EmptyState from "../components/EmptyState.jsx"
import ErrorState from "../components/ErrorState.jsx"
import LoadingState from "../components/LoadingState.jsx"
import Modal from "../components/Modal.jsx"
import PageHeader from "../components/PageHeader.jsx"
import PrimaryButton from "../components/PrimaryButton.jsx"
import SearchInput from "../components/SearchInput.jsx"
import { useToast } from "../context/ToastContext.jsx"
import { usePageTitle } from "../hooks/usePageTitle.js"
import { deleteTask, fetchTasks } from "../lib/tasksApi.js"
import { TASK_PRIORITIES, TASK_STATUSES } from "../lib/taskValidation.js"

export default function TasksAdminPage() {
  const toast = useToast()
  const [result, setResult] = useState({ rows: [], status: "loading", message: "" })
  const [query, setQuery] = useState("")
  const [status, setStatus] = useState("all")
  const [priority, setPriority] = useState("all")
  const [editor, setEditor] = useState(null)
  const [removing, setRemoving] = useState(null)
  const [saving, setSaving] = useState(false)
  const [notice, setNotice] = useState("")
  usePageTitle("Tasks")

  function reload() {
    setResult((current) => ({ ...current, status: "loading" }))
    fetchTasks().then(setResult)
  }

  useEffect(() => {
    let active = true
    fetchTasks().then((next) => {
      if (active) setResult(next)
    })
    return () => {
      active = false
    }
  }, [])

  const visible = useMemo(() => {
    const needle = query.trim().toLowerCase()
    return result.rows.filter((task) => {
      if (status !== "all" && task.status !== status) return false
      if (priority !== "all" && task.priority !== priority) return false
      if (needle && !String(task.title || "").toLowerCase().includes(needle)) return false
      return true
    })
  }, [priority, query, result.rows, status])

  const filtered = query.trim() || status !== "all" || priority !== "all"
  const isLoading = result.status === "loading"
  const isError = result.status === "error" || result.status === "missing"

  async function confirmDelete() {
    if (!removing || saving) return
    setSaving(true)
    const outcome = await deleteTask(removing.id)
    setSaving(false)
    if (!outcome.ok) {
      setNotice(outcome.message)
      return
    }
    setRemoving(null)
    setNotice("Task deleted.")
    toast.success("Task deleted.")
    reload()
  }

  return (
    <div className="stack">
      <PageHeader
        title="Tasks"
        subtitle="Work items stored in Supabase."
        actions={<PrimaryButton onClick={() => { setNotice(""); setEditor({ mode: "create" }) }}>Add task</PrimaryButton>}
      />
      {notice && !editor && !removing ? <p className="form-banner">{notice}</p> : null}
      <div className="toolbar">
        <SearchInput id="task-search" label="Search tasks" value={query} onChange={setQuery} placeholder="Search by task title" />
        <div className="filter">
          <label className="sr-only" htmlFor="task-status-filter">Status</label>
          <select id="task-status-filter" value={status} onChange={(event) => setStatus(event.target.value)}>
            <option value="all">All statuses</option>
            {TASK_STATUSES.map(([value, label]) => (
              <option key={value} value={value}>{label}</option>
            ))}
          </select>
        </div>
        <div className="filter">
          <label className="sr-only" htmlFor="task-priority-filter">Priority</label>
          <select id="task-priority-filter" value={priority} onChange={(event) => setPriority(event.target.value)}>
            <option value="all">All priorities</option>
            {TASK_PRIORITIES.map(([value, label]) => (
              <option key={value} value={value}>{label}</option>
            ))}
          </select>
        </div>
        {filtered ? (
          <button type="button" className="btn btn-ghost" onClick={() => { setQuery(""); setStatus("all"); setPriority("all") }}>
            Clear filters
          </button>
        ) : null}
      </div>
      {result.status === "ready" ? (
        <p className="stat-hint">{visible.length} of {result.rows.length} tasks</p>
      ) : null}
      {result.message && result.status === "ready" ? <p className="stat-hint">{result.message}</p> : null}
      {isLoading ? <LoadingState label="Loading tasks" /> : null}
      {isError ? (
        <div className="card card-pad">
          <ErrorState title="Tasks could not be loaded" text={result.message} />
        </div>
      ) : null}
      {result.status === "ready" && visible.length === 0 ? (
        <div className="card card-pad">
          <EmptyState
            title={filtered ? "No matches" : "No tasks yet."}
            text={filtered ? "Nothing in the loaded tasks matches that search or filter." : "Tasks you save here are stored in Supabase."}
          />
        </div>
      ) : null}
      {result.status === "ready" && visible.length > 0 ? (
        <TaskRoster
          tasks={visible}
          onEdit={(task) => { setNotice(""); setEditor({ mode: "edit", task }) }}
          onDelete={(task) => { setNotice(""); setRemoving(task) }}
        />
      ) : null}
      {editor ? (
        <TaskEditor
          key={editor.task?.id || "new"}
          mode={editor.mode}
          task={editor.task}
          onClose={() => setEditor(null)}
          onSaved={() => {
            setEditor(null)
            setNotice(editor.mode === "edit" ? "Task updated." : "Task saved.")
            toast.success(editor.mode === "edit" ? "Task updated." : "Task saved.")
            reload()
          }}
        />
      ) : null}
      {removing ? (
        <Modal title="Delete task" subtitle={`“${removing.title}” will be removed. This cannot be undone from the page.`} onClose={() => { if (!saving) setRemoving(null) }}>
          {notice ? <p className="form-banner">{notice}</p> : null}
          <div className="form-actions">
            <PrimaryButton onClick={confirmDelete} disabled={saving}>{saving ? "Deleting…" : "Delete task"}</PrimaryButton>
            <button type="button" className="btn btn-secondary" disabled={saving} onClick={() => setRemoving(null)}>Cancel</button>
          </div>
        </Modal>
      ) : null}
    </div>
  )
}
