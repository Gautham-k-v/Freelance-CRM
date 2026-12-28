import StatusBadge from "../StatusBadge.jsx"
import TableRegion from "../TableRegion.jsx"
import { taskPriorityLabel, taskStatusLabel } from "../../lib/taskValidation.js"
import { formatDate } from "../../utils/format.js"

export default function TaskRoster({ tasks, onEdit, onDelete, hideProject = false }) {
  return (
    <>
      <div className="only-cards">
        {tasks.map((task) => (
          <article key={task.id} className="card record-card">
            <div className="section-title">
              <h2>{task.title}</h2>
              <StatusBadge status={taskStatusLabel(task.status)} />
            </div>
            {hideProject ? null : <p>{projectLabel(task)}</p>}
            {hideProject ? <p>{assigneeLabel(task)}</p> : <p>{assigneeLabel(task)} · <StatusBadge status={taskPriorityLabel(task.priority)} /></p>}
            {hideProject ? <p><StatusBadge status={taskPriorityLabel(task.priority)} /></p> : null}
            <p>{dueLabel(task)}</p>
            {task.description ? <p>{task.description}</p> : null}
            <TaskActions task={task} onEdit={onEdit} onDelete={onDelete} />
          </article>
        ))}
      </div>
      <TableRegion label="Tasks table">
        <table className="data">
          <thead>
            <tr>
              <th>Task</th>
              {hideProject ? null : <th>Project</th>}
              <th>Developer</th>
              <th>Status</th>
              <th className="col-secondary">Priority</th>
              <th className="col-date">Due</th>
              <th className="col-actions">Actions</th>
            </tr>
          </thead>
          <tbody>
            {tasks.map((task) => (
              <tr key={task.id}>
                <td>
                  <span className="strong">{task.title}</span>
                  {task.description ? <span className="cell-note">{task.description}</span> : null}
                </td>
                {hideProject ? null : <td>{projectLabel(task)}</td>}
                <td>{assigneeLabel(task)}</td>
                <td>
                  <StatusBadge status={taskStatusLabel(task.status)} />
                </td>
                <td className="col-secondary">
                  <StatusBadge status={taskPriorityLabel(task.priority)} />
                </td>
                <td className="col-date">{dueLabel(task)}</td>
                <td className="col-actions">
                  <TaskActions task={task} onEdit={onEdit} onDelete={onDelete} />
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      </TableRegion>
    </>
  )
}

function TaskActions({ task, onEdit, onDelete }) {
  return (
    <div className="card-actions">
      <button type="button" className="btn btn-secondary" onClick={() => onEdit(task)}>
        Edit
      </button>
      <button type="button" className="btn btn-ghost" onClick={() => onDelete(task)}>
        Delete
      </button>
    </div>
  )
}

function projectLabel(task) {
  if (task.project?.name) return task.project.name
  if (task.project_id != null) return "Project unavailable"
  return "No project"
}

function assigneeLabel(task) {
  if (!task.assignee_user_id) return "Unassigned"
  return task.assignee?.full_name || task.assignee?.email || "Assigned person unavailable"
}

function dueLabel(task) {
  return task.due_date ? formatDate(task.due_date) : "No due date"
}
