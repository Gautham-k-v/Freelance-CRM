import { useEffect, useState } from "react"
import EmptyState from "../EmptyState.jsx"
import ErrorState from "../ErrorState.jsx"
import LoadingState from "../LoadingState.jsx"
import Modal from "../Modal.jsx"
import PrimaryButton from "../PrimaryButton.jsx"
import TaskEditor from "../tasks/TaskEditor.jsx"
import TaskRoster from "../tasks/TaskRoster.jsx"
import { deleteTask, fetchTasksForProject } from "../../lib/tasksApi.js"
import { useToast } from "../../context/ToastContext.jsx"
import { TASK_STATUSES } from "../../lib/taskValidation.js"

export default function ProjectTasks({ project }) {
  const toast = useToast()
  const [result, setResult] = useState({ rows: [], status: "loading", message: "" })
  const [editor, setEditor] = useState(null)
  const [removing, setRemoving] = useState(null)
  const [saving, setSaving] = useState(false)
  const [notice, setNotice] = useState("")

  function reload() {
    setResult((current) => ({ ...current, status: "loading" }))
    fetchTasksForProject(project.id).then(setResult)
  }

  useEffect(() => {
    let active = true
    fetchTasksForProject(project.id).then((next) => {
      if (active) setResult(next)
    })
    return () => {
      active = false
    }
  }, [project.id])

  const summary = taskSummary(result.rows)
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
    <section className="card card-pad stack">
      <div className="page-header">
        <div>
          <h2>Tasks</h2>
          <p>Work stored for this project.</p>
        </div>
        <div className="page-actions">
          <button type="button" className="btn btn-secondary" onClick={() => { setNotice(""); setEditor({ mode: "create" }) }}>
            Add task
          </button>
        </div>
      </div>
      {notice && !editor && !removing ? <p className="form-banner">{notice}</p> : null}
      {result.status === "ready" ? (
        <dl className="meta-grid">
          <Count label="Total tasks" value={summary.total} />
          {TASK_STATUSES.map(([value, label]) => (
            <Count key={value} label={label} value={summary[value]} />
          ))}
        </dl>
      ) : null}
      {result.status === "loading" ? <LoadingState label="Loading tasks" /> : null}
      {isError ? <ErrorState title="Tasks could not be loaded" text={result.message} /> : null}
      {result.message && result.status === "ready" ? <p className="stat-hint">{result.message}</p> : null}
      {result.status === "ready" && result.rows.length === 0 ? (
        <EmptyState title="No tasks yet" text="Tasks saved here belong to this project." />
      ) : null}
      {result.status === "ready" && result.rows.length > 0 ? (
        <TaskRoster
          tasks={result.rows}
          hideProject
          onEdit={(task) => { setNotice(""); setEditor({ mode: "edit", task }) }}
          onDelete={(task) => { setNotice(""); setRemoving(task) }}
        />
      ) : null}
      {editor ? (
        <TaskEditor
          key={editor.task?.id || "new"}
          mode={editor.mode}
          task={editor.task}
          project={project}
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
    </section>
  )
}

function taskSummary(rows) {
  const summary = { total: rows.length, todo: 0, in_progress: 0, review: 0, completed: 0, blocked: 0 }
  for (const row of rows) {
    if (Object.prototype.hasOwnProperty.call(summary, row.status)) summary[row.status] += 1
  }
  return summary
}

function Count({ label, value }) {
  return (
    <div>
      <dt>{label}</dt>
      <dd>{value}</dd>
    </div>
  )
}
