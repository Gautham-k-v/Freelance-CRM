import StatusBadge from "../StatusBadge.jsx"
import TableRegion from "../TableRegion.jsx"
import { TASK_STATUSES, taskPriorityLabel, taskStatusLabel } from "../../lib/taskValidation.js"
import { formatDate } from "../../utils/format.js"

export default function DeveloperTaskList({ tasks, drafts, savingId, onStatus }) {
  return (
    <>
      <div className="only-cards">
        {tasks.map((task) => (
          <article key={task.id} className="card record-card">
            <div className="section-title">
              <h2>{task.title}</h2>
              <StatusBadge status={taskStatusLabel(task.status)} />
            </div>
            <p>{projectLabel(task)}</p>
            <p><StatusBadge status={taskPriorityLabel(task.priority)} /></p>
            <p>{dueLabel(task)}</p>
            <p>{task.description || "No description stored."}</p>
            <StatusControl task={task} drafts={drafts} savingId={savingId} onStatus={onStatus} />
          </article>
        ))}
      </div>
      <TableRegion label="Assigned tasks table">
        <table className="data">
          <thead>
            <tr>
              <th>Task</th>
              <th>Project</th>
              <th className="col-secondary">Priority</th>
              <th className="col-date">Due</th>
              <th className="col-actions">Status</th>
            </tr>
          </thead>
          <tbody>
            {tasks.map((task) => (
              <tr key={task.id}>
                <td>
                  <span className="strong">{task.title}</span>
                  <span className="cell-note">{task.description || "No description stored."}</span>
                </td>
                <td>{projectLabel(task)}</td>
                <td className="col-secondary">
                  <StatusBadge status={taskPriorityLabel(task.priority)} />
                </td>
                <td className="col-date">{dueLabel(task)}</td>
                <td className="col-actions">
                  <StatusControl task={task} drafts={drafts} savingId={savingId} onStatus={onStatus} />
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      </TableRegion>
    </>
  )
}

function StatusControl({ task, drafts, savingId, onStatus }) {
  const saving = Boolean(savingId)
  return (
    <div className="field">
      <label className="sr-only" htmlFor={`developer-task-status-${task.id}`}>
        Update status for {task.title}
      </label>
      <select
        id={`developer-task-status-${task.id}`}
        value={drafts[task.id] || task.status}
        disabled={saving}
        onChange={(event) => onStatus(task, event.target.value)}
      >
        {TASK_STATUSES.map(([value, label]) => (
          <option key={value} value={value}>
            {label}
          </option>
        ))}
      </select>
      {savingId === task.id ? <p className="stat-hint">Saving status…</p> : null}
    </div>
  )
}

function projectLabel(task) {
  if (task.project?.name) return task.project.name
  if (task.project_id != null) return "Project unavailable"
  return "No project"
}

function dueLabel(task) {
  return task.due_date ? formatDate(task.due_date) : "No due date"
}
