import { useEffect, useState } from "react"
import Modal from "../Modal.jsx"
import { fetchProjectTaskChoices, fetchTaskChoices, createTask, updateTask } from "../../lib/tasksApi.js"
import { emptyTaskForm, formFromTask, validateTaskForm } from "../../lib/taskValidation.js"
import TaskForm from "./TaskForm.jsx"

export default function TaskEditor({ mode, task, project, onClose, onSaved }) {
  const [form, setForm] = useState(() => startingForm(mode, task, project))
  const [choices, setChoices] = useState({ projects: [], developers: [], ready: false, message: "" })
  const [errors, setErrors] = useState({})
  const [saving, setSaving] = useState(false)

  useEffect(() => {
    let active = true
    const load = project ? fetchProjectTaskChoices(project) : fetchTaskChoices()
    load.then((next) => {
      if (!active) return
      const projects = [...next.projects]
      const developers = [...next.developers]
      if (!project && task?.project_id != null && !projects.some((item) => String(item.id) === String(task.project_id))) {
        projects.push({ id: task.project_id, name: task.project?.name || "Project unavailable" })
      }
      if (task?.assignee_user_id && !developers.some((developer) => developer.user_id === task.assignee_user_id)) {
        developers.push({
          user_id: task.assignee_user_id,
          profile: task.assignee || { full_name: "Assigned person unavailable" },
          former: Boolean(project),
        })
      }
      setChoices({ ...next, projects, developers, ready: true })
    })
    return () => {
      active = false
    }
  }, [project, task])

  function changeField(field, value) {
    setForm((current) => ({ ...current, [field]: value }))
    setErrors((current) => ({ ...current, [field]: undefined, form: undefined }))
  }

  async function submit(event) {
    event.preventDefault()
    if (saving || !choices.ready) return
    const submission = project ? { ...form, projectId: String(project.id) } : form
    const nextErrors = validateTaskForm(submission, choices)
    if (Object.keys(nextErrors).length) {
      setErrors(nextErrors)
      return
    }
    setSaving(true)
    const result = mode === "edit" ? await updateTask(task.id, submission) : await createTask(submission)
    setSaving(false)
    if (!result.ok) {
      setErrors({ form: result.message })
      return
    }
    onSaved(result)
  }

  return (
    <Modal
      title={mode === "edit" ? "Edit task" : "Add task"}
      subtitle={project ? "This task stays on the current project." : mode === "edit" ? "Changes are saved on this task." : "The task is saved to Supabase."}
      onClose={() => {
        if (!saving) onClose()
      }}
    >
      <TaskForm
        form={form}
        errors={errors}
        saving={saving}
        choices={choices}
        submitLabel={mode === "edit" ? "Save changes" : "Save task"}
        onChange={changeField}
        onSubmit={submit}
        onCancel={() => {
          if (!saving) onClose()
        }}
      />
    </Modal>
  )
}

function startingForm(mode, task, project) {
  const form = mode === "edit" && task ? formFromTask(task) : emptyTaskForm()
  if (project?.id != null) form.projectId = String(project.id)
  return form
}
