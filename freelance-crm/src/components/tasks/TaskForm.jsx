import PrimaryButton from "../PrimaryButton.jsx"
import { TASK_PRIORITIES, TASK_STATUSES, developerLabel } from "../../lib/taskValidation.js"

export default function TaskForm({ form, errors, saving, choices, submitLabel, onChange, onSubmit, onCancel }) {
  return (
    <form className="stack" onSubmit={onSubmit} noValidate>
      <div className="form-grid">
        <Field id="task-title" label="Title" required error={errors.title} className="span-2">
          <input id="task-title" maxLength={160} value={form.title} onChange={(event) => onChange("title", event.target.value)} />
        </Field>
        <Field id="task-project" label="Project" required={!choices.lockProject} error={errors.projectId}>
          {choices.lockProject ? (
            <input id="task-project" value={choices.projects[0]?.name || "This project"} readOnly />
          ) : (
            <select id="task-project" value={form.projectId} onChange={(event) => onChange("projectId", event.target.value)}>
              <option value="">Choose a project</option>
              {choices.projects.map((project) => (
                <option key={project.id} value={project.id}>
                  {project.name || `Project ${project.id}`}
                </option>
              ))}
            </select>
          )}
        </Field>
        <Field id="task-assignee" label="Developer" error={errors.assigneeUserId}>
          <select id="task-assignee" value={form.assigneeUserId} onChange={(event) => onChange("assigneeUserId", event.target.value)}>
            <option value="">Unassigned</option>
            {choices.developers.map((developer) => (
              <option key={developer.user_id} value={developer.user_id}>
                {developer.former ? `${formerName(developer)} · No longer on this project` : developerLabel(developer)}
              </option>
            ))}
          </select>
        </Field>
        <Field id="task-description" label="Description" error={errors.description} className="span-2">
          <textarea id="task-description" maxLength={2000} value={form.description} onChange={(event) => onChange("description", event.target.value)} />
        </Field>
        <Field id="task-status" label="Status" error={errors.status}>
          <select id="task-status" value={form.status} onChange={(event) => onChange("status", event.target.value)}>
            {TASK_STATUSES.map(([value, label]) => (
              <option key={value} value={value}>
                {label}
              </option>
            ))}
          </select>
        </Field>
        <Field id="task-priority" label="Priority" error={errors.priority}>
          <select id="task-priority" value={form.priority} onChange={(event) => onChange("priority", event.target.value)}>
            {TASK_PRIORITIES.map(([value, label]) => (
              <option key={value} value={value}>
                {label}
              </option>
            ))}
          </select>
        </Field>
        <Field id="task-due" label="Due date" error={errors.dueDate} className="span-2">
          <input id="task-due" type="date" value={form.dueDate} onChange={(event) => onChange("dueDate", event.target.value)} />
        </Field>
      </div>
      {choices.message ? <p className="form-banner">{choices.message}</p> : null}
      {!choices.ready ? <p className="stat-hint">Loading projects and developers…</p> : null}
      {choices.ready && !choices.lockProject && choices.projects.length === 0 ? <p className="form-banner">No projects are stored yet. A task needs an existing project.</p> : null}
      {choices.developers.some((developer) => developer.former && developer.user_id === form.assigneeUserId) ? (
        <p className="stat-hint">This developer is no longer assigned to the project. They stay on this task until you choose Unassigned or a current team member.</p>
      ) : null}
      {errors.form ? <p className="form-banner">{errors.form}</p> : null}
      <div className="form-actions">
        <PrimaryButton type="submit" disabled={saving || !choices.ready || (!choices.lockProject && choices.projects.length === 0)}>
          {saving ? "Saving…" : submitLabel}
        </PrimaryButton>
        <button type="button" className="btn btn-secondary" onClick={onCancel} disabled={saving}>
          Cancel
        </button>
      </div>
    </form>
  )
}

function formerName(developer) {
  return developer.profile?.full_name || developer.profile?.email || "Assigned person"
}

function Field({ id, label, required, error, className = "", children }) {
  return (
    <div className={`field ${className} ${error ? "has-error" : ""}`.trim()}>
      <label htmlFor={id}>
        {label} {required ? <span className="req">*</span> : null}
      </label>
      {children}
      {error ? <p className="field-error">{error}</p> : null}
    </div>
  )
}
